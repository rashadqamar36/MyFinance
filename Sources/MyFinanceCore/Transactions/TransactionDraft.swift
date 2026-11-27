import Foundation

/// Everything the Smart Quick Entry form collects, for any transaction type.
///
/// The form edits a draft; nothing touches the ledger until the user confirms.
/// `build(using:)` turns the draft into a balanced journal entry through
/// `TransactionFactory`, so the accounting rules are applied in one place.
public struct TransactionDraft: Equatable, Sendable {
    public var id: UUID
    public var kind: TransactionKind
    public var date: Date
    /// Total amount. For loan repayments and installments this is the principal.
    public var amount: Money
    /// The account money leaves or enters: bank, cash, wallet, or card (for card purchases and refunds).
    public var accountID: UUID?
    /// Second account: transfer destination, card being paid, loan party, liability for installments.
    public var counterAccountID: UUID?
    /// Category lines. Empty means one line using `categoryID` for the whole amount.
    public var splits: [CategoryLine]
    public var categoryID: UUID?
    public var interest: Money
    public var fees: Money
    public var interestCategoryID: UUID?
    public var feeCategoryID: UUID?
    public var savingsGoalID: UUID?
    public var installmentPlanID: UUID?
    public var refundOf: UUID?
    public var description: String
    public var notes: String
    public var tags: [String]
    public var paymentMethod: String?
    /// Preserved when editing an archived transaction.
    public var state: TransactionState

    public enum DraftError: Error, Equatable, Sendable {
        case missingAmount
        case missingAccount
        case missingCounterAccount
        case missingCategory
        /// Split lines must add up exactly to the total.
        case splitMismatch(difference: Money)
        case unsupportedKind
    }

    public init(id: UUID = UUID(), kind: TransactionKind, date: Date = Date(), amount: Money = .zero,
                accountID: UUID? = nil, counterAccountID: UUID? = nil, splits: [CategoryLine] = [],
                categoryID: UUID? = nil, interest: Money = .zero, fees: Money = .zero,
                interestCategoryID: UUID? = nil, feeCategoryID: UUID? = nil, savingsGoalID: UUID? = nil,
                installmentPlanID: UUID? = nil, refundOf: UUID? = nil, description: String = "",
                notes: String = "", tags: [String] = [], paymentMethod: String? = nil, state: TransactionState = .active) {
        self.id = id
        self.kind = kind
        self.date = date
        self.amount = amount
        self.accountID = accountID
        self.counterAccountID = counterAccountID
        self.splits = splits
        self.categoryID = categoryID
        self.interest = interest
        self.fees = fees
        self.interestCategoryID = interestCategoryID
        self.feeCategoryID = feeCategoryID
        self.savingsGoalID = savingsGoalID
        self.installmentPlanID = installmentPlanID
        self.refundOf = refundOf
        self.description = description
        self.notes = notes
        self.tags = tags
        self.paymentMethod = paymentMethod
        self.state = state
    }

    /// Which fields the form should show for this type.
    public var needsCategory: Bool { [.income, .expense, .creditCardPurchase, .refund].contains(kind) }
    public var needsCounterAccount: Bool {
        [.internalTransfer, .savingsContribution, .creditCardPayment, .loanGiven, .loanReceived, .loanRepayment, .installmentPayment].contains(kind)
    }
    public var allowsSplit: Bool { needsCategory }
    public var allowsInterest: Bool { kind == .loanRepayment || kind == .installmentPayment }

    /// The category lines that will be posted.
    public func resolvedLines() throws -> [CategoryLine] {
        if !splits.isEmpty {
            let total = splits.map(\.amount).sum()
            guard total == amount else { throw DraftError.splitMismatch(difference: amount - total) }
            return splits
        }
        guard let categoryID else { throw DraftError.missingCategory }
        return [CategoryLine(categoryID: categoryID, amount: amount)]
    }

    /// Builds the journal entry. Throws a `DraftError` or `LedgerError` if anything is missing or breaks a rule.
    public func build(using factory: TransactionFactory, refundOriginal: LedgerTransaction? = nil) throws -> LedgerTransaction {
        let d = TransactionDetails(id: id, date: date, description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                                   notes: notes, tags: tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty },
                                   paymentMethod: paymentMethod)
        let principalAllowedZero = allowsInterest && (interest + fees).isPositive
        guard amount.isPositive || principalAllowedZero else { throw DraftError.missingAmount }
        guard let account = accountID else { throw DraftError.missingAccount }
        if needsCounterAccount && counterAccountID == nil { throw DraftError.missingCounterAccount }
        let counter = counterAccountID ?? account

        var tx: LedgerTransaction
        switch kind {
        case .income:
            tx = try factory.income(d, into: account, lines: try resolvedLines())
        case .expense, .creditCardPurchase:
            tx = try factory.expense(d, from: account, lines: try resolvedLines())
        case .refund:
            tx = try factory.refund(d, into: account, lines: try resolvedLines(), refundOf: refundOriginal)
        case .internalTransfer:
            tx = try factory.transfer(d, from: account, to: counter, amount: amount)
        case .savingsContribution:
            tx = try factory.savingsContribution(d, from: account, to: counter, amount: amount, goalID: savingsGoalID)
        case .creditCardPayment:
            tx = try factory.creditCardPayment(d, from: account, card: counter, amount: amount)
        case .loanGiven:
            tx = try factory.loanGiven(d, from: account, receivable: counter, amount: amount)
        case .loanReceived:
            tx = try factory.loanReceived(d, into: account, payable: counter, amount: amount)
        case .loanRepayment:
            tx = try factory.loanRepayment(d, account: account, party: counter, principal: amount,
                                           interest: interest, interestCategoryID: interestCategoryID)
        case .installmentPayment:
            tx = try factory.installmentPayment(d, from: account, liability: counter, principal: amount, interest: interest,
                                                fees: fees, interestCategoryID: interestCategoryID ?? DefaultChart.interestExpenseID,
                                                feeCategoryID: feeCategoryID ?? DefaultChart.bankFeesID, planID: installmentPlanID)
        case .openingBalance:
            throw DraftError.unsupportedKind
        }
        tx.state = state
        if tx.links.refundOf == nil { tx.links.refundOf = refundOf }
        return tx
    }

    /// Rebuilds a draft from a saved transaction so it can be edited.
    public static func from(_ tx: LedgerTransaction, ledger: Ledger) -> TransactionDraft? {
        func kind(_ id: UUID) -> AccountKind? { ledger.accounts[id]?.kind }
        var draft = TransactionDraft(id: tx.id, kind: tx.kind, date: tx.date, description: tx.description, notes: tx.notes,
                                     tags: tx.tags, paymentMethod: tx.paymentMethod, state: tx.state)
        draft.savingsGoalID = tx.links.savingsGoalID
        draft.installmentPlanID = tx.links.installmentPlanID
        draft.refundOf = tx.links.refundOf
        let p = tx.postings
        switch tx.kind {
        case .income, .refund:
            draft.accountID = p.first { $0.amount.isPositive && (kind($0.accountID)?.isMoneyAccount ?? false) }?.accountID
            let lines = p.filter { $0.amount.isNegative && kind($0.accountID)?.isCategory == true }
                .map { CategoryLine(categoryID: $0.accountID, amount: -$0.amount, memo: $0.memo) }
            draft.setLines(lines)
        case .expense, .creditCardPurchase:
            draft.accountID = p.first { $0.amount.isNegative && (kind($0.accountID)?.isMoneyAccount ?? false) }?.accountID
            let lines = p.filter { $0.amount.isPositive && kind($0.accountID)?.isCategory == true }
                .map { CategoryLine(categoryID: $0.accountID, amount: $0.amount, memo: $0.memo) }
            draft.setLines(lines)
        case .internalTransfer, .savingsContribution, .creditCardPayment, .loanGiven:
            draft.accountID = p.first { $0.amount.isNegative }?.accountID
            draft.counterAccountID = p.first { $0.amount.isPositive }?.accountID
            draft.amount = p.first { $0.amount.isPositive }?.amount ?? .zero
        case .loanReceived:
            draft.accountID = p.first { $0.amount.isPositive }?.accountID
            draft.counterAccountID = p.first { $0.amount.isNegative }?.accountID
            draft.amount = p.first { $0.amount.isPositive }?.amount ?? .zero
        case .loanRepayment, .installmentPayment:
            let partyKinds: Set<AccountKind> = [.loanReceivable, .loanPayable, .creditCard, .otherLiability]
            let party = p.first { kind($0.accountID).map(partyKinds.contains) ?? false }
            draft.counterAccountID = party?.accountID
            draft.amount = party?.amount.magnitude ?? .zero
            draft.accountID = p.first { kind($0.accountID)?.isLiquidAsset == true || kind($0.accountID) == .otherAsset }?.accountID
            for posting in p where kind(posting.accountID)?.isCategory == true {
                if posting.memo == "Fees" {
                    draft.fees = posting.amount.magnitude; draft.feeCategoryID = posting.accountID
                } else {
                    draft.interest = posting.amount.magnitude; draft.interestCategoryID = posting.accountID
                }
            }
        case .openingBalance:
            return nil
        }
        return draft
    }

    private mutating func setLines(_ lines: [CategoryLine]) {
        amount = lines.map(\.amount).sum()
        if lines.count == 1 { categoryID = lines[0].categoryID; splits = [] } else { splits = lines }
    }
}

/// What the confirmation screen shows before saving (Part 5).
public struct TransactionConfirmation: Equatable, Sendable {
    public var kind: TransactionKind
    public var amount: Money
    public var categoryNames: [String]
    public var accountName: String
    public var counterAccountName: String?
    public var date: Date
    public var description: String
    /// Extra lines such as "Interest: Rs. 500" are rendered by the UI from these.
    public var interest: Money
    public var fees: Money

    public init(draft: TransactionDraft, ledger: Ledger) {
        kind = draft.kind
        amount = draft.amount
        let lines = (try? draft.resolvedLines()) ?? []
        categoryNames = lines.compactMap { ledger.accounts[$0.categoryID]?.name }
        accountName = draft.accountID.flatMap { ledger.accounts[$0]?.name } ?? ""
        counterAccountName = draft.counterAccountID.flatMap { ledger.accounts[$0]?.name }
        date = draft.date
        description = draft.description
        interest = draft.interest
        fees = draft.fees
    }

    /// Total money leaving or entering the paying account.
    public var total: Money { amount + interest + fees }
}

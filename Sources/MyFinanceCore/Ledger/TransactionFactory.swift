import Foundation

/// Errors raised when a transaction would break an accounting rule.
public enum LedgerError: Error, Equatable, Sendable {
    case unbalanced(transactionID: UUID)
    case emptyTransaction
    case nonPositiveAmount
    case unknownAccount(UUID)
    case archivedAccount(UUID)
    case wrongAccountKind(accountID: UUID, expected: String)
    case sameAccount
    case duplicateTransaction(UUID)
    case transactionNotFound(UUID)
    case accountHasTransactions(UUID)
    case refundExceedsOriginal
}

/// One category line of an income, expense or refund. Several lines make a split transaction.
public struct CategoryLine: Hashable, Codable, Sendable {
    public var categoryID: UUID
    public var amount: Money
    public var memo: String?

    public init(categoryID: UUID, amount: Money, memo: String? = nil) {
        self.categoryID = categoryID
        self.amount = amount
        self.memo = memo
    }
}

/// Descriptive fields shared by every transaction.
public struct TransactionDetails: Hashable, Sendable {
    public var id: UUID
    public var date: Date
    public var description: String
    public var notes: String
    public var tags: [String]
    public var paymentMethod: String?

    public init(id: UUID = UUID(), date: Date, description: String = "", notes: String = "",
                tags: [String] = [], paymentMethod: String? = nil) {
        self.id = id
        self.date = date
        self.description = description
        self.notes = notes
        self.tags = tags
        self.paymentMethod = paymentMethod
    }
}

/// Turns each user-facing transaction type into a balanced journal entry.
///
/// This is where the accounting rules in Part 30 of the specification live.
/// Because reports only read postings to income and expense accounts, any
/// movement that touches only asset, liability and equity accounts (transfers,
/// card payments, loan principal, savings contributions, opening balances) can
/// never appear as income or expense.
public struct TransactionFactory: Sendable {
    public let accounts: [UUID: LedgerAccount]

    public init(accounts: [LedgerAccount]) {
        self.accounts = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
    }

    // MARK: Income / expense / refund

    /// Income into a bank, cash or wallet account. Several lines = split income.
    public func income(_ details: TransactionDetails, into accountID: UUID, lines: [CategoryLine]) throws -> LedgerTransaction {
        try requireLines(lines, kind: .incomeCategory)
        try require(accountID, where: { $0.isLiquidAsset || $0 == .otherAsset }, expected: "bank, cash or wallet")
        let total = lines.map(\.amount).sum()
        var postings = [Posting.debit(accountID, total)]
        postings += lines.map { Posting.credit($0.categoryID, $0.amount, memo: $0.memo) }
        return make(.income, details, postings)
    }

    /// An expense paid from a bank, cash or wallet account, or charged to a credit card.
    /// Charging a card produces a `.creditCardPurchase`: the expense is recognised now
    /// and the card liability grows (rule 3).
    public func expense(_ details: TransactionDetails, from accountID: UUID, lines: [CategoryLine]) throws -> LedgerTransaction {
        try requireLines(lines, kind: .expenseCategory)
        let account = try require(accountID, where: { $0.isMoneyAccount }, expected: "money account or credit card")
        let total = lines.map(\.amount).sum()
        var postings = lines.map { Posting.debit($0.categoryID, $0.amount, memo: $0.memo) }
        postings.append(.credit(accountID, total))
        return make(account.kind == .creditCard ? .creditCardPurchase : .expense, details, postings)
    }

    /// A refund back into an account (or onto a card), reducing the expense categories (rule 13).
    public func refund(_ details: TransactionDetails, into accountID: UUID, lines: [CategoryLine],
                       refundOf original: LedgerTransaction? = nil) throws -> LedgerTransaction {
        try requireLines(lines, kind: .expenseCategory)
        try require(accountID, where: { $0.isMoneyAccount }, expected: "money account or credit card")
        if let original {
            // A refund cannot reverse more than was spent in each category of the original.
            for line in lines {
                let spent = original.postings.filter { $0.accountID == line.categoryID }.map(\.amount).sum()
                if line.amount > spent { throw LedgerError.refundExceedsOriginal }
            }
        }
        let total = lines.map(\.amount).sum()
        var postings = [Posting.debit(accountID, total)]
        postings += lines.map { Posting.credit($0.categoryID, $0.amount, memo: $0.memo) }
        var tx = make(.refund, details, postings)
        tx.links.refundOf = original?.id
        return tx
    }

    // MARK: Movements between the user's own accounts

    /// Moves money between two of the user's own accounts (rule 1).
    public func transfer(_ details: TransactionDetails, from: UUID, to: UUID, amount: Money) throws -> LedgerTransaction {
        try requirePositive(amount)
        guard from != to else { throw LedgerError.sameAccount }
        try require(from, where: { $0.isLiquidAsset || $0 == .otherAsset }, expected: "bank, cash or wallet")
        try require(to, where: { $0.isLiquidAsset || $0 == .otherAsset }, expected: "bank, cash or wallet")
        return make(.internalTransfer, details, [.debit(to, amount), .credit(from, amount)])
    }

    /// A transfer into savings that also counts toward a goal (rule 12: never an expense).
    public func savingsContribution(_ details: TransactionDetails, from: UUID, to: UUID, amount: Money, goalID: UUID?) throws -> LedgerTransaction {
        var tx = try transfer(details, from: from, to: to, amount: amount)
        tx.kind = .savingsContribution
        tx.links.savingsGoalID = goalID
        return tx
    }

    /// Paying a credit card bill: bank down, card liability down, no expense (rule 4).
    public func creditCardPayment(_ details: TransactionDetails, from: UUID, card: UUID, amount: Money) throws -> LedgerTransaction {
        try requirePositive(amount)
        try require(from, where: { $0.isLiquidAsset || $0 == .otherAsset }, expected: "bank, cash or wallet")
        try require(card, where: { $0 == .creditCard }, expected: "credit card")
        return make(.creditCardPayment, details, [.debit(card, amount), .credit(from, amount)])
    }

    // MARK: Loans

    /// Lending money to a person: a receivable asset, not an expense (rule 10).
    public func loanGiven(_ details: TransactionDetails, from: UUID, receivable: UUID, amount: Money) throws -> LedgerTransaction {
        try requirePositive(amount)
        try require(from, where: { $0.isLiquidAsset || $0 == .otherAsset }, expected: "bank, cash or wallet")
        try require(receivable, where: { $0 == .loanReceivable }, expected: "loan receivable")
        return make(.loanGiven, details, [.debit(receivable, amount), .credit(from, amount)])
    }

    /// Borrowing money from a person: a liability, not income (rules 5 and 11).
    public func loanReceived(_ details: TransactionDetails, into: UUID, payable: UUID, amount: Money) throws -> LedgerTransaction {
        try requirePositive(amount)
        try require(into, where: { $0.isLiquidAsset || $0 == .otherAsset }, expected: "bank, cash or wallet")
        try require(payable, where: { $0 == .loanPayable }, expected: "loan payable")
        return make(.loanReceived, details, [.debit(into, amount), .credit(payable, amount)])
    }

    /// A loan repayment in either direction. Principal only moves the receivable or
    /// payable (rules 6, 7). Interest goes to an income or expense category (rules 8, 9).
    ///
    /// - When `party` is a receivable, the user is being repaid into `account`;
    ///   `interestCategoryID` must be an income category.
    /// - When `party` is a payable, the user is repaying from `account`;
    ///   `interestCategoryID` must be an expense category.
    public func loanRepayment(_ details: TransactionDetails, account: UUID, party: UUID, principal: Money,
                              interest: Money = .zero, interestCategoryID: UUID? = nil) throws -> LedgerTransaction {
        guard principal.paisa >= 0, interest.paisa >= 0, (principal + interest).isPositive else { throw LedgerError.nonPositiveAmount }
        try require(account, where: { $0.isLiquidAsset || $0 == .otherAsset }, expected: "bank, cash or wallet")
        let partyAccount = try require(party, where: { $0 == .loanReceivable || $0 == .loanPayable }, expected: "loan party")
        var postings: [Posting] = []
        if partyAccount.kind == .loanReceivable {
            if !interest.isZero {
                guard let cat = interestCategoryID else { throw LedgerError.wrongAccountKind(accountID: party, expected: "interest income category") }
                try require(cat, where: { $0 == .incomeCategory }, expected: "income category")
                postings.append(.credit(cat, interest, memo: "Interest received"))
            }
            if !principal.isZero { postings.append(.credit(party, principal, memo: "Principal")) }
            postings.append(.debit(account, principal + interest))
        } else {
            if !interest.isZero {
                guard let cat = interestCategoryID else { throw LedgerError.wrongAccountKind(accountID: party, expected: "interest expense category") }
                try require(cat, where: { $0 == .expenseCategory }, expected: "expense category")
                postings.append(.debit(cat, interest, memo: "Interest paid"))
            }
            if !principal.isZero { postings.append(.debit(party, principal, memo: "Principal")) }
            postings.append(.credit(account, principal + interest))
        }
        return make(.loanRepayment, details, postings)
    }

    // MARK: Installments

    /// Paying an installment toward a liability (a credit card plan or a loan).
    ///
    /// The original purchase was already recognised as an expense when it was
    /// charged, so the principal part only reduces the liability (rule 15).
    /// Interest and fees are new costs and are recorded as expenses.
    public func installmentPayment(_ details: TransactionDetails, from: UUID, liability: UUID,
                                   principal: Money, interest: Money = .zero, fees: Money = .zero,
                                   interestCategoryID: UUID? = nil, feeCategoryID: UUID? = nil,
                                   planID: UUID? = nil) throws -> LedgerTransaction {
        guard principal.paisa >= 0, interest.paisa >= 0, fees.paisa >= 0,
              (principal + interest + fees).isPositive else { throw LedgerError.nonPositiveAmount }
        try require(from, where: { $0.isLiquidAsset || $0 == .otherAsset }, expected: "bank, cash or wallet")
        try require(liability, where: { $0 == .creditCard || $0 == .loanPayable || $0 == .otherLiability }, expected: "liability")
        var postings: [Posting] = []
        if !principal.isZero { postings.append(.debit(liability, principal, memo: "Principal")) }
        if !interest.isZero {
            guard let cat = interestCategoryID else { throw LedgerError.wrongAccountKind(accountID: liability, expected: "interest expense category") }
            try require(cat, where: { $0 == .expenseCategory }, expected: "expense category")
            postings.append(.debit(cat, interest, memo: "Interest"))
        }
        if !fees.isZero {
            guard let cat = feeCategoryID else { throw LedgerError.wrongAccountKind(accountID: liability, expected: "fee expense category") }
            try require(cat, where: { $0 == .expenseCategory }, expected: "expense category")
            postings.append(.debit(cat, fees, memo: "Fees"))
        }
        postings.append(.credit(from, principal + interest + fees))
        var tx = make(.installmentPayment, details, postings)
        tx.links.installmentPlanID = planID
        return tx
    }

    // MARK: Opening balances

    /// The opening balance of a new account, balanced against Opening Balance Equity
    /// so it is never income (rule 2). `amount` is in the account's normal direction:
    /// money held for assets, amount owed for liabilities. A negative amount is allowed
    /// (an overdrawn bank, or a card in credit).
    public func openingBalance(_ details: TransactionDetails, account accountID: UUID, amount: Money, equityAccountID: UUID) throws -> LedgerTransaction {
        guard !amount.isZero else { throw LedgerError.nonPositiveAmount }
        let account = try require(accountID, where: { [.asset, .liability].contains($0.accountClass) }, expected: "asset or liability", allowArchived: false)
        try require(equityAccountID, where: { $0 == .openingBalanceEquity }, expected: "opening balance equity", allowArchived: false)
        let postings: [Posting] = account.accountClass == .asset
            ? [.debit(accountID, amount), .credit(equityAccountID, amount)]
            : [.credit(accountID, amount), .debit(equityAccountID, amount)]
        return make(.openingBalance, details, postings)
    }

    // MARK: Helpers

    private func make(_ kind: TransactionKind, _ d: TransactionDetails, _ postings: [Posting]) -> LedgerTransaction {
        LedgerTransaction(id: d.id, kind: kind, date: d.date, postings: postings, description: d.description,
                          notes: d.notes, tags: d.tags, paymentMethod: d.paymentMethod)
    }

    private func requirePositive(_ amount: Money) throws {
        guard amount.isPositive else { throw LedgerError.nonPositiveAmount }
    }

    private func requireLines(_ lines: [CategoryLine], kind: AccountKind) throws {
        guard !lines.isEmpty else { throw LedgerError.emptyTransaction }
        for line in lines {
            try requirePositive(line.amount)
            try require(line.categoryID, where: { $0 == kind }, expected: kind.rawValue)
        }
    }

    @discardableResult
    private func require(_ id: UUID, where predicate: (AccountKind) -> Bool, expected: String,
                         allowArchived: Bool = false) throws -> LedgerAccount {
        guard let account = accounts[id] else { throw LedgerError.unknownAccount(id) }
        guard predicate(account.kind) else { throw LedgerError.wrongAccountKind(accountID: id, expected: expected) }
        if account.isArchived && !allowArchived { throw LedgerError.archivedAccount(id) }
        return account
    }
}

import Foundation

/// The user-facing transaction types from the specification.
public enum TransactionKind: String, Codable, CaseIterable, Sendable {
    case income
    case expense
    case internalTransfer
    case creditCardPurchase
    case creditCardPayment
    case loanGiven
    case loanReceived
    case loanRepayment
    case savingsContribution
    case installmentPayment
    case refund
    /// System entry created when an account is added with a non-zero opening balance.
    case openingBalance
}

/// Lifecycle of a transaction.
public enum TransactionState: String, Codable, Sendable {
    /// Normal transaction.
    case active
    /// Hidden from default lists but still part of balances and reports (accounting rule 16).
    case archived
    /// In the recycle bin. Excluded from balances and reports until restored.
    case deleted
}

/// One line of a journal entry. Debits are positive, credits are negative.
public struct Posting: Hashable, Codable, Sendable {
    public var accountID: UUID
    public var amount: Money
    public var memo: String?

    public init(accountID: UUID, amount: Money, memo: String? = nil) {
        self.accountID = accountID
        self.amount = amount
        self.memo = memo
    }

    public static func debit(_ accountID: UUID, _ amount: Money, memo: String? = nil) -> Posting {
        Posting(accountID: accountID, amount: amount, memo: memo)
    }

    public static func credit(_ accountID: UUID, _ amount: Money, memo: String? = nil) -> Posting {
        Posting(accountID: accountID, amount: -amount, memo: memo)
    }
}

/// Optional links from a transaction to other records.
public struct TransactionLinks: Hashable, Codable, Sendable {
    /// For refunds: the original expense being reversed.
    public var refundOf: UUID?
    public var savingsGoalID: UUID?
    public var installmentPlanID: UUID?
    public var recurringScheduleID: UUID?

    public init(refundOf: UUID? = nil, savingsGoalID: UUID? = nil,
                installmentPlanID: UUID? = nil, recurringScheduleID: UUID? = nil) {
        self.refundOf = refundOf
        self.savingsGoalID = savingsGoalID
        self.installmentPlanID = installmentPlanID
        self.recurringScheduleID = recurringScheduleID
    }
}

/// A balanced journal entry plus the descriptive fields the user entered.
///
/// The financial effect of a transaction is entirely described by its postings.
/// `kind` only says how the user created it and how to display it.
public struct LedgerTransaction: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var kind: TransactionKind
    public var date: Date
    public var postings: [Posting]
    public var description: String
    public var notes: String
    public var tags: [String]
    public var paymentMethod: String?
    public var state: TransactionState
    public var links: TransactionLinks

    public init(id: UUID = UUID(), kind: TransactionKind, date: Date, postings: [Posting],
                description: String = "", notes: String = "", tags: [String] = [],
                paymentMethod: String? = nil, state: TransactionState = .active,
                links: TransactionLinks = TransactionLinks()) {
        self.id = id
        self.kind = kind
        self.date = date
        self.postings = postings
        self.description = description
        self.notes = notes
        self.tags = tags
        self.paymentMethod = paymentMethod
        self.state = state
        self.links = links
    }

    /// True when debits equal credits.
    public var isBalanced: Bool { postings.map(\.amount).sum().isZero }

    /// Counted in balances and reports? Archived transactions still count; deleted ones do not.
    public var affectsBalances: Bool { state != .deleted }

    /// The headline amount shown in lists: the total of all debits.
    public var displayAmount: Money {
        postings.map(\.amount).filter(\.isPositive).sum()
    }
}

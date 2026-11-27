import Foundation

/// The five classes of a double-entry ledger. Every ledger account belongs to one.
public enum AccountClass: String, Codable, Sendable {
    case asset, liability, equity, income, expense

    /// Debit-normal accounts grow with debits (positive postings).
    public var isDebitNormal: Bool { self == .asset || self == .expense }
}

/// Every kind of ledger account MyFinance knows about.
///
/// User-facing "accounts" (banks, cash, wallets, cards), loan parties and
/// income/expense categories are all ledger accounts. This is what lets every
/// report be computed from one set of postings without special cases.
public enum AccountKind: String, Codable, CaseIterable, Sendable {
    // Assets the user owns
    case currentBank
    case savingsBank
    case cash
    case digitalWallet
    case otherAsset
    /// Money lent to a person (one receivable account per party).
    case loanReceivable
    // Liabilities
    case creditCard
    /// Money borrowed from a person (one payable account per party).
    case loanPayable
    case otherLiability
    // Equity
    /// System account that balances opening balances, so they are never income.
    case openingBalanceEquity
    // Categories
    case incomeCategory
    case expenseCategory

    public var accountClass: AccountClass {
        switch self {
        case .currentBank, .savingsBank, .cash, .digitalWallet, .otherAsset, .loanReceivable: return .asset
        case .creditCard, .loanPayable, .otherLiability: return .liability
        case .openingBalanceEquity: return .equity
        case .incomeCategory: return .income
        case .expenseCategory: return .expense
        }
    }

    /// Accounts money can be paid from or into (bank, cash, wallet, card).
    public var isMoneyAccount: Bool {
        switch self {
        case .currentBank, .savingsBank, .cash, .digitalWallet, .otherAsset, .creditCard: return true
        default: return false
        }
    }

    /// Asset accounts that hold the user's own money (used for "available balance").
    public var isLiquidAsset: Bool {
        switch self {
        case .currentBank, .savingsBank, .cash, .digitalWallet: return true
        default: return false
        }
    }

    public var isCategory: Bool { self == .incomeCategory || self == .expenseCategory }
}

/// A node in the chart of accounts.
public struct LedgerAccount: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var kind: AccountKind
    /// For subcategories: the parent category. Reports roll children up into parents.
    public var parentID: UUID?
    public var isArchived: Bool
    /// Marks accounts the app creates itself (e.g. Opening Balance Equity, Interest).
    public var isSystem: Bool

    public init(id: UUID = UUID(), name: String, kind: AccountKind, parentID: UUID? = nil,
                isArchived: Bool = false, isSystem: Bool = false) {
        self.id = id
        self.name = name
        self.kind = kind
        self.parentID = parentID
        self.isArchived = isArchived
        self.isSystem = isSystem
    }

    public var accountClass: AccountClass { kind.accountClass }
}

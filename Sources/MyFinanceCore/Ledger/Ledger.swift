import Foundation

/// The chart of accounts plus every journal entry, with the queries that all
/// balances and reports are built from.
///
/// `Ledger` is a value type with no storage of its own. The app loads it from the
/// database (see `App/Sources/Persistence`), applies changes through it so every
/// rule is checked in one place, then writes the result back.
public struct Ledger: Sendable {
    public private(set) var accounts: [UUID: LedgerAccount] = [:]
    public private(set) var transactions: [UUID: LedgerTransaction] = [:]

    public init(accounts: [LedgerAccount] = [], transactions: [LedgerTransaction] = []) {
        for a in accounts { self.accounts[a.id] = a }
        for t in transactions { self.transactions[t.id] = t }
    }

    public var factory: TransactionFactory { TransactionFactory(accounts: Array(accounts.values)) }

    // MARK: - Accounts

    public mutating func addAccount(_ account: LedgerAccount) {
        accounts[account.id] = account
    }

    public mutating func updateAccount(_ account: LedgerAccount) throws {
        guard accounts[account.id] != nil else { throw LedgerError.unknownAccount(account.id) }
        accounts[account.id] = account
    }

    public mutating func setArchived(_ archived: Bool, accountID: UUID) throws {
        guard var account = accounts[accountID] else { throw LedgerError.unknownAccount(accountID) }
        account.isArchived = archived
        accounts[accountID] = account
    }

    /// Permanently removes an account. Refused while any transaction (including ones in
    /// the recycle bin) references it, so balances and history can never break.
    public mutating func removeAccount(_ accountID: UUID) throws {
        guard accounts[accountID] != nil else { throw LedgerError.unknownAccount(accountID) }
        if transactions.values.contains(where: { $0.postings.contains { $0.accountID == accountID } }) {
            throw LedgerError.accountHasTransactions(accountID)
        }
        if accounts.values.contains(where: { $0.parentID == accountID }) {
            throw LedgerError.accountHasTransactions(accountID)
        }
        accounts[accountID] = nil
    }

    /// Moves every posting from one category to another of the same kind, so the
    /// source can then be deleted safely (Part 9: safe reassignment).
    public mutating func reassignPostings(from source: UUID, to target: UUID) throws {
        guard let s = accounts[source] else { throw LedgerError.unknownAccount(source) }
        guard let t = accounts[target] else { throw LedgerError.unknownAccount(target) }
        guard s.kind == t.kind else { throw LedgerError.wrongAccountKind(accountID: target, expected: s.kind.rawValue) }
        for (id, var tx) in transactions where tx.postings.contains(where: { $0.accountID == source }) {
            tx.postings = tx.postings.map { p in
                var p = p
                if p.accountID == source { p.accountID = target }
                return p
            }
            transactions[id] = tx
        }
    }

    // MARK: - Transactions

    /// Validates and records a new transaction. Rejects unbalanced entries, unknown
    /// accounts and duplicate IDs (so a repeated save or sync is never double-counted).
    public mutating func post(_ transaction: LedgerTransaction) throws {
        guard transactions[transaction.id] == nil else { throw LedgerError.duplicateTransaction(transaction.id) }
        try validate(transaction)
        transactions[transaction.id] = transaction
    }

    /// Replaces an existing transaction (an edit). Balances update automatically
    /// because they are always derived from postings.
    public mutating func replace(_ transaction: LedgerTransaction) throws {
        guard let existing = transactions[transaction.id] else { throw LedgerError.transactionNotFound(transaction.id) }
        try validate(transaction, previous: existing)
        transactions[transaction.id] = transaction
    }

    public mutating func setState(_ state: TransactionState, transactionID: UUID) throws {
        guard var tx = transactions[transactionID] else { throw LedgerError.transactionNotFound(transactionID) }
        tx.state = state
        transactions[transactionID] = tx
    }

    /// Permanently deletes a transaction. Only allowed from the recycle bin.
    public mutating func purge(_ transactionID: UUID) throws {
        guard let tx = transactions[transactionID] else { throw LedgerError.transactionNotFound(transactionID) }
        guard tx.state == .deleted else { throw LedgerError.transactionNotFound(transactionID) }
        transactions[transactionID] = nil
    }

    func validate(_ tx: LedgerTransaction, previous: LedgerTransaction? = nil) throws {
        guard !tx.postings.isEmpty else { throw LedgerError.emptyTransaction }
        guard tx.isBalanced else { throw LedgerError.unbalanced(transactionID: tx.id) }
        let previouslyUsed = Set(previous?.postings.map(\.accountID) ?? [])
        for p in tx.postings {
            guard let account = accounts[p.accountID] else { throw LedgerError.unknownAccount(p.accountID) }
            // New activity on an archived account is refused, but an edit may keep
            // a posting that was already there.
            if account.isArchived && !previouslyUsed.contains(p.accountID) {
                throw LedgerError.archivedAccount(p.accountID)
            }
        }
    }

    // MARK: - Queries

    /// Transactions that count toward balances (active and archived), optionally within an interval.
    public func countedTransactions(in interval: DateInterval? = nil) -> [LedgerTransaction] {
        transactions.values.filter { tx in
            tx.affectsBalances && (interval.map { Self.contains($0, tx.date) } ?? true)
        }
    }

    /// Half-open containment: start ≤ date < end.
    static func contains(_ interval: DateInterval, _ date: Date) -> Bool {
        date >= interval.start && date < interval.end
    }

    /// Raw debit-minus-credit total for an account.
    public func rawBalance(of accountID: UUID, asOf date: Date? = nil) -> Money {
        var total = Money.zero
        for tx in transactions.values where tx.affectsBalances && (date.map { tx.date < $0 } ?? true) {
            for p in tx.postings where p.accountID == accountID { total += p.amount }
        }
        return total
    }

    /// Balance in the account's natural direction: money held for assets, amount
    /// owed for liabilities, amount earned for income, amount spent for expenses.
    /// `asOf` is exclusive (balance at the start of that instant).
    public func balance(of accountID: UUID, asOf date: Date? = nil) -> Money {
        let raw = rawBalance(of: accountID, asOf: date)
        guard let account = accounts[accountID] else { return raw }
        return account.accountClass.isDebitNormal ? raw : -raw
    }

    /// Natural-direction movement of each account within an interval.
    public func movements(in interval: DateInterval) -> [UUID: Money] {
        var result: [UUID: Money] = [:]
        for tx in countedTransactions(in: interval) {
            for p in tx.postings { result[p.accountID, default: .zero] += p.amount }
        }
        for (id, raw) in result {
            if let a = accounts[id], !a.accountClass.isDebitNormal { result[id] = -raw }
        }
        return result
    }

    /// The top-level category for a category (subcategories roll up into their parent).
    public func rootCategory(of id: UUID) -> UUID {
        var current = id
        var seen: Set<UUID> = [id]
        while let parent = accounts[current]?.parentID, !seen.contains(parent) {
            seen.insert(parent)
            current = parent
        }
        return current
    }

    /// Accounts of the given kinds, excluding archived ones unless asked.
    public func accounts(ofKinds kinds: Set<AccountKind>, includeArchived: Bool = false) -> [LedgerAccount] {
        accounts.values
            .filter { kinds.contains($0.kind) && (includeArchived || !$0.isArchived) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Transactions touching an account, newest first.
    public func history(of accountID: UUID, includeDeleted: Bool = false) -> [LedgerTransaction] {
        transactions.values
            .filter { (includeDeleted || $0.affectsBalances) && $0.postings.contains { $0.accountID == accountID } }
            .sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date }
    }
}

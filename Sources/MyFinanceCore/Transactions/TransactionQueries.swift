import Foundation

/// Transaction history filters (Part 17).
public struct TransactionFilter: Equatable, Sendable {
    public var searchText: String
    public var dateInterval: DateInterval?
    public var minAmount: Money?
    public var maxAmount: Money?
    public var categoryIDs: Set<UUID>
    public var accountIDs: Set<UUID>
    public var kinds: Set<TransactionKind>
    /// Archived transactions are hidden from the normal list but can be shown.
    public var includeArchived: Bool

    public init(searchText: String = "", dateInterval: DateInterval? = nil, minAmount: Money? = nil, maxAmount: Money? = nil,
                categoryIDs: Set<UUID> = [], accountIDs: Set<UUID> = [], kinds: Set<TransactionKind> = [],
                includeArchived: Bool = false) {
        self.searchText = searchText
        self.dateInterval = dateInterval
        self.minAmount = minAmount
        self.maxAmount = maxAmount
        self.categoryIDs = categoryIDs
        self.accountIDs = accountIDs
        self.kinds = kinds
        self.includeArchived = includeArchived
    }

    public static let none = TransactionFilter()
    public var isActive: Bool { self != .none }
    public mutating func reset() { self = .none }

    /// Matching transactions, newest first. Opening balances and the recycle bin are never listed here.
    public func apply(to ledger: Ledger) -> [LedgerTransaction] {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        return ledger.transactions.values.filter { tx in
            guard tx.kind != .openingBalance, tx.state != .deleted else { return false }
            if tx.state == .archived && !includeArchived { return false }
            if let dateInterval, !(tx.date >= dateInterval.start && tx.date < dateInterval.end) { return false }
            let amount = tx.displayAmount
            if let minAmount, amount < minAmount { return false }
            if let maxAmount, amount > maxAmount { return false }
            if !kinds.isEmpty && !kinds.contains(tx.kind) { return false }
            if !accountIDs.isEmpty && !tx.postings.contains(where: { accountIDs.contains($0.accountID) }) { return false }
            if !categoryIDs.isEmpty && !tx.postings.contains(where: {
                categoryIDs.contains($0.accountID) || categoryIDs.contains(ledger.rootCategory(of: $0.accountID))
            }) { return false }
            if !needle.isEmpty {
                let haystack = ([tx.description, tx.notes] + tx.tags).joined(separator: " ")
                    .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                if !haystack.contains(needle) { return false }
            }
            return true
        }
        .sorted { $0.date == $1.date ? $0.id.uuidString > $1.id.uuidString : $0.date > $1.date }
    }
}

/// Smart category suggestions and recently used accounts (Part 5).
public struct EntryAssistant: Sendable {
    public let ledger: Ledger
    public init(ledger: Ledger) { self.ledger = ledger }

    /// Categories ranked for a new entry. Past transactions whose description matches
    /// what the user is typing rank first, then frequently and recently used categories.
    /// Archived categories are never suggested.
    public func suggestedCategories(for kind: TransactionKind, description: String, now: Date, limit: Int = 5) -> [UUID] {
        let wanted: AccountClass = kind == .income ? .income : .expense
        let text = Self.normalize(description)
        var scores: [UUID: Double] = [:]
        for tx in ledger.transactions.values where tx.affectsBalances && tx.kind != .openingBalance {
            let ageDays = max(0, now.timeIntervalSince(tx.date) / 86_400)
            let recency = 1.0 / (1.0 + ageDays / 30.0) // ranking weight only, never money
            let descMatch: Double
            let past = Self.normalize(tx.description)
            if !text.isEmpty && !past.isEmpty {
                descMatch = past == text ? 10 : (past.hasPrefix(text) || past.contains(text) ? 4 : 0)
            } else { descMatch = 0 }
            for p in tx.postings {
                guard let a = ledger.accounts[p.accountID], a.accountClass == wanted, !a.isArchived else { continue }
                scores[a.id, default: 0] += recency + descMatch
            }
        }
        return scores.sorted { $0.value == $1.value ? $0.key.uuidString < $1.key.uuidString : $0.value > $1.value }
            .prefix(limit).map(\.key)
    }

    /// Money accounts most recently used, newest first, without duplicates or archived accounts.
    public func recentAccounts(limit: Int = 4) -> [UUID] {
        var seen: [UUID] = []
        let ordered = ledger.transactions.values
            .filter { $0.affectsBalances && $0.kind != .openingBalance }
            .sorted { $0.date > $1.date }
        for tx in ordered {
            for p in tx.postings {
                guard let a = ledger.accounts[p.accountID], a.kind.isMoneyAccount, !a.isArchived, !seen.contains(a.id) else { continue }
                seen.append(a.id)
                if seen.count == limit { return seen }
            }
        }
        return seen
    }

    /// Distinct past descriptions starting with the typed text, for autocomplete.
    public func descriptionCompletions(for prefix: String, limit: Int = 5) -> [String] {
        let p = Self.normalize(prefix)
        guard !p.isEmpty else { return [] }
        var counts: [String: (String, Int)] = [:]
        for tx in ledger.transactions.values where tx.affectsBalances {
            let n = Self.normalize(tx.description)
            guard n.hasPrefix(p), n != p else { continue }
            counts[n] = (tx.description, (counts[n]?.1 ?? 0) + 1)
        }
        return counts.values.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    static func normalize(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// An account statement with a running balance (Part 6).
public struct AccountStatement: Equatable, Sendable {
    public struct Line: Equatable, Sendable, Identifiable {
        public var id: UUID { transaction.id }
        public var transaction: LedgerTransaction
        /// Effect on this account in its natural direction (money in for assets, more owed for cards).
        public var change: Money
        public var balanceAfter: Money
    }

    public var accountID: UUID
    public var interval: DateInterval
    public var openingBalance: Money
    public var lines: [Line]
    public var closingBalance: Money
    /// Sum of increases and decreases over the period.
    public var totalIncreases: Money
    public var totalDecreases: Money

    /// Oldest first, so the running balance reads top to bottom.
    public init(ledger: Ledger, accountID: UUID, interval: DateInterval) {
        self.accountID = accountID
        self.interval = interval
        let opening = ledger.balance(of: accountID, asOf: interval.start)
        let debitNormal = ledger.accounts[accountID]?.accountClass.isDebitNormal ?? true
        var running = opening
        var ups = Money.zero, downs = Money.zero
        var result: [Line] = []
        let txs = ledger.countedTransactions(in: interval)
            .filter { $0.postings.contains { $0.accountID == accountID } }
            .sorted { $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date < $1.date }
        for tx in txs {
            let raw = tx.postings.filter { $0.accountID == accountID }.map(\.amount).sum()
            let change = debitNormal ? raw : -raw
            running += change
            if change.isPositive { ups += change } else { downs -= change }
            result.append(Line(transaction: tx, change: change, balanceAfter: running))
        }
        openingBalance = opening
        lines = result
        closingBalance = running
        totalIncreases = ups
        totalDecreases = downs
    }
}

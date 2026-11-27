import Foundation

/// Income and expense totals for a period.
public struct IncomeExpenseSummary: Equatable, Sendable {
    public var income: Money
    public var expenses: Money
    public var net: Money { income - expenses }
    public init(income: Money, expenses: Money) { self.income = income; self.expenses = expenses }
}

/// One row of a category breakdown.
public struct CategoryTotal: Equatable, Sendable, Identifiable {
    public var id: UUID { categoryID }
    public var categoryID: UUID
    public var name: String
    public var amount: Money
    public init(categoryID: UUID, name: String, amount: Money) { self.categoryID = categoryID; self.name = name; self.amount = amount }
}

/// Net worth at a point in time (Part 15).
public struct NetWorth: Equatable, Sendable {
    public var assets: Money
    public var liabilities: Money
    public var netWorth: Money { assets - liabilities }
    public var assetsByKind: [AccountKind: Money]
    public var liabilitiesByKind: [AccountKind: Money]
    public init(assets: Money, liabilities: Money, assetsByKind: [AccountKind: Money], liabilitiesByKind: [AccountKind: Money]) {
        self.assets = assets; self.liabilities = liabilities; self.assetsByKind = assetsByKind; self.liabilitiesByKind = liabilitiesByKind
    }
}

/// Outcome of comparing a recorded balance with the real bank balance (Part 6).
public struct Reconciliation: Equatable, Sendable {
    public var recorded: Money
    public var actual: Money
    /// Positive when the bank shows more than the app.
    public var difference: Money { actual - recorded }
    public var isReconciled: Bool { difference.isZero }
    public init(recorded: Money, actual: Money) { self.recorded = recorded; self.actual = actual }
}

/// Credit card position (Part 7). Derived only from the card's ledger account.
public struct CreditCardPosition: Equatable, Sendable {
    public var outstanding: Money
    public var limit: Money
    public init(outstanding: Money, limit: Money) { self.outstanding = outstanding; self.limit = limit }
    /// Can be negative when the card is over its limit.
    public var availableCredit: Money { limit - outstanding }
    /// Utilisation as a percentage with two decimals, or nil when there is no limit.
    public var utilizationPercent: Decimal? {
        guard limit.isPositive else { return nil }
        var value = Decimal(outstanding.paisa) * 100 / Decimal(limit.paisa)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 2, .plain)
        return rounded
    }
}

/// Read-only financial calculations over a ledger. Every dashboard figure,
/// report and widget value comes from here, never from stored totals.
public struct FinancialSummary: Sendable {
    public let ledger: Ledger

    public init(ledger: Ledger) { self.ledger = ledger }

    /// Income and expenses in a period. Only postings to income and expense
    /// categories count, so transfers, card payments, loan principal, savings
    /// contributions and opening balances are excluded by construction.
    /// Refunds reduce expenses because they credit the expense category.
    public func incomeAndExpenses(in interval: DateInterval, accountFilter: Set<UUID>? = nil) -> IncomeExpenseSummary {
        var income = Money.zero, expenses = Money.zero
        for tx in ledger.countedTransactions(in: interval) {
            if let filter = accountFilter, !tx.postings.contains(where: { filter.contains($0.accountID) }) { continue }
            for p in tx.postings {
                switch ledger.accounts[p.accountID]?.accountClass {
                case .income?: income -= p.amount
                case .expense?: expenses += p.amount
                default: break
                }
            }
        }
        return IncomeExpenseSummary(income: income, expenses: expenses)
    }

    /// Totals per top-level category of the given class, largest first.
    /// Subcategories roll up into their parent unless `rollUp` is false.
    public func categoryTotals(_ cls: AccountClass, in interval: DateInterval, rollUp: Bool = true) -> [CategoryTotal] {
        precondition(cls == .income || cls == .expense)
        var totals: [UUID: Money] = [:]
        for (id, amount) in ledger.movements(in: interval) {
            guard let account = ledger.accounts[id], account.accountClass == cls else { continue }
            totals[rollUp ? ledger.rootCategory(of: id) : id, default: .zero] += amount
        }
        return totals
            .filter { !$0.value.isZero }
            .map { CategoryTotal(categoryID: $0.key, name: ledger.accounts[$0.key]?.name ?? "", amount: $0.value) }
            .sorted { $0.amount == $1.amount ? $0.name < $1.name : $0.amount > $1.amount }
    }

    /// Total expense for a set of categories (and their subcategories) in a period,
    /// net of refunds. Used by budgets.
    public func spending(in interval: DateInterval, categories: Set<UUID>? = nil) -> Money {
        var total = Money.zero
        for (id, amount) in ledger.movements(in: interval) {
            guard ledger.accounts[id]?.accountClass == .expense else { continue }
            if let categories, !categories.contains(id), !categories.contains(ledger.rootCategory(of: id)) { continue }
            total += amount
        }
        return total
    }

    /// Sum of the user's own money: bank, savings, cash and wallets.
    public func availableBalance(asOf date: Date? = nil) -> Money {
        ledger.accounts.values
            .filter { $0.kind.isLiquidAsset }
            .map { ledger.balance(of: $0.id, asOf: date) }
            .sum()
    }

    /// Total owed on all credit cards.
    public func creditCardOutstanding(asOf date: Date? = nil) -> Money {
        ledger.accounts.values
            .filter { $0.kind == .creditCard }
            .map { ledger.balance(of: $0.id, asOf: date) }
            .sum()
    }

    /// Net worth = assets − liabilities. Every ledger account belongs to exactly one
    /// class, so savings accounts (which are bank accounts) are counted once.
    /// Archived accounts still count while they hold a balance.
    public func netWorth(asOf date: Date? = nil) -> NetWorth {
        var assetsByKind: [AccountKind: Money] = [:]
        var liabilitiesByKind: [AccountKind: Money] = [:]
        for account in ledger.accounts.values {
            let b = ledger.balance(of: account.id, asOf: date)
            guard !b.isZero else { continue }
            switch account.accountClass {
            case .asset: assetsByKind[account.kind, default: .zero] += b
            case .liability: liabilitiesByKind[account.kind, default: .zero] += b
            default: break
            }
        }
        return NetWorth(assets: assetsByKind.values.sum(), liabilities: liabilitiesByKind.values.sum(),
                        assetsByKind: assetsByKind, liabilitiesByKind: liabilitiesByKind)
    }

    /// Compares the recorded balance with the balance the user reads from their bank.
    /// Never creates an adjustment transaction.
    public func reconcile(accountID: UUID, actualBalance: Money, asOf date: Date? = nil) -> Reconciliation {
        Reconciliation(recorded: ledger.balance(of: accountID, asOf: date), actual: actualBalance)
    }

    public func creditCardPosition(cardID: UUID, limit: Money, asOf date: Date? = nil) -> CreditCardPosition {
        CreditCardPosition(outstanding: ledger.balance(of: cardID, asOf: date), limit: limit)
    }

    /// Account income and expense in a period (money in from income categories,
    /// money out to expense categories), excluding transfers.
    public func accountIncomeAndExpenses(accountID: UUID, in interval: DateInterval) -> IncomeExpenseSummary {
        incomeAndExpenses(in: interval, accountFilter: [accountID])
    }

    /// End-of-day balances for an account across an interval (for balance history charts).
    public func balanceHistory(of accountID: UUID, days interval: DateInterval, calendar: Calendar) -> [(date: Date, balance: Money)] {
        var points: [(Date, Money)] = []
        var day = calendar.startOfDay(for: interval.start)
        while day < interval.end {
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            points.append((day, ledger.balance(of: accountID, asOf: next)))
            day = next
        }
        return points
    }
}

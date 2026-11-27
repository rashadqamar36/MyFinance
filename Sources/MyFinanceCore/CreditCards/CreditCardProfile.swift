import Foundation

public enum CardNetwork: String, Codable, CaseIterable, Sendable {
    case visa, mastercard, unionPay, payPak, amex, other
}

public enum CardStatus: String, Codable, CaseIterable, Sendable {
    case active, blocked, closed
}

/// How the minimum payment is worked out. Pakistani banks commonly use a
/// percentage of the closing balance with a fixed floor.
public struct MinimumPaymentRule: Codable, Equatable, Sendable {
    /// Percentage of the statement balance, e.g. 5 for 5%.
    public var percent: Decimal
    public var floor: Money

    public init(percent: Decimal = 5, floor: Money = Money(rupees: 500)) {
        self.percent = percent
        self.floor = floor
    }

    /// Never more than the balance, never negative.
    public func minimum(for balance: Money) -> Money {
        guard balance.isPositive else { return .zero }
        let pct = balance.multiplied(by: percent / 100, rounding: .up)
        return Swift.min(balance, Swift.max(pct, floor))
    }
}

/// Card details kept alongside the card's ledger account (Part 7).
/// Outstanding balance is never stored here; it always comes from the ledger.
public struct CreditCardProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID { cardAccountID }
    public var cardAccountID: UUID
    public var bankName: String
    public var network: CardNetwork
    /// Only the last four digits are ever stored.
    public var lastFour: String
    public var creditLimit: Money
    /// Day of the month the statement is generated (1–28).
    public var statementDay: Int
    /// Days after the statement date that payment is due.
    public var dueAfterDays: Int
    public var minimumPayment: MinimumPaymentRule
    public var colorHex: String
    public var status: CardStatus

    public enum ProfileError: Error, Equatable, Sendable { case invalidLastFour, invalidLimit, invalidStatementDay, invalidDueDays }

    public init(cardAccountID: UUID, bankName: String = "", network: CardNetwork = .visa, lastFour: String = "",
                creditLimit: Money, statementDay: Int, dueAfterDays: Int = 20,
                minimumPayment: MinimumPaymentRule = MinimumPaymentRule(), colorHex: String = "#1E293B", status: CardStatus = .active) {
        self.cardAccountID = cardAccountID
        self.bankName = bankName
        self.network = network
        self.lastFour = lastFour
        self.creditLimit = creditLimit
        self.statementDay = statementDay
        self.dueAfterDays = dueAfterDays
        self.minimumPayment = minimumPayment
        self.colorHex = colorHex
        self.status = status
    }

    public func validate() throws {
        guard lastFour.isEmpty || (lastFour.count == 4 && lastFour.allSatisfy { $0.isASCII && $0.isNumber }) else { throw ProfileError.invalidLastFour }
        guard !creditLimit.isNegative else { throw ProfileError.invalidLimit }
        guard (1...28).contains(statementDay) else { throw ProfileError.invalidStatementDay }
        guard (0...60).contains(dueAfterDays) else { throw ProfileError.invalidDueDays }
    }

    /// "•••• 1234"
    public var maskedNumber: String { lastFour.isEmpty ? "" : "•••• \(lastFour)" }
}

/// One billing cycle. The statement is generated at the end of `statementDate`;
/// the cycle covers everything from the day after the previous statement.
public struct BillingCycle: Equatable, Sendable {
    /// Half-open: transactions with start ≤ date < end belong to this cycle.
    public var interval: DateInterval
    /// The calendar day the statement is generated.
    public var statementDate: Date
    public var dueDate: Date

    /// The cycle whose statement date is on or after `date`'s day
    /// (i.e. the cycle `date` falls in).
    public static func containing(_ date: Date, profile: CreditCardProfile, calendar: Calendar) -> BillingCycle {
        let day = calendar.startOfDay(for: date)
        var comps = calendar.dateComponents([.year, .month], from: day)
        comps.day = profile.statementDay
        var statement = calendar.date(from: comps)!
        if statement < day { statement = calendar.date(byAdding: .month, value: 1, to: statement)! }
        return cycle(endingOn: statement, profile: profile, calendar: calendar)
    }

    /// The most recent cycle whose statement has already been generated as of `date`.
    public static func lastClosed(asOf date: Date, profile: CreditCardProfile, calendar: Calendar) -> BillingCycle {
        let current = containing(date, profile: profile, calendar: calendar)
        let previousStatement = calendar.date(byAdding: .month, value: -1, to: current.statementDate)!
        return cycle(endingOn: previousStatement, profile: profile, calendar: calendar)
    }

    public static func cycle(endingOn statementDate: Date, profile: CreditCardProfile, calendar: Calendar) -> BillingCycle {
        let statement = calendar.startOfDay(for: statementDate)
        let end = calendar.date(byAdding: .day, value: 1, to: statement)!
        let previous = calendar.date(byAdding: .month, value: -1, to: statement)!
        let start = calendar.date(byAdding: .day, value: 1, to: previous)!
        let due = calendar.date(byAdding: .day, value: profile.dueAfterDays, to: statement)!
        return BillingCycle(interval: DateInterval(start: start, end: end), statementDate: statement, dueDate: due)
    }

    public func previous(profile: CreditCardProfile, calendar: Calendar) -> BillingCycle {
        BillingCycle.cycle(endingOn: calendar.date(byAdding: .month, value: -1, to: statementDate)!, profile: profile, calendar: calendar)
    }
}

public enum StatementPaymentStatus: String, Equatable, Sendable {
    /// Nothing was owed.
    case nothingDue
    case paidInFull
    /// At least the minimum has been paid.
    case minimumPaid
    case partiallyPaid
    case unpaid
    /// Due date passed and the minimum was not paid.
    case overdue
}

/// A generated credit card statement (Part 7).
public struct CardStatement: Equatable, Sendable {
    public var cycle: BillingCycle
    public var previousBalance: Money
    /// Purchases and other charges that increased the amount owed.
    public var charges: Money
    /// Payments, refunds and other credits that reduced it.
    public var credits: Money
    public var closingBalance: Money
    public var minimumDue: Money
    /// Lines in the cycle, oldest first.
    public var lines: [AccountStatement.Line]
    /// Payments made after the statement date and up to `asOf`.
    public var paidSinceStatement: Money
    public var status: StatementPaymentStatus

    public var remainingDue: Money { Swift.max(.zero, closingBalance - paidSinceStatement) }
    public var remainingMinimum: Money { Swift.max(.zero, minimumDue - paidSinceStatement) }

    public init(ledger: Ledger, profile: CreditCardProfile, cycle: BillingCycle, asOf now: Date, calendar: Calendar) {
        let s = AccountStatement(ledger: ledger, accountID: profile.cardAccountID, interval: cycle.interval)
        self.cycle = cycle
        previousBalance = s.openingBalance
        charges = s.totalIncreases
        credits = s.totalDecreases
        closingBalance = s.closingBalance
        lines = s.lines
        minimumDue = profile.minimumPayment.minimum(for: s.closingBalance)
        // Credits after the statement (payments and refunds) count toward it.
        let afterStart = cycle.interval.end
        let after = now > afterStart
            ? AccountStatement(ledger: ledger, accountID: profile.cardAccountID, interval: DateInterval(start: afterStart, end: now)).totalDecreases
            : .zero
        paidSinceStatement = after
        if !closingBalance.isPositive { status = .nothingDue }
        else if after >= closingBalance { status = .paidInFull }
        else if after >= minimumDue { status = .minimumPaid }
        else if now >= calendar.date(byAdding: .day, value: 1, to: cycle.dueDate)! { status = .overdue } // due date is inclusive
        else if after.isPositive { status = .partiallyPaid }
        else { status = .unpaid }
    }
}

/// Card-level calculations (Part 7).
public struct CreditCardService: Sendable {
    public let ledger: Ledger
    public let calendar: Calendar
    public init(ledger: Ledger, calendar: Calendar) { self.ledger = ledger; self.calendar = calendar }

    public func position(_ profile: CreditCardProfile, asOf date: Date? = nil) -> CreditCardPosition {
        FinancialSummary(ledger: ledger).creditCardPosition(cardID: profile.cardAccountID, limit: profile.creditLimit, asOf: date)
    }

    /// The latest statement already generated, with payment status as of `now`.
    public func latestStatement(_ profile: CreditCardProfile, now: Date) -> CardStatement {
        CardStatement(ledger: ledger, profile: profile, cycle: BillingCycle.lastClosed(asOf: now, profile: profile, calendar: calendar), asOf: now, calendar: calendar)
    }

    /// Unbilled activity in the current cycle.
    public func currentCycle(_ profile: CreditCardProfile, now: Date) -> CardStatement {
        CardStatement(ledger: ledger, profile: profile, cycle: BillingCycle.containing(now, profile: profile, calendar: calendar), asOf: now, calendar: calendar)
    }

    /// The last `count` closed statements, newest first.
    public func statementHistory(_ profile: CreditCardProfile, now: Date, count: Int = 12) -> [CardStatement] {
        var cycle = BillingCycle.lastClosed(asOf: now, profile: profile, calendar: calendar)
        var result: [CardStatement] = []
        for _ in 0..<count {
            result.append(CardStatement(ledger: ledger, profile: profile, cycle: cycle, asOf: now, calendar: calendar))
            cycle = cycle.previous(profile: profile, calendar: calendar)
        }
        return result
    }

    /// Payments to the card (bill payments and installment payments), newest first.
    public func paymentHistory(cardID: UUID) -> [(transaction: LedgerTransaction, amount: Money)] {
        ledger.history(of: cardID)
            .filter { $0.kind == .creditCardPayment || $0.kind == .installmentPayment }
            .map { tx in (tx, tx.postings.filter { $0.accountID == cardID }.map(\.amount).sum()) } // debits reduce what is owed
    }

    /// Spending on this card by category in a period (card-wise report).
    public func spendingByCategory(cardID: UUID, in interval: DateInterval) -> [CategoryTotal] {
        var totals: [UUID: Money] = [:]
        for tx in ledger.countedTransactions(in: interval) where tx.postings.contains(where: { $0.accountID == cardID }) {
            for p in tx.postings where ledger.accounts[p.accountID]?.accountClass == .expense {
                totals[ledger.rootCategory(of: p.accountID), default: .zero] += p.amount
            }
        }
        return totals.filter { !$0.value.isZero }
            .map { CategoryTotal(categoryID: $0.key, name: ledger.accounts[$0.key]?.name ?? "", amount: $0.value) }
            .sorted { $0.amount > $1.amount }
    }

    /// Combined limit, outstanding and utilisation across active cards.
    public func portfolio(_ profiles: [CreditCardProfile]) -> CreditCardPosition {
        let active = profiles.filter { $0.status != .closed }
        return CreditCardPosition(outstanding: active.map { ledger.balance(of: $0.cardAccountID) }.sum(),
                                  limit: active.map(\.creditLimit).sum())
    }
}

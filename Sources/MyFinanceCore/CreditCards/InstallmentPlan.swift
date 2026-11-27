import Foundation

/// How interest on an installment plan is worked out.
public enum InstallmentInterestMethod: String, Codable, CaseIterable, Sendable {
    /// 0% markup plans (interest-free; a processing fee may still apply).
    case interestFree
    /// Flat rate on the original amount for the whole term, spread evenly.
    case flat
    /// Reducing balance (standard amortisation): interest on what is still owed.
    case reducingBalance
}

/// A card installment plan (Part 8).
///
/// Accounting model: the purchase is recognised as an expense once, on the card,
/// when it is made. Each installment payment reduces the card liability by its
/// principal; only its interest and fees are new expenses. So nothing is counted twice.
public struct InstallmentPlan: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var cardAccountID: UUID
    public var title: String
    public var purchaseAmount: Money
    public var numberOfInstallments: Int
    /// Annual rate in percent, e.g. 24 for 24% p.a. Ignored for interest-free plans.
    public var annualRatePercent: Decimal
    public var method: InstallmentInterestMethod
    /// One-time processing fee, billed with the first installment.
    public var processingFee: Money
    public var firstDueDate: Date
    /// The card purchase this plan converts, if recorded.
    public var purchaseTransactionID: UUID?
    public var isClosed: Bool

    public enum PlanError: Error, Equatable, Sendable { case invalidAmount, invalidCount, invalidRate }

    public init(id: UUID = UUID(), cardAccountID: UUID, title: String, purchaseAmount: Money, numberOfInstallments: Int,
                annualRatePercent: Decimal = 0, method: InstallmentInterestMethod = .interestFree, processingFee: Money = .zero,
                firstDueDate: Date, purchaseTransactionID: UUID? = nil, isClosed: Bool = false) {
        self.id = id
        self.cardAccountID = cardAccountID
        self.title = title
        self.purchaseAmount = purchaseAmount
        self.numberOfInstallments = numberOfInstallments
        self.annualRatePercent = annualRatePercent
        self.method = method
        self.processingFee = processingFee
        self.firstDueDate = firstDueDate
        self.purchaseTransactionID = purchaseTransactionID
        self.isClosed = isClosed
    }

    public func validate() throws {
        guard purchaseAmount.isPositive, !processingFee.isNegative else { throw PlanError.invalidAmount }
        guard (1...120).contains(numberOfInstallments) else { throw PlanError.invalidCount }
        guard annualRatePercent >= 0, annualRatePercent <= 100 else { throw PlanError.invalidRate }
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public var id: Int { number }
        public var number: Int
        public var dueDate: Date
        public var principal: Money
        public var interest: Money
        public var fee: Money
        public var total: Money { principal + interest + fee }
        /// Principal still owed after this installment.
        public var remainingPrincipal: Money
    }

    /// The full schedule. Principal always sums exactly to the purchase amount;
    /// the last installment absorbs rounding.
    public func schedule(calendar: Calendar) -> [Row] {
        let n = numberOfInstallments
        guard n > 0, purchaseAmount.isPositive else { return [] }
        let monthlyRate = annualRatePercent / 100 / 12
        var rows: [Row] = []
        var remaining = purchaseAmount

        switch method {
        case .interestFree, .flat:
            let principals = Array(purchaseAmount.allocatedEvenly(into: n).reversed()) // remainder paisa land at the end
            let totalInterest = method == .flat
                ? purchaseAmount.multiplied(by: annualRatePercent / 100 * Decimal(n) / 12)
                : .zero
            let interests = Array(totalInterest.allocatedEvenly(into: n).reversed())
            for i in 0..<n {
                remaining -= principals[i]
                rows.append(Row(number: i + 1, dueDate: due(i, calendar), principal: principals[i], interest: interests[i],
                                fee: i == 0 ? processingFee : .zero, remainingPrincipal: remaining))
            }
        case .reducingBalance:
            let payment = Self.amortizedPayment(principal: purchaseAmount, monthlyRate: monthlyRate, count: n)
            for i in 0..<n {
                let interest = remaining.multiplied(by: monthlyRate)
                var principal = payment - interest
                if i == n - 1 || principal > remaining { principal = remaining }
                remaining -= principal
                rows.append(Row(number: i + 1, dueDate: due(i, calendar), principal: principal, interest: interest,
                                fee: i == 0 ? processingFee : .zero, remainingPrincipal: remaining))
            }
        }
        return rows
    }

    public func totalInterest(calendar: Calendar) -> Money { schedule(calendar: calendar).map(\.interest).sum() }
    public func totalCost(calendar: Calendar) -> Money { schedule(calendar: calendar).map(\.total).sum() }

    /// P·r / (1 − (1 + r)^−n), rounded to the paisa. Uses only Decimal arithmetic.
    static func amortizedPayment(principal: Money, monthlyRate r: Decimal, count n: Int) -> Money {
        guard r > 0 else { return principal.allocatedEvenly(into: n)[0] }
        var growth: Decimal = 1
        for _ in 0..<n { growth *= (1 + r) }
        let factor = r * growth / (growth - 1)
        return principal.multiplied(by: factor)
    }

    private func due(_ index: Int, _ calendar: Calendar) -> Date {
        calendar.date(byAdding: .month, value: index, to: calendar.startOfDay(for: firstDueDate))!
    }
}

/// Where a plan stands, worked out from payments recorded against it.
public struct InstallmentPlanStatus: Equatable, Sendable {
    public var schedule: [InstallmentPlan.Row]
    /// Installments fully covered by recorded payments, in order.
    public var paidCount: Int
    public var principalPaid: Money
    public var interestPaid: Money
    public var feesPaid: Money
    public var remainingCount: Int { schedule.count - paidCount }
    public var outstandingPrincipal: Money
    /// Unpaid installments whose due date has passed.
    public var missed: [InstallmentPlan.Row]
    public var next: InstallmentPlan.Row?
    public var isComplete: Bool { remainingCount == 0 }
    public var payments: [LedgerTransaction]

    public init(plan: InstallmentPlan, ledger: Ledger, now: Date, calendar: Calendar) {
        schedule = plan.schedule(calendar: calendar)
        payments = ledger.transactions.values
            .filter { $0.affectsBalances && $0.links.installmentPlanID == plan.id && $0.kind == .installmentPayment }
            .sorted { $0.date < $1.date }
        var principal = Money.zero, interest = Money.zero, fees = Money.zero
        for tx in payments {
            for p in tx.postings where p.amount.isPositive {
                if p.accountID == plan.cardAccountID { principal += p.amount }
                else if p.memo == "Fees" { fees += p.amount }
                else if p.memo == "Interest" { interest += p.amount }
            }
        }
        principalPaid = principal
        interestPaid = interest
        feesPaid = fees
        // An installment counts as paid once cumulative principal covers it.
        var covered = Money.zero, count = 0
        for row in schedule {
            covered += row.principal
            if covered <= principal { count += 1 } else { break }
        }
        paidCount = count
        outstandingPrincipal = Swift.max(.zero, plan.purchaseAmount - principal)
        let today = calendar.startOfDay(for: now)
        let unpaid = schedule.dropFirst(count)
        missed = unpaid.filter { $0.dueDate < today }
        next = unpaid.first
    }
}

/// An early-settlement estimate (Part 8). Banks calculate this themselves;
/// MyFinance shows its assumptions so the figure is never mistaken for the bank's.
public struct EarlySettlementQuote: Equatable, Sendable {
    public var outstandingPrincipal: Money
    /// Interest on installments already due but unpaid.
    public var accruedInterest: Money
    /// Fees billed but unpaid (e.g. processing fee on an unpaid first installment).
    public var unpaidFees: Money
    /// Settlement charge typed in by the user from the bank's terms.
    public var bankSettlementCharge: Money
    public var total: Money { outstandingPrincipal + accruedInterest + unpaidFees + bankSettlementCharge }
    /// Interest the user avoids by settling now, compared with paying the schedule.
    public var interestSaved: Money
    public var assumptions: [String]

    /// - Parameters:
    ///   - chargePercent: bank's early settlement charge as a percent of outstanding principal (if the bank uses one).
    ///   - fixedCharge: a fixed charge from the bank, added on top.
    public init(plan: InstallmentPlan, status: InstallmentPlanStatus, chargePercent: Decimal = 0, fixedCharge: Money = .zero) {
        outstandingPrincipal = status.outstandingPrincipal
        accruedInterest = Swift.max(.zero, status.missed.map(\.interest).sum())
        let feesBilled = status.schedule.filter { row in status.missed.contains(row) }.map(\.fee).sum()
        unpaidFees = Swift.max(.zero, feesBilled)
        let percentCharge = status.outstandingPrincipal.multiplied(by: chargePercent / 100)
        bankSettlementCharge = percentCharge + fixedCharge
        let futureInterest = status.schedule.dropFirst(status.paidCount).filter { !status.missed.contains($0) }.map(\.interest).sum()
        interestSaved = futureInterest
        assumptions = [
            "Interest for installments not yet due is not charged when you settle early.",
            "Installments already due but unpaid are included with their interest and fees.",
            "The settlement charge is the figure you entered from your bank's terms.",
            "Your bank's final settlement amount may differ; confirm it with the bank before paying.",
        ]
    }
}

/// Reminder dates for card dues and installments (Part 7, Part 8, Part 19).
public enum CardReminderPlanner {
    public struct Reminder: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case cardPaymentDue, installmentDue, installmentMissed }
        public var id: String
        public var kind: Kind
        public var fireDate: Date
        public var relatedID: UUID
        public var dueDate: Date
        public var amount: Money
    }

    /// Reminders `daysBefore` the due date at `hour`, skipping any already in the past
    /// and any statement already paid in full.
    public static func cardReminders(profile: CreditCardProfile, statement: CardStatement, daysBefore: [Int], hour: Int,
                                     now: Date, calendar: Calendar) -> [Reminder] {
        guard profile.status == .active, statement.remainingDue.isPositive else { return [] }
        return daysBefore.compactMap { days in
            guard let day = calendar.date(byAdding: .day, value: -days, to: statement.cycle.dueDate),
                  let fire = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day), fire > now else { return nil }
            return Reminder(id: "card-\(profile.cardAccountID.uuidString)-\(Int(statement.cycle.dueDate.timeIntervalSince1970))-\(days)",
                            kind: .cardPaymentDue, fireDate: fire, relatedID: profile.cardAccountID,
                            dueDate: statement.cycle.dueDate, amount: statement.remainingDue)
        }
    }

    public static func installmentReminders(plan: InstallmentPlan, status: InstallmentPlanStatus, daysBefore: Int, hour: Int,
                                            now: Date, calendar: Calendar) -> [Reminder] {
        var result: [Reminder] = []
        if let next = status.next, !plan.isClosed,
           let day = calendar.date(byAdding: .day, value: -daysBefore, to: next.dueDate),
           let fire = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day), fire > now {
            result.append(Reminder(id: "inst-\(plan.id.uuidString)-\(next.number)", kind: .installmentDue, fireDate: fire,
                                   relatedID: plan.id, dueDate: next.dueDate, amount: next.total))
        }
        if let firstMissed = status.missed.first, !plan.isClosed,
           let fire = calendar.date(byAdding: .minute, value: 1, to: now) {
            result.append(Reminder(id: "inst-missed-\(plan.id.uuidString)-\(firstMissed.number)", kind: .installmentMissed, fireDate: fire,
                                   relatedID: plan.id, dueDate: firstMissed.dueDate, amount: status.missed.map(\.total).sum()))
        }
        return result
    }
}

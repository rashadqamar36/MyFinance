import XCTest
@testable import MyFinanceCore

final class CreditCardTests: XCTestCase {
    let cal = Calendar.pakistan
    var ledger = Ledger()
    let bank = UUID(), card = UUID()
    let fuel = DefaultChart.stableID(prefix: "B0", index: 1)
    let shopping = DefaultChart.stableID(prefix: "B0", index: 5)
    func rs(_ v: Int64) -> Money { Money(rupees: v) }
    func date(_ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
    func day(_ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d))! }
    lazy var profile = CreditCardProfile(cardAccountID: card, bankName: "Meezan", network: .visa, lastFour: "4821",
                                         creditLimit: rs(200_000), statementDay: 15, dueAfterDays: 20)

    override func setUp() {
        ledger = Ledger(accounts: DefaultChart.accounts())
        ledger.addAccount(LedgerAccount(id: bank, name: "HBL", kind: .currentBank))
        ledger.addAccount(LedgerAccount(id: card, name: "Visa", kind: .creditCard))
        try! ledger.post(ledger.factory.openingBalance(TransactionDetails(date: day(1, 1)), account: bank, amount: rs(500_000), equityAccountID: DefaultChart.openingBalanceEquityID))
    }

    func spend(_ m: Int, _ d: Int, _ amount: Money, _ cat: UUID? = nil) {
        try! ledger.post(ledger.factory.expense(TransactionDetails(date: date(m, d)), from: card, lines: [CategoryLine(categoryID: cat ?? fuel, amount: amount)]))
    }
    func pay(_ m: Int, _ d: Int, _ amount: Money) {
        try! ledger.post(ledger.factory.creditCardPayment(TransactionDetails(date: date(m, d)), from: bank, card: card, amount: amount))
    }

    func testProfileValidation() {
        XCTAssertNoThrow(try profile.validate())
        var p = profile; p.lastFour = "12a4"
        XCTAssertThrowsError(try p.validate())
        p = profile; p.statementDay = 31
        XCTAssertThrowsError(try p.validate())
        XCTAssertEqual(profile.maskedNumber, "•••• 4821")
    }

    func testMinimumPaymentRule() {
        let rule = MinimumPaymentRule(percent: 5, floor: rs(500))
        XCTAssertEqual(rule.minimum(for: rs(100_000)), rs(5_000))
        XCTAssertEqual(rule.minimum(for: rs(4_000)), rs(500), "floor applies")
        XCTAssertEqual(rule.minimum(for: rs(300)), rs(300), "never more than the balance")
        XCTAssertEqual(rule.minimum(for: .zero), .zero)
    }

    func testBillingCycleBoundaries() {
        let c = BillingCycle.containing(date(3, 10), profile: profile, calendar: cal)
        XCTAssertEqual(c.interval, DateInterval(start: day(2, 16), end: day(3, 16)))
        XCTAssertEqual(c.statementDate, day(3, 15))
        XCTAssertEqual(c.dueDate, day(4, 4))
        XCTAssertEqual(BillingCycle.containing(date(3, 15, 23), profile: profile, calendar: cal).statementDate, day(3, 15), "statement day is in its own cycle")
        XCTAssertEqual(BillingCycle.containing(date(3, 16), profile: profile, calendar: cal).statementDate, day(4, 15))
        XCTAssertEqual(BillingCycle.lastClosed(asOf: date(3, 20), profile: profile, calendar: cal).statementDate, day(3, 15))
        XCTAssertEqual(BillingCycle.containing(date(12, 20), profile: profile, calendar: cal).statementDate,
                       cal.date(from: DateComponents(year: 2027, month: 1, day: 15)), "year rollover")
    }

    func testStatementGenerationAndStatus() {
        spend(2, 20, rs(30_000))
        spend(3, 10, rs(20_000), shopping)
        spend(3, 18, rs(5_000)) // next cycle
        // Ledger is a value type, so take a fresh service after each change.
        var svc: CreditCardService { CreditCardService(ledger: ledger, calendar: cal) }

        var s = svc.latestStatement(profile, now: date(3, 20))
        XCTAssertEqual(s.previousBalance, .zero)
        XCTAssertEqual(s.charges, rs(50_000))
        XCTAssertEqual(s.closingBalance, rs(50_000))
        XCTAssertEqual(s.minimumDue, rs(2_500))
        XCTAssertEqual(s.status, .unpaid)

        pay(3, 25, rs(2_000))
        s = svc.latestStatement(profile, now: date(3, 26))
        XCTAssertEqual(s.status, .partiallyPaid)
        XCTAssertEqual(s.remainingMinimum, rs(500))

        s = svc.latestStatement(profile, now: date(4, 5, 9))
        XCTAssertEqual(s.status, .overdue, "minimum not paid by 4 April")

        pay(4, 4, rs(1_000))
        s = svc.latestStatement(profile, now: date(4, 4, 20))
        XCTAssertEqual(s.status, .minimumPaid)

        pay(4, 5, rs(47_000))
        s = svc.latestStatement(profile, now: date(4, 6))
        XCTAssertEqual(s.status, .paidInFull)
        XCTAssertEqual(s.remainingDue, .zero)

        let next = svc.latestStatement(profile, now: date(4, 20))
        XCTAssertEqual(next.previousBalance, rs(50_000))
        XCTAssertEqual(next.charges, rs(5_000))
        XCTAssertEqual(next.credits, rs(50_000))
        XCTAssertEqual(next.closingBalance, rs(5_000))
    }

    func testPositionHistoryAndCardReport() {
        spend(3, 1, rs(40_000)); spend(3, 2, rs(10_000), shopping); pay(3, 5, rs(15_000))
        let svc = CreditCardService(ledger: ledger, calendar: cal)
        let pos = svc.position(profile)
        XCTAssertEqual(pos.outstanding, rs(35_000))
        XCTAssertEqual(pos.availableCredit, rs(165_000))
        XCTAssertEqual(pos.utilizationPercent, Decimal(string: "17.5"))
        XCTAssertEqual(svc.paymentHistory(cardID: card).map(\.amount), [rs(15_000)])
        let report = svc.spendingByCategory(cardID: card, in: PeriodPreset.thisMonth.interval(now: date(3, 15), calendar: cal))
        XCTAssertEqual(report.map(\.amount), [rs(40_000), rs(10_000)])
        XCTAssertEqual(svc.statementHistory(profile, now: date(3, 20), count: 3).count, 3)
        XCTAssertEqual(svc.portfolio([profile]).outstanding, rs(35_000))
    }

    func testOverLimitShowsNegativeAvailableCredit() {
        var p = profile; p.creditLimit = rs(10_000)
        spend(3, 1, rs(12_000))
        XCTAssertEqual(CreditCardService(ledger: ledger, calendar: cal).position(p).availableCredit, rs(-2_000))
    }

    func testDueReminders() {
        spend(3, 1, rs(10_000))
        let s = CreditCardService(ledger: ledger, calendar: cal).latestStatement(profile, now: date(3, 20))
        let r = CardReminderPlanner.cardReminders(profile: profile, statement: s, daysBefore: [3, 0], hour: 10, now: date(3, 20), calendar: cal)
        XCTAssertEqual(r.map(\.fireDate), [cal.date(from: DateComponents(year: 2026, month: 4, day: 1, hour: 10))!,
                                         cal.date(from: DateComponents(year: 2026, month: 4, day: 4, hour: 10))!])
        XCTAssertEqual(r.first?.amount, rs(10_000))
        pay(3, 21, rs(10_000))
        let paid = CreditCardService(ledger: ledger, calendar: cal).latestStatement(profile, now: date(3, 22))
        XCTAssertTrue(CardReminderPlanner.cardReminders(profile: profile, statement: paid, daysBefore: [3], hour: 10, now: date(3, 22), calendar: cal).isEmpty)
    }
}

final class InstallmentPlanTests: XCTestCase {
    let cal = Calendar.pakistan
    func rs(_ v: Int64) -> Money { Money(rupees: v) }
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d))! }
    let card = UUID(), bank = UUID()

    func testInterestFreeScheduleSumsExactly() {
        let plan = InstallmentPlan(cardAccountID: card, title: "Phone", purchaseAmount: rs(100_000), numberOfInstallments: 3,
                                   processingFee: rs(1_500), firstDueDate: day(2026, 1, 31))
        let s = plan.schedule(calendar: cal)
        XCTAssertEqual(s.map(\.principal).sum(), rs(100_000))
        XCTAssertEqual(s.map(\.principal.paisa), [3_333_333, 3_333_333, 3_333_334], "last absorbs rounding")
        XCTAssertEqual(s.map(\.interest).sum(), .zero)
        XCTAssertEqual(s.map(\.fee), [rs(1_500), .zero, .zero])
        XCTAssertEqual(s.map(\.dueDate), [day(2026, 1, 31), day(2026, 2, 28), day(2026, 3, 31)], "month-end clamps")
        XCTAssertEqual(s.last?.remainingPrincipal, .zero)
    }

    func testFlatRate() {
        // 120,000 over 12 months at 12% flat = 14,400 interest, 1,200 a month.
        let plan = InstallmentPlan(cardAccountID: card, title: "TV", purchaseAmount: rs(120_000), numberOfInstallments: 12,
                                   annualRatePercent: 12, method: .flat, firstDueDate: day(2026, 1, 10))
        let s = plan.schedule(calendar: cal)
        XCTAssertEqual(plan.totalInterest(calendar: cal), rs(14_400))
        XCTAssertTrue(s.allSatisfy { $0.interest == rs(1_200) && $0.principal == rs(10_000) })
        XCTAssertEqual(plan.totalCost(calendar: cal), rs(134_400))
    }

    func testReducingBalanceAmortization() {
        // 100,000 over 12 months at 24% p.a. (2%/month): payment 9,455.96, total interest ≈ 13,471.
        let plan = InstallmentPlan(cardAccountID: card, title: "Laptop", purchaseAmount: rs(100_000), numberOfInstallments: 12,
                                   annualRatePercent: 24, method: .reducingBalance, firstDueDate: day(2026, 1, 10))
        let s = plan.schedule(calendar: cal)
        XCTAssertEqual(s.first?.interest, rs(2_000))
        XCTAssertEqual(s.first?.total, Money(parsing: "9455.96"))
        XCTAssertEqual(s.map(\.principal).sum(), rs(100_000))
        XCTAssertEqual(s.last?.remainingPrincipal, .zero)
        let interest = plan.totalInterest(calendar: cal)
        XCTAssertTrue(abs(interest.paisa - 1_347_152) <= 5, "got \(interest.paisa)")
        XCTAssertTrue(zip(s, s.dropFirst()).allSatisfy { $0.interest >= $1.interest }, "interest falls as the balance reduces")
    }

    func testValidation() {
        XCTAssertThrowsError(try InstallmentPlan(cardAccountID: card, title: "", purchaseAmount: .zero, numberOfInstallments: 3, firstDueDate: Date()).validate())
        XCTAssertThrowsError(try InstallmentPlan(cardAccountID: card, title: "", purchaseAmount: rs(1), numberOfInstallments: 0, firstDueDate: Date()).validate())
    }

    func testStatusMissedAndNoDoubleCountedExpense() throws {
        var ledger = Ledger(accounts: DefaultChart.accounts())
        ledger.addAccount(LedgerAccount(id: bank, name: "HBL", kind: .currentBank))
        ledger.addAccount(LedgerAccount(id: card, name: "Visa", kind: .creditCard))
        let phone = DefaultChart.stableID(prefix: "B0", index: 5)
        try ledger.post(ledger.factory.expense(TransactionDetails(date: day(2026, 1, 1)), from: card, lines: [CategoryLine(categoryID: phone, amount: rs(60_000))]))
        let plan = InstallmentPlan(cardAccountID: card, title: "Phone", purchaseAmount: rs(60_000), numberOfInstallments: 6,
                                   annualRatePercent: 12, method: .flat, processingFee: rs(1_000), firstDueDate: day(2026, 2, 1))
        let schedule = plan.schedule(calendar: cal)
        for row in schedule.prefix(2) {
            try ledger.post(ledger.factory.installmentPayment(TransactionDetails(date: row.dueDate), from: bank, liability: card,
                                                              principal: row.principal, interest: row.interest, fees: row.fee,
                                                              interestCategoryID: DefaultChart.interestExpenseID,
                                                              feeCategoryID: DefaultChart.bankFeesID, planID: plan.id))
        }
        let status = InstallmentPlanStatus(plan: plan, ledger: ledger, now: day(2026, 4, 15), calendar: cal)
        XCTAssertEqual(status.paidCount, 2)
        XCTAssertEqual(status.remainingCount, 4)
        XCTAssertEqual(status.outstandingPrincipal, rs(40_000))
        XCTAssertEqual(status.missed.map(\.number), [3], "the 1 April installment passed unpaid")
        XCTAssertEqual(status.next?.number, 3)
        XCTAssertEqual(status.interestPaid, rs(1_200))
        XCTAssertEqual(status.feesPaid, rs(1_000))
        XCTAssertEqual(ledger.balance(of: card), rs(40_000), "card owes remaining principal only")

        let year = DateInterval(start: day(2026, 1, 1), end: day(2027, 1, 1))
        XCTAssertEqual(FinancialSummary(ledger: ledger).incomeAndExpenses(in: year).expenses, rs(60_000 + 1_200 + 1_000),
                       "purchase once + interest + fees")

        let quote = EarlySettlementQuote(plan: plan, status: status, chargePercent: 2, fixedCharge: rs(500))
        XCTAssertEqual(quote.outstandingPrincipal, rs(40_000))
        XCTAssertEqual(quote.accruedInterest, rs(600), "interest of the missed installment")
        XCTAssertEqual(quote.bankSettlementCharge, rs(1_300))
        XCTAssertEqual(quote.total, rs(41_900))
        XCTAssertEqual(quote.interestSaved, rs(1_800), "three future installments' interest")
        XCTAssertFalse(quote.assumptions.isEmpty)

        let reminders = CardReminderPlanner.installmentReminders(plan: plan, status: status, daysBefore: 2, hour: 9, now: day(2026, 4, 15), calendar: cal)
        XCTAssertEqual(reminders.map(\.kind), [.installmentMissed], "next due already passed, so only the missed alert")
    }
}

import XCTest
@testable import MyFinanceCore

final class CalculatorTests: XCTestCase {
    func ev(_ s: String) throws -> Decimal { try Calculator.evaluateDecimal(s) }

    func testArithmeticAndPrecedence() throws {
        XCTAssertEqual(try ev("1500"), 1500)
        XCTAssertEqual(try ev("1,500 + 250"), 1750)
        XCTAssertEqual(try ev("1500+2×350"), 2200)
        XCTAssertEqual(try ev("100-20-30"), 50)
        XCTAssertEqual(try ev("1000÷4"), 250)
        XCTAssertEqual(try ev("-50+100"), 50)
        XCTAssertEqual(try ev("0.1+0.2"), Decimal(string: "0.3"))
    }

    func testPercent() throws {
        XCTAssertEqual(try ev("2000-10%"), 1800)
        XCTAssertEqual(try ev("2000+5%"), 2100)
        XCTAssertEqual(try ev("50×10%"), 5)
        XCTAssertEqual(try ev("15%"), Decimal(string: "0.15"))
    }

    func testTrailingOperatorIsIgnoredWhileTyping() throws {
        XCTAssertEqual(try ev("1500+"), 1500)
    }

    func testErrors() {
        XCTAssertThrowsError(try ev("")) { XCTAssertEqual($0 as? Calculator.CalcError, .empty) }
        XCTAssertThrowsError(try ev("5/0")) { XCTAssertEqual($0 as? Calculator.CalcError, .divisionByZero) }
        XCTAssertThrowsError(try ev("1..2")) { XCTAssertEqual($0 as? Calculator.CalcError, .malformed) }
        XCTAssertThrowsError(try ev("12a")) { XCTAssertEqual($0 as? Calculator.CalcError, .malformed) }
        XCTAssertThrowsError(try ev("×5")) { XCTAssertEqual($0 as? Calculator.CalcError, .malformed) }
    }

    func testMoneyResultRoundsToPaisa() throws {
        XCTAssertEqual(try Calculator.evaluate("100/3"), Money(paisa: 3_333))
    }
}

final class TransactionDraftTests: XCTestCase {
    let cal = Calendar.pakistan
    var ledger = Ledger(accounts: DefaultChart.accounts())
    let bank = UUID(), cash = UUID(), card = UUID(), ali = UUID(), sara = UUID(), savings = UUID()
    let fuel = DefaultChart.stableID(prefix: "B0", index: 1)
    let groceries = DefaultChart.stableID(prefix: "B0", index: 0)
    let salary = DefaultChart.stableID(prefix: "A0", index: 0)
    func rs(_ v: Int64) -> Money { Money(rupees: v) }
    func date(_ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: 3, day: d, hour: h))! }

    override func setUp() {
        ledger = Ledger(accounts: DefaultChart.accounts())
        ledger.addAccount(LedgerAccount(id: bank, name: "HBL", kind: .currentBank))
        ledger.addAccount(LedgerAccount(id: cash, name: "Cash", kind: .cash))
        ledger.addAccount(LedgerAccount(id: card, name: "Visa", kind: .creditCard))
        ledger.addAccount(LedgerAccount(id: ali, name: "Ali", kind: .loanReceivable))
        ledger.addAccount(LedgerAccount(id: sara, name: "Sara", kind: .loanPayable))
        ledger.addAccount(LedgerAccount(id: savings, name: "Savings", kind: .savingsBank))
    }

    func testEveryKindBuildsAndRoundTripsForEditing() throws {
        let drafts: [TransactionDraft] = [
            TransactionDraft(kind: .income, date: date(1), amount: rs(100_000), accountID: bank, categoryID: salary, description: "March salary"),
            TransactionDraft(kind: .expense, date: date(2), amount: rs(3_000), accountID: cash, categoryID: fuel, tags: ["car"]),
            TransactionDraft(kind: .creditCardPurchase, date: date(3), amount: rs(5_000), accountID: card, splits: [
                CategoryLine(categoryID: groceries, amount: rs(3_500)), CategoryLine(categoryID: fuel, amount: rs(1_500))]),
            TransactionDraft(kind: .refund, date: date(4), amount: rs(500), accountID: card, categoryID: groceries),
            TransactionDraft(kind: .internalTransfer, date: date(5), amount: rs(10_000), accountID: bank, counterAccountID: cash),
            TransactionDraft(kind: .savingsContribution, date: date(5), amount: rs(5_000), accountID: bank, counterAccountID: savings, savingsGoalID: UUID()),
            TransactionDraft(kind: .creditCardPayment, date: date(6), amount: rs(4_500), accountID: bank, counterAccountID: card),
            TransactionDraft(kind: .loanGiven, date: date(7), amount: rs(20_000), accountID: bank, counterAccountID: ali),
            TransactionDraft(kind: .loanReceived, date: date(8), amount: rs(15_000), accountID: bank, counterAccountID: sara),
            TransactionDraft(kind: .loanRepayment, date: date(9), amount: rs(5_000), accountID: bank, counterAccountID: ali,
                             interest: rs(200), interestCategoryID: DefaultChart.interestIncomeID),
            TransactionDraft(kind: .installmentPayment, date: date(10), amount: rs(1_000), accountID: bank, counterAccountID: card,
                             interest: rs(100), fees: rs(50)),
        ]
        for draft in drafts {
            let tx = try draft.build(using: ledger.factory)
            XCTAssertTrue(tx.isBalanced, "\(draft.kind)")
            try ledger.post(tx)
            let back = try XCTUnwrap(TransactionDraft.from(tx, ledger: ledger), "\(draft.kind)")
            XCTAssertEqual(try back.build(using: ledger.factory).postings.sorted { $0.accountID.uuidString < $1.accountID.uuidString },
                           tx.postings.sorted { $0.accountID.uuidString < $1.accountID.uuidString }, "edit round trip for \(draft.kind)")
        }
        let s = FinancialSummary(ledger: ledger).incomeAndExpenses(in: PeriodPreset.thisMonth.interval(now: date(15), calendar: cal))
        XCTAssertEqual(s.income, rs(100_200))          // salary + interest received
        XCTAssertEqual(s.expenses, rs(3_000 + 5_000 - 500 + 150)) // cash fuel + card purchase - refund + installment interest/fees
    }

    func testSplitMustMatchTotal() {
        let d = TransactionDraft(kind: .expense, date: date(2), amount: rs(1_000), accountID: cash, splits: [
            CategoryLine(categoryID: groceries, amount: rs(600)), CategoryLine(categoryID: fuel, amount: rs(300))])
        XCTAssertThrowsError(try d.build(using: ledger.factory)) {
            XCTAssertEqual($0 as? TransactionDraft.DraftError, .splitMismatch(difference: rs(100)))
        }
    }

    func testMissingFields() {
        XCTAssertThrowsError(try TransactionDraft(kind: .expense, amount: rs(1), accountID: cash).build(using: ledger.factory)) {
            XCTAssertEqual($0 as? TransactionDraft.DraftError, .missingCategory)
        }
        XCTAssertThrowsError(try TransactionDraft(kind: .expense, amount: .zero, accountID: cash, categoryID: fuel).build(using: ledger.factory)) {
            XCTAssertEqual($0 as? TransactionDraft.DraftError, .missingAmount)
        }
        XCTAssertThrowsError(try TransactionDraft(kind: .internalTransfer, amount: rs(1), accountID: cash).build(using: ledger.factory)) {
            XCTAssertEqual($0 as? TransactionDraft.DraftError, .missingCounterAccount)
        }
        XCTAssertThrowsError(try TransactionDraft(kind: .expense, amount: rs(1), categoryID: fuel).build(using: ledger.factory)) {
            XCTAssertEqual($0 as? TransactionDraft.DraftError, .missingAccount)
        }
    }

    func testEditKeepsIDAndArchivedState() throws {
        var draft = TransactionDraft(kind: .expense, date: date(2), amount: rs(3_000), accountID: cash, categoryID: fuel)
        let tx = try draft.build(using: ledger.factory)
        try ledger.post(tx)
        try ledger.setState(.archived, transactionID: tx.id)
        draft = TransactionDraft.from(ledger.transactions[tx.id]!, ledger: ledger)!
        draft.amount = rs(3_200)
        try ledger.replace(draft.build(using: ledger.factory))
        XCTAssertEqual(ledger.transactions[tx.id]?.state, .archived)
        XCTAssertEqual(ledger.balance(of: cash), rs(-3_200))
    }

    func testBackdatedAndFutureDatedEntries() throws {
        let past = cal.date(from: DateComponents(year: 2024, month: 1, day: 1))!
        let future = cal.date(from: DateComponents(year: 2027, month: 1, day: 1))!
        try ledger.post(TransactionDraft(kind: .expense, date: past, amount: rs(10), accountID: cash, categoryID: fuel).build(using: ledger.factory))
        try ledger.post(TransactionDraft(kind: .expense, date: future, amount: rs(20), accountID: cash, categoryID: fuel).build(using: ledger.factory))
        XCTAssertEqual(ledger.balance(of: cash, asOf: date(15)), rs(-10), "future entries do not affect today's balance")
        XCTAssertEqual(ledger.balance(of: cash), rs(-30))
    }

    func testConfirmationSummary() throws {
        let d = TransactionDraft(kind: .loanRepayment, date: date(9), amount: rs(5_000), accountID: bank, counterAccountID: sara,
                                 interest: rs(250), interestCategoryID: DefaultChart.interestExpenseID, description: "Repay Sara")
        let c = TransactionConfirmation(draft: d, ledger: ledger)
        XCTAssertEqual(c.accountName, "HBL")
        XCTAssertEqual(c.counterAccountName, "Sara")
        XCTAssertEqual(c.total, rs(5_250))
        let e = TransactionConfirmation(draft: TransactionDraft(kind: .expense, amount: rs(1), accountID: cash, categoryID: fuel), ledger: ledger)
        XCTAssertEqual(e.categoryNames, ["Fuel"])
    }
}

final class QueryTests: XCTestCase {
    let cal = Calendar.pakistan
    var ledger = Ledger()
    let bank = UUID(), cash = UUID(), card = UUID()
    let fuel = DefaultChart.stableID(prefix: "B0", index: 1)
    let groceries = DefaultChart.stableID(prefix: "B0", index: 0)
    let salary = DefaultChart.stableID(prefix: "A0", index: 0)
    let fruit = UUID()
    func rs(_ v: Int64) -> Money { Money(rupees: v) }
    func date(_ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 3, day: d, hour: 12))! }
    var ids: [String: UUID] = [:]

    override func setUp() {
        ledger = Ledger(accounts: DefaultChart.accounts())
        ledger.addAccount(LedgerAccount(id: bank, name: "HBL", kind: .currentBank))
        ledger.addAccount(LedgerAccount(id: cash, name: "Cash", kind: .cash))
        ledger.addAccount(LedgerAccount(id: card, name: "Visa", kind: .creditCard))
        ledger.addAccount(LedgerAccount(id: fruit, name: "Fruit", kind: .expenseCategory, parentID: groceries))
        try! ledger.post(ledger.factory.openingBalance(TransactionDetails(date: date(1)), account: bank, amount: rs(50_000), equityAccountID: DefaultChart.openingBalanceEquityID))
        add("salary", .income, 2, rs(100_000), bank, salary, "Salary March")
        add("shell", .expense, 3, rs(4_000), cash, fuel, "Shell petrol")
        add("psoA", .expense, 10, rs(3_500), card, fuel, "PSO petrol")
        add("imtiaz", .expense, 12, rs(8_000), bank, groceries, "Imtiaz groceries")
        add("mangoes", .expense, 14, rs(1_200), cash, fruit, "Mangoes")
        try! ledger.post(TransactionDraft(kind: .internalTransfer, date: date(15), amount: rs(5_000), accountID: bank, counterAccountID: cash).build(using: ledger.factory))
    }

    func add(_ key: String, _ kind: TransactionKind, _ day: Int, _ amount: Money, _ account: UUID, _ cat: UUID, _ text: String) {
        let tx = try! TransactionDraft(kind: kind, date: date(day), amount: amount, accountID: account, categoryID: cat, description: text).build(using: ledger.factory)
        try! ledger.post(tx)
        ids[key] = tx.id
    }

    func testSearchIsCaseAndDiacriticInsensitive() {
        XCTAssertEqual(Set(TransactionFilter(searchText: "PETROL").apply(to: ledger).map(\.id)), [ids["shell"]!, ids["psoA"]!])
        XCTAssertTrue(TransactionFilter(searchText: "nothing").apply(to: ledger).isEmpty)
    }

    func testFilters() {
        XCTAssertEqual(TransactionFilter(minAmount: rs(4_000), maxAmount: rs(8_000)).apply(to: ledger).count, 3) // shell, imtiaz, transfer
        XCTAssertEqual(TransactionFilter(categoryIDs: [groceries]).apply(to: ledger).map(\.id), [ids["mangoes"]!, ids["imtiaz"]!], "includes subcategories, newest first")
        XCTAssertEqual(TransactionFilter(accountIDs: [card]).apply(to: ledger).map(\.id), [ids["psoA"]!])
        XCTAssertEqual(TransactionFilter(kinds: [.creditCardPurchase]).apply(to: ledger).count, 1)
        let interval = PeriodPreset.custom(start: date(10), end: date(12)).interval(now: date(20), calendar: cal)
        XCTAssertEqual(TransactionFilter(dateInterval: interval).apply(to: ledger).count, 2)
        XCTAssertEqual(TransactionFilter().apply(to: ledger).count, 6, "opening balances are not listed")
    }

    func testArchivedAndDeletedVisibility() throws {
        try ledger.setState(.archived, transactionID: ids["shell"]!)
        try ledger.setState(.deleted, transactionID: ids["mangoes"]!)
        XCTAssertEqual(TransactionFilter().apply(to: ledger).count, 4)
        XCTAssertEqual(TransactionFilter(includeArchived: true).apply(to: ledger).count, 5)
    }

    func testResetFilters() {
        var f = TransactionFilter(searchText: "x", kinds: [.income])
        XCTAssertTrue(f.isActive)
        f.reset()
        XCTAssertFalse(f.isActive)
    }

    func testSmartCategorySuggestions() {
        let a = EntryAssistant(ledger: ledger)
        XCTAssertEqual(a.suggestedCategories(for: .expense, description: "shell", now: date(20)).first, fuel)
        XCTAssertEqual(a.suggestedCategories(for: .expense, description: "imtiaz", now: date(20)).first, groceries)
        XCTAssertEqual(a.suggestedCategories(for: .income, description: "", now: date(20)), [salary])
        XCTAssertFalse(a.suggestedCategories(for: .expense, description: "", now: date(20)).contains(salary))
    }

    func testArchivedCategoriesAreNotSuggested() throws {
        try ledger.setArchived(true, accountID: fuel)
        XCTAssertFalse(EntryAssistant(ledger: ledger).suggestedCategories(for: .expense, description: "shell", now: date(20)).contains(fuel))
    }

    func testRecentAccountsAndCompletions() {
        let a = EntryAssistant(ledger: ledger)
        XCTAssertEqual(a.recentAccounts(limit: 3).first, cash, "the latest transfer touched cash first")
        XCTAssertEqual(Set(a.recentAccounts(limit: 3)), [cash, bank, card])
        XCTAssertEqual(a.recentAccounts(limit: 1).count, 1)
        XCTAssertEqual(a.descriptionCompletions(for: "sh"), ["Shell petrol"])
    }

    func testAccountStatementRunningBalance() {
        let interval = PeriodPreset.custom(start: date(2), end: date(31)).interval(now: date(20), calendar: cal)
        let s = AccountStatement(ledger: ledger, accountID: bank, interval: interval)
        XCTAssertEqual(s.openingBalance, rs(50_000))
        XCTAssertEqual(s.lines.map(\.change), [rs(100_000), rs(-8_000), rs(-5_000)])
        XCTAssertEqual(s.lines.map(\.balanceAfter), [rs(150_000), rs(142_000), rs(137_000)])
        XCTAssertEqual(s.closingBalance, ledger.balance(of: bank))
        XCTAssertEqual(s.totalIncreases, rs(100_000))
        XCTAssertEqual(s.totalDecreases, rs(13_000))
    }

    func testCardStatementShowsAmountOwed() {
        let s = AccountStatement(ledger: ledger, accountID: card, interval: PeriodPreset.thisMonth.interval(now: date(20), calendar: cal))
        XCTAssertEqual(s.closingBalance, rs(3_500))
        XCTAssertEqual(s.lines.first?.change, rs(3_500))
    }

    func testAccountWiseIncomeAndExpense() {
        let s = FinancialSummary(ledger: ledger).accountIncomeAndExpenses(accountID: bank, in: PeriodPreset.thisMonth.interval(now: date(20), calendar: cal))
        XCTAssertEqual(s.income, rs(100_000))
        XCTAssertEqual(s.expenses, rs(8_000), "the transfer out is not an expense")
    }
}

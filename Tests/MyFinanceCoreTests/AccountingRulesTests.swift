import XCTest
@testable import MyFinanceCore

/// One test (or more) for every mandatory accounting rule in Part 30.
final class AccountingRulesTests: XCTestCase {
    let cal = Calendar.pakistan
    var ledger = Ledger()

    // Accounts
    let hbl = UUID(), meezanSavings = UUID(), cash = UUID(), easypaisa = UUID()
    let visa = UUID(), receivableAli = UUID(), payableSara = UUID()
    let groceriesID = DefaultChart.stableID(prefix: "B0", index: 0)
    let fuelID = DefaultChart.stableID(prefix: "B0", index: 1)
    let salaryID = DefaultChart.stableID(prefix: "A0", index: 0)
    let fruitID = UUID() // subcategory of Groceries

    var factory: TransactionFactory { ledger.factory }
    var summary: FinancialSummary { FinancialSummary(ledger: ledger) }

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    func rs(_ v: Int64) -> Money { Money(rupees: v) }
    var march: DateInterval { PeriodPreset.thisMonth.interval(now: date(2026, 3, 15), calendar: cal) }
    func at(_ d: Date, _ text: String = "") -> TransactionDetails { TransactionDetails(date: d, description: text) }

    override func setUp() {
        super.setUp()
        ledger = Ledger(accounts: DefaultChart.accounts())
        ledger.addAccount(LedgerAccount(id: hbl, name: "HBL Current", kind: .currentBank))
        ledger.addAccount(LedgerAccount(id: meezanSavings, name: "Meezan Savings", kind: .savingsBank))
        ledger.addAccount(LedgerAccount(id: cash, name: "Cash in Hand", kind: .cash))
        ledger.addAccount(LedgerAccount(id: easypaisa, name: "Easypaisa", kind: .digitalWallet))
        ledger.addAccount(LedgerAccount(id: visa, name: "Visa Platinum", kind: .creditCard))
        ledger.addAccount(LedgerAccount(id: receivableAli, name: "Ali", kind: .loanReceivable))
        ledger.addAccount(LedgerAccount(id: payableSara, name: "Sara", kind: .loanPayable))
        ledger.addAccount(LedgerAccount(id: fruitID, name: "Fruit", kind: .expenseCategory, parentID: groceriesID))
        // Opening balances on 1 March
        try! ledger.post(factory.openingBalance(at(date(2026, 3, 1, 0)), account: hbl, amount: rs(100_000), equityAccountID: DefaultChart.openingBalanceEquityID))
        try! ledger.post(factory.openingBalance(at(date(2026, 3, 1, 0)), account: cash, amount: rs(5_000), equityAccountID: DefaultChart.openingBalanceEquityID))
    }

    // Rule 2
    func testOpeningBalancesAreNotIncome() {
        XCTAssertEqual(ledger.balance(of: hbl), rs(100_000))
        XCTAssertEqual(summary.incomeAndExpenses(in: march), IncomeExpenseSummary(income: .zero, expenses: .zero))
        XCTAssertEqual(summary.netWorth().netWorth, rs(105_000))
    }

    func testCreditCardOpeningOutstandingIsALiabilityNotExpense() throws {
        try ledger.post(factory.openingBalance(at(date(2026, 3, 1, 0)), account: visa, amount: rs(20_000), equityAccountID: DefaultChart.openingBalanceEquityID))
        XCTAssertEqual(ledger.balance(of: visa), rs(20_000))
        XCTAssertEqual(summary.incomeAndExpenses(in: march).expenses, .zero)
        XCTAssertEqual(summary.netWorth().netWorth, rs(85_000))
    }

    func testIncomeAndExpense() throws {
        try ledger.post(factory.income(at(date(2026, 3, 1)), into: hbl, lines: [CategoryLine(categoryID: salaryID, amount: rs(250_000))]))
        try ledger.post(factory.expense(at(date(2026, 3, 2)), from: cash, lines: [CategoryLine(categoryID: groceriesID, amount: rs(3_200))]))
        let s = summary.incomeAndExpenses(in: march)
        XCTAssertEqual(s.income, rs(250_000))
        XCTAssertEqual(s.expenses, rs(3_200))
        XCTAssertEqual(s.net, rs(246_800))
        XCTAssertEqual(ledger.balance(of: hbl), rs(350_000))
        XCTAssertEqual(ledger.balance(of: cash), rs(1_800))
    }

    // Rule 1
    func testInternalTransfersAreNotIncomeOrExpense() throws {
        try ledger.post(factory.transfer(at(date(2026, 3, 3)), from: hbl, to: easypaisa, amount: rs(10_000)))
        XCTAssertEqual(ledger.balance(of: hbl), rs(90_000))
        XCTAssertEqual(ledger.balance(of: easypaisa), rs(10_000))
        XCTAssertEqual(summary.incomeAndExpenses(in: march), IncomeExpenseSummary(income: .zero, expenses: .zero))
        XCTAssertEqual(summary.availableBalance(), rs(105_000))
        XCTAssertEqual(summary.netWorth().netWorth, rs(105_000))
    }

    func testTransferToSameAccountIsRejected() {
        XCTAssertThrowsError(try factory.transfer(at(date(2026, 3, 3)), from: hbl, to: hbl, amount: rs(1))) {
            XCTAssertEqual($0 as? LedgerError, .sameAccount)
        }
    }

    // Rules 3 and 4
    func testCreditCardPurchaseThenPaymentCountsExpenseOnce() throws {
        let purchase = try factory.expense(at(date(2026, 3, 5)), from: visa, lines: [CategoryLine(categoryID: fuelID, amount: rs(8_000))])
        XCTAssertEqual(purchase.kind, .creditCardPurchase)
        try ledger.post(purchase)
        XCTAssertEqual(ledger.balance(of: visa), rs(8_000))
        XCTAssertEqual(summary.creditCardOutstanding(), rs(8_000))
        XCTAssertEqual(summary.netWorth().liabilities, rs(8_000))

        try ledger.post(factory.creditCardPayment(at(date(2026, 3, 20)), from: hbl, card: visa, amount: rs(8_000)))
        XCTAssertEqual(ledger.balance(of: visa), .zero)
        XCTAssertEqual(ledger.balance(of: hbl), rs(92_000))
        XCTAssertEqual(summary.incomeAndExpenses(in: march).expenses, rs(8_000), "the payment must not add a second expense")
        XCTAssertEqual(summary.spending(in: march), rs(8_000), "budgets exclude card payments")
    }

    func testPartialCardPaymentAndUtilization() throws {
        try ledger.post(factory.expense(at(date(2026, 3, 5)), from: visa, lines: [CategoryLine(categoryID: fuelID, amount: rs(30_000))]))
        try ledger.post(factory.creditCardPayment(at(date(2026, 3, 20)), from: hbl, card: visa, amount: rs(12_500)))
        let pos = summary.creditCardPosition(cardID: visa, limit: rs(150_000))
        XCTAssertEqual(pos.outstanding, rs(17_500))
        XCTAssertEqual(pos.availableCredit, rs(132_500))
        XCTAssertEqual(pos.utilizationPercent, Decimal(string: "11.67"))
    }

    // Rules 5, 6, 7, 8, 9, 10, 11
    func testMoneyLentIsAReceivableAndRepaymentPrincipalIsNotIncome() throws {
        try ledger.post(factory.loanGiven(at(date(2026, 3, 4)), from: hbl, receivable: receivableAli, amount: rs(50_000)))
        XCTAssertEqual(ledger.balance(of: receivableAli), rs(50_000))
        XCTAssertEqual(summary.netWorth().netWorth, rs(105_000), "lending moves money, it does not lose it")
        XCTAssertEqual(summary.availableBalance(), rs(55_000))

        try ledger.post(factory.loanRepayment(at(date(2026, 3, 25)), account: hbl, party: receivableAli,
                                              principal: rs(20_000), interest: rs(1_000), interestCategoryID: DefaultChart.interestIncomeID))
        XCTAssertEqual(ledger.balance(of: receivableAli), rs(30_000))
        XCTAssertEqual(ledger.balance(of: hbl), rs(71_000))
        let s = summary.incomeAndExpenses(in: march)
        XCTAssertEqual(s.income, rs(1_000), "only interest received is income")
        XCTAssertEqual(s.expenses, .zero)
    }

    func testMoneyBorrowedIsALiabilityAndInterestPaidIsExpense() throws {
        try ledger.post(factory.loanReceived(at(date(2026, 3, 4)), into: hbl, payable: payableSara, amount: rs(40_000)))
        XCTAssertEqual(ledger.balance(of: payableSara), rs(40_000))
        XCTAssertEqual(summary.incomeAndExpenses(in: march).income, .zero, "loan principal received is not income")
        XCTAssertEqual(summary.netWorth().netWorth, rs(105_000))

        try ledger.post(factory.loanRepayment(at(date(2026, 3, 28)), account: hbl, party: payableSara,
                                              principal: rs(10_000), interest: rs(500), interestCategoryID: DefaultChart.interestExpenseID))
        XCTAssertEqual(ledger.balance(of: payableSara), rs(30_000))
        let s = summary.incomeAndExpenses(in: march)
        XCTAssertEqual(s.expenses, rs(500), "only interest paid is an expense")
        XCTAssertEqual(summary.netWorth().netWorth, rs(104_500))
    }

    func testInterestMustGoToTheRightCategoryClass() {
        XCTAssertThrowsError(try factory.loanRepayment(at(date(2026, 3, 28)), account: hbl, party: payableSara,
                                                       principal: rs(1), interest: rs(1), interestCategoryID: DefaultChart.interestIncomeID))
    }

    // Rule 12
    func testSavingsContributionIsNotAnExpense() throws {
        let goal = UUID()
        let tx = try factory.savingsContribution(at(date(2026, 3, 10)), from: hbl, to: meezanSavings, amount: rs(15_000), goalID: goal)
        try ledger.post(tx)
        XCTAssertEqual(tx.links.savingsGoalID, goal)
        XCTAssertEqual(summary.incomeAndExpenses(in: march).expenses, .zero)
        XCTAssertEqual(ledger.balance(of: meezanSavings), rs(15_000))
        // Savings is a bank account; it must be counted once in net worth.
        let nw = summary.netWorth()
        XCTAssertEqual(nw.assets, rs(105_000))
        XCTAssertEqual(nw.assetsByKind[.savingsBank], rs(15_000))
    }

    // Rule 13
    func testRefundReducesTheOriginalExpense() throws {
        let original = try factory.expense(at(date(2026, 3, 6)), from: visa, lines: [CategoryLine(categoryID: groceriesID, amount: rs(4_000))])
        try ledger.post(original)
        try ledger.post(factory.refund(at(date(2026, 3, 8)), into: visa, lines: [CategoryLine(categoryID: groceriesID, amount: rs(1_500))], refundOf: original))
        XCTAssertEqual(summary.incomeAndExpenses(in: march).expenses, rs(2_500))
        XCTAssertEqual(summary.incomeAndExpenses(in: march).income, .zero, "a refund is not income")
        XCTAssertEqual(ledger.balance(of: visa), rs(2_500))
        XCTAssertEqual(summary.categoryTotals(.expense, in: march).first?.amount, rs(2_500))
    }

    func testRefundCannotExceedOriginal() throws {
        let original = try factory.expense(at(date(2026, 3, 6)), from: cash, lines: [CategoryLine(categoryID: groceriesID, amount: rs(1_000))])
        try ledger.post(original)
        XCTAssertThrowsError(try factory.refund(at(date(2026, 3, 8)), into: cash, lines: [CategoryLine(categoryID: groceriesID, amount: rs(1_001))], refundOf: original)) {
            XCTAssertEqual($0 as? LedgerError, .refundExceedsOriginal)
        }
    }

    // Rule 14
    func testSplitTransactionAllocatesExactly() throws {
        let total = Money(parsing: "5000.01")!
        let shares = total.allocated(proportionally: [60, 40])
        let tx = try factory.expense(at(date(2026, 3, 9)), from: hbl, lines: [
            CategoryLine(categoryID: groceriesID, amount: shares[0]),
            CategoryLine(categoryID: fuelID, amount: shares[1]),
        ])
        try ledger.post(tx)
        XCTAssertTrue(tx.isBalanced)
        XCTAssertEqual(tx.displayAmount, total)
        XCTAssertEqual(summary.incomeAndExpenses(in: march).expenses, total)
        let byCategory = Dictionary(uniqueKeysWithValues: summary.categoryTotals(.expense, in: march).map { ($0.categoryID, $0.amount) })
        XCTAssertEqual(byCategory[groceriesID], Money(parsing: "3000.01"))
        XCTAssertEqual(byCategory[fuelID], Money(parsing: "2000.00"))
    }

    func testSubcategoriesRollUpIntoParent() throws {
        try ledger.post(factory.expense(at(date(2026, 3, 9)), from: cash, lines: [CategoryLine(categoryID: fruitID, amount: rs(600))]))
        try ledger.post(factory.expense(at(date(2026, 3, 9)), from: cash, lines: [CategoryLine(categoryID: groceriesID, amount: rs(400))]))
        XCTAssertEqual(summary.categoryTotals(.expense, in: march).first, CategoryTotal(categoryID: groceriesID, name: "Groceries", amount: rs(1_000)))
        XCTAssertEqual(summary.categoryTotals(.expense, in: march, rollUp: false).count, 2)
        XCTAssertEqual(summary.spending(in: march, categories: [groceriesID]), rs(1_000))
    }

    // Rule 15
    func testInstallmentPaymentDoesNotDuplicateThePurchaseExpense() throws {
        let plan = UUID()
        // Rs. 60,000 phone bought on the card, converted to a 6-month plan.
        try ledger.post(factory.expense(at(date(2026, 3, 1)), from: visa, lines: [CategoryLine(categoryID: groceriesID, amount: rs(60_000))]))
        try ledger.post(factory.installmentPayment(at(date(2026, 3, 30)), from: hbl, liability: visa,
                                                   principal: rs(10_000), interest: rs(750), fees: rs(250),
                                                   interestCategoryID: DefaultChart.interestExpenseID,
                                                   feeCategoryID: DefaultChart.bankFeesID, planID: plan))
        let s = summary.incomeAndExpenses(in: march)
        XCTAssertEqual(s.expenses, rs(61_000), "purchase once, plus interest and fees only")
        XCTAssertEqual(ledger.balance(of: visa), rs(50_000))
        XCTAssertEqual(ledger.balance(of: hbl), rs(89_000))
    }

    // Rule 16
    func testArchivedTransactionsStillCountInBalances() throws {
        let tx = try factory.expense(at(date(2026, 3, 9)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(2_000))])
        try ledger.post(tx)
        try ledger.setState(.archived, transactionID: tx.id)
        XCTAssertEqual(ledger.balance(of: cash), rs(3_000))
        XCTAssertEqual(summary.incomeAndExpenses(in: march).expenses, rs(2_000))
    }

    // Rule 17
    func testDeletedTransactionsUpdateBalancesAndCanBeRestored() throws {
        let tx = try factory.expense(at(date(2026, 3, 9)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(2_000))])
        try ledger.post(tx)
        try ledger.setState(.deleted, transactionID: tx.id)
        XCTAssertEqual(ledger.balance(of: cash), rs(5_000))
        XCTAssertEqual(summary.incomeAndExpenses(in: march).expenses, .zero)
        try ledger.setState(.active, transactionID: tx.id)
        XCTAssertEqual(ledger.balance(of: cash), rs(3_000))
    }

    func testPermanentDeletionOnlyFromRecycleBin() throws {
        let tx = try factory.expense(at(date(2026, 3, 9)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(2_000))])
        try ledger.post(tx)
        XCTAssertThrowsError(try ledger.purge(tx.id))
        try ledger.setState(.deleted, transactionID: tx.id)
        try ledger.purge(tx.id)
        XCTAssertNil(ledger.transactions[tx.id])
        XCTAssertEqual(ledger.balance(of: cash), rs(5_000))
    }

    func testEditingATransactionRecomputesBalances() throws {
        var tx = try factory.expense(at(date(2026, 3, 9)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(2_000))])
        try ledger.post(tx)
        let edited = try factory.expense(TransactionDetails(id: tx.id, date: tx.date), from: hbl, lines: [CategoryLine(categoryID: fuelID, amount: rs(2_500))])
        tx = edited
        try ledger.replace(tx)
        XCTAssertEqual(ledger.balance(of: cash), rs(5_000))
        XCTAssertEqual(ledger.balance(of: hbl), rs(97_500))
        XCTAssertEqual(summary.incomeAndExpenses(in: march).expenses, rs(2_500))
    }

    // Integrity
    func testUnbalancedEntriesAreRejected() {
        let bad = LedgerTransaction(kind: .expense, date: date(2026, 3, 1), postings: [.debit(fuelID, rs(10)), .credit(cash, rs(9))])
        XCTAssertThrowsError(try ledger.post(bad)) { XCTAssertEqual($0 as? LedgerError, .unbalanced(transactionID: bad.id)) }
    }

    func testDuplicatePostIsRejectedSoSyncIsIdempotent() throws {
        let tx = try factory.expense(at(date(2026, 3, 9)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(100))])
        try ledger.post(tx)
        XCTAssertThrowsError(try ledger.post(tx)) { XCTAssertEqual($0 as? LedgerError, .duplicateTransaction(tx.id)) }
        XCTAssertEqual(ledger.balance(of: cash), rs(4_900))
    }

    func testArchivedAccountsRejectNewTransactionsButKeepHistory() throws {
        try ledger.post(factory.expense(at(date(2026, 3, 9)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(100))]))
        try ledger.setArchived(true, accountID: cash)
        XCTAssertThrowsError(try ledger.factory.expense(at(date(2026, 3, 10)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(1))]))
        XCTAssertEqual(ledger.balance(of: cash), rs(4_900))
        XCTAssertEqual(summary.netWorth().assets, rs(104_900), "archived accounts with a balance still count")
    }

    func testAccountsWithHistoryCannotBeRemoved() throws {
        XCTAssertThrowsError(try ledger.removeAccount(cash)) { XCTAssertEqual($0 as? LedgerError, .accountHasTransactions(cash)) }
        let empty = UUID()
        ledger.addAccount(LedgerAccount(id: empty, name: "Unused", kind: .digitalWallet))
        XCTAssertNoThrow(try ledger.removeAccount(empty))
    }

    func testCategoryReassignmentBeforeDeletion() throws {
        let old = UUID()
        ledger.addAccount(LedgerAccount(id: old, name: "Snacks", kind: .expenseCategory))
        try ledger.post(factory.expense(at(date(2026, 3, 9)), from: cash, lines: [CategoryLine(categoryID: old, amount: rs(300))]))
        XCTAssertThrowsError(try ledger.removeAccount(old))
        XCTAssertThrowsError(try ledger.reassignPostings(from: old, to: salaryID), "cannot move expenses into an income category")
        try ledger.reassignPostings(from: old, to: groceriesID)
        try ledger.removeAccount(old)
        XCTAssertEqual(summary.spending(in: march, categories: [groceriesID]), rs(300))
    }

    func testWrongAccountKindsAreRejected() {
        XCTAssertThrowsError(try factory.income(at(date(2026, 3, 1)), into: hbl, lines: [CategoryLine(categoryID: fuelID, amount: rs(1))]))
        XCTAssertThrowsError(try factory.creditCardPayment(at(date(2026, 3, 1)), from: hbl, card: cash, amount: rs(1)))
        XCTAssertThrowsError(try factory.income(at(date(2026, 3, 1)), into: visa, lines: [CategoryLine(categoryID: salaryID, amount: rs(1))]))
        XCTAssertThrowsError(try factory.expense(at(date(2026, 3, 1)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: .zero)]))
    }

    func testReconciliationShowsDifferenceWithoutAdjusting() {
        let r = summary.reconcile(accountID: hbl, actualBalance: rs(99_250))
        XCTAssertEqual(r.difference, rs(-750))
        XCTAssertFalse(r.isReconciled)
        XCTAssertEqual(ledger.transactions.count, 2, "no adjustment transaction is created")
    }

    func testBalanceAsOfAndHistory() throws {
        try ledger.post(factory.expense(at(date(2026, 3, 10)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(1_000))]))
        XCTAssertEqual(ledger.balance(of: cash, asOf: date(2026, 3, 10, 0)), rs(5_000))
        XCTAssertEqual(ledger.balance(of: cash, asOf: date(2026, 3, 11, 0)), rs(4_000))
        let history = summary.balanceHistory(of: cash, days: DateInterval(start: date(2026, 3, 9, 0), end: date(2026, 3, 12, 0)), calendar: cal)
        XCTAssertEqual(history.map(\.balance), [rs(5_000), rs(4_000), rs(4_000)])
        XCTAssertEqual(ledger.history(of: cash).count, 2)
    }

    func testPeriodFilterExcludesOtherMonthsAndFutureDatedEntries() throws {
        try ledger.post(factory.expense(at(date(2026, 2, 28)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(100))]))
        try ledger.post(factory.expense(at(date(2026, 4, 1, 0)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(200))]))
        try ledger.post(factory.expense(at(date(2026, 3, 31, 23)), from: cash, lines: [CategoryLine(categoryID: fuelID, amount: rs(300))]))
        XCTAssertEqual(summary.incomeAndExpenses(in: march).expenses, rs(300))
    }

    func testDefaultChartHasStableUniqueIDs() {
        let ids = DefaultChart.accounts().map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(DefaultChart.accounts().map(\.id), ids, "seeding twice yields the same IDs")
        XCTAssertEqual(DefaultChart.accounts().filter { $0.kind == .expenseCategory && !$0.name.contains("Interest") && !$0.name.contains("Bank") }.count, 17)
    }
}

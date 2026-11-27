import SwiftUI
import Charts
import MyFinanceCore

/// Account details: balance, statement with running balance, income and
/// expenses, balance history, reconciliation, edit and archive (Part 6).
struct AccountDetailView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.tr) private var tr
    let accountID: UUID
    @State private var period: PeriodPreset = .thisMonth
    @State private var showEditor = false
    @State private var actualText = ""
    @State private var problem: String?

    var body: some View {
        let ledger = store.ledger
        if let account = ledger.accounts[accountID] {
            let interval = period.interval(now: Date(), calendar: .current, financialYear: settings.financialYear)
            let statement = AccountStatement(ledger: ledger, accountID: accountID, interval: interval)
            let summary = store.summary
            let flows = summary.accountIncomeAndExpenses(accountID: accountID, in: interval)
            let isLiability = account.accountClass == .liability
            List {
                Section {
                    VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                        Text(tr(isLiability ? "Amount owed" : "Current balance")).font(.caption).foregroundStyle(DS.Palette.textSecondary)
                        AmountText(money: ledger.balance(of: accountID), tone: isLiability ? .liability : .signed, font: .largeTitle.bold().monospacedDigit())
                    }
                    if let d = store.details(of: accountID) {
                        if !d.bankName.isEmpty { labeled("Bank name", d.bankName) }
                        labeled("Type", tr(account.kind.titleKey))
                        if !d.details.isEmpty { labeled("Account description", d.details) }
                        labeled("Created", d.createdAt.formatted(date: .abbreviated, time: .omitted))
                    }
                    HStack { Text(tr("Opening balance")).foregroundStyle(DS.Palette.textSecondary); Spacer(); AmountText(money: store.openingBalance(of: accountID)) }
                }

                Section {
                    Picker(tr("Period"), selection: $period) {
                        ForEach(PeriodPreset.dashboardChoices, id: \.self) { Text(tr($0.titleKey)).tag($0) }
                    }
                    if account.kind.isMoneyAccount {
                        HStack { Text(tr("Income")); Spacer(); AmountText(money: flows.income, tone: .income) }
                        HStack { Text(tr("Expenses")); Spacer(); AmountText(money: flows.expenses, tone: .expense) }
                    }
                }

                Section(tr("Balance history")) {
                    let days = DateInterval(start: max(interval.start, Calendar.current.date(byAdding: .day, value: -90, to: Date())!),
                                            end: min(interval.end, Calendar.current.date(byAdding: .day, value: 1, to: Date())!))
                    let points = days.end > days.start ? summary.balanceHistory(of: accountID, days: days, calendar: .current) : []
                    if settings.hidesAmounts {
                        Text(tr("Hidden while privacy mode is on.")).foregroundStyle(DS.Palette.textSecondary)
                    } else if points.count > 1 {
                        Chart(points, id: \.date) { point in
                            LineMark(x: .value("Date", point.date), y: .value("Balance", point.balance.decimalValue))
                                .interpolationMethod(.stepEnd)
                                .foregroundStyle(DS.Palette.brand)
                        }
                        .frame(height: 160)
                        .chartYAxis { AxisMarks { v in AxisValueLabel { if let d = v.as(Decimal.self) { Text(compact(d)) } } } }
                    } else {
                        Text(tr("Not enough history yet.")).foregroundStyle(DS.Palette.textSecondary)
                    }
                }

                Section(tr("Statement")) {
                    HStack { Text(tr("Opening")); Spacer(); AmountText(money: statement.openingBalance) }
                    ForEach(statement.lines) { line in
                        NavigationLink(value: line.transaction.id) {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(line.transaction.description.isEmpty ? tr(line.transaction.kind.titleKey) : line.transaction.description)
                                    Spacer()
                                    AmountText(money: line.change, tone: .signed)
                                }
                                HStack {
                                    Text(line.transaction.date, format: .dateTime.day().month().year())
                                    Spacer()
                                    AmountText(money: line.balanceAfter, tone: .neutral, font: .caption.monospacedDigit())
                                }
                                .font(.caption).foregroundStyle(DS.Palette.textSecondary)
                            }
                        }
                    }
                    HStack { Text(tr("Closing")).bold(); Spacer(); AmountText(money: statement.closingBalance) }
                }

                if account.kind.isMoneyAccount {
                    Section(header: Text(tr("Reconcile")), footer: Text(tr("Compare with the balance your bank shows. MyFinance never creates an adjustment automatically."))) {
                        TextField(tr(isLiability ? "Amount owed on your statement" : "Actual bank balance"), text: $actualText)
                        if let actual = Money(parsing: actualText) {
                            let r = summary.reconcile(accountID: accountID, actualBalance: actual)
                            HStack { Text(tr("Recorded in MyFinance")); Spacer(); AmountText(money: r.recorded) }
                            HStack {
                                Text(tr("Difference"))
                                Spacer()
                                if r.isReconciled { Label(tr("Matches"), systemImage: "checkmark.seal.fill").foregroundStyle(DS.Palette.income) }
                                else { AmountText(money: r.difference, tone: .expense) }
                            }
                        }
                    }
                }

                if let problem { Text(problem).foregroundStyle(DS.Palette.expense) }
                Section {
                    Button(tr("Edit Account")) { showEditor = true }
                    Button(account.isArchived ? tr("Restore account") : tr("Archive account")) {
                        do { try store.setArchived(!account.isArchived, accountID: accountID) } catch { problem = error.localizedDescription }
                    }
                }
            }
            .navigationTitle(account.name)
            .navigationDestination(for: UUID.self) { TransactionDetailView(transactionID: $0) }
            .sheet(isPresented: $showEditor) { AccountEditorView(accountID: accountID) }
        }
    }

    private func labeled(_ key: String, _ value: String) -> some View {
        HStack { Text(tr(key)).foregroundStyle(DS.Palette.textSecondary); Spacer(); Text(value) }
    }

    private func compact(_ d: Decimal) -> String {
        Money(decimal: d).map { settings.formatter.string(from: $0, style: .compact) } ?? ""
    }
}

import SwiftUI
import MyFinanceCore

struct CardDetailView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    let cardID: UUID
    @State private var showEditor = false
    @State private var payDraft: TransactionDraft?
    @State private var showPlanEditor = false

    var body: some View {
        let ledger = store.ledger
        let service = CreditCardService(ledger: ledger, calendar: .current)
        let now = Date()
        List {
            Section {
                CardVisual(name: ledger.accounts[cardID]?.name ?? "", profile: store.cardProfiles[cardID], outstanding: ledger.balance(of: cardID))
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
            }
            if let profile = store.cardProfiles[cardID] {
                let position = service.position(profile)
                Section(tr("Credit")) {
                    money("Credit limit", profile.creditLimit)
                    money("Outstanding", position.outstanding, tone: .liability)
                    money("Available credit", position.availableCredit)
                    HStack { Text(tr("Utilization")).foregroundStyle(DS.Palette.textSecondary); Spacer(); Text(percent(position.utilizationPercent)) }
                }
                let statement = service.latestStatement(profile, now: now)
                Section(tr("Latest statement")) {
                    HStack { Text(tr("Statement date")).foregroundStyle(DS.Palette.textSecondary); Spacer(); Text(statement.cycle.statementDate, format: .dateTime.day().month().year()) }
                    HStack { Text(tr("Payment due date")).foregroundStyle(DS.Palette.textSecondary); Spacer(); Text(statement.cycle.dueDate, format: .dateTime.day().month().year()) }
                    money("Statement balance", statement.closingBalance, tone: .liability)
                    money("Minimum payment", statement.minimumDue)
                    money("Paid since statement", statement.paidSinceStatement, tone: .income)
                    money("Still due", statement.remainingDue, tone: statement.status == .overdue ? .expense : .neutral)
                    HStack { Text(tr("Status")).foregroundStyle(DS.Palette.textSecondary); Spacer(); StatusBadge(status: statement.status) }
                    Button(tr("Pay card")) {
                        payDraft = TransactionDraft(kind: .creditCardPayment, amount: statement.remainingDue, counterAccountID: cardID)
                    }.accessibilityIdentifier("payCardButton")
                }
                let current = service.currentCycle(profile, now: now)
                Section(tr("Current cycle (not yet billed)")) {
                    money("New charges", current.charges, tone: .expense)
                    money("Payments and credits", current.credits, tone: .income)
                    HStack { Text(tr("Next statement")).foregroundStyle(DS.Palette.textSecondary); Spacer(); Text(current.cycle.statementDate, format: .dateTime.day().month()) }
                }
                Section(tr("Statements")) {
                    ForEach(service.statementHistory(profile, now: now, count: 12), id: \.cycle.statementDate) { s in
                        NavigationLink { CardStatementView(statement: s) } label: {
                            HStack {
                                Text(s.cycle.statementDate, format: .dateTime.month(.wide).year())
                                Spacer()
                                AmountText(money: s.closingBalance, tone: .liability)
                                StatusBadge(status: s.status)
                            }
                        }
                    }
                }
            } else {
                Section {
                    Text(tr("Add the limit and statement date to see statements, available credit and reminders."))
                    Button(tr("Add card details")) { showEditor = true }
                }
            }
            Section(tr("Installment plans")) {
                ForEach(store.installmentPlans.filter { $0.cardAccountID == cardID }) { plan in
                    NavigationLink { InstallmentPlanDetailView(planID: plan.id) } label: { PlanRow(plan: plan) }
                }
                Button(tr("New installment plan")) { showPlanEditor = true }
            }
            Section(tr("Payment history")) {
                let payments = service.paymentHistory(cardID: cardID)
                if payments.isEmpty { Text(tr("No payments yet")).foregroundStyle(DS.Palette.textSecondary) }
                ForEach(payments, id: \.transaction.id) { item in
                    HStack {
                        Text(item.transaction.date, format: .dateTime.day().month().year())
                        Text(tr(item.transaction.kind.titleKey)).font(.caption).foregroundStyle(DS.Palette.textSecondary)
                        Spacer()
                        AmountText(money: item.amount, tone: .income)
                    }
                }
            }
            Section(tr("Spending this month")) {
                let month = PeriodPreset.thisMonth.interval(now: now, calendar: .current)
                let rows = service.spendingByCategory(cardID: cardID, in: month)
                if rows.isEmpty { Text(tr("No spending this month")).foregroundStyle(DS.Palette.textSecondary) }
                ForEach(rows) { row in
                    let a = ledger.accounts[row.categoryID]
                    HStack { Text(a.map { $0.isSystem ? tr($0.name) : $0.name } ?? ""); Spacer(); AmountText(money: row.amount, tone: .expense) }
                }
            }
            Section { Button(tr("Edit card")) { showEditor = true } }
        }
        .navigationTitle(ledger.accounts[cardID]?.name ?? "")
        .sheet(isPresented: $showEditor) { CardEditorView(cardID: cardID) }
        .sheet(isPresented: $showPlanEditor) { InstallmentPlanEditorView(cardID: cardID) }
        .sheet(item: Binding(get: { payDraft.map(PrefillBox.init) }, set: { payDraft = $0?.draft })) { QuickEntryView(prefilled: $0.draft) }
    }

    private func money(_ key: String, _ value: Money, tone: AmountTone = .neutral) -> some View {
        HStack { Text(tr(key)).foregroundStyle(DS.Palette.textSecondary); Spacer(); AmountText(money: value, tone: tone) }
    }
}

struct PrefillBox: Identifiable {
    let draft: TransactionDraft
    var id: UUID { draft.id }
}

struct StatusBadge: View {
    @Environment(\.tr) private var tr
    let status: StatementPaymentStatus
    var body: some View {
        let (key, color): (String, Color) = {
            switch status {
            case .nothingDue: return ("Nothing due", DS.Palette.textSecondary)
            case .paidInFull: return ("Paid", DS.Palette.income)
            case .minimumPaid: return ("Minimum paid", DS.Palette.income)
            case .partiallyPaid: return ("Partly paid", DS.Palette.liability)
            case .unpaid: return ("Unpaid", DS.Palette.liability)
            case .overdue: return ("Overdue", DS.Palette.expense)
            }
        }()
        Text(tr(key)).font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.15), in: Capsule()).foregroundStyle(color)
    }
}

/// A generated statement with every line (Part 7: statement generation).
struct CardStatementView: View {
    @Environment(\.tr) private var tr
    let statement: CardStatement
    var body: some View {
        List {
            Section {
                row("Period", "\(statement.cycle.interval.start.formatted(date: .abbreviated, time: .omitted)) – \(statement.cycle.statementDate.formatted(date: .abbreviated, time: .omitted))")
                money("Previous balance", statement.previousBalance)
                money("Charges", statement.charges)
                money("Payments and credits", statement.credits)
                money("Statement balance", statement.closingBalance)
                money("Minimum payment", statement.minimumDue)
                row("Payment due date", statement.cycle.dueDate.formatted(date: .abbreviated, time: .omitted))
            }
            Section(tr("Transactions")) {
                ForEach(statement.lines) { line in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(line.transaction.description.isEmpty ? tr(line.transaction.kind.titleKey) : line.transaction.description)
                            Text(line.transaction.date, format: .dateTime.day().month()).font(.caption).foregroundStyle(DS.Palette.textSecondary)
                        }
                        Spacer()
                        AmountText(money: line.change, tone: line.change.isPositive ? .expense : .income)
                    }
                }
            }
        }
        .navigationTitle(statement.cycle.statementDate.formatted(.dateTime.month(.wide).year()))
    }
    private func row(_ key: String, _ value: String) -> some View {
        HStack { Text(tr(key)).foregroundStyle(DS.Palette.textSecondary); Spacer(); Text(value) }
    }
    private func money(_ key: String, _ value: Money) -> some View {
        HStack { Text(tr(key)).foregroundStyle(DS.Palette.textSecondary); Spacer(); AmountText(money: value) }
    }
}

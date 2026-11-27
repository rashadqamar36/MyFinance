import SwiftUI
import MyFinanceCore

/// Transaction history with search and filters (Part 17).
struct TransactionsView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    @State private var filter = TransactionFilter()
    @State private var showFilters = false

    var body: some View {
        let items = filter.apply(to: store.ledger)
        Group {
            if items.isEmpty && !filter.isActive {
                EmptyStateView(systemImage: "list.bullet.rectangle", titleKey: "No transactions yet",
                               messageKey: "Use the + button to record income, expenses and transfers.")
            } else {
                List {
                    if filter.isActive {
                        HStack {
                            Text(String(format: tr("%d results"), items.count)).foregroundStyle(DS.Palette.textSecondary)
                            Spacer()
                            Button(tr("Clear filters")) { filter.reset() }.accessibilityIdentifier("clearFilters")
                        }
                    }
                    ForEach(items) { tx in
                        NavigationLink(value: tx.id) { TransactionRow(transaction: tx) }
                    }
                }
            }
        }
        .searchable(text: $filter.searchText, prompt: tr("Search descriptions"))
        .navigationTitle(tr("Transactions"))
        .navigationDestination(for: UUID.self) { TransactionDetailView(transactionID: $0) }
        .toolbar {
            ToolbarItem {
                Button { showFilters = true } label: {
                    Label(tr("Filters"), systemImage: filter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
        }
        .sheet(isPresented: $showFilters) { FilterSheet(filter: $filter) }
    }
}

struct FilterSheet: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tr) private var tr
    @Binding var filter: TransactionFilter
    @State private var useDates = false
    @State private var from = Calendar.current.date(byAdding: .month, value: -1, to: Date())!
    @State private var to = Date()
    @State private var minText = ""
    @State private var maxText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("Date range")) {
                    Toggle(tr("Filter by date"), isOn: $useDates)
                    if useDates {
                        DatePicker(tr("From"), selection: $from, displayedComponents: .date)
                        DatePicker(tr("To"), selection: $to, displayedComponents: .date)
                    }
                }
                Section(tr("Amount")) {
                    TextField(tr("Minimum"), text: $minText)
                    TextField(tr("Maximum"), text: $maxText)
                }
                Section(tr("Type")) {
                    ForEach(QuickEntryView.editableKinds + [.creditCardPurchase], id: \.self) { kind in
                        Toggle(tr(kind.titleKey), isOn: binding(kind, in: \.kinds))
                    }
                }
                Section(tr("Account")) {
                    ForEach(store.ledger.accounts(ofKinds: [.currentBank, .savingsBank, .cash, .digitalWallet, .otherAsset, .creditCard], includeArchived: true)) { a in
                        Toggle(a.name, isOn: binding(a.id, in: \.accountIDs))
                    }
                }
                Section(tr("Category")) {
                    ForEach(store.ledger.accounts(ofKinds: [.incomeCategory, .expenseCategory], includeArchived: true).filter { $0.parentID == nil }) { c in
                        Toggle(c.isSystem ? tr(c.name) : c.name, isOn: binding(c.id, in: \.categoryIDs))
                    }
                }
                Section { Toggle(tr("Show archived transactions"), isOn: $filter.includeArchived) }
            }
            .navigationTitle(tr("Filters"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Reset")) { filter.reset(); load() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Done")) { apply(); dismiss() } }
            }
            .onAppear(perform: load)
        }
    }

    private func binding<T: Hashable>(_ value: T, in path: WritableKeyPath<TransactionFilter, Set<T>>) -> Binding<Bool> {
        Binding(get: { filter[keyPath: path].contains(value) },
                set: { on in if on { filter[keyPath: path].insert(value) } else { filter[keyPath: path].remove(value) } })
    }

    private func load() {
        useDates = filter.dateInterval != nil
        if let i = filter.dateInterval { from = i.start; to = i.end.addingTimeInterval(-1) }
        minText = filter.minAmount.map(QuickEntryView.plain) ?? ""
        maxText = filter.maxAmount.map(QuickEntryView.plain) ?? ""
    }

    private func apply() {
        filter.dateInterval = useDates ? PeriodPreset.custom(start: from, end: to).interval(now: Date(), calendar: .current) : nil
        filter.minAmount = Money(parsing: minText)
        filter.maxAmount = Money(parsing: maxText)
    }
}

struct TransactionRow: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    let transaction: LedgerTransaction

    var body: some View {
        HStack(spacing: DS.Spacing.m) {
            Image(systemName: transaction.kind.systemImage)
                .foregroundStyle(transaction.kind.tint)
                .frame(width: 32, height: 32)
                .background(transaction.kind.tint.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                // User-entered text is shown as typed, never translated.
                Text(transaction.description.isEmpty ? tr(transaction.kind.titleKey) : transaction.description)
                    .font(.body)
                Text(transaction.date, format: .dateTime.day().month().year().hour().minute())
                    .font(.caption)
                    .foregroundStyle(DS.Palette.textSecondary)
            }
            Spacer()
            AmountText(money: transaction.displayAmount, tone: transaction.kind.amountTone)
        }
    }
}

extension TransactionKind {
    var titleKey: String {
        switch self {
        case .income: return "Income"
        case .expense: return "Expense"
        case .internalTransfer: return "Internal Transfer"
        case .creditCardPurchase: return "Credit Card Purchase"
        case .creditCardPayment: return "Credit Card Payment"
        case .loanGiven: return "Loan Given"
        case .loanReceived: return "Loan Received"
        case .loanRepayment: return "Loan Repayment"
        case .savingsContribution: return "Savings Contribution"
        case .installmentPayment: return "Installment Payment"
        case .refund: return "Refund"
        case .openingBalance: return "Opening Balance"
        }
    }

    var systemImage: String {
        switch self {
        case .income, .refund: return "arrow.down.left"
        case .expense, .creditCardPurchase: return "arrow.up.right"
        case .internalTransfer, .savingsContribution: return "arrow.left.arrow.right"
        case .creditCardPayment, .installmentPayment: return "creditcard"
        case .loanGiven, .loanReceived, .loanRepayment: return "person.2"
        case .openingBalance: return "flag"
        }
    }

    var tint: Color {
        switch self {
        case .income, .refund: return DS.Palette.income
        case .expense, .creditCardPurchase: return DS.Palette.expense
        case .creditCardPayment, .installmentPayment, .loanReceived: return DS.Palette.liability
        default: return DS.Palette.transfer
        }
    }

    var amountTone: AmountTone {
        switch self {
        case .income, .refund: return .income
        case .expense, .creditCardPurchase: return .expense
        default: return .neutral
        }
    }
}

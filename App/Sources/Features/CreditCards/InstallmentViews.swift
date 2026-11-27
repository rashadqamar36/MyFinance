import SwiftUI
import MyFinanceCore

struct PlanRow: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    let plan: InstallmentPlan
    var body: some View {
        let status = InstallmentPlanStatus(plan: plan, ledger: store.ledger, now: Date(), calendar: .current)
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(plan.title)
                Spacer()
                AmountText(money: status.outstandingPrincipal, tone: .liability)
            }
            HStack {
                Text(String(format: tr("%d of %d paid"), status.paidCount, status.schedule.count))
                if !status.missed.isEmpty { Text(String(format: tr("%d missed"), status.missed.count)).foregroundStyle(DS.Palette.expense) }
                if plan.isClosed { Text(tr("Closed")) }
            }
            .font(.caption).foregroundStyle(DS.Palette.textSecondary)
        }
    }
}

struct InstallmentPlanEditorView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tr) private var tr
    let cardID: UUID
    @State private var title = ""
    @State private var amountText = ""
    @State private var count = 6
    @State private var method: InstallmentInterestMethod = .interestFree
    @State private var rateText = ""
    @State private var feeText = ""
    @State private var firstDue = Calendar.current.date(byAdding: .month, value: 1, to: Date())!
    @State private var recordPurchase = true
    @State private var categoryID: UUID?
    @State private var problem: String?

    var body: some View {
        let preview = makePlan()
        NavigationStack {
            Form {
                Section {
                    TextField(tr("What was bought"), text: $title)
                    TextField(tr("Purchase amount"), text: $amountText)
                    Stepper(value: $count, in: 1...60) { Text("\(tr("Number of installments")): \(count)") }
                    Picker(tr("Interest"), selection: $method) {
                        Text(tr("Interest-free (0%)")).tag(InstallmentInterestMethod.interestFree)
                        Text(tr("Flat rate")).tag(InstallmentInterestMethod.flat)
                        Text(tr("Reducing balance")).tag(InstallmentInterestMethod.reducingBalance)
                    }
                    if method != .interestFree { TextField(tr("Annual interest rate %"), text: $rateText) }
                    TextField(tr("Processing fee"), text: $feeText)
                    DatePicker(tr("First installment due"), selection: $firstDue, displayedComponents: .date)
                }
                Section(footer: Text(tr("The purchase is counted as an expense once, on the card. Installment payments then only reduce what you owe, plus any interest and fees."))) {
                    Toggle(tr("Record the purchase on this card now"), isOn: $recordPurchase)
                    if recordPurchase {
                        Picker(tr("Category"), selection: $categoryID) {
                            Text(tr("Choose")).tag(UUID?.none)
                            ForEach(store.ledger.accounts(ofKinds: [.expenseCategory])) { c in
                                Text(c.isSystem ? tr(c.name) : c.name).tag(UUID?.some(c.id))
                            }
                        }
                    }
                }
                if let preview, let first = preview.schedule(calendar: .current).first {
                    Section(tr("Preview")) {
                        HStack { Text(tr("Monthly installment")); Spacer(); AmountText(money: first.principal + first.interest) }
                        HStack { Text(tr("Total interest")); Spacer(); AmountText(money: preview.totalInterest(calendar: .current)) }
                        HStack { Text(tr("Total cost")); Spacer(); AmountText(money: preview.totalCost(calendar: .current)) }
                    }
                }
                if let problem { Text(problem).foregroundStyle(DS.Palette.expense) }
            }
            .navigationTitle(tr("New installment plan"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(tr("Save")) { save() } }
            }
        }
    }

    private func makePlan() -> InstallmentPlan? {
        guard let amount = Money(parsing: amountText), amount.isPositive else { return nil }
        return InstallmentPlan(cardAccountID: cardID, title: title.isEmpty ? tr("Installment plan") : title, purchaseAmount: amount,
                               numberOfInstallments: count, annualRatePercent: method == .interestFree ? 0 : (Decimal(string: rateText) ?? 0),
                               method: method, processingFee: Money(parsing: feeText) ?? .zero, firstDueDate: firstDue)
    }

    private func save() {
        guard let plan = makePlan() else { problem = tr("Enter the purchase amount."); return }
        if recordPurchase && categoryID == nil { problem = tr("Choose a category for the purchase."); return }
        do {
            try store.saveInstallmentPlan(plan, recordPurchaseIn: recordPurchase ? categoryID : nil)
            dismiss()
        } catch { problem = error.localizedDescription }
    }
}

struct InstallmentPlanDetailView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    let planID: UUID
    @State private var payDraft: TransactionDraft?
    @State private var chargePercentText = ""
    @State private var fixedChargeText = ""

    var body: some View {
        if let plan = store.installmentPlans.first(where: { $0.id == planID }) {
            let status = InstallmentPlanStatus(plan: plan, ledger: store.ledger, now: Date(), calendar: .current)
            List {
                Section {
                    money("Purchase amount", plan.purchaseAmount)
                    money("Principal paid", status.principalPaid, .income)
                    money("Outstanding", status.outstandingPrincipal, .liability)
                    money("Interest paid", status.interestPaid)
                    money("Fees paid", status.feesPaid)
                    HStack { Text(tr("Installments")).foregroundStyle(DS.Palette.textSecondary); Spacer()
                        Text(String(format: tr("%d of %d paid"), status.paidCount, status.schedule.count)) }
                    if !status.missed.isEmpty {
                        Label(String(format: tr("%d installments are past their due date."), status.missed.count), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(DS.Palette.expense)
                    }
                    if let next = status.next, !plan.isClosed {
                        Button(String(format: tr("Pay installment %d"), next.number)) {
                            payDraft = TransactionDraft(kind: .installmentPayment, amount: next.principal, counterAccountID: plan.cardAccountID,
                                                        interest: next.interest, fees: next.fee,
                                                        interestCategoryID: DefaultChart.interestExpenseID, feeCategoryID: DefaultChart.bankFeesID,
                                                        installmentPlanID: plan.id, description: "\(plan.title) — \(next.number)/\(status.schedule.count)")
                        }
                    }
                }
                Section(tr("Schedule")) {
                    ForEach(status.schedule) { row in
                        HStack {
                            Text("\(row.number)").frame(width: 28, alignment: .leading)
                            VStack(alignment: .leading) {
                                Text(row.dueDate, format: .dateTime.day().month().year())
                                Text("\(tr("Principal")) \(fmt(row.principal)) · \(tr("Interest")) \(fmt(row.interest))\(row.fee.isZero ? "" : " · \(tr("Fees")) \(fmt(row.fee))")")
                                    .font(.caption).foregroundStyle(DS.Palette.textSecondary)
                            }
                            Spacer()
                            AmountText(money: row.total)
                            Image(systemName: row.number <= status.paidCount ? "checkmark.circle.fill" : (status.missed.contains(row) ? "exclamationmark.circle.fill" : "circle"))
                                .foregroundStyle(row.number <= status.paidCount ? DS.Palette.income : (status.missed.contains(row) ? DS.Palette.expense : DS.Palette.textSecondary))
                        }
                    }
                }
                if !status.isComplete {
                    Section(header: Text(tr("Early settlement estimate"))) {
                        TextField(tr("Bank settlement charge %"), text: $chargePercentText)
                        TextField(tr("Fixed bank charge"), text: $fixedChargeText)
                        let quote = EarlySettlementQuote(plan: plan, status: status, chargePercent: Decimal(string: chargePercentText) ?? 0,
                                                         fixedCharge: Money(parsing: fixedChargeText) ?? .zero)
                        money("Outstanding principal", quote.outstandingPrincipal)
                        money("Overdue interest", quote.accruedInterest)
                        money("Overdue fees", quote.unpaidFees)
                        money("Bank settlement charge", quote.bankSettlementCharge)
                        money("Estimated settlement amount", quote.total, .liability)
                        money("Interest you would avoid", quote.interestSaved, .income)
                        ForEach(quote.assumptions, id: \.self) { Text("• " + tr($0)).font(.footnote).foregroundStyle(DS.Palette.textSecondary) }
                    }
                }
                Section {
                    Button(plan.isClosed ? tr("Reopen plan") : tr("Close plan")) {
                        var p = plan; p.isClosed.toggle(); try? store.saveInstallmentPlan(p)
                    }
                }
            }
            .navigationTitle(plan.title)
            .sheet(item: Binding(get: { payDraft.map(PrefillBox.init) }, set: { payDraft = $0?.draft })) { QuickEntryView(prefilled: $0.draft) }
        }
    }

    @Environment(AppSettings.self) private var settings
    private func fmt(_ m: Money) -> String { settings.hidesAmounts ? "••••" : settings.formatter.string(from: m) }

    private func money(_ key: String, _ value: Money, _ tone: AmountTone = .neutral) -> some View {
        HStack { Text(tr(key)).foregroundStyle(DS.Palette.textSecondary); Spacer(); AmountText(money: value, tone: tone) }
    }
}

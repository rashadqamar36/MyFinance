import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import MyFinanceCore

/// Smart Quick Entry (Part 5). Collects a `TransactionDraft`, shows the
/// confirmation screen, and saves only when the user confirms.
struct QuickEntryView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tr) private var tr

    @State private var draft: TransactionDraft
    @State private var expression: String
    @State private var useSplit: Bool
    @State private var tagText: String
    @State private var newPerson = ""
    @State private var pendingFiles: [PendingAttachment] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showFileImporter = false
    @State private var showScanner = false
    @State private var showConfirmation = false
    @State private var problem: String?
    private let isEditing: Bool

    static let editableKinds: [TransactionKind] = [.expense, .income, .internalTransfer, .creditCardPayment, .refund,
                                                   .loanGiven, .loanReceived, .loanRepayment, .savingsContribution, .installmentPayment]

    init(kind: TransactionKind) {
        _draft = State(initialValue: TransactionDraft(kind: kind, date: Date()))
        _expression = State(initialValue: "")
        _useSplit = State(initialValue: false)
        _tagText = State(initialValue: "")
        isEditing = false
    }

    init(editing existing: TransactionDraft) {
        var d = existing
        if d.kind == .creditCardPurchase { d.kind = .expense } // the form treats a card as just another "pay from" account
        _draft = State(initialValue: d)
        _expression = State(initialValue: Self.plain(existing.amount))
        _useSplit = State(initialValue: !existing.splits.isEmpty)
        _tagText = State(initialValue: existing.tags.joined(separator: ", "))
        isEditing = true
    }

    /// A new transaction with some fields already filled in (e.g. "Pay card", "Pay installment").
    init(prefilled draft: TransactionDraft) {
        _draft = State(initialValue: draft)
        _expression = State(initialValue: draft.amount.isZero ? "" : Self.plain(draft.amount))
        _useSplit = State(initialValue: false)
        _tagText = State(initialValue: "")
        isEditing = false
    }

    init(action: QuickAddAction) {
        switch action {
        case .income: self.init(kind: .income)
        case .expense: self.init(kind: .expense)
        case .transfer: self.init(kind: .internalTransfer)
        case .cardPayment: self.init(kind: .creditCardPayment)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                if !isEditing {
                    Picker(tr("Type"), selection: $draft.kind) {
                        ForEach(Self.editableKinds, id: \.self) { Text(tr($0.titleKey)).tag($0) }
                    }
                    .accessibilityIdentifier("typePicker")
                }

                Section(tr(draft.allowsInterest ? "Principal" : "Amount")) {
                    AmountEntry(expression: $expression)
                        .onChange(of: expression) { _, new in draft.amount = (try? Calculator.evaluate(new)) ?? .zero }
                }

                accountSection

                if draft.needsCategory { categorySection }
                if draft.allowsInterest { interestSection }

                Section(tr("Date and time")) {
                    DatePicker(tr("Date"), selection: $draft.date, displayedComponents: .date)
                    DatePicker(tr("Time"), selection: $draft.date, displayedComponents: .hourAndMinute)
                }

                Section(tr("Details")) {
                    TextField(tr("Description"), text: $draft.description).accessibilityIdentifier("descriptionField")
                    let completions = EntryAssistant(ledger: store.ledger).descriptionCompletions(for: draft.description)
                    if !completions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack { ForEach(completions, id: \.self) { c in Chip(text: c) { draft.description = c } } }
                        }
                    }
                    TextField(tr("Payment method"), text: Binding(get: { draft.paymentMethod ?? "" }, set: { draft.paymentMethod = $0.isEmpty ? nil : $0 }))
                    TextField(tr("Tags, separated by commas"), text: $tagText)
                    TextField(tr("Notes"), text: $draft.notes, axis: .vertical).lineLimit(1...4)
                }

                attachmentsSection

                if let problem {
                    Text(problem).foregroundStyle(DS.Palette.expense).accessibilityIdentifier("entryProblem")
                }
            }
            .navigationTitle(tr(isEditing ? "Edit Transaction" : draft.kind.titleKey))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Review")) { review() }.accessibilityIdentifier("reviewButton")
                }
            }
            .onChange(of: draft.kind) { old, new in if old != new { resetForKind() } }
            .sheet(isPresented: $showConfirmation) {
                ConfirmationView(confirmation: TransactionConfirmation(draft: prepared(), ledger: store.ledger),
                                 attachmentCount: pendingFiles.count, onEdit: { showConfirmation = false }, onConfirm: save)
                    .presentationDetents([.medium, .large])
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) { result in
                if case let .success(urls) = result { for url in urls { importFile(url) } }
            }
            .onChange(of: photoItems) { _, items in
                Task {
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self) {
                            pendingFiles.append(PendingAttachment(data: data, type: item.supportedContentTypes.first ?? .jpeg, name: "Photo"))
                        }
                    }
                    photoItems = []
                }
            }
            #if os(iOS)
            .sheet(isPresented: $showScanner) {
                DocumentScanner { images in
                    for image in images {
                        if let data = image.jpegData(compressionQuality: 0.8) {
                            pendingFiles.append(PendingAttachment(data: data, type: .jpeg, name: "Scan"))
                        }
                    }
                }
                .ignoresSafeArea()
            }
            #endif
        }
    }

    // MARK: Sections

    @ViewBuilder private var accountSection: some View {
        let ledger = store.ledger
        let assistant = EntryAssistant(ledger: ledger)
        Section(tr(primaryAccountLabel)) {
            let choices = ledger.accounts(ofKinds: primaryKinds)
            if choices.isEmpty {
                Text(tr("Add an account first in the Accounts tab.")).foregroundStyle(DS.Palette.textSecondary)
            }
            let recent = assistant.recentAccounts().filter { id in choices.contains { $0.id == id } }
            if !recent.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(recent, id: \.self) { id in
                        Chip(text: ledger.accounts[id]?.name ?? "", selected: draft.accountID == id) { draft.accountID = id }
                    } }
                }
            }
            accountPicker(tr("Account"), choices, $draft.accountID)
            if let id = draft.accountID {
                HStack { Text(tr("Balance")).foregroundStyle(DS.Palette.textSecondary); Spacer(); AmountText(money: ledger.balance(of: id)) }
            }
        }
        if draft.needsCounterAccount {
            Section(tr(counterAccountLabel)) {
                let choices = ledger.accounts(ofKinds: counterKinds).filter { $0.id != draft.accountID }
                accountPicker(tr(counterAccountLabel), choices, $draft.counterAccountID)
                if counterKinds.contains(.loanReceivable) || counterKinds.contains(.loanPayable) {
                    HStack {
                        TextField(tr("New person's name"), text: $newPerson)
                        Button(tr("Add")) { addPerson() }.disabled(newPerson.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
    }

    private func accountPicker(_ title: String, _ choices: [LedgerAccount], _ selection: Binding<UUID?>) -> some View {
        Picker(title, selection: selection) {
            Text(tr("Choose")).tag(UUID?.none)
            ForEach(choices) { Text($0.name).tag(UUID?.some($0.id)) }
        }
    }

    @ViewBuilder private var categorySection: some View {
        let wanted: AccountKind = draft.kind == .income ? .incomeCategory : .expenseCategory
        let categories = store.ledger.accounts(ofKinds: [wanted])
        Section(tr("Category")) {
            let suggestions = EntryAssistant(ledger: store.ledger)
                .suggestedCategories(for: draft.kind, description: draft.description, now: Date())
            if !suggestions.isEmpty && !useSplit {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(suggestions, id: \.self) { id in
                        Chip(text: name(of: id), selected: draft.categoryID == id) { draft.categoryID = id }
                    } }
                }
            }
            Toggle(tr("Split between categories"), isOn: $useSplit)
                .onChange(of: useSplit) { _, on in
                    if on && draft.splits.isEmpty {
                        draft.splits = [CategoryLine(categoryID: draft.categoryID ?? categories.first?.id ?? UUID(), amount: draft.amount)]
                    } else if !on { draft.splits = [] }
                }
            if useSplit {
                ForEach(draft.splits.indices, id: \.self) { i in
                    SplitLineRow(line: $draft.splits[i], categories: categories, nameOf: name(of:))
                }
                .onDelete { draft.splits.remove(atOffsets: $0) }
                Button(tr("Add split line")) {
                    let remaining = draft.amount - draft.splits.map(\.amount).sum()
                    draft.splits.append(CategoryLine(categoryID: categories.first?.id ?? UUID(), amount: remaining.isPositive ? remaining : .zero))
                }
                let difference = draft.amount - draft.splits.map(\.amount).sum()
                if !difference.isZero {
                    HStack { Text(tr("Not yet allocated")); Spacer(); AmountText(money: difference, tone: .expense) }
                }
            } else {
                Picker(tr("Category"), selection: $draft.categoryID) {
                    Text(tr("Choose")).tag(UUID?.none)
                    ForEach(categories.filter { $0.parentID == nil }) { parent in
                        Text(name(of: parent.id)).tag(UUID?.some(parent.id))
                        ForEach(categories.filter { $0.parentID == parent.id }) { child in
                            Text("   " + name(of: child.id)).tag(UUID?.some(child.id))
                        }
                    }
                }
                .accessibilityIdentifier("categoryPicker")
            }
        }
    }

    @ViewBuilder private var interestSection: some View {
        Section(tr("Interest and fees")) {
            MoneyField(title: tr("Interest"), value: $draft.interest)
            if draft.kind == .installmentPayment { MoneyField(title: tr("Processing / late fees"), value: $draft.fees) }
            Text(tr("Interest and fees are recorded as income or expense. The principal only changes what is owed.")).font(.footnote).foregroundStyle(DS.Palette.textSecondary)
        }
    }

    @ViewBuilder private var attachmentsSection: some View {
        Section(tr("Attachments")) {
            ForEach(pendingFiles) { file in
                HStack {
                    Image(systemName: file.type.conforms(to: .pdf) ? "doc.richtext" : "photo")
                    Text(file.name)
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: Int64(file.data.count), countStyle: .file)).foregroundStyle(DS.Palette.textSecondary)
                }
            }
            .onDelete { pendingFiles.remove(atOffsets: $0) }
            PhotosPicker(selection: $photoItems, matching: .images) { Label(tr("Add photo"), systemImage: "photo.on.rectangle") }
            #if os(iOS)
            if DocumentScanner.isSupported {
                Button { showScanner = true } label: { Label(tr("Scan receipt"), systemImage: "doc.viewfinder") }
            }
            #endif
            Button { showFileImporter = true } label: { Label(tr("Add PDF or file"), systemImage: "paperclip") }
        }
    }

    // MARK: Logic

    private var primaryKinds: Set<AccountKind> {
        switch draft.kind {
        case .expense, .creditCardPurchase, .refund: return [.currentBank, .savingsBank, .cash, .digitalWallet, .otherAsset, .creditCard]
        default: return [.currentBank, .savingsBank, .cash, .digitalWallet, .otherAsset]
        }
    }

    private var counterKinds: Set<AccountKind> {
        switch draft.kind {
        case .internalTransfer: return [.currentBank, .savingsBank, .cash, .digitalWallet, .otherAsset]
        case .savingsContribution: return [.savingsBank, .digitalWallet, .otherAsset]
        case .creditCardPayment: return [.creditCard]
        case .loanGiven: return [.loanReceivable]
        case .loanReceived: return [.loanPayable]
        case .loanRepayment: return [.loanReceivable, .loanPayable]
        case .installmentPayment: return [.creditCard, .loanPayable, .otherLiability]
        default: return []
        }
    }

    private var primaryAccountLabel: String {
        switch draft.kind {
        case .income, .refund, .loanReceived: return "Received into"
        default: return "Paid from"
        }
    }

    private var counterAccountLabel: String {
        switch draft.kind {
        case .internalTransfer, .savingsContribution: return "Transfer to"
        case .creditCardPayment: return "Card being paid"
        case .loanGiven: return "Lent to"
        case .loanReceived: return "Borrowed from"
        case .loanRepayment: return "Person"
        default: return "Paid towards"
        }
    }

    private func name(of id: UUID) -> String {
        guard let a = store.ledger.accounts[id] else { return "" }
        return a.isSystem ? tr(a.name) : a.name // system names are translated, user names never
    }

    private func resetForKind() {
        draft.counterAccountID = nil
        draft.categoryID = nil
        draft.splits = []
        useSplit = false
        if let a = draft.accountID, !primaryKinds.contains(store.ledger.accounts[a]?.kind ?? .cash) { draft.accountID = nil }
        problem = nil
    }

    /// Final touches before validation: tags from text, interest category by direction.
    private func prepared() -> TransactionDraft {
        var d = draft
        d.tags = tagText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if d.kind == .loanRepayment, let party = d.counterAccountID, d.interest.isPositive, d.interestCategoryID == nil {
            d.interestCategoryID = store.ledger.accounts[party]?.kind == .loanReceivable ? DefaultChart.interestIncomeID : DefaultChart.interestExpenseID
        }
        if !useSplit { d.splits = [] }
        return d
    }

    private func review() {
        do {
            _ = try prepared().build(using: store.ledger.factory, refundOriginal: refundOriginal)
            problem = nil
            showConfirmation = true
        } catch {
            problem = message(for: error)
        }
    }

    private var refundOriginal: LedgerTransaction? { draft.refundOf.flatMap { store.ledger.transactions[$0] } }

    private func save() {
        do {
            let tx = try prepared().build(using: store.ledger.factory, refundOriginal: refundOriginal)
            if isEditing { try store.replace(tx) } else { try store.post(tx) }
            let attachments = AttachmentStore(context: store.modelContext)
            for file in pendingFiles {
                try attachments.add(data: file.data, type: file.type, originalName: file.name, to: tx.id)
            }
            showConfirmation = false
            dismiss()
        } catch {
            showConfirmation = false
            problem = message(for: error)
        }
    }

    private func addPerson() {
        // Money borrowed creates a payable; lending (and new people in a repayment) a receivable.
        let kind: AccountKind = draft.kind == .loanReceived ? .loanPayable : .loanReceivable
        let person = LedgerAccount(name: newPerson.trimmingCharacters(in: .whitespaces), kind: kind)
        do {
            try store.addAccount(person, colorHex: "#5B5BD6", iconName: "person.fill", openingBalance: .zero, openingDate: Date())
            draft.counterAccountID = person.id
            newPerson = ""
        } catch { problem = message(for: error) }
    }

    private func importFile(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        pendingFiles.append(PendingAttachment(data: data, type: UTType(filenameExtension: url.pathExtension) ?? .data, name: url.lastPathComponent))
    }

    private func message(for error: Error) -> String {
        switch error {
        case TransactionDraft.DraftError.missingAmount: return tr("Enter an amount.")
        case TransactionDraft.DraftError.missingAccount: return tr("Choose an account.")
        case TransactionDraft.DraftError.missingCounterAccount: return tr("Choose the second account.")
        case TransactionDraft.DraftError.missingCategory: return tr("Choose a category.")
        case TransactionDraft.DraftError.splitMismatch: return tr("The split lines must add up to the total amount.")
        case LedgerError.sameAccount: return tr("Choose two different accounts.")
        case LedgerError.archivedAccount: return tr("This account is archived. Restore it to add transactions.")
        case LedgerError.refundExceedsOriginal: return tr("A refund cannot be larger than the original expense.")
        case let e as LocalizedError where e.errorDescription != nil: return e.errorDescription!
        default: return tr("This transaction could not be saved.")
        }
    }

    static func plain(_ money: Money) -> String {
        let p = money.paisa
        return p % 100 == 0 ? "\(p / 100)" : "\(p / 100).\(String(format: "%02d", abs(p % 100)))"
    }
}

struct PendingAttachment: Identifiable {
    let id = UUID()
    var data: Data
    var type: UTType
    var name: String
}

/// Amount display with the built-in calculator keypad.
struct AmountEntry: View {
    @Binding var expression: String
    @Environment(AppSettings.self) private var settings
    @Environment(\.tr) private var tr

    private let keys: [[String]] = [["7", "8", "9", "÷"], ["4", "5", "6", "×"], ["1", "2", "3", "−"], [".", "0", "%", "+"]]

    var body: some View {
        let result = try? Calculator.evaluate(expression)
        VStack(alignment: .trailing, spacing: DS.Spacing.s) {
            Text(expression.isEmpty ? "0" : expression)
                .font(.title3.monospacedDigit())
                .foregroundStyle(DS.Palette.textSecondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityIdentifier("amountExpression")
            Text(settings.formatter.string(from: result ?? .zero, style: .standard))
                .font(.largeTitle.bold().monospacedDigit())
                .frame(maxWidth: .infinity, alignment: .trailing)
            Grid(horizontalSpacing: DS.Spacing.s, verticalSpacing: DS.Spacing.s) {
                ForEach(keys, id: \.self) { row in
                    GridRow { ForEach(row, id: \.self) { k in key(k) } }
                }
                GridRow {
                    key("C").gridCellColumns(2)
                    key("⌫")
                    key("=")
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .padding(.vertical, DS.Spacing.s)
    }

    private func key(_ k: String) -> some View {
        Button {
            switch k {
            case "C": expression = ""
            case "⌫": if !expression.isEmpty { expression.removeLast() }
            case "=": if let r = try? Calculator.evaluate(expression) { expression = QuickEntryView.plain(r) }
            default: expression.append(k)
            }
        } label: {
            Text(k).font(.title3.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                .background(["÷", "×", "−", "+", "%", "="].contains(k) ? DS.Palette.brand.opacity(0.12) : DS.Palette.surfaceRaised,
                            in: RoundedRectangle(cornerRadius: DS.Radius.small))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("key\(k)")
    }
}

/// A plain amount field used for interest and fees.
struct MoneyField: View {
    let title: String
    @Binding var value: Money
    @State private var text = ""
    var body: some View {
        HStack {
            Text(title)
            TextField("0", text: $text)
                .multilineTextAlignment(.trailing)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .onChange(of: text) { _, t in value = Money(parsing: t) ?? .zero }
                .onAppear { if !value.isZero { text = QuickEntryView.plain(value) } }
        }
    }
}

struct SplitLineRow: View {
    @Binding var line: CategoryLine
    let categories: [LedgerAccount]
    let nameOf: (UUID) -> String
    var body: some View {
        HStack {
            Picker("", selection: $line.categoryID) {
                ForEach(categories) { Text(nameOf($0.id)).tag($0.id) }
            }
            .labelsHidden()
            MoneyField(title: "", value: $line.amount)
        }
    }
}

struct Chip: View {
    let text: String
    var selected = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(text).font(.subheadline)
                .padding(.horizontal, DS.Spacing.m).padding(.vertical, DS.Spacing.xs)
                .background(selected ? DS.Palette.brand : DS.Palette.brand.opacity(0.1), in: Capsule())
                .foregroundStyle(selected ? Color.white : DS.Palette.brand)
        }
        .buttonStyle(.plain)
    }
}

/// The confirmation screen shown before every save (Part 5).
struct ConfirmationView: View {
    @Environment(\.tr) private var tr
    let confirmation: TransactionConfirmation
    let attachmentCount: Int
    let onEdit: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        NavigationStack {
            List {
                row("Type", Text(tr(confirmation.kind.titleKey)))
                row("Amount", AmountText(money: confirmation.amount, tone: confirmation.kind.amountTone, font: .title3.bold().monospacedDigit()))
                if confirmation.interest.isPositive { row("Interest", AmountText(money: confirmation.interest)) }
                if confirmation.fees.isPositive { row("Fees", AmountText(money: confirmation.fees)) }
                if confirmation.interest.isPositive || confirmation.fees.isPositive { row("Total", AmountText(money: confirmation.total)) }
                if !confirmation.categoryNames.isEmpty { row("Category", Text(confirmation.categoryNames.map { tr($0) }.joined(separator: ", "))) }
                row("Account", Text(confirmation.accountName))
                if let counter = confirmation.counterAccountName { row("To", Text(counter)) }
                row("Date and time", Text(confirmation.date, format: .dateTime.day().month().year().hour().minute()))
                if !confirmation.description.isEmpty { row("Description", Text(confirmation.description)) }
                if attachmentCount > 0 { row("Attachments", Text("\(attachmentCount)")) }
            }
            .navigationTitle(tr("Confirm Transaction"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Edit"), action: onEdit) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Confirm and Save"), action: onConfirm).bold().accessibilityIdentifier("confirmSaveButton")
                }
            }
        }
    }

    private func row<V: View>(_ key: String, _ value: V) -> some View {
        HStack { Text(tr(key)).foregroundStyle(DS.Palette.textSecondary); Spacer(); value }
    }
}

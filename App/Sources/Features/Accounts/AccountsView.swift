import SwiftUI
import MyFinanceCore

/// Account management (Part 6): live balances, add, view details, archive.
struct AccountsView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    @State private var showEditor = false
    @State private var showArchived = false

    private let sections: [(key: String, kinds: Set<AccountKind>)] = [
        ("Bank Accounts", [.currentBank, .savingsBank]),
        ("Cash & Wallets", [.cash, .digitalWallet, .otherAsset]),
        ("Credit Cards", [.creditCard]),
        ("Money Lent", [.loanReceivable]),
        ("Money Borrowed", [.loanPayable]),
    ]

    var body: some View {
        let ledger = store.ledger
        let hasAny = sections.contains { !ledger.accounts(ofKinds: $0.kinds, includeArchived: showArchived).isEmpty }
        Group {
            if !hasAny {
                EmptyStateView(systemImage: "building.columns", titleKey: "No accounts yet",
                               messageKey: "Accounts you add will appear here with their balances.")
            } else {
                List {
                    ForEach(sections, id: \.key) { section in
                        let accounts = ledger.accounts(ofKinds: section.kinds, includeArchived: showArchived)
                        if !accounts.isEmpty {
                            Section(tr(section.key)) {
                                ForEach(accounts) { account in
                                    NavigationLink(value: AccountRoute(id: account.id)) { AccountRow(account: account) }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(tr("Accounts"))
        .navigationDestination(for: AccountRoute.self) { AccountDetailView(accountID: $0.id) }
        .toolbar {
            ToolbarItem { Toggle(tr("Show archived"), isOn: $showArchived) }
            ToolbarItem(placement: .primaryAction) {
                Button { showEditor = true } label: { Label(tr("Add Account"), systemImage: "plus") }
                    .accessibilityIdentifier("addAccountButton")
            }
        }
        .sheet(isPresented: $showEditor) { AccountEditorView(accountID: nil) }
    }
}

struct AccountRoute: Hashable { let id: UUID }

struct AccountRow: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    let account: LedgerAccount
    var body: some View {
        let details = store.details(of: account.id)
        HStack(spacing: DS.Spacing.m) {
            Image(systemName: details?.iconName ?? account.kind.defaultIcon)
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Color(hexString: details?.colorHex ?? "#1E4FD8"), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading) {
                Text(account.name)
                if let bank = details?.bankName, !bank.isEmpty { Text(bank).font(.caption).foregroundStyle(DS.Palette.textSecondary) }
            }
            if account.isArchived { Text(tr("Archived")).font(.caption2).padding(4).background(DS.Palette.separator, in: Capsule()) }
            Spacer()
            AmountText(money: store.ledger.balance(of: account.id), tone: account.accountClass == .liability ? .liability : .signed)
        }
    }
}

/// Add or edit an account. The opening balance is only entered when adding,
/// and is recorded against Opening Balance, never as income.
struct AccountEditorView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tr) private var tr
    let accountID: UUID?
    @State private var name = ""
    @State private var bankName = ""
    @State private var details = ""
    @State private var kind: AccountKind = .currentBank
    @State private var opening = ""
    @State private var openingDate = Date()
    @State private var colorHex = "#1E4FD8"
    @State private var iconName = "building.columns.fill"
    @State private var problem: String?

    static let kinds: [AccountKind] = [.currentBank, .savingsBank, .cash, .digitalWallet, .otherAsset, .creditCard]
    static let colors = ["#1E4FD8", "#0F8A5F", "#C43D3D", "#B35C00", "#7C3AED", "#0E7490", "#BE185D", "#334155"]
    static let icons = ["building.columns.fill", "banknote.fill", "iphone.gen3", "creditcard.fill", "wallet.pass.fill", "briefcase.fill", "house.fill", "star.fill"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(tr("Account name"), text: $name).accessibilityIdentifier("accountNameField")
                    if accountID == nil {
                        Picker(tr("Type"), selection: $kind) { ForEach(Self.kinds, id: \.self) { Text(tr($0.titleKey)).tag($0) } }
                            .onChange(of: kind) { _, k in iconName = k.defaultIcon }
                    }
                    if kind != .cash { TextField(tr("Bank name"), text: $bankName) }
                    TextField(tr("Account description"), text: $details, axis: .vertical)
                }
                if accountID == nil {
                    Section(footer: Text(tr("Opening balances are not counted as income."))) {
                        TextField(tr(kind == .creditCard ? "Amount currently owed" : "Opening balance"), text: $opening)
                            #if os(iOS)
                            .keyboardType(.numbersAndPunctuation)
                            #endif
                            .accessibilityIdentifier("openingBalanceField")
                        DatePicker(tr("As of"), selection: $openingDate, displayedComponents: .date)
                    }
                }
                Section(tr("Appearance")) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(Self.colors, id: \.self) { hex in
                                Circle().fill(Color(hexString: hex)).frame(width: 30, height: 30)
                                    .overlay(Circle().stroke(Color.primary, lineWidth: colorHex == hex ? 2 : 0))
                                    .onTapGesture { colorHex = hex }
                            }
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack {
                            ForEach(Self.icons, id: \.self) { icon in
                                Image(systemName: icon).frame(width: 36, height: 36)
                                    .background(iconName == icon ? DS.Palette.brand.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    .onTapGesture { iconName = icon }
                            }
                        }
                    }
                }
                if let problem { Text(problem).foregroundStyle(DS.Palette.expense) }
            }
            .navigationTitle(tr(accountID == nil ? "Add Account" : "Edit Account"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save")) { save() }
                        .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                        .accessibilityIdentifier("saveAccountButton")
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard let accountID, let d = store.details(of: accountID), let a = store.ledger.accounts[accountID] else { return }
        name = d.name; bankName = d.bankName; details = d.details; colorHex = d.colorHex; iconName = d.iconName; kind = a.kind
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        do {
            if let accountID {
                try store.updateAccount(accountID, details: .init(name: trimmed, bankName: bankName, details: details,
                                                                  colorHex: colorHex, iconName: iconName, createdAt: Date()))
            } else {
                let amount: Money
                if opening.trimmingCharacters(in: .whitespaces).isEmpty { amount = .zero }
                else if let parsed = Money(parsing: opening) { amount = parsed }
                else { problem = tr("Enter the amount as a number, for example 25,000."); return }
                try store.addAccount(LedgerAccount(name: trimmed, kind: kind), bankName: bankName, details: details,
                                     colorHex: colorHex, iconName: iconName, openingBalance: amount,
                                     openingDate: Calendar.current.startOfDay(for: openingDate))
            }
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

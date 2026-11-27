import SwiftUI
import UserNotifications
import MyFinanceCore

/// The 12-step first-use setup (Part 28). Only the PIN is required. Every record
/// created here is one the user typed; nothing is invented.
struct SetupWizardView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.tr) private var tr
    @State private var error: String?

    var body: some View {
        let wizard = settings.wizard
        NavigationStack {
            VStack(alignment: .leading, spacing: DS.Spacing.l) {
                ProgressView(value: Double(wizard.position.index), total: Double(wizard.position.total))
                Text(String(format: tr("Step %d of %d"), wizard.position.index, wizard.position.total))
                    .font(.caption).foregroundStyle(DS.Palette.textSecondary)
                ScrollView { stepView(wizard.current).frame(maxWidth: .infinity, alignment: .leading) }
                if let error { Text(error).font(.footnote).foregroundStyle(DS.Palette.expense) }
            }
            .padding(DS.Spacing.l)
            .navigationTitle(tr(wizard.current.titleKey))
            .toolbar {
                if wizard.position.index > 1 {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("Back")) { settings.wizard.back() } }
                }
                if !wizard.current.isRequired {
                    ToolbarItem(placement: .primaryAction) {
                        Button(tr("Skip")) { try? settings.wizard.skip(); finishIfDone() }
                            .accessibilityIdentifier("skipStep")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func stepView(_ step: SetupStep) -> some View {
        switch step {
        case .createPIN: CreatePINStep(onDone: next)
        case .enableFaceID: FaceIDStep(onDone: next)
        case .profile: ProfileStep(onDone: next)
        case .financialPreferences: PreferencesStep(onDone: next)
        case .bankAccounts: AddAccountStep(kinds: [.currentBank, .savingsBank, .digitalWallet], askOpening: false, onDone: next)
        case .openingBalances: OpeningBalancesStep(onDone: next)
        case .cashBalance: AddAccountStep(kinds: [.cash], askOpening: true, onDone: next)
        case .creditCards: AddAccountStep(kinds: [.creditCard], askOpening: true, onDone: next)
        case .categories: CategoriesStep(onDone: next)
        case .monthlyBudgets:
            InfoStep(messageKey: "Budgets are set up in the Budgets section, which arrives in development phase 5. Skip this step for now; you can set budgets later.")
        case .notifications: NotificationsStep(onDone: next)
        case .dashboard: DashboardStep(onDone: next)
        }
    }

    private func next() {
        settings.wizard.complete()
        finishIfDone()
    }

    private func finishIfDone() {
        if settings.wizard.isFinished { settings.hasCompletedOnboarding = true }
    }
}

// MARK: - Steps

private struct CreatePINStep: View {
    @Environment(AppLockController.self) private var lock
    @Environment(\.tr) private var tr
    let onDone: () -> Void
    @State private var pin = ""
    @State private var confirm = ""
    @State private var problem: String?
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            Text(tr("Choose a 4 to 6 digit PIN. It protects your financial records and is stored only as a salted hash on this device.")).foregroundStyle(DS.Palette.textSecondary)
            SecureField(tr("PIN"), text: $pin).pinField().accessibilityIdentifier("pinField")
            SecureField(tr("Confirm PIN"), text: $confirm).pinField().accessibilityIdentifier("pinConfirmField")
            if let problem { Text(problem).foregroundStyle(DS.Palette.expense).font(.footnote) }
            Button(saving ? tr("Saving…") : tr("Continue")) {
                saving = true
                Task {
                    do { try await lock.setPIN(pin, confirmation: confirm); onDone() }
                    catch let p as PINRules.Problem { problem = message(p) }
                    catch { problem = error.localizedDescription }
                    saving = false
                }
            }
            .buttonStyle(PrimaryButtonStyle()).disabled(saving)
            .accessibilityIdentifier("createPINButton")
        }
    }

    private func message(_ p: PINRules.Problem) -> String {
        switch p {
        case .wrongLength: return tr("The PIN must be 4 to 6 digits.")
        case .notDigits: return tr("Use digits 0 to 9 only.")
        case .tooSimple: return tr("This PIN is too easy to guess. Avoid repeated or sequential digits.")
        case .mismatch: return tr("The two PINs do not match.")
        }
    }
}

private extension View {
    func pinField() -> some View {
        self
            #if os(iOS)
            .keyboardType(.numberPad)
            #endif
            .textContentType(.oneTimeCode)
            .font(.title2.monospacedDigit())
            .padding(DS.Spacing.m)
            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.small))
    }
}

private struct FaceIDStep: View {
    @Environment(AppLockController.self) private var lock
    @Environment(\.tr) private var tr
    let onDone: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            Text(tr("Unlock MyFinance with Face ID or Touch ID. Your PIN always works as a fallback.")).foregroundStyle(DS.Palette.textSecondary)
            if lock.biometryType == .none {
                Text(tr("Biometric unlock is not available on this device.")).font(.footnote)
            } else {
                Button(tr("Enable")) {
                    Task {
                        // Confirm it works before turning it on.
                        if await lock.confirmIdentity(reason: tr("Enable biometric unlock")) {
                            lock.biometricsEnabled = true
                            onDone()
                        }
                    }
                }.buttonStyle(PrimaryButtonStyle())
            }
        }
    }
}

private struct ProfileStep: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.tr) private var tr
    let onDone: () -> Void
    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            TextField(tr("Your name"), text: $settings.profileName)
                .padding(DS.Spacing.m)
                .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.small))
            Picker(tr("Language"), selection: $settings.language) {
                Text("English").tag(DisplayLanguage.english)
                Text("اردو").tag(DisplayLanguage.urdu)
            }.pickerStyle(.segmented)
            Button(tr("Continue"), action: onDone).buttonStyle(PrimaryButtonStyle())
        }
    }
}

private struct PreferencesStep: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.tr) private var tr
    let onDone: () -> Void
    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            Picker(tr("Digit grouping"), selection: $settings.amountFormat.grouping) {
                Text("1,00,000").tag(DigitGrouping.pakistani)
                Text("100,000").tag(DigitGrouping.international)
            }.pickerStyle(.segmented)
            Stepper(value: $settings.amountFormat.decimalPlaces, in: 0...2) {
                Text("\(tr("Decimal places")): \(settings.amountFormat.decimalPlaces)")
            }
            Picker(tr("Theme"), selection: $settings.theme) {
                Text(tr("Automatic")).tag(ThemePreference.system)
                Text(tr("Light")).tag(ThemePreference.light)
                Text(tr("Dark")).tag(ThemePreference.dark)
            }.pickerStyle(.segmented)
            Picker(tr("Financial year starts in"), selection: $settings.financialYear.startMonth) {
                ForEach(1...12, id: \.self) { m in Text(Calendar(identifier: .gregorian).monthSymbols[m - 1]).tag(m) }
            }
            HStack { Text(tr("Preview")); Spacer(); AmountText(money: Money(rupees: 150_000), tone: .neutral) }
            Button(tr("Continue"), action: onDone).buttonStyle(PrimaryButtonStyle())
        }
    }
}

/// Adds real accounts the user types in. Used for banks, cash and cards.
private struct AddAccountStep: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    let kinds: [AccountKind]
    let askOpening: Bool
    let onDone: () -> Void
    @State private var name = ""
    @State private var bankName = ""
    @State private var kind: AccountKind?
    @State private var opening = ""
    @State private var problem: String?

    var body: some View {
        let selected = kind ?? kinds[0]
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            let existing = store.ledger.accounts(ofKinds: Set(kinds))
            ForEach(existing) { a in
                HStack { Text(a.name); Spacer(); AmountText(money: store.ledger.balance(of: a.id), tone: a.kind == .creditCard ? .liability : .signed) }
                    .card()
            }
            if kinds.count > 1 {
                Picker(tr("Type"), selection: Binding(get: { selected }, set: { kind = $0 })) {
                    ForEach(kinds, id: \.self) { Text(tr($0.titleKey)).tag($0) }
                }
            }
            field(tr(selected == .cash ? "Name, e.g. Wallet cash" : "Account name"), $name)
            if selected != .cash { field(tr("Bank name"), $bankName) }
            if askOpening {
                field(tr(selected == .creditCard ? "Amount currently owed" : "Current balance"), $opening)
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(DS.Palette.expense) }
            Button(tr("Add")) { add(selected) }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            if !existing.isEmpty {
                Button(tr("Continue"), action: onDone).frame(maxWidth: .infinity)
            }
        }
    }

    private func field(_ placeholder: String, _ text: Binding<String>) -> some View {
        TextField(placeholder, text: text)
            .padding(DS.Spacing.m)
            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.small))
    }

    private func add(_ kind: AccountKind) {
        let amount: Money
        if opening.trimmingCharacters(in: .whitespaces).isEmpty {
            amount = .zero
        } else if let parsed = Money(parsing: opening) {
            amount = parsed
        } else {
            problem = tr("Enter the amount as a number, for example 25,000.")
            return
        }
        do {
            try store.addAccount(LedgerAccount(name: name.trimmingCharacters(in: .whitespaces), kind: kind), bankName: bankName,
                                 colorHex: kind == .creditCard ? "#7C3AED" : "#1E4FD8", iconName: kind.defaultIcon,
                                 openingBalance: amount, openingDate: Date())
            name = ""; bankName = ""; opening = ""; problem = nil
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// Opening balances for the bank accounts added in the previous step.
/// They are recorded against Opening Balance, never as income.
private struct OpeningBalancesStep: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    let onDone: () -> Void
    @State private var inputs: [UUID: String] = [:]
    @State private var problem: String?

    var body: some View {
        let accounts = store.ledger.accounts(ofKinds: [.currentBank, .savingsBank, .digitalWallet])
            .filter { a in !store.ledger.history(of: a.id).contains { $0.kind == .openingBalance } }
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            Text(tr("Enter what each account holds today. Opening balances are not counted as income.")).foregroundStyle(DS.Palette.textSecondary)
            if accounts.isEmpty { Text(tr("All accounts have an opening balance.")).font(.footnote) }
            ForEach(accounts) { a in
                HStack {
                    Text(a.name)
                    TextField("0", text: Binding(get: { inputs[a.id] ?? "" }, set: { inputs[a.id] = $0 }))
                        .multilineTextAlignment(.trailing)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                }.card()
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(DS.Palette.expense) }
            Button(tr("Save and continue")) { save(accounts) }.buttonStyle(PrimaryButtonStyle())
        }
    }

    private func save(_ accounts: [LedgerAccount]) {
        do {
            for a in accounts {
                let text = (inputs[a.id] ?? "").trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { continue }
                guard let amount = Money(parsing: text) else {
                    problem = tr("Enter the amount as a number, for example 25,000."); return
                }
                guard !amount.isZero else { continue }
                let tx = try store.ledger.factory.openingBalance(TransactionDetails(date: Date(), description: "Opening balance"),
                                                                 account: a.id, amount: amount,
                                                                 equityAccountID: DefaultChart.openingBalanceEquityID)
                try store.post(tx)
            }
            onDone()
        } catch {
            problem = error.localizedDescription
        }
    }
}

private struct CategoriesStep: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.tr) private var tr
    let onDone: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            Text(tr("Turn off categories you will not use. You can add your own categories later.")).foregroundStyle(DS.Palette.textSecondary)
            ForEach(store.ledger.accounts(ofKinds: [.incomeCategory, .expenseCategory], includeArchived: true)) { c in
                Toggle(c.isSystem ? tr(c.name) : c.name, isOn: Binding(get: { !c.isArchived },
                                                 set: { try? store.setArchived(!$0, accountID: c.id) }))
            }
            Button(tr("Continue"), action: onDone).buttonStyle(PrimaryButtonStyle())
        }
    }
}

private struct NotificationsStep: View {
    @Environment(\.tr) private var tr
    let onDone: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            Text(tr("MyFinance can remind you about card due dates, loan installments and recurring payments. Choose which reminders you want in Settings."))
                .foregroundStyle(DS.Palette.textSecondary)
            Button(tr("Allow notifications")) {
                Task {
                    _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
                    onDone()
                }
            }.buttonStyle(PrimaryButtonStyle())
        }
    }
}

private struct DashboardStep: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.tr) private var tr
    let onDone: () -> Void
    var body: some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: DS.Spacing.m) {
            Picker(tr("Default dashboard period"), selection: $settings.dashboardPeriod) {
                ForEach(PeriodPreset.dashboardChoices, id: \.self) { Text(tr($0.titleKey)).tag($0) }
            }
            Toggle(tr("Hide balances and amounts"), isOn: $settings.hidesAmounts)
            Text(tr("More dashboard customization arrives in development phase 6.")).font(.footnote).foregroundStyle(DS.Palette.textSecondary)
            Button(tr("Finish"), action: onDone).buttonStyle(PrimaryButtonStyle())
        }
    }
}

private struct InfoStep: View {
    @Environment(\.tr) private var tr
    let messageKey: String
    var body: some View { Text(tr(messageKey)).foregroundStyle(DS.Palette.textSecondary) }
}

extension AccountKind {
    var titleKey: String {
        switch self {
        case .currentBank: return "Current Bank Account"
        case .savingsBank: return "Savings Bank Account"
        case .cash: return "Cash in Hand"
        case .digitalWallet: return "Digital Wallet"
        case .otherAsset: return "Other Custom Account"
        case .creditCard: return "Credit Card"
        case .loanReceivable: return "Money Lent"
        case .loanPayable: return "Money Borrowed"
        case .otherLiability: return "Other Liability"
        case .openingBalanceEquity: return "Opening Balance"
        case .incomeCategory: return "Income"
        case .expenseCategory: return "Expense"
        }
    }

    var defaultIcon: String {
        switch self {
        case .currentBank, .savingsBank: return "building.columns.fill"
        case .cash: return "banknote.fill"
        case .digitalWallet: return "iphone.gen3"
        case .creditCard: return "creditcard.fill"
        default: return "circle.fill"
        }
    }
}

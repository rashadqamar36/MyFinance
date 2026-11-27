import SwiftUI
import MyFinanceCore

/// Phase 1 settings: language, theme, number formatting and financial year.
/// Notifications, iCloud and backup sections are added in their phases.
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(AppLockController.self) private var lock
    @Environment(\.tr) private var tr
    @State private var showChangePIN = false

    private let months = Calendar(identifier: .gregorian).monthSymbols

    var body: some View {
        @Bindable var settings = settings
        Form {
            Section(tr("Language")) {
                Picker(tr("Language"), selection: $settings.language) {
                    Text("English").tag(DisplayLanguage.english)
                    Text("اردو").tag(DisplayLanguage.urdu)
                }
                .accessibilityIdentifier("languagePicker")
            }

            Section(tr("Theme")) {
                Picker(tr("Theme"), selection: $settings.theme) {
                    Text(tr("Automatic")).tag(ThemePreference.system)
                    Text(tr("Light")).tag(ThemePreference.light)
                    Text(tr("Dark")).tag(ThemePreference.dark)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("themePicker")
            }

            Section(tr("Number Formatting")) {
                Picker(tr("Digit grouping"), selection: $settings.amountFormat.grouping) {
                    Text("1,00,000").tag(DigitGrouping.pakistani)
                    Text("100,000").tag(DigitGrouping.international)
                }
                Picker(tr("Amount style"), selection: $settings.amountFormat.style) {
                    Text(tr("Standard")).tag(AmountStyle.standard)
                    Text(tr("Compact")).tag(AmountStyle.compact)
                }
                Stepper(value: $settings.amountFormat.decimalPlaces, in: 0...2) {
                    HStack { Text(tr("Decimal places")); Spacer(); Text("\(settings.amountFormat.decimalPlaces)") }
                }
                HStack {
                    Text(tr("Preview"))
                    Spacer()
                    AmountText(money: Money(parsing: "150000.75")!, tone: .neutral)
                }
            }

            Section(tr("Financial Year")) {
                Picker(tr("Starts in"), selection: $settings.financialYear.startMonth) {
                    ForEach(1...12, id: \.self) { m in Text(months[m - 1]).tag(m) }
                }
                Stepper(value: $settings.financialYear.startDay, in: 1...28) {
                    HStack { Text(tr("Start day")); Spacer(); Text("\(settings.financialYear.startDay)") }
                }
                Text(settings.financialYear.label(containing: Date(), calendar: .current))
                    .foregroundStyle(DS.Palette.textSecondary)
            }

            Section(tr("Security")) {
                @Bindable var lock = lock
                if lock.biometryType != .none {
                    Toggle(tr("Face ID"), isOn: Binding(get: { lock.biometricsEnabled }, set: { newValue in
                        Task {
                            // Turning biometrics on or off requires proving identity first.
                            if await lock.confirmIdentity(reason: tr("Change biometric unlock")) { lock.biometricsEnabled = newValue }
                        }
                    }))
                }
                Picker(tr("Auto-Lock"), selection: $lock.policy.autoLock) {
                    Text(tr("Immediately")).tag(AutoLockDuration.immediately)
                    Text(tr("After 30 seconds")).tag(AutoLockDuration.seconds30)
                    Text(tr("After 1 minute")).tag(AutoLockDuration.minute1)
                    Text(tr("After 5 minutes")).tag(AutoLockDuration.minutes5)
                    Text(tr("After 15 minutes")).tag(AutoLockDuration.minutes15)
                }
                Button(tr("Change PIN")) {
                    Task { if await lock.confirmIdentity(reason: tr("Change PIN")) { showChangePIN = true } }
                }
                Button(tr("Lock Now")) { lock.lock() }
            }

            Section(tr("Privacy Mode")) {
                Toggle(tr("Hide balances and amounts"), isOn: $settings.hidesAmounts)
                Toggle(tr("Hide app in the app switcher"), isOn: $settings.privacy.blurInAppSwitcher)
                Stepper(value: $settings.privacy.revealSeconds, in: 1...60) {
                    HStack { Text(tr("Tap to reveal for")); Spacer(); Text("\(settings.privacy.revealSeconds) s") }
                }
                Text(tr("iOS does not allow apps to block screenshots. MyFinance hides your data in the app switcher and when amounts are hidden.")).font(.footnote).foregroundStyle(DS.Palette.textSecondary)
            }

            Section(tr("About MyFinance")) {
                LabeledContent(tr("Version"), value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                Text(tr("Your Money. Your Control."))
            }
        }
        .navigationTitle(tr("Settings"))
        .sheet(isPresented: $showChangePIN) { ChangePINSheet() }
    }
}

private struct ChangePINSheet: View {
    @Environment(AppLockController.self) private var lock
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tr) private var tr
    @State private var pin = ""
    @State private var confirm = ""
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                SecureField(tr("New PIN"), text: $pin)
                SecureField(tr("Confirm PIN"), text: $confirm)
                if let problem { Text(problem).foregroundStyle(DS.Palette.expense) }
            }
            .navigationTitle(tr("Change PIN"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(tr("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("Save")) {
                        Task {
                            do { try await lock.setPIN(pin, confirmation: confirm); dismiss() }
                            catch { problem = tr("Choose a 4 to 6 digit PIN that is not repeated or sequential, and type it twice.") }
                        }
                    }
                }
            }
        }
    }
}

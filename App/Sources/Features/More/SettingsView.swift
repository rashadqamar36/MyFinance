import SwiftUI
import MyFinanceCore

/// Phase 1 settings: language, theme, number formatting and financial year.
/// Security, notifications, iCloud and backup sections are added in their phases.
struct SettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.tr) private var tr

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

            Section(tr("Privacy Mode")) {
                Toggle(tr("Hide balances and amounts"), isOn: $settings.hidesAmounts)
            }

            Section(tr("About MyFinance")) {
                LabeledContent(tr("Version"), value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                Text(tr("Your Money. Your Control."))
            }
        }
        .navigationTitle(tr("Settings"))
    }
}

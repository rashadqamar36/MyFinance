import Foundation
import Observation
import SwiftUI
import MyFinanceCore

enum ThemePreference: String, CaseIterable, Identifiable, Codable {
    case system, light, dark
    var id: String { rawValue }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// User preferences. Stored in UserDefaults (non-sensitive values only;
/// PINs and keys go to the Keychain in Phase 2).
@MainActor
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    var language: DisplayLanguage { didSet { save(language.rawValue, "language") } }
    var theme: ThemePreference { didSet { save(theme.rawValue, "theme") } }
    var amountFormat: AmountFormatOptions { didSet { saveCodable(amountFormat, "amountFormat") } }
    var financialYear: FinancialYearSettings { didSet { saveCodable(financialYear, "financialYear") } }
    var dashboardPeriod: PeriodPreset { didSet { saveCodable(dashboardPeriod, "dashboardPeriod") } }
    /// Privacy mode: hide amounts behind asterisks until temporarily revealed.
    var hidesAmounts: Bool { didSet { defaults.set(hidesAmounts, forKey: "hidesAmounts") } }
    var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding") } }
    /// Welcome screen dismissed; the setup wizard is next.
    var hasSeenWelcome: Bool { didSet { defaults.set(hasSeenWelcome, forKey: "hasSeenWelcome") } }
    var profileName: String { didSet { defaults.set(profileName, forKey: "profileName") } }
    var privacy: PrivacyOptions { didSet { saveCodable(privacy, "privacy") } }
    var wizard: SetupWizardState { didSet { saveCodable(wizard, "wizard") } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        language = DisplayLanguage(rawValue: defaults.string(forKey: "language") ?? "") ?? .english
        theme = ThemePreference(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system
        amountFormat = Self.load(AmountFormatOptions.self, "amountFormat", defaults) ?? .default
        financialYear = Self.load(FinancialYearSettings.self, "financialYear", defaults) ?? .pakistan
        dashboardPeriod = Self.load(PeriodPreset.self, "dashboardPeriod", defaults) ?? .thisMonth
        hidesAmounts = defaults.bool(forKey: "hidesAmounts")
        hasCompletedOnboarding = defaults.bool(forKey: "hasCompletedOnboarding")
        hasSeenWelcome = defaults.bool(forKey: "hasSeenWelcome")
        profileName = defaults.string(forKey: "profileName") ?? ""
        privacy = Self.load(PrivacyOptions.self, "privacy", defaults) ?? PrivacyOptions()
        wizard = Self.load(SetupWizardState.self, "wizard", defaults) ?? SetupWizardState()
    }

    var formatter: PKRFormatter {
        var options = amountFormat
        options.language = language
        return PKRFormatter(options: options)
    }

    var locale: Locale { Locale(identifier: language == .urdu ? "ur_PK" : "en_PK") }
    var layoutDirection: LayoutDirection { language.isRightToLeft ? .rightToLeft : .leftToRight }

    private func save(_ value: String, _ key: String) { defaults.set(value, forKey: key) }
    private func saveCodable<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }
    private static func load<T: Decodable>(_ type: T.Type, _ key: String, _ d: UserDefaults) -> T? {
        d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
}

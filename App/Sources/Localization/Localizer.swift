import Foundation
import SwiftUI
import MyFinanceCore

/// In-app language switching (Part 25).
///
/// iOS normally picks the app language from system settings. MyFinance lets the
/// user switch in Settings, so strings are looked up in the chosen `.lproj`
/// bundle directly. Keys are the English text; `Localizable.xcstrings` holds
/// the Urdu translations. User-entered names are never passed through here.
struct Localizer {
    let language: DisplayLanguage

    private var bundle: Bundle {
        guard let path = Bundle.main.path(forResource: language.rawValue, ofType: "lproj"),
              let bundle = Bundle(path: path) else { return .main }
        return bundle
    }

    func callAsFunction(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }
}

private struct LocalizerKey: EnvironmentKey {
    static let defaultValue = Localizer(language: .english)
}

extension EnvironmentValues {
    var tr: Localizer {
        get { self[LocalizerKey.self] }
        set { self[LocalizerKey.self] = newValue }
    }
}

/// A Text view for interface labels in the user's chosen language.
struct L: View {
    @Environment(\.tr) private var tr
    private let key: String
    init(_ key: String) { self.key = key }
    var body: some View { Text(tr(key)) }
}

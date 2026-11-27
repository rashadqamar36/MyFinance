import SwiftUI
import MyFinanceCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// MyFinance design tokens (Part 26). All screens use these instead of literals.
enum DS {
    enum Spacing {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Radius {
        static let small: CGFloat = 10
        static let card: CGFloat = 18
        static let large: CGFloat = 28
    }

    enum Palette {
        static let brand = Color.adaptive(light: 0x1E4FD8, dark: 0x6E95FF)
        static let brandDeep = Color.adaptive(light: 0x0B2A7A, dark: 0x2B4CB8)
        static let income = Color.adaptive(light: 0x0F8A5F, dark: 0x3FD19B)
        static let expense = Color.adaptive(light: 0xC43D3D, dark: 0xFF7A7A)
        static let liability = Color.adaptive(light: 0xB35C00, dark: 0xFFB259)
        static let transfer = Color.adaptive(light: 0x5B5BD6, dark: 0x9D9DFF)
        static let background = Color.adaptive(light: 0xF4F6FB, dark: 0x0B0E14)
        static let surface = Color.adaptive(light: 0xFFFFFF, dark: 0x161A23)
        static let surfaceRaised = Color.adaptive(light: 0xFFFFFF, dark: 0x1E2330)
        static let textPrimary = Color.adaptive(light: 0x0E1424, dark: 0xEEF1F8)
        static let textSecondary = Color.adaptive(light: 0x5B6475, dark: 0x9AA3B5)
        static let separator = Color.adaptive(light: 0xE3E7EF, dark: 0x2A3040)
    }

    enum Typography {
        static func amountHero(_ language: DisplayLanguage) -> Font { .system(size: 34, weight: .bold, design: .rounded) }
        static func title(_ language: DisplayLanguage) -> Font { localized(.title2, weight: .semibold, language) }
        static func headline(_ language: DisplayLanguage) -> Font { localized(.headline, weight: .semibold, language) }
        static func body(_ language: DisplayLanguage) -> Font { localized(.body, weight: .regular, language) }
        static func caption(_ language: DisplayLanguage) -> Font { localized(.caption, weight: .regular, language) }

        /// Urdu uses Noto Nastaliq Urdu, which ships with iOS and macOS, scaled with Dynamic Type.
        /// Amounts always use the rounded system font so digits line up.
        private static func localized(_ style: Font.TextStyle, weight: Font.Weight, _ language: DisplayLanguage) -> Font {
            guard language == .urdu else { return .system(style, design: .rounded).weight(weight) }
            return .custom("NotoNastaliqUrdu", size: baseSize(style), relativeTo: style).weight(weight)
        }

        private static func baseSize(_ style: Font.TextStyle) -> CGFloat {
            switch style {
            case .title2: return 22
            case .headline: return 17
            case .caption: return 12
            default: return 17
            }
        }
    }
}

extension Color {
    /// A colour that switches between light and dark appearance automatically.
    static func adaptive(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit)
        return Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
        #elseif canImport(AppKit)
        return Color(NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        })
        #endif
    }

    /// Parses "#RRGGBB" (used for user-chosen account and category colours).
    init(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt32(cleaned, radix: 16) ?? 0x1E4FD8
        self.init(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
    }
}

#if canImport(UIKit)
private extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
#elseif canImport(AppKit)
private extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
#endif

// MARK: - Reusable components

/// Rounded card surface with a subtle shadow.
struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(DS.Spacing.l)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Palette.surface, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 12, x: 0, y: 4)
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}

/// Primary filled button.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.vertical, DS.Spacing.m)
            .frame(maxWidth: .infinity)
            .background(DS.Palette.brand, in: RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// How an amount should be coloured.
enum AmountTone {
    case neutral, income, expense, liability, signed

    func color(for money: Money) -> Color {
        switch self {
        case .neutral: return DS.Palette.textPrimary
        case .income: return DS.Palette.income
        case .expense: return DS.Palette.expense
        case .liability: return DS.Palette.liability
        case .signed: return money.isNegative ? DS.Palette.expense : DS.Palette.textPrimary
        }
    }
}

/// The only way the UI shows money. It formats through `PKRFormatter`, applies
/// negative styling, and respects privacy mode (asterisks with a tap-to-reveal
/// that re-hides itself after a few seconds).
struct AmountText: View {
    @Environment(AppSettings.self) private var settings
    let money: Money
    var tone: AmountTone = .signed
    var style: AmountStyle? = nil
    var font: Font = .body.monospacedDigit()
    @State private var revealed = false

    var body: some View {
        let hidden = settings.hidesAmounts && !revealed
        Text(hidden ? settings.formatter.masked() : settings.formatter.string(from: money, style: style))
            .font(font)
            .foregroundStyle(tone.color(for: money))
            .environment(\.layoutDirection, .leftToRight) // amounts read left-to-right in Urdu too
            .contentTransition(.numericText())
            .onTapGesture {
                guard settings.hidesAmounts else { return }
                revealed = true
                let seconds = settings.privacy.revealSeconds
                Task { try? await Task.sleep(for: .seconds(seconds)); revealed = false }
            }
            .accessibilityLabel(hidden ? Text("Hidden amount") : Text(settings.formatter.string(from: money, style: .standard)))
    }
}

/// Section header used on dashboards and lists.
struct SectionHeader: View {
    @Environment(\.tr) private var tr
    @Environment(AppSettings.self) private var settings
    let titleKey: String
    var body: some View {
        Text(tr(titleKey))
            .font(DS.Typography.headline(settings.language))
            .foregroundStyle(DS.Palette.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Friendly empty state shown when there is no real data yet. Never shows sample figures.
struct EmptyStateView: View {
    @Environment(\.tr) private var tr
    let systemImage: String
    let titleKey: String
    let messageKey: String

    var body: some View {
        VStack(spacing: DS.Spacing.m) {
            Image(systemName: systemImage)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(DS.Palette.brand)
            Text(tr(titleKey)).font(.headline)
            Text(tr(messageKey))
                .font(.subheadline)
                .foregroundStyle(DS.Palette.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(DS.Spacing.xl)
        .frame(maxWidth: .infinity)
    }
}

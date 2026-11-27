import Foundation

/// How amounts are grouped.
public enum DigitGrouping: String, Codable, CaseIterable, Sendable {
    /// 1,000,000 (thousands grouping).
    case international
    /// 10,00,000 (Pakistani/South-Asian lakh–crore grouping).
    case pakistani
}

/// Display style for an amount.
public enum AmountStyle: String, Codable, CaseIterable, Sendable {
    /// Rs. 1,00,000
    case standard
    /// Rs. 1.5 Lac, Rs. 2.3 Cr
    case compact
}

/// Language of the unit words used in compact display.
public enum DisplayLanguage: String, Codable, CaseIterable, Sendable {
    case english = "en"
    case urdu = "ur"

    public var isRightToLeft: Bool { self == .urdu }
}

/// User-configurable formatting options. Persisted in settings.
public struct AmountFormatOptions: Codable, Hashable, Sendable {
    public var grouping: DigitGrouping
    public var style: AmountStyle
    /// 0, 1 or 2 decimal places. Values are rounded half-away-from-zero for display only.
    public var decimalPlaces: Int
    public var language: DisplayLanguage
    /// Show a leading "+" on positive values (used for income rows).
    public var showsPlusSign: Bool

    public init(grouping: DigitGrouping = .pakistani,
                style: AmountStyle = .standard,
                decimalPlaces: Int = 0,
                language: DisplayLanguage = .english,
                showsPlusSign: Bool = false) {
        self.grouping = grouping
        self.style = style
        self.decimalPlaces = min(max(decimalPlaces, 0), 2)
        self.language = language
        self.showsPlusSign = showsPlusSign
    }

    public static let `default` = AmountFormatOptions()
}

/// The single, reusable PKR formatting service used everywhere in the app.
///
/// It formats from integer paisa with integer arithmetic, so output never
/// depends on floating-point rounding or the device locale.
public struct PKRFormatter: Sendable {
    public var options: AmountFormatOptions

    /// Text shown instead of a value when privacy mode hides amounts.
    public static let maskedText = "Rs. ****"

    public init(options: AmountFormatOptions = .default) { self.options = options }

    public func string(from money: Money, style overrideStyle: AmountStyle? = nil) -> String {
        let style = overrideStyle ?? options.style
        let negative = money.isNegative
        let magnitude = money.paisa.magnitude // UInt64, safe for Int64.min
        let body: String
        switch style {
        case .standard:
            body = formatStandard(paisa: magnitude, decimals: options.decimalPlaces)
        case .compact:
            body = formatCompact(paisa: magnitude)
        }
        let sign = negative ? "-" : (options.showsPlusSign && money.isPositive ? "+" : "")
        // The currency symbol stays "Rs." in both languages; it is what PKR
        // amounts are printed with in Pakistan in English and Urdu contexts.
        return "\(sign)Rs. \(body)"
    }

    /// Masked text for privacy mode.
    public func masked() -> String { PKRFormatter.maskedText }

    // MARK: - Standard

    func formatStandard(paisa: UInt64, decimals: Int) -> String {
        let rounded = Self.round(paisa: paisa, toDecimals: decimals)
        let whole = rounded / 100
        let fraction = rounded % 100
        var result = group(String(whole))
        switch decimals {
        case 1: result += "." + String(fraction / 10)
        case 2: result += "." + (fraction < 10 ? "0" : "") + String(fraction)
        default: break
        }
        return result
    }

    /// Rounds paisa to the given number of decimal places of a rupee, half away from zero.
    static func round(paisa: UInt64, toDecimals decimals: Int) -> UInt64 {
        switch decimals {
        case 2: return paisa
        case 1: return (paisa + 5) / 10 * 10
        default: return (paisa + 50) / 100 * 100
        }
    }

    func group(_ digits: String) -> String {
        let chars = Array(digits)
        guard chars.count > 3 else { return digits }
        switch options.grouping {
        case .international:
            return Self.groupFromRight(chars, firstGroup: 3, otherGroups: 3)
        case .pakistani:
            return Self.groupFromRight(chars, firstGroup: 3, otherGroups: 2)
        }
    }

    static func groupFromRight(_ chars: [Character], firstGroup: Int, otherGroups: Int) -> String {
        var groups: [String] = []
        var end = chars.count
        var size = firstGroup
        while end > 0 {
            let start = max(0, end - size)
            groups.insert(String(chars[start..<end]), at: 0)
            end = start
            size = otherGroups
        }
        return groups.joined(separator: ",")
    }

    // MARK: - Compact

    /// 1 Lac = 1,00,000 rupees; 1 Crore = 100 Lac; 1 Arab = 100 Crore.
    static let lacPaisa: UInt64 = 100_000 * 100
    static let crorePaisa: UInt64 = 10_000_000 * 100
    static let arabPaisa: UInt64 = 1_000_000_000 * 100

    func formatCompact(paisa: UInt64) -> String {
        let (unit, divisor): (String, UInt64)
        if paisa >= Self.arabPaisa {
            (unit, divisor) = (options.language == .urdu ? "ارب" : "Arab", Self.arabPaisa)
        } else if paisa >= Self.crorePaisa {
            (unit, divisor) = (options.language == .urdu ? "کروڑ" : "Cr", Self.crorePaisa)
        } else if paisa >= Self.lacPaisa {
            (unit, divisor) = (options.language == .urdu ? "لاکھ" : "Lac", Self.lacPaisa)
        } else if paisa >= 1_000 * 100 {
            (unit, divisor) = (options.language == .urdu ? "ہزار" : "K", 1_000 * 100)
        } else {
            return formatStandard(paisa: paisa, decimals: 0)
        }
        // One decimal place, rounded half up, trailing ".0" dropped: 1.5 Lac, 2 Cr.
        let tenths = (paisa * 10 + divisor / 2) / divisor
        let whole = tenths / 10, frac = tenths % 10
        let number = frac == 0 ? group(String(whole)) : "\(group(String(whole))).\(frac)"
        return "\(number) \(unit)"
    }
}

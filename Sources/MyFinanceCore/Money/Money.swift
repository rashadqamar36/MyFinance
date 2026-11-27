import Foundation

/// A PKR amount stored as an integer number of paisa (1 rupee = 100 paisa).
///
/// All monetary arithmetic in MyFinance goes through this type. It never uses
/// `Double` or `Float`. Values entered by the user are parsed through `Decimal`
/// and rounded to the nearest paisa (half away from zero) exactly once, at the
/// boundary. Arithmetic traps on overflow rather than wrapping silently.
public struct Money: Hashable, Comparable, Codable, Sendable {
    /// Paisa per rupee.
    public static let minorUnitsPerMajor: Int64 = 100
    public static let zero = Money(paisa: 0)

    /// Signed amount in paisa.
    public let paisa: Int64

    public init(paisa: Int64) { self.paisa = paisa }

    /// Whole rupees, e.g. `Money(rupees: 1500)` is Rs. 1,500.00.
    public init(rupees: Int64) {
        let (value, overflow) = rupees.multipliedReportingOverflow(by: Money.minorUnitsPerMajor)
        precondition(!overflow, "Money overflow")
        self.paisa = value
    }

    /// Creates money from a decimal rupee value, rounding to the nearest paisa.
    /// Returns nil if the value does not fit in the supported range.
    public init?(decimal rupees: Decimal) {
        var scaled = rupees * Decimal(Money.minorUnitsPerMajor)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        guard let value = Money.int64(exactly: rounded) else { return nil }
        self.paisa = value
    }

    /// Parses user input such as "1500", "1,500.50", "Rs. 2,00,000" or "-75.5".
    /// Grouping separators, spaces and the "Rs"/"PKR" prefix are ignored.
    /// Returns nil for empty, malformed or out-of-range input.
    public init?(parsing text: String) {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["PKR", "Rs.", "Rs", "₨"] where cleaned.hasPrefix(prefix) {
            cleaned = String(cleaned.dropFirst(prefix.count))
            break
        }
        cleaned = cleaned.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{066C}", with: "") // Arabic thousands separator
        guard !cleaned.isEmpty,
              cleaned.range(of: #"^-?(\d+(\.\d*)?|\.\d+)$"#, options: .regularExpression) != nil,
              let decimal = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        self.init(decimal: decimal)
    }

    /// The exact rupee value as a Decimal.
    public var decimalValue: Decimal {
        Decimal(paisa) / Decimal(Money.minorUnitsPerMajor)
    }

    public var isZero: Bool { paisa == 0 }
    public var isNegative: Bool { paisa < 0 }
    public var isPositive: Bool { paisa > 0 }
    public var magnitude: Money { Money(paisa: paisa.magnitude > UInt64(Int64.max) ? Int64.max : Int64(paisa.magnitude)) }

    public static func < (lhs: Money, rhs: Money) -> Bool { lhs.paisa < rhs.paisa }

    public static func + (lhs: Money, rhs: Money) -> Money {
        let (v, o) = lhs.paisa.addingReportingOverflow(rhs.paisa)
        precondition(!o, "Money overflow")
        return Money(paisa: v)
    }

    public static func - (lhs: Money, rhs: Money) -> Money {
        let (v, o) = lhs.paisa.subtractingReportingOverflow(rhs.paisa)
        precondition(!o, "Money overflow")
        return Money(paisa: v)
    }

    public static prefix func - (value: Money) -> Money { Money.zero - value }
    public static func += (lhs: inout Money, rhs: Money) { lhs = lhs + rhs }
    public static func -= (lhs: inout Money, rhs: Money) { lhs = lhs - rhs }

    /// Multiplies by an exact decimal factor (e.g. a rate), rounding to the nearest paisa.
    public func multiplied(by factor: Decimal, rounding: NSDecimalNumber.RoundingMode = .plain) -> Money {
        var product = Decimal(paisa) * factor
        var rounded = Decimal()
        NSDecimalRound(&rounded, &product, 0, rounding)
        guard let value = Money.int64(exactly: rounded) else { preconditionFailure("Money overflow") }
        return Money(paisa: value)
    }

    /// Splits this amount into `parts` shares that differ by at most one paisa and
    /// always sum back to exactly this amount. Earlier shares receive the remainder.
    public func allocatedEvenly(into parts: Int) -> [Money] {
        precondition(parts > 0, "parts must be positive")
        let n = Int64(parts)
        let base = paisa / n
        let remainder = paisa % n // same sign as paisa
        let step: Int64 = remainder >= 0 ? 1 : -1
        return (0..<n).map { i in Money(paisa: base + (i < remainder.magnitude ? step : 0)) }
    }

    /// Splits this amount proportionally to `weights` (largest-remainder method).
    /// The result always sums to exactly this amount.
    public func allocated(proportionally weights: [Int64]) -> [Money] {
        precondition(!weights.isEmpty && weights.allSatisfy { $0 >= 0 }, "weights must be non-negative")
        let total = weights.reduce(0, +)
        guard total > 0 else { return allocatedEvenly(into: weights.count) }
        var shares: [Int64] = []
        var remainders: [(index: Int, remainder: Decimal)] = []
        for (i, w) in weights.enumerated() {
            let exact = Decimal(paisa) * Decimal(w) / Decimal(total)
            var e = exact, floor = Decimal()
            NSDecimalRound(&floor, &e, 0, paisa >= 0 ? .down : .up)
            shares.append(Money.int64(exactly: floor) ?? 0)
            remainders.append((i, (exact - floor).magnitude))
        }
        var leftover = paisa - shares.reduce(0, +)
        let step: Int64 = leftover >= 0 ? 1 : -1
        for entry in remainders.sorted(by: { $0.remainder == $1.remainder ? $0.index < $1.index : $0.remainder > $1.remainder }) {
            guard leftover != 0 else { break }
            shares[entry.index] += step
            leftover -= step
        }
        return shares.map(Money.init(paisa:))
    }

    static func int64(exactly decimal: Decimal) -> Int64? {
        // Decimal → Int64 without passing through Double.
        let number = NSDecimalNumber(decimal: decimal)
        let maxD = Decimal(Int64.max), minD = Decimal(Int64.min)
        guard decimal <= maxD, decimal >= minD else { return nil }
        return number.int64Value
    }
}

extension Sequence where Element == Money {
    /// Exact sum of a sequence of amounts.
    public func sum() -> Money { reduce(.zero, +) }
}

extension Decimal {
    var magnitude: Decimal { self < 0 ? -self : self }
}

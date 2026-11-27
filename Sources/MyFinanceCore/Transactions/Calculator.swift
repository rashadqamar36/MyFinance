import Foundation

/// The built-in calculator keypad (Part 5). Evaluates expressions such as
/// "1500 + 2×350 − 10%" with exact decimal arithmetic and normal precedence.
/// "%" after a number means percent of the running left-hand value for + and −
/// (so 2000 − 10% = 1800), and divide-by-100 otherwise (50 × 10% = 5).
public enum Calculator {
    public enum CalcError: Error, Equatable, Sendable {
        case empty, malformed, divisionByZero, outOfRange
    }

    enum Token: Equatable { case number(Decimal), op(Character), percent }

    public static func evaluate(_ expression: String) throws -> Money {
        let value = try evaluateDecimal(expression)
        guard let money = Money(decimal: value) else { throw CalcError.outOfRange }
        return money
    }

    public static func evaluateDecimal(_ expression: String) throws -> Decimal {
        let tokens = try tokenize(expression)
        guard !tokens.isEmpty else { throw CalcError.empty }
        var index = 0
        let result = try parseSum(tokens, &index)
        guard index == tokens.count else { throw CalcError.malformed }
        return result
    }

    static func tokenize(_ s: String) throws -> [Token] {
        var tokens: [Token] = []
        var number = ""
        func flush() throws {
            guard !number.isEmpty else { return }
            guard let d = Decimal(string: number, locale: Locale(identifier: "en_US_POSIX")),
                  number.filter({ $0 == "." }).count <= 1 else { throw CalcError.malformed }
            tokens.append(.number(d))
            number = ""
        }
        for ch in s {
            switch ch {
            case "0"..."9", ".": number.append(ch)
            case ",", " ": continue
            case "+": try flush(); tokens.append(.op("+"))
            case "-", "−": try flush(); tokens.append(.op("-"))
            case "*", "×", "x": try flush(); tokens.append(.op("*"))
            case "/", "÷": try flush(); tokens.append(.op("/"))
            case "%": try flush(); tokens.append(.percent)
            default: throw CalcError.malformed
            }
        }
        try flush()
        // Ignore a trailing operator the user has just typed ("1500+").
        if case .op? = tokens.last { tokens.removeLast() }
        return tokens
    }

    // sum := product (('+'|'-') product['%'])*
    static func parseSum(_ t: [Token], _ i: inout Int) throws -> Decimal {
        var left = try parseProduct(t, &i)
        while i < t.count, case let .op(op) = t[i], op == "+" || op == "-" {
            i += 1
            var right = try parseProduct(t, &i, percentBase: left)
            if op == "-" { right = -right }
            left += right
        }
        return left
    }

    // product := factor (('*'|'/') factor)*
    static func parseProduct(_ t: [Token], _ i: inout Int, percentBase: Decimal? = nil) throws -> Decimal {
        var left = try parseFactor(t, &i, percentBase: percentBase)
        while i < t.count, case let .op(op) = t[i], op == "*" || op == "/" {
            i += 1
            let right = try parseFactor(t, &i, percentBase: nil)
            if op == "*" { left *= right } else {
                guard right != 0 else { throw CalcError.divisionByZero }
                left /= right
            }
        }
        return left
    }

    static func parseFactor(_ t: [Token], _ i: inout Int, percentBase: Decimal?) throws -> Decimal {
        var negative = false
        while i < t.count, t[i] == .op("-") { negative.toggle(); i += 1 }
        guard i < t.count, case let .number(n) = t[i] else { throw CalcError.malformed }
        i += 1
        var value = n
        if i < t.count, t[i] == .percent {
            i += 1
            value = percentBase.map { $0 * n / 100 } ?? n / 100
        }
        return negative ? -value : value
    }
}

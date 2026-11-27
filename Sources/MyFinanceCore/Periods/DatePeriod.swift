import Foundation

/// Financial-year configuration (Part 24). Pakistan's fiscal year starts on 1 July.
public struct FinancialYearSettings: Codable, Hashable, Sendable {
    public var startMonth: Int
    public var startDay: Int

    public init(startMonth: Int = 7, startDay: Int = 1) {
        self.startMonth = min(max(startMonth, 1), 12)
        self.startDay = min(max(startDay, 1), 28) // 28 keeps every month valid
    }

    public static let pakistan = FinancialYearSettings(startMonth: 7, startDay: 1)
    public static let calendarYear = FinancialYearSettings(startMonth: 1, startDay: 1)

    /// The financial year containing `date`, as a half-open interval.
    public func interval(containing date: Date, calendar: Calendar) -> DateInterval {
        let year = calendar.component(.year, from: date)
        let thisYearStart = start(ofYear: year, calendar: calendar)
        let startYear = date >= thisYearStart ? year : year - 1
        let s = start(ofYear: startYear, calendar: calendar)
        let e = start(ofYear: startYear + 1, calendar: calendar)
        return DateInterval(start: s, end: e)
    }

    /// Label such as "FY 2025-26" (or "2026" when the year starts on 1 January).
    public func label(containing date: Date, calendar: Calendar) -> String {
        let startYear = calendar.component(.year, from: interval(containing: date, calendar: calendar).start)
        if startMonth == 1 && startDay == 1 { return String(startYear) }
        let endShort = String(format: "%02d", (startYear + 1) % 100)
        return "FY \(startYear)-\(endShort)"
    }

    func start(ofYear year: Int, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: startMonth, day: startDay))!
    }
}

/// The dashboard and report time filters (Part 4).
public enum PeriodPreset: Hashable, Codable, Sendable {
    case today
    case thisWeek
    case thisMonth
    case lastMonth
    case thisYear
    case lastYear
    case thisFinancialYear
    case lastFinancialYear
    case custom(start: Date, end: Date)

    public static let dashboardChoices: [PeriodPreset] = [.today, .thisWeek, .thisMonth, .lastMonth, .thisYear, .lastYear]

    /// Resolves to a half-open interval. For `.custom`, both dates are inclusive
    /// calendar days: the interval runs from the start of `start` to the end of `end`.
    public func interval(now: Date, calendar: Calendar, financialYear: FinancialYearSettings = .pakistan) -> DateInterval {
        switch self {
        case .today:
            return calendar.dateInterval(of: .day, for: now)!
        case .thisWeek:
            return calendar.dateInterval(of: .weekOfYear, for: now)!
        case .thisMonth:
            return calendar.dateInterval(of: .month, for: now)!
        case .lastMonth:
            let thisMonth = calendar.dateInterval(of: .month, for: now)!
            let previous = calendar.date(byAdding: .month, value: -1, to: thisMonth.start)!
            return calendar.dateInterval(of: .month, for: previous)!
        case .thisYear:
            return calendar.dateInterval(of: .year, for: now)!
        case .lastYear:
            let thisYear = calendar.dateInterval(of: .year, for: now)!
            let previous = calendar.date(byAdding: .year, value: -1, to: thisYear.start)!
            return calendar.dateInterval(of: .year, for: previous)!
        case .thisFinancialYear:
            return financialYear.interval(containing: now, calendar: calendar)
        case .lastFinancialYear:
            let current = financialYear.interval(containing: now, calendar: calendar)
            let dayBefore = calendar.date(byAdding: .day, value: -1, to: current.start)!
            return financialYear.interval(containing: dayBefore, calendar: calendar)
        case let .custom(start, end):
            let s = calendar.startOfDay(for: min(start, end))
            let lastDay = calendar.startOfDay(for: max(start, end))
            let e = calendar.date(byAdding: .day, value: 1, to: lastDay)!
            return DateInterval(start: s, end: e)
        }
    }

    /// The equivalent preceding period, used for "vs last period" comparisons.
    public func previousInterval(now: Date, calendar: Calendar, financialYear: FinancialYearSettings = .pakistan) -> DateInterval {
        let current = interval(now: now, calendar: calendar, financialYear: financialYear)
        switch self {
        case .today, .thisWeek, .thisMonth, .lastMonth, .thisYear, .lastYear:
            let component: Calendar.Component = {
                switch self {
                case .today: return .day
                case .thisWeek: return .weekOfYear
                case .thisMonth, .lastMonth: return .month
                default: return .year
                }
            }()
            let start = calendar.date(byAdding: component, value: -1, to: current.start)!
            return DateInterval(start: start, end: current.start)
        case .thisFinancialYear, .lastFinancialYear:
            let dayBefore = calendar.date(byAdding: .day, value: -1, to: current.start)!
            return financialYear.interval(containing: dayBefore, calendar: calendar)
        case .custom:
            return DateInterval(start: current.start.addingTimeInterval(-current.duration), end: current.start)
        }
    }
}

extension Calendar {
    /// Gregorian calendar in Pakistan Standard Time with Monday as first weekday.
    /// The app uses `Calendar.current`; tests use this for determinism.
    public static var pakistan: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Karachi")!
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        return c
    }
}

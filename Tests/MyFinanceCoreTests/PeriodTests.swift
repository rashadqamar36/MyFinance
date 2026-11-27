import XCTest
@testable import MyFinanceCore

final class PeriodTests: XCTestCase {
    let cal = Calendar.pakistan
    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { date(y, m, d, 0) }

    let now = Calendar.pakistan.date(from: DateComponents(year: 2026, month: 3, day: 18, hour: 15))! // Wednesday

    func testPresets() {
        XCTAssertEqual(PeriodPreset.today.interval(now: now, calendar: cal), DateInterval(start: day(2026, 3, 18), end: day(2026, 3, 19)))
        XCTAssertEqual(PeriodPreset.thisWeek.interval(now: now, calendar: cal), DateInterval(start: day(2026, 3, 16), end: day(2026, 3, 23)), "weeks start on Monday")
        XCTAssertEqual(PeriodPreset.thisMonth.interval(now: now, calendar: cal), DateInterval(start: day(2026, 3, 1), end: day(2026, 4, 1)))
        XCTAssertEqual(PeriodPreset.lastMonth.interval(now: now, calendar: cal), DateInterval(start: day(2026, 2, 1), end: day(2026, 3, 1)))
        XCTAssertEqual(PeriodPreset.thisYear.interval(now: now, calendar: cal), DateInterval(start: day(2026, 1, 1), end: day(2027, 1, 1)))
        XCTAssertEqual(PeriodPreset.lastYear.interval(now: now, calendar: cal), DateInterval(start: day(2025, 1, 1), end: day(2026, 1, 1)))
    }

    func testLastMonthAcrossYearBoundary() {
        let jan = date(2026, 1, 10)
        XCTAssertEqual(PeriodPreset.lastMonth.interval(now: jan, calendar: cal), DateInterval(start: day(2025, 12, 1), end: day(2026, 1, 1)))
    }

    func testCustomRangeIsInclusiveOfBothDaysAndOrderIndependent() {
        let p = PeriodPreset.custom(start: date(2026, 3, 10), end: date(2026, 3, 5))
        XCTAssertEqual(p.interval(now: now, calendar: cal), DateInterval(start: day(2026, 3, 5), end: day(2026, 3, 11)))
    }

    func testPakistanFinancialYear() {
        let fy = FinancialYearSettings.pakistan
        XCTAssertEqual(fy.interval(containing: now, calendar: cal), DateInterval(start: day(2025, 7, 1), end: day(2026, 7, 1)))
        XCTAssertEqual(fy.label(containing: now, calendar: cal), "FY 2025-26")
        XCTAssertEqual(fy.interval(containing: day(2026, 7, 1), calendar: cal).start, day(2026, 7, 1))
        XCTAssertEqual(PeriodPreset.lastFinancialYear.interval(now: now, calendar: cal, financialYear: fy),
                       DateInterval(start: day(2024, 7, 1), end: day(2025, 7, 1)))
    }

    func testCustomFinancialYearStart() {
        let fy = FinancialYearSettings(startMonth: 4, startDay: 15)
        XCTAssertEqual(fy.interval(containing: day(2026, 4, 14), calendar: cal).start, day(2025, 4, 15))
        XCTAssertEqual(fy.interval(containing: day(2026, 4, 15), calendar: cal).start, day(2026, 4, 15))
        XCTAssertEqual(FinancialYearSettings.calendarYear.label(containing: now, calendar: cal), "2026")
    }

    func testPreviousIntervals() {
        XCTAssertEqual(PeriodPreset.thisMonth.previousInterval(now: now, calendar: cal), DateInterval(start: day(2026, 2, 1), end: day(2026, 3, 1)))
        XCTAssertEqual(PeriodPreset.thisFinancialYear.previousInterval(now: now, calendar: cal),
                       DateInterval(start: day(2024, 7, 1), end: day(2025, 7, 1)))
    }
}

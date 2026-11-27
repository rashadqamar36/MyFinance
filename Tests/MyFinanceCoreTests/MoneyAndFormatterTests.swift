import XCTest
@testable import MyFinanceCore

final class MoneyTests: XCTestCase {
    func testParsingAcceptsCommonInput() {
        XCTAssertEqual(Money(parsing: "1500")?.paisa, 150_000)
        XCTAssertEqual(Money(parsing: "1,500.50")?.paisa, 150_050)
        XCTAssertEqual(Money(parsing: "Rs. 2,00,000")?.paisa, 20_000_000)
        XCTAssertEqual(Money(parsing: "PKR 99.99")?.paisa, 9_999)
        XCTAssertEqual(Money(parsing: "-75.5")?.paisa, -7_550)
        XCTAssertEqual(Money(parsing: ".25")?.paisa, 25)
    }

    func testParsingRejectsMalformedInput() {
        for bad in ["", "abc", "1.2.3", "12a", "--5", "Rs."] {
            XCTAssertNil(Money(parsing: bad), bad)
        }
    }

    func testParsingRoundsHalfAwayFromZeroToPaisa() {
        XCTAssertEqual(Money(parsing: "0.005")?.paisa, 1)
        XCTAssertEqual(Money(parsing: "0.004")?.paisa, 0)
        XCTAssertEqual(Money(parsing: "-0.005")?.paisa, -1)
    }

    func testDecimalArithmeticIsExact() {
        // 0.1 + 0.2 is the classic floating-point failure.
        let sum = Money(parsing: "0.10")! + Money(parsing: "0.20")!
        XCTAssertEqual(sum, Money(parsing: "0.30")!)
        XCTAssertEqual(sum.decimalValue, Decimal(string: "0.3"))
    }

    func testEvenAllocationAlwaysSumsBack() {
        let amount = Money(rupees: 100)
        let parts = amount.allocatedEvenly(into: 3)
        XCTAssertEqual(parts.map(\.paisa), [3_334, 3_333, 3_333])
        XCTAssertEqual(parts.sum(), amount)
        XCTAssertEqual(Money(paisa: -100).allocatedEvenly(into: 3).sum(), Money(paisa: -100))
    }

    func testProportionalAllocationAlwaysSumsBack() {
        let amount = Money(paisa: 1_000)
        let parts = amount.allocated(proportionally: [1, 1, 1])
        XCTAssertEqual(parts.sum(), amount)
        XCTAssertEqual(parts.map(\.paisa), [334, 333, 333])
        let weighted = Money(rupees: 999).allocated(proportionally: [50, 30, 20])
        XCTAssertEqual(weighted.sum(), Money(rupees: 999))
        XCTAssertEqual(weighted.map(\.paisa), [49_950, 29_970, 19_980])
    }

    func testMultiplyByRate() {
        // 2.5% of Rs. 12,345.67 = 308.64175 → 308.64
        XCTAssertEqual(Money(parsing: "12345.67")!.multiplied(by: Decimal(string: "0.025")!).paisa, 30_864)
    }

    func testCodableRoundTripKeepsExactValue() throws {
        let m = Money(paisa: 123_456_789_012)
        let data = try JSONEncoder().encode(m)
        XCTAssertEqual(try JSONDecoder().decode(Money.self, from: data), m)
    }
}

final class PKRFormatterTests: XCTestCase {
    func fmt(_ opts: AmountFormatOptions = .default) -> PKRFormatter { PKRFormatter(options: opts) }

    func testSpecificationExamples() {
        XCTAssertEqual(fmt().string(from: Money(rupees: 10_000)), "Rs. 10,000")
        XCTAssertEqual(fmt().string(from: Money(rupees: 100_000)), "Rs. 1,00,000")
        XCTAssertEqual(fmt(.init(style: .compact)).string(from: Money(rupees: 150_000)), "Rs. 1.5 Lac")
    }

    func testPakistaniGrouping() {
        let f = fmt()
        XCTAssertEqual(f.string(from: Money(rupees: 0)), "Rs. 0")
        XCTAssertEqual(f.string(from: Money(rupees: 999)), "Rs. 999")
        XCTAssertEqual(f.string(from: Money(rupees: 1_000)), "Rs. 1,000")
        XCTAssertEqual(f.string(from: Money(rupees: 12_34_567)), "Rs. 12,34,567")
        XCTAssertEqual(f.string(from: Money(rupees: 1_00_00_000)), "Rs. 1,00,00,000")
    }

    func testInternationalGrouping() {
        XCTAssertEqual(fmt(.init(grouping: .international)).string(from: Money(rupees: 1_234_567)), "Rs. 1,234,567")
    }

    func testDecimalPlacesRoundForDisplayOnly() {
        let m = Money(parsing: "1234.56")!
        XCTAssertEqual(fmt(.init(decimalPlaces: 2)).string(from: m), "Rs. 1,234.56")
        XCTAssertEqual(fmt(.init(decimalPlaces: 1)).string(from: m), "Rs. 1,234.6")
        XCTAssertEqual(fmt(.init(decimalPlaces: 0)).string(from: m), "Rs. 1,235")
        XCTAssertEqual(fmt(.init(decimalPlaces: 2)).string(from: Money(paisa: 5)), "Rs. 0.05")
        XCTAssertEqual(fmt(.init(decimalPlaces: 0)).string(from: Money(parsing: "999.50")!), "Rs. 1,000")
    }

    func testNegativeAndPlusSign() {
        XCTAssertEqual(fmt().string(from: Money(rupees: -2_50_000)), "-Rs. 2,50,000")
        XCTAssertEqual(fmt(.init(showsPlusSign: true)).string(from: Money(rupees: 500)), "+Rs. 500")
        XCTAssertEqual(fmt(.init(showsPlusSign: true)).string(from: .zero), "Rs. 0")
    }

    func testCompactUnits() {
        let f = fmt(.init(style: .compact))
        XCTAssertEqual(f.string(from: Money(rupees: 850)), "Rs. 850")
        XCTAssertEqual(f.string(from: Money(rupees: 15_000)), "Rs. 15 K")
        XCTAssertEqual(f.string(from: Money(rupees: 1_00_000)), "Rs. 1 Lac")
        XCTAssertEqual(f.string(from: Money(rupees: 2_35_00_000)), "Rs. 2.4 Cr")
        XCTAssertEqual(f.string(from: Money(rupees: 3_00_00_00_000)), "Rs. 3 Arab")
        XCTAssertEqual(f.string(from: Money(rupees: -1_50_000)), "-Rs. 1.5 Lac")
    }

    func testCompactUrduUnits() {
        let f = fmt(.init(style: .compact, language: .urdu))
        XCTAssertEqual(f.string(from: Money(rupees: 1_50_000)), "Rs. 1.5 لاکھ")
        XCTAssertEqual(f.string(from: Money(rupees: 1_00_00_000)), "Rs. 1 کروڑ")
    }

    func testExtremeValuesDoNotCrash() {
        XCTAssertFalse(fmt().string(from: Money(paisa: .max)).isEmpty)
        XCTAssertFalse(fmt().string(from: Money(paisa: .min)).isEmpty)
    }

    func testMasked() {
        XCTAssertEqual(fmt().masked(), "Rs. ****")
    }
}

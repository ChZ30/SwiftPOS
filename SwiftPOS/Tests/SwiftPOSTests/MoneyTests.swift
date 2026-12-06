import XCTest
@testable import SwiftPOS

final class MoneyTests: XCTestCase {
    func testFormat() {
        XCTAssertEqual(Money.format(0), "₱0.00")
        XCTAssertEqual(Money.format(5), "₱0.05")
        XCTAssertEqual(Money.format(9000), "₱90.00")
        XCTAssertEqual(Money.format(123456), "₱1,234.56")
        XCTAssertEqual(Money.format(100000000), "₱1,000,000.00")
        XCTAssertEqual(Money.format(-2550), "-₱25.50")
    }

    func testPlain() {
        XCTAssertEqual(Money.plain(1250), "12.50")
        XCTAssertEqual(Money.plain(5), "0.05")
        XCTAssertEqual(Money.plain(100), "1.00")
    }

    func testParseAcceptsNormalAmounts() {
        XCTAssertEqual(Money.parse("12.5"), 1250)
        XCTAssertEqual(Money.parse("12."), 1200)
        XCTAssertEqual(Money.parse("1,234.56"), 123456)
        XCTAssertEqual(Money.parse("₱99"), 9900)
        XCTAssertEqual(Money.parse(".5"), 50)
        XCTAssertEqual(Money.parse(" 7 "), 700)
        XCTAssertEqual(Money.parse("0"), 0)
    }

    func testParseRejectsBadInput() {
        for bad in ["", "abc", "-5", "1.234", "1.2.3", "12.a"] {
            XCTAssertNil(Money.parse(bad), "should reject: \(bad)")
        }
        XCTAssertNil(Money.parse(nil))
    }

    func testPlainThenParseGivesTheSameAmount() {
        for cents in [0, 1, 99, 100, 12345, 100000000] {
            XCTAssertEqual(Money.parse(Money.plain(cents)), cents)
        }
    }
}

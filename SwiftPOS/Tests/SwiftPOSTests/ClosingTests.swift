import XCTest
@testable import SwiftPOS

final class ClosingTests: XCTestCase {
    func testExpectedCashIsFloatPlusCashSales() {
        XCTAssertEqual(Closing.expectedCash(openingFloat: 100000, cashSales: 52350), 152350)
        XCTAssertEqual(Closing.expectedCash(openingFloat: 0, cashSales: 0), 0)
    }

    func testDifferenceIsCountedMinusExpected() {
        XCTAssertEqual(Closing.difference(counted: 152350, expected: 152350), 0)
        XCTAssertEqual(Closing.difference(counted: 152850, expected: 152350), 500)
        XCTAssertEqual(Closing.difference(counted: 151850, expected: 152350), -500)
    }

    func testStatusLabels() {
        XCTAssertEqual(Closing.status(difference: 0).label, "Balanced")
        XCTAssertEqual(Closing.status(difference: 0).cls, "gain")
        XCTAssertEqual(Closing.status(difference: 500).label, "Over by ₱5.00")
        XCTAssertEqual(Closing.status(difference: 500).cls, "over")
        XCTAssertEqual(Closing.status(difference: -2050).label, "Short by ₱20.50")
        XCTAssertEqual(Closing.status(difference: -2050).cls, "loss")
    }

    func testCashSalesComeOnlyFromTheCashRow() {
        let summary = ClosingSummary(
            orders: 3, gross: 30000, discount: 0, tax: 3214, items: 5,
            payments: [PaymentTotal(method: "card", orders: 1, total: 10000),
                       PaymentTotal(method: "cash", orders: 2, total: 20000)],
            voidCount: 0, voidTotal: 0
        )
        XCTAssertEqual(summary.cashSales, 20000)

        let noCash = ClosingSummary(
            orders: 1, gross: 10000, discount: 0, tax: 1071, items: 1,
            payments: [PaymentTotal(method: "gcash", orders: 1, total: 10000)],
            voidCount: 0, voidTotal: 0
        )
        XCTAssertEqual(noCash.cashSales, 0)
    }
}

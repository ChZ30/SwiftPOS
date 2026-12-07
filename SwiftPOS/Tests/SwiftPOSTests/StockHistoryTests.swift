import XCTest
@testable import SwiftPOS

final class StockHistoryTests: XCTestCase {
    func testReasonLabels() {
        XCTAssertEqual(StockReason.label("initial"), "Opening stock")
        XCTAssertEqual(StockReason.label("restock"), "Restock")
        XCTAssertEqual(StockReason.label("removal"), "Stock removed")
        XCTAssertEqual(StockReason.label("edit"), "Edited in product form")
        XCTAssertEqual(StockReason.label("sale"), "Sale")
        XCTAssertEqual(StockReason.label("void"), "Voided order")
        XCTAssertEqual(StockReason.label("anything else"), "Other")
    }

    func testSignedChange() {
        XCTAssertEqual(StockReason.signed(5), "+5")
        XCTAssertEqual(StockReason.signed(-3), "-3")
        XCTAssertEqual(StockReason.signed(0), "0")
    }

    func testFilterOptionsSelectTheRightReason() {
        let options = StockReason.options(selected: "sale")
        XCTAssertEqual(options.count, StockReason.all.count + 1)
        XCTAssertEqual(options.filter { $0.selected }.map { $0.value }, ["sale"])
        XCTAssertEqual(StockReason.options(selected: "").filter { $0.selected }.map { $0.value }, [""])
    }

    func testEditIsNoLongerAFilterButOldRowsStillHaveALabel() {
        XCTAssertFalse(StockReason.all.contains("edit"))
        XCTAssertFalse(StockReason.options(selected: "").contains { $0.value == "edit" })
        XCTAssertEqual(StockReason.label("edit"), "Edited in product form")
    }
}

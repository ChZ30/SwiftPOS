import XCTest
import Vapor
@testable import SwiftPOS

/// Runs the block and returns the HTTP status it threw (nil if it did not throw an Abort).
private func statusThrown(_ block: () throws -> Void) -> HTTPStatus? {
    do {
        try block()
        return nil
    } catch let abort as Abort {
        return abort.status
    } catch {
        return nil
    }
}

final class PricingTests: XCTestCase {
    func testNoDiscount() throws {
        XCTAssertEqual(try Pricing.discount(type: "none", value: 0, subtotal: 10000, maxPercent: 10), 0)
    }

    func testPercentDiscountRoundsToTheNearestCentavo() throws {
        XCTAssertEqual(try Pricing.discount(type: "percent", value: 10, subtotal: 10000, maxPercent: 100), 1000)
        XCTAssertEqual(try Pricing.discount(type: "percent", value: 10, subtotal: 1005, maxPercent: 100), 101)
        XCTAssertEqual(try Pricing.discount(type: "percent", value: 100, subtotal: 4500, maxPercent: 100), 4500)
    }

    func testCashierCannotGiveMoreThanTenPercent() throws {
        XCTAssertEqual(try Pricing.discount(type: "percent", value: 10, subtotal: 10000, maxPercent: 10), 1000)
        XCTAssertEqual(statusThrown { _ = try Pricing.discount(type: "percent", value: 11, subtotal: 10000, maxPercent: 10) }, .forbidden)
    }

    func testPercentOutsideZeroToHundredIsRejected() {
        XCTAssertEqual(statusThrown { _ = try Pricing.discount(type: "percent", value: 101, subtotal: 10000, maxPercent: 100) }, .badRequest)
        XCTAssertEqual(statusThrown { _ = try Pricing.discount(type: "percent", value: -1, subtotal: 10000, maxPercent: 100) }, .badRequest)
    }

    func testFixedDiscountFollowsTheRoleLimit() throws {
        // Exactly 10% of the subtotal is allowed for a cashier, one centavo more is not.
        XCTAssertEqual(try Pricing.discount(type: "fixed", value: 1000, subtotal: 10000, maxPercent: 10), 1000)
        XCTAssertEqual(statusThrown { _ = try Pricing.discount(type: "fixed", value: 1001, subtotal: 10000, maxPercent: 10) }, .forbidden)
        // Admins can discount anything up to the whole subtotal.
        XCTAssertEqual(try Pricing.discount(type: "fixed", value: 10000, subtotal: 10000, maxPercent: 100), 10000)
    }

    func testFixedDiscountCannotExceedTheSubtotalOrBeNegative() {
        XCTAssertEqual(statusThrown { _ = try Pricing.discount(type: "fixed", value: 20000, subtotal: 10000, maxPercent: 100) }, .badRequest)
        XCTAssertEqual(statusThrown { _ = try Pricing.discount(type: "fixed", value: -5, subtotal: 10000, maxPercent: 100) }, .badRequest)
    }

    func testUnknownDiscountTypeIsRejected() {
        XCTAssertEqual(statusThrown { _ = try Pricing.discount(type: "free", value: 1, subtotal: 10000, maxPercent: 100) }, .badRequest)
    }

    func testVATIsThePartOfTheTotalThatIsTax() {
        XCTAssertEqual(Pricing.tax(total: 11200, rate: 12), 1200)
        XCTAssertEqual(Pricing.tax(total: 5600, rate: 12), 600)
        XCTAssertEqual(Pricing.tax(total: 100, rate: 12), 11)
        XCTAssertEqual(Pricing.tax(total: 1000, rate: 0), 0)
    }

    func testVATIsNeverNegativeOrMoreThanTheTotal() {
        for total in 1...5000 {
            let tax = Pricing.tax(total: total, rate: 12)
            XCTAssertGreaterThanOrEqual(tax, 0)
            XCTAssertLessThan(tax, total)
        }
    }
}

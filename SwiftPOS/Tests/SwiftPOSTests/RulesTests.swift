import XCTest
@testable import SwiftPOS

final class RulesTests: XCTestCase {

    // MARK: Names

    func testNamesMatchIgnoringCapitalsAndExtraSpaces() {
        XCTAssertEqual(nameKey("Coffee"), nameKey("COFFEE"))
        XCTAssertEqual(nameKey("  coffee  "), nameKey("Coffee"))
        XCTAssertEqual(nameKey("Iced   Mocha"), "iced mocha")
        XCTAssertNotEqual(nameKey("Americano"), nameKey("Americano 2"))
    }

    // MARK: Product form

    func testProductFormCleansUpValidInput() throws {
        let form = ProductForm(sku: " ab-1 ", name: "  Iced   Mocha ", categoryId: "3",
                               price: "150", cost: "52.5", stock: "10", lowStockAt: "")
        let input = try form.parsed()
        XCTAssertEqual(input.sku, "AB-1")
        XCTAssertEqual(input.name, "Iced Mocha")
        XCTAssertEqual(input.categoryId, 3)
        XCTAssertEqual(input.price, 15000)
        XCTAssertEqual(input.cost, 5250)
        XCTAssertEqual(input.stock, 10)
        XCTAssertEqual(input.lowStockAt, 5)
    }

    func testProductFormRejectsBadInput() {
        let good = ProductForm(sku: "A1", name: "Tea", categoryId: nil, price: "10", cost: "", stock: "", lowStockAt: "")
        XCTAssertNoThrow(try good.parsed())

        let noName = ProductForm(sku: "A1", name: "   ", categoryId: nil, price: "10", cost: "", stock: "", lowStockAt: "")
        let noSku = ProductForm(sku: "", name: "Tea", categoryId: nil, price: "10", cost: "", stock: "", lowStockAt: "")
        let longSku = ProductForm(sku: String(repeating: "A", count: 41), name: "Tea", categoryId: nil, price: "10", cost: "", stock: "", lowStockAt: "")
        let zeroPrice = ProductForm(sku: "A1", name: "Tea", categoryId: nil, price: "0", cost: "", stock: "", lowStockAt: "")
        let textPrice = ProductForm(sku: "A1", name: "Tea", categoryId: nil, price: "abc", cost: "", stock: "", lowStockAt: "")
        let negativeStock = ProductForm(sku: "A1", name: "Tea", categoryId: nil, price: "10", cost: "", stock: "-1", lowStockAt: "")

        for form in [noName, noSku, longSku, zeroPrice, textPrice, negativeStock] {
            XCTAssertThrowsError(try form.parsed()) { error in
                XCTAssertTrue(error is FormError)
            }
        }
    }

    // MARK: Roles

    func testRolePermissions() {
        let cashier = SessionUser(id: 1, username: "c", fullName: "C", role: "cashier")
        let admin = SessionUser(id: 2, username: "a", fullName: "A", role: "admin")
        let demo = SessionUser(id: 3, username: "d", fullName: "D", role: "demo")

        XCTAssertFalse(cashier.isAdmin)
        XCTAssertEqual(cashier.maxDiscountPercent, 10)
        XCTAssertTrue(admin.isAdmin)
        XCTAssertEqual(admin.maxDiscountPercent, 100)
        XCTAssertTrue(demo.isAdmin)

        XCTAssertTrue(admin.canManageStaff)
        XCTAssertFalse(demo.canManageStaff)
        XCTAssertFalse(cashier.canManageStaff)
    }

    // MARK: Config

    func testTimezoneOffsetParsing() {
        XCTAssertEqual(ShopConfig.parseOffset("+08:00"), 28800)
        XCTAssertEqual(ShopConfig.parseOffset("-05:30"), -19800)
        XCTAssertEqual(ShopConfig.parseOffset("+14:00"), 50400)
        for bad in ["+15:00", "08:00", "+8:00", "+08:60", "abc", ""] {
            XCTAssertNil(ShopConfig.parseOffset(bad), "should reject: \(bad)")
        }
    }

    // MARK: Dates

    func testDateHelpers() {
        XCTAssertTrue(DateTools.isValid("2026-12-07"))
        XCTAssertFalse(DateTools.isValid("hello"))
        XCTAssertFalse(DateTools.isValid(""))
        XCTAssertFalse(DateTools.isValid(nil))

        XCTAssertEqual(DateTools.range(from: "2026-12-05", to: "2026-12-07"),
                       ["2026-12-05", "2026-12-06", "2026-12-07"])
        XCTAssertEqual(DateTools.range(from: "2026-12-07", to: "2026-12-05"), [])
        XCTAssertEqual(DateTools.shortLabel("2026-12-05"), "Dec 5")
    }

    // MARK: CSV export

    func testCSVEscaping() {
        XCTAssertEqual(CSV.cell("hello"), "hello")
        XCTAssertEqual(CSV.cell("a,b"), "\"a,b\"")
        XCTAssertEqual(CSV.cell("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(CSV.cell("=SUM(A1)"), "'=SUM(A1)")
        XCTAssertEqual(CSV.row(["a", "b,c"]), "a,\"b,c\"\n")
    }

    // MARK: Labels

    func testOrderNumbersAndPaymentLabels() {
        XCTAssertEqual(Store.orderNo(42), "SP-000042")
        XCTAssertEqual(Store.orderNo(1234567), "SP-1234567")
        XCTAssertEqual(Store.methodLabel("cash"), "Cash")
        XCTAssertEqual(Store.methodLabel("gcash"), "GCash")
        XCTAssertEqual(Store.methodLabel("card"), "Card")
    }
}

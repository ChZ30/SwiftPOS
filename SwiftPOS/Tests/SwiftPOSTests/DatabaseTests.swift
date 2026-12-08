import XCTest
import Vapor
import MySQLKit
@testable import SwiftPOS

// These tests use a REAL MySQL database. They are skipped unless TEST_DB_HOST is set.
//
// Locally:   docker exec mysql-demo mysql -uroot -psecret -e "CREATE DATABASE IF NOT EXISTS swiftpos_test"
//            TEST_DB_HOST=127.0.0.1 swift test
// In CI:     the workflow starts a MySQL container and sets the same variables.
//
// Every test starts by DELETING every table in the test database, so the database name must
// contain the word "test". Never point TEST_DB_NAME at real data.

private struct TestDatabaseSetup: Error, CustomStringConvertible {
    let description: String
}

private final class TestEnv {
    let group: MultiThreadedEventLoopGroup
    let pools: EventLoopGroupConnectionPool<MySQLConnectionSource>
    let store: Store
    let adminId: Int

    init(group: MultiThreadedEventLoopGroup, pools: EventLoopGroupConnectionPool<MySQLConnectionSource>,
         store: Store, adminId: Int) {
        self.group = group
        self.pools = pools
        self.store = store
        self.adminId = adminId
    }

    static func make() async throws -> TestEnv {
        let env = ProcessInfo.processInfo.environment
        guard let host = env["TEST_DB_HOST"], !host.isEmpty else {
            throw XCTSkip("Database tests are skipped. Set TEST_DB_HOST to run them (see the top of DatabaseTests.swift).")
        }
        let name = env["TEST_DB_NAME"] ?? "swiftpos_test"
        guard name.lowercased().contains("test") else {
            throw TestDatabaseSetup(description: "Refusing to run: TEST_DB_NAME must contain \"test\", because these tests delete every table.")
        }
        let configuration = MySQLConfiguration(
            hostname: host,
            port: Int(env["TEST_DB_PORT"] ?? "") ?? 3306,
            username: env["TEST_DB_USER"] ?? "root",
            password: env["TEST_DB_PASSWORD"] ?? "secret",
            database: name,
            tlsConfiguration: nil
        )
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 2)
        // Several connections per loop, so two sales can really run at the same moment.
        let pools = EventLoopGroupConnectionPool(
            source: MySQLConnectionSource(configuration: configuration),
            maxConnectionsPerEventLoop: 4,
            on: group
        )
        let store = Store(pools: pools, db: pools.database(logger: Logger(label: "tests")), config: ShopConfig.load())
        do {
            for table in ["stock_movements", "day_closings", "order_items", "orders", "products", "categories", "pos_users"] {
                try await store.q("DROP TABLE IF EXISTS \(table)")
            }
            try await store.migrate(requireSecrets: false)
            let admin = try await store.q("SELECT id FROM pos_users WHERE username = 'admin'").first?.intValue("id") ?? 0
            return TestEnv(group: group, pools: pools, store: store, adminId: admin)
        } catch {
            try? pools.syncShutdownGracefully()
            try? group.syncShutdownGracefully()
            throw error
        }
    }

    func shutdown() {
        try? pools.syncShutdownGracefully()
        try? group.syncShutdownGracefully()
    }

    /// Creates a product that costs PHP 100.00 and returns its id.
    func addProduct(sku: String, stock: Int) async throws -> Int {
        let input = ProductInput(sku: sku, name: "Test " + sku, categoryId: nil, price: 10000, cost: 5000,
                                 stock: stock, lowStockAt: 1)
        try await store.createProduct(input, by: adminId)
        return try await store.q("SELECT id FROM products WHERE sku = ?", [.s(sku)]).first?.intValue("id") ?? 0
    }

    func stock(of id: Int) async throws -> Int {
        try await store.q("SELECT stock FROM products WHERE id = ?", [.i(id)]).first?.intValue("stock") ?? -1
    }

    /// Runs a query that returns one number in a column called c.
    func number(_ sql: String, _ binds: [MySQLData] = []) async throws -> Int {
        try await store.q(sql, binds).first?.intValue("c") ?? -1
    }

    func orderCount() async throws -> Int {
        try await number("SELECT COUNT(*) AS c FROM orders")
    }

    @discardableResult
    func sell(_ items: [(Int, Int)]) async throws -> CheckoutResult {
        let request = CheckoutRequest(
            items: items.map { CartLine(productId: $0.0, qty: $0.1) },
            discountType: "none", discountValue: 0, paymentMethod: "cash", tendered: 100_000_000
        )
        return try await store.checkout(request, cashierId: adminId, maxDiscountPercent: 100)
    }
}

/// Runs the work and hands back the error it threw (nil if it worked).
private func failure(_ work: () async throws -> Void) async -> Error? {
    do {
        try await work()
        return nil
    } catch {
        return error
    }
}

/// Starts the same work `times` times at once and counts how many succeeded.
private func runTogether(_ times: Int, _ work: @escaping () async throws -> Void) async -> Int {
    await withTaskGroup(of: Bool.self) { group -> Int in
        for _ in 0..<times {
            group.addTask { (try? await work()) != nil }
        }
        var succeeded = 0
        for await ok in group where ok { succeeded += 1 }
        return succeeded
    }
}

final class DatabaseTests: XCTestCase {

    func testASaleReducesStockAndWritesAHistoryLine() async throws {
        let env = try await TestEnv.make()
        defer { env.shutdown() }
        let id = try await env.addProduct(sku: "T-SALE", stock: 5)

        let result = try await env.sell([(id, 2)])

        let stock = try await env.stock(of: id)
        XCTAssertEqual(stock, 3)
        let lines = try await env.store.q(
            "SELECT change_qty, stock_after, order_id FROM stock_movements WHERE product_id = ? AND reason = 'sale'",
            [.i(id)]
        )
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines.first?.intValue("change_qty"), -2)
        XCTAssertEqual(lines.first?.intValue("stock_after"), 3)
        XCTAssertEqual(lines.first?.intValue("order_id"), result.orderId)
    }

    func testTwoSalesCannotBothBuyTheLastItem() async throws {
        let env = try await TestEnv.make()
        defer { env.shutdown() }
        let id = try await env.addProduct(sku: "T-LAST", stock: 1)

        let succeeded = await runTogether(2) { try await env.sell([(id, 1)]) }

        XCTAssertEqual(succeeded, 1, "exactly one of the two sales should go through")
        let stock = try await env.stock(of: id)
        XCTAssertEqual(stock, 0)
        let orders = try await env.orderCount()
        XCTAssertEqual(orders, 1)
    }

    func testManySalesAtOnceNeverSellMoreThanTheStock() async throws {
        let env = try await TestEnv.make()
        defer { env.shutdown() }
        let id = try await env.addProduct(sku: "T-RUSH", stock: 5)

        let succeeded = await runTogether(12) { try await env.sell([(id, 1)]) }

        XCTAssertEqual(succeeded, 5)
        let stock = try await env.stock(of: id)
        XCTAssertEqual(stock, 0)
        let orders = try await env.orderCount()
        XCTAssertEqual(orders, 5)
    }

    func testSellingMoreThanTheStockIsRefusedWithAConflict() async throws {
        let env = try await TestEnv.make()
        defer { env.shutdown() }
        let id = try await env.addProduct(sku: "T-FEW", stock: 2)

        let error = await failure { try await env.sell([(id, 3)]) }

        XCTAssertEqual((error as? Abort)?.status, .conflict)
        let stock = try await env.stock(of: id)
        XCTAssertEqual(stock, 2)
    }

    func testASaleIsAllOrNothing() async throws {
        let env = try await TestEnv.make()
        defer { env.shutdown() }
        let plenty = try await env.addProduct(sku: "T-PLENTY", stock: 5)
        let none = try await env.addProduct(sku: "T-NONE", stock: 0)

        let error = await failure { try await env.sell([(plenty, 1), (none, 1)]) }

        XCTAssertNotNil(error)
        let stock = try await env.stock(of: plenty)
        XCTAssertEqual(stock, 5, "the first item must not be taken when the second one fails")
        let orders = try await env.orderCount()
        XCTAssertEqual(orders, 0)
        let saleLines = try await env.number("SELECT COUNT(*) AS c FROM stock_movements WHERE reason = 'sale'")
        XCTAssertEqual(saleLines, 0)
    }

    func testVoidingPutsTheStockBackExactlyOnce() async throws {
        let env = try await TestEnv.make()
        defer { env.shutdown() }
        let id = try await env.addProduct(sku: "T-VOID", stock: 10)
        let result = try await env.sell([(id, 3)])
        let afterSale = try await env.stock(of: id)
        XCTAssertEqual(afterSale, 7)

        try await env.store.voidOrder(id: result.orderId, by: env.adminId)

        let afterVoid = try await env.stock(of: id)
        XCTAssertEqual(afterVoid, 10)
        let status = try await env.store.q("SELECT status FROM orders WHERE id = ?", [.i(result.orderId)])
            .first?.stringValue("status")
        XCTAssertEqual(status, "voided")

        let second = await failure { try await env.store.voidOrder(id: result.orderId, by: env.adminId) }
        XCTAssertNotNil(second, "voiding the same order twice must be refused")
        let afterSecond = try await env.stock(of: id)
        XCTAssertEqual(afterSecond, 10, "the stock must not be added back a second time")
    }

    func testRemovingStockNeverGoesBelowZero() async throws {
        let env = try await TestEnv.make()
        defer { env.shutdown() }
        let id = try await env.addProduct(sku: "T-REMOVE", stock: 5)

        let tooMany = await failure { try await env.store.adjustStock(id: id, delta: -6, by: env.adminId) }
        XCTAssertTrue(tooMany is FormError)
        let unchanged = try await env.stock(of: id)
        XCTAssertEqual(unchanged, 5)

        try await env.store.adjustStock(id: id, delta: -5, by: env.adminId)
        let empty = try await env.stock(of: id)
        XCTAssertEqual(empty, 0)

        let oneMore = await failure { try await env.store.adjustStock(id: id, delta: -1, by: env.adminId) }
        XCTAssertTrue(oneMore is FormError)
    }

    func testRestocksAtTheSameTimeDoNotLoseAnyUpdate() async throws {
        let env = try await TestEnv.make()
        defer { env.shutdown() }
        let id = try await env.addProduct(sku: "T-RESTOCK", stock: 0)

        let succeeded = await runTogether(10) { try await env.store.adjustStock(id: id, delta: 1, by: env.adminId) }

        XCTAssertEqual(succeeded, 10)
        let stock = try await env.stock(of: id)
        XCTAssertEqual(stock, 10)
        let logged = try await env.number(
            "SELECT CAST(COALESCE(SUM(change_qty), 0) AS SIGNED) AS c FROM stock_movements WHERE product_id = ?", [.i(id)]
        )
        XCTAssertEqual(logged, 10)
    }

    func testArchivedProductsCannotBeRestocked() async throws {
        let env = try await TestEnv.make()
        defer { env.shutdown() }
        let id = try await env.addProduct(sku: "T-ARCH", stock: 3)
        try await env.store.setProductActive(id: id, active: false)

        let error = await failure { try await env.store.adjustStock(id: id, delta: 1, by: env.adminId) }

        XCTAssertTrue(error is FormError)
        let stock = try await env.stock(of: id)
        XCTAssertEqual(stock, 3)
    }

    func testStockHistoryAlwaysAddsUpToTheCurrentStock() async throws {
        let env = try await TestEnv.make()
        defer { env.shutdown() }
        let id = try await env.addProduct(sku: "T-LEDGER", stock: 10)   // +10 opening stock
        let sale = try await env.sell([(id, 3)])                         // -3
        try await env.store.adjustStock(id: id, delta: 5, by: env.adminId)   // +5
        try await env.store.adjustStock(id: id, delta: -2, by: env.adminId)  // -2
        try await env.store.voidOrder(id: sale.orderId, by: env.adminId)     // +3

        let stock = try await env.stock(of: id)
        let logged = try await env.number(
            "SELECT CAST(COALESCE(SUM(change_qty), 0) AS SIGNED) AS c FROM stock_movements WHERE product_id = ?", [.i(id)]
        )
        XCTAssertEqual(stock, 13)
        XCTAssertEqual(logged, stock, "the history must add up to the stock on the shelf")
    }
}

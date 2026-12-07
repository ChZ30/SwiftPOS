import Vapor
import MySQLKit
import NIOCore
import Foundation

/// All database access lives here. Every query is parameterised (no string-built SQL
/// from user input), money is stored as integer centavos, and checkout/void run inside
/// real transactions with row locks so stock can never go negative.
struct Store {
    let pools: EventLoopGroupConnectionPool<MySQLConnectionSource>
    let db: MySQLDatabase
    let config: ShopConfig

    // MARK: Basics

    @discardableResult
    func q(_ sql: String, _ binds: [MySQLData] = []) async throws -> [MySQLRow] {
        try await db.query(sql, binds).get()
    }

    static func orderNo(_ id: Int) -> String {
        let s = String(id)
        return "SP-" + String(repeating: "0", count: max(0, 6 - s.count)) + s
    }

    static func methodLabel(_ m: String) -> String {
        switch m {
        case "cash": return "Cash"
        case "card": return "Card"
        case "gcash": return "GCash"
        default: return m.capitalized
        }
    }

    /// SQL fragment converting a UTC column to the shop's local time.
    /// `tzOffset` is validated in ShopConfig, so interpolating it is safe.
    func local(_ column: String) -> String {
        "CONVERT_TZ(\(column), '+00:00', '\(config.tzOffset)')"
    }

    func dateString(daysAgo n: Int = 0) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: config.tzSeconds)
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date().addingTimeInterval(TimeInterval(-n * 86_400)))
    }

    static func runSequentially<T>(
        _ items: [T],
        on loop: EventLoop,
        _ body: @escaping (T) -> EventLoopFuture<Void>
    ) -> EventLoopFuture<Void> {
        items.reduce(loop.makeSucceededFuture(())) { acc, item in
            acc.flatMap { body(item) }
        }
    }

    // MARK: Schema + seed data

    func migrate(requireSecrets: Bool = false) async throws {
        let statements = [
            """
            CREATE TABLE IF NOT EXISTS pos_users (
                id INT AUTO_INCREMENT PRIMARY KEY,
                username VARCHAR(50) NOT NULL UNIQUE,
                full_name VARCHAR(100) NOT NULL,
                password_hash VARCHAR(100) NOT NULL,
                role VARCHAR(20) NOT NULL DEFAULT 'cashier',
                created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS categories (
                id INT AUTO_INCREMENT PRIMARY KEY,
                name VARCHAR(60) NOT NULL UNIQUE
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS products (
                id INT AUTO_INCREMENT PRIMARY KEY,
                sku VARCHAR(40) NOT NULL UNIQUE,
                name VARCHAR(120) NOT NULL,
                category_id INT NULL,
                price_cents INT NOT NULL,
                cost_cents INT NOT NULL DEFAULT 0,
                stock INT NOT NULL DEFAULT 0,
                low_stock_at INT NOT NULL DEFAULT 5,
                active TINYINT(1) NOT NULL DEFAULT 1,
                created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
                FOREIGN KEY (category_id) REFERENCES categories(id) ON DELETE SET NULL
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS orders (
                id INT AUTO_INCREMENT PRIMARY KEY,
                cashier_id INT NOT NULL,
                subtotal_cents INT NOT NULL,
                discount_cents INT NOT NULL DEFAULT 0,
                tax_cents INT NOT NULL DEFAULT 0,
                total_cents INT NOT NULL,
                tendered_cents INT NOT NULL,
                change_cents INT NOT NULL DEFAULT 0,
                payment_method VARCHAR(20) NOT NULL,
                status VARCHAR(20) NOT NULL DEFAULT 'completed',
                created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
                voided_at DATETIME NULL,
                INDEX idx_orders_created (created_at),
                FOREIGN KEY (cashier_id) REFERENCES pos_users(id)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS order_items (
                id INT AUTO_INCREMENT PRIMARY KEY,
                order_id INT NOT NULL,
                product_id INT NOT NULL,
                sku VARCHAR(40) NOT NULL,
                name VARCHAR(120) NOT NULL,
                unit_price_cents INT NOT NULL,
                unit_cost_cents INT NOT NULL DEFAULT 0,
                qty INT NOT NULL,
                line_cents INT NOT NULL,
                FOREIGN KEY (order_id) REFERENCES orders(id) ON DELETE CASCADE,
                FOREIGN KEY (product_id) REFERENCES products(id)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS stock_movements (
                id INT AUTO_INCREMENT PRIMARY KEY,
                product_id INT NOT NULL,
                change_qty INT NOT NULL,
                stock_after INT NOT NULL,
                reason VARCHAR(20) NOT NULL,
                note VARCHAR(200) NOT NULL DEFAULT '',
                order_id INT NULL,
                user_id INT NULL,
                created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
                INDEX idx_stock_product (product_id, id),
                INDEX idx_stock_created (created_at)
            )
            """,
            """
            CREATE TABLE IF NOT EXISTS day_closings (
                business_date DATE NOT NULL PRIMARY KEY,
                opening_float_cents INT NOT NULL DEFAULT 0,
                expected_cash_cents INT NOT NULL,
                counted_cash_cents INT NOT NULL,
                difference_cents INT NOT NULL,
                note VARCHAR(200) NOT NULL DEFAULT '',
                closed_by INT NULL,
                closed_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP
            )
            """
        ]
        for sql in statements {
            try await db.simpleQuery(sql).get()
        }

        // Seed users on first run.
        let userCount = try await q("SELECT COUNT(*) AS c FROM pos_users").first?.intValue("c") ?? 0
        if userCount == 0 {
            // In production the built-in passwords (they are in the public source code) must never be used.
            if requireSecrets && !SecretsPolicy.isAcceptable(Environment.get("ADMIN_PASSWORD")) {
                throw StartupError(message: "Refusing to start: set ADMIN_PASSWORD (at least 8 characters, not a well-known default) before running in production.")
            }
            let adminPassword = Environment.get("ADMIN_PASSWORD") ?? "admin123"
            try await q(
                "INSERT INTO pos_users (username, full_name, password_hash, role) VALUES (?, ?, ?, 'admin')",
                [.s("admin"), .s("Store Admin"), .s(try Bcrypt.hash(adminPassword))]
            )
            let cashierPassword = Environment.get("CASHIER_PASSWORD")
            if !requireSecrets || SecretsPolicy.isAcceptable(cashierPassword) {
                try await q(
                    "INSERT INTO pos_users (username, full_name, password_hash, role) VALUES (?, ?, ?, 'cashier')",
                    [.s("cashier"), .s("Demo Cashier"), .s(try Bcrypt.hash(cashierPassword ?? "cashier123"))]
                )
            } else {
                db.logger.warning("CASHIER_PASSWORD is missing or too weak, so the sample cashier account was not created.")
            }
        }

        // Optional public demo login: every admin feature except account changes.
        // Set DEMO_PASSWORD to create it (or to refresh its password on each start).
        if let demoPassword = Environment.get("DEMO_PASSWORD"), demoPassword.count >= 6 {
            let demoHash = try Bcrypt.hash(demoPassword)
            let existing = try await q("SELECT id FROM pos_users WHERE username = 'demo'")
            if existing.first == nil {
                try await q(
                    "INSERT INTO pos_users (username, full_name, password_hash, role) VALUES (?, ?, ?, 'demo')",
                    [.s("demo"), .s("Demo Visitor"), .s(demoHash)]
                )
            } else {
                try await q(
                    "UPDATE pos_users SET password_hash = ?, role = 'demo' WHERE username = 'demo'",
                    [.s(demoHash)]
                )
            }
        }

        // Seed a demo catalogue on first run.
        let productCount = try await q("SELECT COUNT(*) AS c FROM products").first?.intValue("c") ?? 0
        if productCount == 0 {
            for name in ["Coffee", "Non-Coffee", "Pastries", "Meals"] {
                try await q("INSERT IGNORE INTO categories (name) VALUES (?)", [.s(name)])
            }
            // (sku, name, category, price ₱, cost ₱, stock, low-stock threshold)
            let seed: [(String, String, String, Int, Int, Int, Int)] = [
                ("COF-001", "Espresso", "Coffee", 90, 25, 60, 10),
                ("COF-002", "Americano", "Coffee", 110, 30, 60, 10),
                ("COF-003", "Cafe Latte", "Coffee", 140, 45, 50, 10),
                ("COF-004", "Caramel Macchiato", "Coffee", 160, 55, 40, 10),
                ("COF-005", "Spanish Latte", "Coffee", 150, 50, 40, 10),
                ("COF-006", "Iced Mocha", "Coffee", 155, 52, 35, 10),
                ("NCF-001", "Matcha Latte", "Non-Coffee", 150, 55, 30, 8),
                ("NCF-002", "Chocolate Milk", "Non-Coffee", 120, 40, 30, 8),
                ("NCF-003", "Fresh Lemonade", "Non-Coffee", 95, 25, 45, 8),
                ("PAS-001", "Butter Croissant", "Pastries", 85, 30, 24, 6),
                ("PAS-002", "Blueberry Muffin", "Pastries", 90, 32, 18, 6),
                ("PAS-003", "Ube Cheese Pandesal", "Pastries", 45, 15, 40, 10),
                ("PAS-004", "Chocolate Chip Cookie", "Pastries", 70, 22, 5, 8),
                ("MEL-001", "Chicken Sandwich", "Meals", 165, 70, 15, 5),
                ("MEL-002", "Tuna Melt", "Meals", 155, 65, 4, 5),
                ("MEL-003", "Pesto Pasta", "Meals", 195, 80, 12, 5)
            ]
            for p in seed {
                try await q(
                    """
                    INSERT INTO products (sku, name, category_id, price_cents, cost_cents, stock, low_stock_at)
                    VALUES (?, ?, (SELECT id FROM categories WHERE name = ?), ?, ?, ?, ?)
                    """,
                    [.s(p.0), .s(p.1), .s(p.2), .i(p.3 * 100), .i(p.4 * 100), .i(p.5), .i(p.6)]
                )
            }
        }

        // Stock history: the first time it runs, today's stock becomes the opening balance.
        let historyCount = try await q("SELECT COUNT(*) AS c FROM stock_movements").first?.intValue("c") ?? 0
        if historyCount == 0 {
            try await q(
                """
                INSERT INTO stock_movements (product_id, change_qty, stock_after, reason, note)
                SELECT id, stock, stock, 'initial', 'Opening balance' FROM products WHERE stock > 0
                """
            )
        }
    }

    // MARK: Staff

    func findUser(username: String) async throws -> (user: StaffUser, hash: String)? {
        let rows = try await q(
            """
            SELECT id, username, full_name, role, password_hash,
                   DATE_FORMAT(created_at, '%Y-%m-%d') AS created
            FROM pos_users WHERE username = ?
            """,
            [.s(username)]
        )
        guard let row = rows.first else { return nil }
        return (StaffUser(row: row), row.stringValue("password_hash"))
    }

    func staff() async throws -> [StaffUser] {
        try await q(
            """
            SELECT id, username, full_name, role, DATE_FORMAT(created_at, '%Y-%m-%d') AS created
            FROM pos_users ORDER BY role, full_name
            """
        ).map { StaffUser(row: $0) }
    }

    func createUser(username: String, fullName: String, password: String, role: String) async throws {
        let exists = try await q("SELECT id FROM pos_users WHERE username = ?", [.s(username)])
        guard exists.isEmpty else { throw FormError(message: "That username is already taken") }
        try await q(
            "INSERT INTO pos_users (username, full_name, password_hash, role) VALUES (?, ?, ?, ?)",
            [.s(username), .s(fullName), .s(try Bcrypt.hash(password)), .s(role)]
        )
    }

    func setPassword(userId: Int, password: String) async throws {
        try await q("UPDATE pos_users SET password_hash = ? WHERE id = ?", [.s(try Bcrypt.hash(password)), .i(userId)])
    }

    func deleteUser(id: Int) async throws {
        try await q("DELETE FROM pos_users WHERE id = ?", [.i(id)])
    }

    // MARK: Categories

    func categories() async throws -> [Category] {
        try await q(
            """
            SELECT c.id, c.name, COUNT(p.id) AS n
            FROM categories c LEFT JOIN products p ON p.category_id = c.id AND p.active = 1
            GROUP BY c.id, c.name ORDER BY c.name
            """
        ).map { Category(id: $0.intValue("id"), name: $0.stringValue("name"), productCount: $0.intValue("n")) }
    }

    func addCategory(name: String) async throws {
        let exists = try await q("SELECT id FROM categories WHERE name = ?", [.s(name)])
        guard exists.isEmpty else { throw FormError(message: "Category already exists") }
        try await q("INSERT INTO categories (name) VALUES (?)", [.s(name)])
    }

    func deleteCategory(id: Int) async throws {
        try await q("DELETE FROM categories WHERE id = ?", [.i(id)])
    }

    // MARK: Products

    private static let productSelect = """
        SELECT p.id, p.sku, p.name, p.category_id, COALESCE(c.name, 'Uncategorized') AS category,
               p.price_cents, p.cost_cents, p.stock, p.low_stock_at, p.active
        FROM products p LEFT JOIN categories c ON c.id = p.category_id
        """

    func products(search: String = "", activeOnly: Bool = false) async throws -> [Product] {
        var sql = Store.productSelect + " WHERE 1 = 1"
        var binds: [MySQLData] = []
        if activeOnly { sql += " AND p.active = 1" }
        if !search.isEmpty {
            sql += " AND (p.name LIKE ? OR p.sku LIKE ?)"
            binds.append(.s("%\(search)%"))
            binds.append(.s("%\(search)%"))
        }
        sql += " ORDER BY p.active DESC, p.name"
        return try await q(sql, binds).map { Product(row: $0) }
    }

    func product(id: Int) async throws -> Product? {
        try await q(Store.productSelect + " WHERE p.id = ?", [.i(id)]).first.map { Product(row: $0) }
    }

    func lowStock(limit: Int = 8) async throws -> [Product] {
        try await q(
            Store.productSelect + " WHERE p.active = 1 AND p.stock <= p.low_stock_at ORDER BY p.stock, p.name LIMIT ?",
            [.i(limit)]
        ).map { Product(row: $0) }
    }

    func lowStockCount() async throws -> Int {
        try await q("SELECT COUNT(*) AS c FROM products WHERE active = 1 AND stock <= low_stock_at").first?.intValue("c") ?? 0
    }

    func createProduct(_ p: ProductInput, by userId: Int = 0) async throws {
        let dup = try await q("SELECT id FROM products WHERE sku = ?", [.s(p.sku)])
        guard dup.isEmpty else { throw FormError(message: "SKU “\(p.sku)” already exists") }
        try await q(
            """
            INSERT INTO products (sku, name, category_id, price_cents, cost_cents, stock, low_stock_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            [.s(p.sku), .s(p.name), p.categoryId.map { .i($0) } ?? .null, .i(p.price), .i(p.cost), .i(p.stock), .i(p.lowStockAt)]
        )
        if p.stock > 0, let created = try await q("SELECT id FROM products WHERE sku = ?", [.s(p.sku)]).first {
            try await logMovement(productId: created.intValue("id"), change: p.stock, after: p.stock,
                                  reason: "initial", userId: userId)
        }
    }

    /// Edits the details of a product. Stock is deliberately NOT part of this update: the number on the
    /// form can be out of date (a sale may happen while it is open), so stock only changes through
    /// restock/removal, sales, voids and the opening balance, each of which writes a history line.
    func updateProduct(id: Int, _ p: ProductInput, by userId: Int = 0) async throws {
        guard try await isActive(id: id) else {
            throw FormError(message: "Archived products can't be edited. Restore the product first.")
        }
        let dup = try await q("SELECT id FROM products WHERE sku = ? AND id <> ?", [.s(p.sku), .i(id)])
        guard dup.isEmpty else { throw FormError(message: "SKU “\(p.sku)” already exists") }
        try await q(
            """
            UPDATE products SET sku = ?, name = ?, category_id = ?, price_cents = ?, cost_cents = ?,
                   low_stock_at = ? WHERE id = ?
            """,
            [.s(p.sku), .s(p.name), p.categoryId.map { .i($0) } ?? .null, .i(p.price), .i(p.cost), .i(p.lowStockAt), .i(id)]
        )
    }

    func isActive(id: Int) async throws -> Bool {
        let rows = try await q("SELECT active FROM products WHERE id = ?", [.i(id)])
        return rows.first?.intValue("active") == 1
    }

    func setProductActive(id: Int, active: Bool) async throws {
        try await q("UPDATE products SET active = ? WHERE id = ?", [.i(active ? 1 : 0), .i(id)])
    }

    /// Add (positive) or remove (negative) stock. Archived products can't be changed, and you can never
    /// remove more than is on hand. The product row is locked while this runs, so a sale at the same
    /// moment can't slip in between the check and the change, and the history shows the true stock.
    func adjustStock(id: Int, delta: Int, by userId: Int = 0) async throws {
        try await pools.withConnection { (conn: MySQLConnection) -> EventLoopFuture<Void> in
            let work: EventLoopFuture<Void> = conn.simpleQuery("START TRANSACTION")
                .flatMap { (_: [MySQLRow]) -> EventLoopFuture<[MySQLRow]> in
                    conn.query("SELECT stock, active FROM products WHERE id = ? FOR UPDATE", [.i(id)])
                }
                .flatMapThrowing { (rows: [MySQLRow]) -> Void in
                    guard let row = rows.first else { throw FormError(message: "Product not found") }
                    guard row.intValue("active") == 1 else {
                        throw FormError(message: "Archived products can't be restocked. Restore the product first.")
                    }
                    let stock = row.intValue("stock")
                    guard stock + delta >= 0 else {
                        throw FormError(message: "Only \(stock) in stock, so you can remove at most \(stock).")
                    }
                }
                .flatMap { (_: Void) -> EventLoopFuture<[MySQLRow]> in
                    conn.query("UPDATE products SET stock = stock + ? WHERE id = ?", [.i(delta), .i(id)])
                }
                .flatMap { (_: [MySQLRow]) -> EventLoopFuture<Void> in
                    Store.logMovementTx(on: conn, productId: id, change: delta,
                                        reason: delta > 0 ? "restock" : "removal", orderId: nil, userId: userId)
                }
                .flatMap { (_: Void) -> EventLoopFuture<[MySQLRow]> in
                    conn.simpleQuery("COMMIT")
                }
                .map { (_: [MySQLRow]) -> Void in () }
            return work.flatMapError { (error: Error) -> EventLoopFuture<Void> in
                conn.simpleQuery("ROLLBACK").flatMapThrowing { (_: [MySQLRow]) -> Void in
                    throw error
                }
            }
        }.get()
    }

    /// Permanent delete: only for archived products that were never sold.
    /// Sold products stay archived so receipts, reports and voids keep working.
    func deleteProduct(id: Int) async throws {
        let rows = try await q("SELECT active FROM products WHERE id = ?", [.i(id)])
        guard let row = rows.first else { throw FormError(message: "Product not found") }
        guard row.intValue("active") == 0 else {
            throw FormError(message: "Archive the product first, then you can delete it.")
        }
        let sold = try await q("SELECT COUNT(*) AS c FROM order_items WHERE product_id = ?", [.i(id)]).first?.intValue("c") ?? 0
        guard sold == 0 else {
            throw FormError(message: "This product is on past orders, so it can't be deleted. Leave it archived to keep your sales history.")
        }
        try await q("DELETE FROM stock_movements WHERE product_id = ?", [.i(id)])
        try await q("DELETE FROM products WHERE id = ?", [.i(id)])
    }

    // MARK: Checkout

    private struct PlanLine {
        let productId: Int
        let sku: String
        let name: String
        let price: Int
        let cost: Int
        let qty: Int
    }

    private struct Plan {
        let lines: [PlanLine]
        let subtotal: Int
        let discount: Int
        let tax: Int
        let total: Int
        let tendered: Int
        let change: Int
    }

    /// Prices everything from the locked database rows. The browser only sends
    /// product ids and quantities, never prices.
    private static func buildPlan(
        rows: [MySQLRow],
        merged: [Int: Int],
        request r: CheckoutRequest,
        taxRate: Int,
        maxDiscountPercent: Int
    ) throws -> Plan {
        var byId: [Int: MySQLRow] = [:]
        for row in rows { byId[row.intValue("id")] = row }

        var lines: [PlanLine] = []
        var subtotal = 0
        for id in merged.keys.sorted() {
            let qty = merged[id] ?? 0
            guard let row = byId[id], row.intValue("active") == 1 else {
                throw Abort(.badRequest, reason: "A product in the cart is no longer available")
            }
            let name = row.stringValue("name")
            let stock = row.intValue("stock")
            guard stock >= qty else {
                throw Abort(.conflict, reason: "Not enough stock for \(name) (only \(stock) left)")
            }
            let price = row.intValue("price_cents")
            lines.append(PlanLine(productId: id, sku: row.stringValue("sku"), name: name,
                                  price: price, cost: row.intValue("cost_cents"), qty: qty))
            subtotal += price * qty
        }

        let discount = try Pricing.discount(
            type: r.discountType, value: r.discountValue, subtotal: subtotal, maxPercent: maxDiscountPercent
        )

        let total = subtotal - discount
        guard total > 0 else { throw Abort(.badRequest, reason: "Total must be greater than zero") }

        // Prices are VAT-inclusive: VAT is the portion of the total above the net amount.
        let tax = Pricing.tax(total: total, rate: taxRate)

        var tendered = total
        var change = 0
        if r.paymentMethod == "cash" {
            guard r.tendered >= total else { throw Abort(.badRequest, reason: "Cash tendered is less than the total") }
            tendered = r.tendered
            change = r.tendered - total
        }
        return Plan(lines: lines, subtotal: subtotal, discount: discount, tax: tax, total: total,
                    tendered: tendered, change: change)
    }

    func checkout(_ r: CheckoutRequest, cashierId: Int, maxDiscountPercent: Int) async throws -> CheckoutResult {
        var merged: [Int: Int] = [:]
        for line in r.items {
            guard line.qty >= 1, line.qty <= 999 else { throw Abort(.badRequest, reason: "Invalid quantity") }
            merged[line.productId, default: 0] += line.qty
        }
        guard !merged.isEmpty, merged.count <= 100 else { throw Abort(.badRequest, reason: "The cart is empty") }
        guard ["cash", "card", "gcash"].contains(r.paymentMethod) else {
            throw Abort(.badRequest, reason: "Invalid payment method")
        }

        let ids = merged.keys.sorted()
        let placeholders = ids.map { _ in "?" }.joined(separator: ",")
        let lockSQL = """
            SELECT id, sku, name, price_cents, cost_cents, stock, active
            FROM products WHERE id IN (\(placeholders)) ORDER BY id FOR UPDATE
            """
        let lockBinds: [MySQLData] = ids.map { .i($0) }
        let taxRate = config.taxRate
        let isCash = r.paymentMethod == "cash"
        let method = r.paymentMethod
        let request = r
        let mergedLines = merged

        let result: CheckoutResult = try await pools.withConnection { (conn: MySQLConnection) -> EventLoopFuture<CheckoutResult> in
            let work: EventLoopFuture<CheckoutResult> = conn.simpleQuery("START TRANSACTION")
                .flatMap { (_: [MySQLRow]) -> EventLoopFuture<[MySQLRow]> in
                    conn.query(lockSQL, lockBinds)
                }
                .flatMapThrowing { (rows: [MySQLRow]) -> Plan in
                    try Store.buildPlan(rows: rows, merged: mergedLines, request: request,
                                        taxRate: taxRate, maxDiscountPercent: maxDiscountPercent)
                }
                .flatMap { (plan: Plan) -> EventLoopFuture<CheckoutResult> in
                    let insertOrder = """
                        INSERT INTO orders (cashier_id, subtotal_cents, discount_cents, tax_cents, total_cents,
                                            tendered_cents, change_cents, payment_method)
                        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                        """
                    let binds: [MySQLData] = [
                        .i(cashierId), .i(plan.subtotal), .i(plan.discount), .i(plan.tax),
                        .i(plan.total), .i(plan.tendered), .i(plan.change), .s(method)
                    ]
                    return conn.query(insertOrder, binds)
                        .flatMap { (_: [MySQLRow]) -> EventLoopFuture<[MySQLRow]> in
                            conn.simpleQuery("SELECT CAST(LAST_INSERT_ID() AS SIGNED) AS id")
                        }
                        .flatMap { (idRows: [MySQLRow]) -> EventLoopFuture<CheckoutResult> in
                            let orderId = idRows.first?.intValue("id") ?? 0
                            return Store.runSequentially(plan.lines, on: conn.eventLoop) { (line: PlanLine) -> EventLoopFuture<Void> in
                                conn.query(
                                    """
                                    INSERT INTO order_items (order_id, product_id, sku, name, unit_price_cents,
                                                             unit_cost_cents, qty, line_cents)
                                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                                    """,
                                    [.i(orderId), .i(line.productId), .s(line.sku), .s(line.name),
                                     .i(line.price), .i(line.cost), .i(line.qty), .i(line.price * line.qty)]
                                )
                                .flatMap { (_: [MySQLRow]) -> EventLoopFuture<[MySQLRow]> in
                                    conn.query("UPDATE products SET stock = stock - ? WHERE id = ?",
                                               [.i(line.qty), .i(line.productId)])
                                }
                                .flatMap { (_: [MySQLRow]) -> EventLoopFuture<Void> in
                                    Store.logMovementTx(on: conn, productId: line.productId, change: -line.qty,
                                                        reason: "sale", orderId: orderId, userId: cashierId)
                                }
                            }
                            .flatMap { (_: Void) -> EventLoopFuture<[MySQLRow]> in
                                conn.simpleQuery("COMMIT")
                            }
                            .map { (_: [MySQLRow]) -> CheckoutResult in
                                CheckoutResult(
                                    orderId: orderId,
                                    orderNo: Store.orderNo(orderId),
                                    totalText: Money.format(plan.total),
                                    changeText: Money.format(plan.change),
                                    isCash: isCash
                                )
                            }
                        }
                }
            return work.flatMapError { (error: Error) -> EventLoopFuture<CheckoutResult> in
                conn.simpleQuery("ROLLBACK").flatMapThrowing { (_: [MySQLRow]) -> CheckoutResult in
                    throw error
                }
            }
        }.get()
        return result
    }

    func voidOrder(id: Int, by userId: Int = 0) async throws {
        try await pools.withConnection { (conn: MySQLConnection) -> EventLoopFuture<Void> in
            let work: EventLoopFuture<Void> = conn.simpleQuery("START TRANSACTION")
                .flatMap { (_: [MySQLRow]) -> EventLoopFuture<[MySQLRow]> in
                    conn.query("SELECT status FROM orders WHERE id = ? FOR UPDATE", [.i(id)])
                }
                .flatMapThrowing { (rows: [MySQLRow]) -> Void in
                    guard let row = rows.first else { throw Abort(.notFound, reason: "Order not found") }
                    guard row.stringValue("status") == "completed" else {
                        throw Abort(.badRequest, reason: "This order is already voided")
                    }
                }
                .flatMap { (_: Void) -> EventLoopFuture<[MySQLRow]> in
                    conn.query("SELECT product_id, qty FROM order_items WHERE order_id = ?", [.i(id)])
                }
                .flatMap { (items: [MySQLRow]) -> EventLoopFuture<Void> in
                    Store.runSequentially(items, on: conn.eventLoop) { (item: MySQLRow) -> EventLoopFuture<Void> in
                        conn.query("UPDATE products SET stock = stock + ? WHERE id = ?",
                                   [.i(item.intValue("qty")), .i(item.intValue("product_id"))])
                            .flatMap { (_: [MySQLRow]) -> EventLoopFuture<Void> in
                                Store.logMovementTx(on: conn, productId: item.intValue("product_id"),
                                                    change: item.intValue("qty"), reason: "void",
                                                    orderId: id, userId: userId)
                            }
                    }
                }
                .flatMap { (_: Void) -> EventLoopFuture<[MySQLRow]> in
                    conn.query("UPDATE orders SET status = 'voided', voided_at = UTC_TIMESTAMP() WHERE id = ?", [.i(id)])
                }
                .flatMap { (_: [MySQLRow]) -> EventLoopFuture<[MySQLRow]> in
                    conn.simpleQuery("COMMIT")
                }
                .map { (_: [MySQLRow]) -> Void in () }
            return work.flatMapError { (error: Error) -> EventLoopFuture<Void> in
                conn.simpleQuery("ROLLBACK").flatMapThrowing { (_: [MySQLRow]) -> Void in
                    throw error
                }
            }
        }.get()
    }

    // MARK: Orders

    func orders(from: String, to: String, cashierId: Int?, status: String?) async throws -> [OrderRow] {
        var sql = """
            SELECT o.id,
                   DATE_FORMAT(\(local("o.created_at")), '%b %e, %Y %l:%i %p') AS created,
                   u.full_name AS cashier, o.total_cents, o.payment_method, o.status,
                   (SELECT CAST(COALESCE(SUM(qty), 0) AS SIGNED) FROM order_items WHERE order_id = o.id) AS items
            FROM orders o JOIN pos_users u ON u.id = o.cashier_id
            WHERE DATE(\(local("o.created_at"))) BETWEEN ? AND ?
            """
        var binds: [MySQLData] = [.s(from), .s(to)]
        if let c = cashierId {
            sql += " AND o.cashier_id = ?"
            binds.append(.i(c))
        }
        if let s = status, ["completed", "voided"].contains(s) {
            sql += " AND o.status = ?"
            binds.append(.s(s))
        }
        sql += " ORDER BY o.id DESC LIMIT 300"
        return try await q(sql, binds).map { OrderRow(row: $0) }
    }

    func recentOrders(limit: Int = 6) async throws -> [OrderRow] {
        try await q(
            """
            SELECT o.id,
                   DATE_FORMAT(\(local("o.created_at")), '%b %e, %Y %l:%i %p') AS created,
                   u.full_name AS cashier, o.total_cents, o.payment_method, o.status,
                   (SELECT CAST(COALESCE(SUM(qty), 0) AS SIGNED) FROM order_items WHERE order_id = o.id) AS items
            FROM orders o JOIN pos_users u ON u.id = o.cashier_id
            ORDER BY o.id DESC LIMIT ?
            """,
            [.i(limit)]
        ).map { OrderRow(row: $0) }
    }

    func orderDetail(id: Int) async throws -> OrderDetail? {
        let rows = try await q(
            """
            SELECT o.id, o.cashier_id, u.full_name AS cashier,
                   DATE_FORMAT(\(local("o.created_at")), '%b %e, %Y %l:%i %p') AS created,
                   COALESCE(DATE_FORMAT(\(local("o.voided_at")), '%b %e, %Y %l:%i %p'), '') AS voided,
                   o.subtotal_cents, o.discount_cents, o.tax_cents, o.total_cents,
                   o.tendered_cents, o.change_cents, o.payment_method, o.status
            FROM orders o JOIN pos_users u ON u.id = o.cashier_id
            WHERE o.id = ?
            """,
            [.i(id)]
        )
        guard let r = rows.first else { return nil }

        let lineRows = try await q(
            "SELECT name, sku, qty, unit_price_cents, line_cents FROM order_items WHERE order_id = ? ORDER BY id",
            [.i(id)]
        )
        let lines = lineRows.map {
            OrderLine(name: $0.stringValue("name"), sku: $0.stringValue("sku"), qty: $0.intValue("qty"),
                      unitText: Money.format($0.intValue("unit_price_cents")),
                      lineText: Money.format($0.intValue("line_cents")))
        }
        let method = r.stringValue("payment_method")
        return OrderDetail(
            id: r.intValue("id"),
            orderNo: Store.orderNo(r.intValue("id")),
            cashierId: r.intValue("cashier_id"),
            cashier: r.stringValue("cashier"),
            createdAt: r.stringValue("created"),
            paymentLabel: Store.methodLabel(method),
            isCash: method == "cash",
            status: r.stringValue("status"),
            isVoided: r.stringValue("status") == "voided",
            voidedAt: r.stringValue("voided"),
            subtotalText: Money.format(r.intValue("subtotal_cents")),
            hasDiscount: r.intValue("discount_cents") > 0,
            discountText: "-" + Money.format(r.intValue("discount_cents")),
            taxText: Money.format(r.intValue("tax_cents")),
            totalText: Money.format(r.intValue("total_cents")),
            tenderedText: Money.format(r.intValue("tendered_cents")),
            changeText: Money.format(r.intValue("change_cents")),
            itemCount: lines.reduce(0) { $0 + $1.qty },
            lines: lines
        )
    }

    // MARK: Reports

    func summary(from: String, to: String) async throws -> SummaryView {
        let rows = try await q(
            """
            SELECT CAST(COUNT(*) AS SIGNED) AS n,
                   CAST(COALESCE(SUM(o.total_cents), 0) AS SIGNED) AS gross,
                   CAST(COALESCE(SUM(o.discount_cents), 0) AS SIGNED) AS disc,
                   CAST(COALESCE(SUM(o.tax_cents), 0) AS SIGNED) AS tax
            FROM orders o
            WHERE o.status = 'completed' AND DATE(\(local("o.created_at"))) BETWEEN ? AND ?
            """,
            [.s(from), .s(to)]
        )
        let costRows = try await q(
            """
            SELECT CAST(COALESCE(SUM(oi.unit_cost_cents * oi.qty), 0) AS SIGNED) AS cost
            FROM order_items oi JOIN orders o ON o.id = oi.order_id
            WHERE o.status = 'completed' AND DATE(\(local("o.created_at"))) BETWEEN ? AND ?
            """,
            [.s(from), .s(to)]
        )
        let r = rows.first
        let n = r?.intValue("n") ?? 0
        let gross = r?.intValue("gross") ?? 0
        let tax = r?.intValue("tax") ?? 0
        let cost = costRows.first?.intValue("cost") ?? 0
        return SummaryView(
            orders: n,
            grossText: Money.format(gross),
            discountText: Money.format(r?.intValue("disc") ?? 0),
            taxText: Money.format(tax),
            profitText: Money.format(gross - tax - cost),
            avgText: Money.format(n > 0 ? gross / n : 0)
        )
    }

    func dailyBars(from: String, to: String) async throws -> [DayBar] {
        let rows = try await q(
            """
            SELECT DATE_FORMAT(\(local("o.created_at")), '%Y-%m-%d') AS d,
                   CAST(COUNT(*) AS SIGNED) AS n,
                   CAST(COALESCE(SUM(o.total_cents), 0) AS SIGNED) AS total
            FROM orders o
            WHERE o.status = 'completed' AND DATE(\(local("o.created_at"))) BETWEEN ? AND ?
            GROUP BY d ORDER BY d
            """,
            [.s(from), .s(to)]
        )
        var byDay: [String: (Int, Int)] = [:]
        for r in rows { byDay[r.stringValue("d")] = (r.intValue("n"), r.intValue("total")) }

        let days = DateTools.range(from: from, to: to)
        let peak = days.map { byDay[$0]?.1 ?? 0 }.max() ?? 0
        return days.map { day in
            let n = byDay[day]?.0 ?? 0
            let total = byDay[day]?.1 ?? 0
            let pct = peak > 0 ? Swift.max(total * 100 / peak, total > 0 ? 4 : 0) : 0
            return DayBar(date: day, label: DateTools.shortLabel(day), amountText: Money.format(total), orders: n, pct: pct)
        }
    }

    func paymentBreakdown(from: String, to: String) async throws -> [PaymentRow] {
        try await q(
            """
            SELECT o.payment_method AS method, CAST(COUNT(*) AS SIGNED) AS n,
                   CAST(COALESCE(SUM(o.total_cents), 0) AS SIGNED) AS total
            FROM orders o
            WHERE o.status = 'completed' AND DATE(\(local("o.created_at"))) BETWEEN ? AND ?
            GROUP BY o.payment_method ORDER BY total DESC
            """,
            [.s(from), .s(to)]
        ).map {
            PaymentRow(label: Store.methodLabel($0.stringValue("method")), orders: $0.intValue("n"),
                       totalText: Money.format($0.intValue("total")))
        }
    }

    func topProducts(from: String, to: String, limit: Int = 8) async throws -> [TopProduct] {
        try await q(
            """
            SELECT oi.name AS name, CAST(SUM(oi.qty) AS SIGNED) AS qty, CAST(SUM(oi.line_cents) AS SIGNED) AS revenue
            FROM order_items oi JOIN orders o ON o.id = oi.order_id
            WHERE o.status = 'completed' AND DATE(\(local("o.created_at"))) BETWEEN ? AND ?
            GROUP BY oi.product_id, oi.name ORDER BY qty DESC, revenue DESC LIMIT ?
            """,
            [.s(from), .s(to), .i(limit)]
        ).map {
            TopProduct(name: $0.stringValue("name"), qty: $0.intValue("qty"), revenueText: Money.format($0.intValue("revenue")))
        }
    }

    func exportCSV(from: String, to: String) async throws -> String {
        let rows = try await q(
            """
            SELECT o.id, DATE_FORMAT(\(local("o.created_at")), '%Y-%m-%d %H:%i') AS created,
                   u.full_name AS cashier, o.payment_method, o.status,
                   o.subtotal_cents, o.discount_cents, o.tax_cents, o.total_cents
            FROM orders o JOIN pos_users u ON u.id = o.cashier_id
            WHERE DATE(\(local("o.created_at"))) BETWEEN ? AND ?
            ORDER BY o.id
            """,
            [.s(from), .s(to)]
        )
        var out = CSV.row(["Order", "Date", "Cashier", "Payment", "Status", "Subtotal", "Discount", "VAT", "Total"])
        for r in rows {
            out += CSV.row([
                Store.orderNo(r.intValue("id")), r.stringValue("created"), r.stringValue("cashier"),
                Store.methodLabel(r.stringValue("payment_method")), r.stringValue("status"),
                Money.plain(r.intValue("subtotal_cents")), Money.plain(r.intValue("discount_cents")),
                Money.plain(r.intValue("tax_cents")), Money.plain(r.intValue("total_cents"))
            ])
        }
        return out
    }
}

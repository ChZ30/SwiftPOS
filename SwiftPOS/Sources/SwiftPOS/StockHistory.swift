import Vapor
import MySQLKit
import NIOCore
import Foundation

/// The kinds of stock movement and how they are shown.
enum StockReason {
    /// The reasons you can filter by. "edit" is no longer used (stock can't be changed in the product
    /// form any more), but old history lines with that reason still get a label below.
    static let all = ["initial", "restock", "removal", "sale", "void"]

    static func label(_ reason: String) -> String {
        switch reason {
        case "initial": return "Opening stock"
        case "restock": return "Restock"
        case "removal": return "Stock removed"
        case "edit": return "Edited in product form"
        case "sale": return "Sale"
        case "void": return "Voided order"
        default: return "Other"
        }
    }

    /// 5 -> "+5", -3 -> "-3", 0 -> "0"
    static func signed(_ n: Int) -> String { n > 0 ? "+\(n)" : "\(n)" }

    static func options(selected: String) -> [ReasonOption] {
        var list = [ReasonOption(value: "", label: "All reasons", selected: selected.isEmpty)]
        for r in all {
            list.append(ReasonOption(value: r, label: label(r), selected: r == selected))
        }
        return list
    }
}

struct ReasonOption: Content {
    let value: String
    let label: String
    let selected: Bool
}

struct MovementRow: Content {
    let id: Int
    let createdAt: String
    let product: String
    let sku: String
    let changeText: String
    let isGain: Bool
    let stockAfter: Int
    let reasonLabel: String
    let hasOrder: Bool
    let orderId: Int
    let orderNo: String
    let who: String

    init(row r: MySQLRow) {
        let change = r.intValue("change_qty")
        let order = r.column("order_id")?.int
        id = r.intValue("id")
        createdAt = r.stringValue("created")
        product = r.stringValue("product")
        sku = r.stringValue("sku")
        changeText = StockReason.signed(change)
        isGain = change > 0
        stockAfter = r.intValue("stock_after")
        reasonLabel = StockReason.label(r.stringValue("reason"))
        hasOrder = order != nil
        orderId = order ?? 0
        orderNo = order.map { Store.orderNo($0) } ?? ""
        who = r.stringValue("who")
    }
}

struct StockHistoryContext: Encodable {
    let page: PageInfo
    let from: String
    let to: String
    let reason: String
    let reasons: [ReasonOption]
    let rows: [MovementRow]
    let rowCount: Int
    let hasRows: Bool
    let hasProduct: Bool
    let productId: String
    let productName: String?
}

extension Store {
    /// Writes one line of stock history (for changes made outside a transaction).
    func logMovement(productId: Int, change: Int, after: Int, reason: String, userId: Int) async throws {
        try await q(
            """
            INSERT INTO stock_movements (product_id, change_qty, stock_after, reason, user_id)
            VALUES (?, ?, ?, ?, ?)
            """,
            [.i(productId), .i(change), .i(after), .s(reason), userId > 0 ? MySQLData.i(userId) : .null]
        )
    }

    /// Same, but on the connection that is running a checkout or void transaction.
    /// It reads the stock after the change, so the history always matches the product.
    static func logMovementTx(
        on conn: MySQLConnection, productId: Int, change: Int, reason: String, orderId: Int?, userId: Int
    ) -> EventLoopFuture<Void> {
        conn.query("SELECT stock FROM products WHERE id = ?", [.i(productId)])
            .flatMap { (rows: [MySQLRow]) -> EventLoopFuture<[MySQLRow]> in
                conn.query(
                    """
                    INSERT INTO stock_movements (product_id, change_qty, stock_after, reason, order_id, user_id)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    [.i(productId), .i(change), .i(rows.first?.intValue("stock") ?? 0), .s(reason),
                     orderId.map { MySQLData.i($0) } ?? .null,
                     userId > 0 ? MySQLData.i(userId) : .null]
                )
            }
            .map { (_: [MySQLRow]) -> Void in () }
    }

    func stockMovements(from: String, to: String, reason: String?, productId: Int?) async throws -> [MovementRow] {
        var sql = """
            SELECT m.id, m.product_id, m.change_qty, m.stock_after, m.reason, m.order_id,
                   p.name AS product, p.sku AS sku,
                   COALESCE(u.full_name, 'System') AS who,
                   DATE_FORMAT(\(local("m.created_at")), '%b %e, %Y %l:%i %p') AS created
            FROM stock_movements m
            JOIN products p ON p.id = m.product_id
            LEFT JOIN pos_users u ON u.id = m.user_id
            WHERE DATE(\(local("m.created_at"))) BETWEEN ? AND ?
            """
        var binds: [MySQLData] = [.s(from), .s(to)]
        if let r = reason, StockReason.all.contains(r) {
            sql += " AND m.reason = ?"
            binds.append(.s(r))
        }
        if let p = productId {
            sql += " AND m.product_id = ?"
            binds.append(.i(p))
        }
        sql += " ORDER BY m.id DESC LIMIT 300"
        return try await q(sql, binds).map { MovementRow(row: $0) }
    }
}

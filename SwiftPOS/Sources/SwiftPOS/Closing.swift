import Vapor
import MySQLKit
import Foundation

/// Cash-drawer maths for the end-of-day count, kept separate so it can be unit tested.
enum Closing {
    /// Cash that should be in the drawer: what you started with plus cash sales.
    static func expectedCash(openingFloat: Int, cashSales: Int) -> Int { openingFloat + cashSales }

    /// Positive = more cash than expected (over), negative = less (short).
    static func difference(counted: Int, expected: Int) -> Int { counted - expected }

    static func status(difference: Int) -> (label: String, cls: String) {
        if difference == 0 { return ("Balanced", "gain") }
        let amount = Money.format(abs(difference))
        return difference > 0 ? ("Over by \(amount)", "over") : ("Short by \(amount)", "loss")
    }
}

struct PaymentTotal {
    let method: String
    let orders: Int
    let total: Int
}

struct ClosingSummary {
    let orders: Int
    let gross: Int
    let discount: Int
    let tax: Int
    let items: Int
    let payments: [PaymentTotal]
    let voidCount: Int
    let voidTotal: Int

    var cashSales: Int { payments.first(where: { $0.method == "cash" })?.total ?? 0 }
}

struct SavedClosing {
    let openingFloat: Int
    let counted: Int
    let note: String
    let by: String
    let at: String
}

struct ClosingPaymentRow: Encodable {
    let label: String
    let orders: Int
    let totalText: String
    let isCash: Bool
}

struct ClosingContext: Encodable {
    let page: PageInfo
    let date: String
    let isToday: Bool
    let orders: Int
    let grossText: String
    let discountText: String
    let taxText: String
    let itemsSold: Int
    let payments: [ClosingPaymentRow]
    let hasPayments: Bool
    let voidCount: Int
    let voidText: String
    let hasVoids: Bool
    let cashSalesCents: Int
    let cashSalesText: String
    let floatInput: String
    let countedInput: String
    let noteText: String
    let hasSaved: Bool
    let savedBy: String
    let savedAt: String
    let expectedText: String
    let statusLabel: String
    let statusClass: String
}

/// Redirect back to the end-of-day page for a date, with an optional message.
func closingRedirect(date: String, msg: String? = nil, err: String? = nil) -> Response {
    var allowed = CharacterSet.urlQueryAllowed
    allowed.remove(charactersIn: "&=+#")
    var url = "/closing?date=" + date
    if let m = msg { url += "&msg=" + (m.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }
    if let e = err { url += "&err=" + (e.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }
    let response = Response(status: .seeOther)
    response.headers.replaceOrAdd(name: .location, value: url)
    return response
}

extension Store {
    /// Totals for one shop-local day (yyyy-MM-dd). Voided orders are not sales.
    func closingSummary(date: String) async throws -> ClosingSummary {
        let sales = try await q(
            """
            SELECT COUNT(*) AS orders,
                   CAST(COALESCE(SUM(total_cents), 0) AS SIGNED) AS gross,
                   CAST(COALESCE(SUM(discount_cents), 0) AS SIGNED) AS discount,
                   CAST(COALESCE(SUM(tax_cents), 0) AS SIGNED) AS tax
            FROM orders
            WHERE status = 'completed' AND DATE(\(local("created_at"))) = ?
            """,
            [.s(date)]
        ).first

        let items = try await q(
            """
            SELECT CAST(COALESCE(SUM(oi.qty), 0) AS SIGNED) AS n
            FROM order_items oi JOIN orders o ON o.id = oi.order_id
            WHERE o.status = 'completed' AND DATE(\(local("o.created_at"))) = ?
            """,
            [.s(date)]
        ).first?.intValue("n") ?? 0

        let methodRows = try await q(
            """
            SELECT payment_method, COUNT(*) AS orders,
                   CAST(COALESCE(SUM(total_cents), 0) AS SIGNED) AS total
            FROM orders
            WHERE status = 'completed' AND DATE(\(local("created_at"))) = ?
            GROUP BY payment_method ORDER BY payment_method
            """,
            [.s(date)]
        )
        let payments = methodRows.map {
            PaymentTotal(method: $0.stringValue("payment_method"), orders: $0.intValue("orders"), total: $0.intValue("total"))
        }

        let voids = try await q(
            """
            SELECT COUNT(*) AS n, CAST(COALESCE(SUM(total_cents), 0) AS SIGNED) AS total
            FROM orders
            WHERE status = 'voided' AND DATE(\(local("created_at"))) = ?
            """,
            [.s(date)]
        ).first

        return ClosingSummary(
            orders: sales?.intValue("orders") ?? 0,
            gross: sales?.intValue("gross") ?? 0,
            discount: sales?.intValue("discount") ?? 0,
            tax: sales?.intValue("tax") ?? 0,
            items: items,
            payments: payments,
            voidCount: voids?.intValue("n") ?? 0,
            voidTotal: voids?.intValue("total") ?? 0
        )
    }

    func savedClosing(date: String) async throws -> SavedClosing? {
        let rows = try await q(
            """
            SELECT c.opening_float_cents, c.counted_cash_cents, c.note,
                   COALESCE(u.full_name, '') AS who,
                   DATE_FORMAT(\(local("c.closed_at")), '%b %e, %Y %l:%i %p') AS closed
            FROM day_closings c LEFT JOIN pos_users u ON u.id = c.closed_by
            WHERE c.business_date = ?
            """,
            [.s(date)]
        )
        guard let r = rows.first else { return nil }
        return SavedClosing(
            openingFloat: r.intValue("opening_float_cents"),
            counted: r.intValue("counted_cash_cents"),
            note: r.stringValue("note"),
            by: r.stringValue("who"),
            at: r.stringValue("closed")
        )
    }

    /// Saves (or replaces) the cash count for a day. The expected amount is always
    /// recalculated here from the database, never taken from the browser.
    func saveClosing(date: String, openingFloat: Int, counted: Int, note: String, userId: Int) async throws {
        let summary = try await closingSummary(date: date)
        let expected = Closing.expectedCash(openingFloat: openingFloat, cashSales: summary.cashSales)
        let difference = Closing.difference(counted: counted, expected: expected)
        let by: MySQLData = userId > 0 ? MySQLData.i(userId) : .null

        let existing = try await q("SELECT business_date FROM day_closings WHERE business_date = ?", [.s(date)])
        if existing.first != nil {
            try await q(
                """
                UPDATE day_closings
                SET opening_float_cents = ?, expected_cash_cents = ?, counted_cash_cents = ?,
                    difference_cents = ?, note = ?, closed_by = ?, closed_at = UTC_TIMESTAMP()
                WHERE business_date = ?
                """,
                [.i(openingFloat), .i(expected), .i(counted), .i(difference), .s(note), by, .s(date)]
            )
        } else {
            try await q(
                """
                INSERT INTO day_closings (business_date, opening_float_cents, expected_cash_cents,
                                          counted_cash_cents, difference_cents, note, closed_by)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                [.s(date), .i(openingFloat), .i(expected), .i(counted), .i(difference), .s(note), by]
            )
        }
    }
}

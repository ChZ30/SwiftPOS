import Vapor
import MySQLKit

// MARK: - Staff

struct StaffUser: Content {
    let id: Int
    let username: String
    let fullName: String
    let role: String
    let isAdmin: Bool
    let createdAt: String

    init(row r: MySQLRow) {
        id = r.intValue("id")
        username = r.stringValue("username")
        fullName = r.stringValue("full_name")
        role = r.stringValue("role")
        isAdmin = r.stringValue("role") == "admin" || r.stringValue("role") == "demo"
        createdAt = r.stringValue("created")
    }
}

// MARK: - Catalog

struct Category: Content {
    let id: Int
    let name: String
    let productCount: Int
}

struct Product: Content {
    let id: Int
    let sku: String
    let name: String
    let categoryId: Int?
    let category: String
    let price: Int
    let cost: Int
    let stock: Int
    let lowStockAt: Int
    let active: Bool
    let priceText: String
    let costText: String
    let priceInput: String
    let costInput: String
    let marginText: String
    let stockState: String   // ok | low | out

    init(row r: MySQLRow) {
        id = r.intValue("id")
        sku = r.stringValue("sku")
        name = r.stringValue("name")
        categoryId = r.column("category_id")?.int
        category = r.stringValue("category")
        price = r.intValue("price_cents")
        cost = r.intValue("cost_cents")
        stock = r.intValue("stock")
        lowStockAt = r.intValue("low_stock_at")
        active = r.intValue("active") == 1
        priceText = Money.format(price)
        costText = Money.format(cost)
        priceInput = Money.plain(price)
        costInput = Money.plain(cost)
        marginText = price > 0 ? "\((price - cost) * 100 / price)%" : "—"
        stockState = stock <= 0 ? "out" : (stock <= lowStockAt ? "low" : "ok")
    }
}

struct ProductInput {
    var sku: String
    var name: String
    var categoryId: Int?
    var price: Int
    var cost: Int
    var stock: Int
    var lowStockAt: Int
}

// MARK: - Orders

struct OrderRow: Content {
    let id: Int
    let orderNo: String
    let createdAt: String
    let cashier: String
    let items: Int
    let totalText: String
    let paymentLabel: String
    let status: String
    let isVoided: Bool

    init(row r: MySQLRow) {
        id = r.intValue("id")
        orderNo = Store.orderNo(r.intValue("id"))
        createdAt = r.stringValue("created")
        cashier = r.stringValue("cashier")
        items = r.intValue("items")
        totalText = Money.format(r.intValue("total_cents"))
        paymentLabel = Store.methodLabel(r.stringValue("payment_method"))
        status = r.stringValue("status")
        isVoided = r.stringValue("status") == "voided"
    }
}

struct OrderLine: Content {
    let name: String
    let sku: String
    let qty: Int
    let unitText: String
    let lineText: String
}

struct OrderDetail: Content {
    let id: Int
    let orderNo: String
    let cashierId: Int
    let cashier: String
    let createdAt: String
    let paymentLabel: String
    let isCash: Bool
    let status: String
    let isVoided: Bool
    let voidedAt: String
    let subtotalText: String
    let hasDiscount: Bool
    let discountText: String
    let taxText: String
    let totalText: String
    let tenderedText: String
    let changeText: String
    let itemCount: Int
    let lines: [OrderLine]
}

struct CartLine: Content {
    var productId: Int
    var qty: Int
}

struct CheckoutRequest: Content {
    var items: [CartLine]
    var discountType: String
    var discountValue: Int
    var paymentMethod: String
    var tendered: Int
}

struct CheckoutResult: Content {
    let orderId: Int
    let orderNo: String
    let totalText: String
    let changeText: String
    let isCash: Bool
}

// MARK: - Reporting

struct SummaryView: Content {
    let orders: Int
    let grossText: String
    let discountText: String
    let taxText: String
    let profitText: String
    let avgText: String
}

struct DayBar: Content {
    let date: String
    let label: String
    let amountText: String
    let orders: Int
    let pct: Int
}

struct PaymentRow: Content {
    let label: String
    let orders: Int
    let totalText: String
}

struct TopProduct: Content {
    let name: String
    let qty: Int
    let revenueText: String
}

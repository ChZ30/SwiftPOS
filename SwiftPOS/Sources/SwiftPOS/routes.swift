import Vapor
import Foundation

// MARK: - View contexts

struct LoginContext: Encodable {
    let business: String
    let err: String?
    let msg: String?
    let demoUser: String?
    let demoPassword: String?
    let csrf: String
}

struct DashboardContext: Encodable {
    let page: PageInfo
    let today: SummaryView
    let week: SummaryView
    let bars: [DayBar]
    let top: [TopProduct]
    let low: [Product]
    let lowCount: Int
    let recent: [OrderRow]
    let hasTop: Bool
    let hasLow: Bool
    let hasRecent: Bool
}

struct PosContext: Encodable {
    let page: PageInfo
    let maxDiscount: Int
}

struct OrdersContext: Encodable {
    let page: PageInfo
    let orders: [OrderRow]
    let from: String
    let to: String
    let status: String
    let isAdmin: Bool
    let orderCount: Int
}

struct OrderContext: Encodable {
    let page: PageInfo
    let order: OrderDetail
    let business: String
    let taxRate: Int
    let canVoid: Bool
}

struct ProductsContext: Encodable {
    let page: PageInfo
    let products: [Product]
    let categories: [Category]
    let search: String
    let productCount: Int
}

struct ProductFormContext: Encodable {
    let page: PageInfo
    let heading: String
    let action: String
    let button: String
    let product: Product?
    let categories: [Category]
    /// What the person typed, shown again when the form is rejected.
    var draft: ProductDraft? = nil
}

struct ProductDraft: Encodable {
    let sku: String
    let name: String
    let categoryId: Int?
    let price: String
    let cost: String
    let stock: String
    let lowStockAt: String

    init(_ f: ProductForm) {
        sku = f.sku ?? ""
        name = f.name ?? ""
        categoryId = Int(f.categoryId ?? "")
        price = f.price ?? ""
        cost = f.cost ?? ""
        stock = f.stock ?? ""
        lowStockAt = f.lowStockAt ?? ""
    }
}

extension PageInfo {
    /// Same page info, with an error banner.
    func withError(_ message: String) -> PageInfo {
        PageInfo(title: title, active: active, business: business, username: username, fullName: fullName,
                 initial: initial, role: role, isAdmin: isAdmin, msg: nil, err: message, taxRate: taxRate, csrf: csrf)
    }
}

struct ReportsContext: Encodable {
    let page: PageInfo
    let from: String
    let to: String
    let summary: SummaryView
    let bars: [DayBar]
    let payments: [PaymentRow]
    let top: [TopProduct]
    let hasPayments: Bool
    let hasTop: Bool
}

struct StaffContext: Encodable {
    let page: PageInfo
    let staff: [StaffUser]
    let me: Int
}

// MARK: - Routes

func routes(_ app: Application) throws {
    publicRoutes(app)

    let auth = app.grouped(AuthMiddleware())
    let admin = auth.grouped(AdminMiddleware())

    dashboardRoutes(auth)
    posRoutes(auth)
    orderRoutes(auth, admin)
    productRoutes(admin)
    reportRoutes(admin)
    staffRoutes(admin)
}

// MARK: Login / logout

private func publicRoutes(_ app: Application) {
    struct LoginForm: Content {
        var username: String
        var password: String
    }

    app.get("login") { req async throws -> Response in
        if req.sessionUser != nil { return req.redirect(to: "/") }
        // Shown on the sign-in page only when a public demo login is configured.
        let demoPassword = Environment.get("DEMO_PASSWORD").flatMap { $0.count >= 6 ? $0 : nil }
        let ctx = LoginContext(
            business: req.store.config.businessName,
            err: req.query[String.self, at: "err"].flatMap { $0.isEmpty ? nil : $0 },
            msg: req.query[String.self, at: "msg"].flatMap { $0.isEmpty ? nil : $0 },
            demoUser: demoPassword == nil ? nil : "demo",
            demoPassword: demoPassword,
            csrf: CSRF.token(for: req)
        )
        return try await req.render("login", ctx)
    }

    app.post("login") { req async throws -> Response in
        let form = try req.content.decode(LoginForm.self)
        let username = form.username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Too many wrong passwords for this account? Refuse without even checking the password.
        let throttleKey = String(username.prefix(64))
        let waitSeconds = await req.application.loginThrottle.secondsLocked(throttleKey)
        if waitSeconds > 0 {
            return req.back("/login", err: LoginThrottle.lockedMessage(seconds: waitSeconds))
        }

        let found = try await req.store.findUser(username: username)
        guard let found = found,
              (try? Bcrypt.verify(form.password, created: found.hash)) == true else {
            await req.application.loginThrottle.recordFailure(throttleKey)
            return req.back("/login", err: "Wrong username or password")
        }
        await req.application.loginThrottle.recordSuccess(throttleKey)
        req.session.data["userId"] = String(found.user.id)
        req.session.data["username"] = found.user.username
        req.session.data["fullName"] = found.user.fullName
        req.session.data["role"] = found.user.role
        req.session.data["stamp"] = SessionPolicy.fingerprint(found.hash)
        req.session.data["seen"] = String(Int(Date().timeIntervalSince1970))
        return req.redirect(to: found.user.isAdmin ? "/" : "/pos")
    }

    app.post("logout") { req -> Response in
        req.session.destroy()
        return req.back("/login", msg: "You have been logged out")
    }
}

// MARK: Dashboard (admin) — cashiers go straight to the register

private func dashboardRoutes(_ auth: RoutesBuilder) {
    auth.get { req async throws -> Response in
        guard let user = req.sessionUser, user.isAdmin else { return req.redirect(to: "/pos") }
        let store = req.store
        let today = store.dateString()
        let weekStart = store.dateString(daysAgo: 6)

        let top = try await store.topProducts(from: weekStart, to: today, limit: 5)
        let low = try await store.lowStock(limit: 6)
        let recent = try await store.recentOrders(limit: 6)
        let ctx = DashboardContext(
            page: req.page("Dashboard", "dashboard"),
            today: try await store.summary(from: today, to: today),
            week: try await store.summary(from: weekStart, to: today),
            bars: try await store.dailyBars(from: weekStart, to: today),
            top: top,
            low: low,
            lowCount: try await store.lowStockCount(),
            recent: recent,
            hasTop: !top.isEmpty,
            hasLow: !low.isEmpty,
            hasRecent: !recent.isEmpty
        )
        return try await req.render("dashboard", ctx)
    }
}

// MARK: Register

private func posRoutes(_ auth: RoutesBuilder) {
    auth.get("pos") { req async throws -> Response in
        let max = req.sessionUser?.maxDiscountPercent ?? 10
        return try await req.render("pos", PosContext(page: req.page("Point of Sale", "pos"), maxDiscount: max))
    }

    auth.get("api", "products") { req async throws -> [Product] in
        try await req.store.products(activeOnly: true)
    }

    auth.post("api", "checkout") { req async throws -> CheckoutResult in
        guard let user = req.sessionUser else { throw Abort(.unauthorized) }
        let body = try req.content.decode(CheckoutRequest.self)
        return try await req.store.checkout(body, cashierId: user.id, maxDiscountPercent: user.maxDiscountPercent)
    }
}

// MARK: Orders + receipts

private func orderRoutes(_ auth: RoutesBuilder, _ admin: RoutesBuilder) {
    auth.get("orders") { req async throws -> Response in
        guard let user = req.sessionUser else { throw Abort(.unauthorized) }
        let store = req.store
        let today = store.dateString()
        let from = req.dateParam("from", default: today)
        let to = req.dateParam("to", default: today)
        let status = req.query[String.self, at: "status"] ?? ""
        let orders = try await store.orders(
            from: min(from, to), to: max(from, to),
            cashierId: user.isAdmin ? nil : user.id,
            status: status.isEmpty ? nil : status
        )
        let ctx = OrdersContext(page: req.page("Orders", "orders"), orders: orders,
                                from: min(from, to), to: max(from, to), status: status,
                                isAdmin: user.isAdmin, orderCount: orders.count)
        return try await req.render("orders", ctx)
    }

    auth.get("orders", ":id") { req async throws -> Response in
        guard let user = req.sessionUser, let id = req.parameters.get("id", as: Int.self) else {
            throw Abort(.badRequest)
        }
        guard let order = try await req.store.orderDetail(id: id) else { throw Abort(.notFound, reason: "Order not found") }
        guard user.isAdmin || order.cashierId == user.id else {
            throw Abort(.forbidden, reason: "You can only view your own orders")
        }
        let ctx = OrderContext(page: req.page(order.orderNo, "orders"), order: order,
                               business: req.store.config.businessName, taxRate: req.store.config.taxRate,
                               canVoid: user.isAdmin && !order.isVoided)
        return try await req.render("order", ctx)
    }

    admin.post("orders", ":id", "void") { req async throws -> Response in
        guard let id = req.parameters.get("id", as: Int.self) else { throw Abort(.badRequest) }
        do {
            try await req.store.voidOrder(id: id, by: req.sessionUser?.id ?? 0)
            return req.back("/orders/\(id)", msg: "Order voided and stock restored")
        } catch let abort as Abort {
            return req.back("/orders/\(id)", err: abort.reason)
        }
    }
}

// MARK: Products (admin)

private func productRoutes(_ admin: RoutesBuilder) {
    admin.get("products") { req async throws -> Response in
        let search = (req.query[String.self, at: "q"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let products = try await req.store.products(search: search)
        let ctx = ProductsContext(page: req.page("Products", "products"), products: products,
                                  categories: try await req.store.categories(), search: search, productCount: products.count)
        return try await req.render("products", ctx)
    }

    admin.get("products", "new") { req async throws -> Response in
        let ctx = ProductFormContext(page: req.page("New product", "products"), heading: "New product",
                                     action: "/products", button: "Create product", product: nil,
                                     categories: try await req.store.categories())
        return try await req.render("product-form", ctx)
    }

    admin.post("products") { req async throws -> Response in
        let form = try req.content.decode(ProductForm.self)
        do {
            let input = try form.parsed()
            try await ensureUniqueProductName(input.name, excluding: nil, store: req.store)
            try await req.store.createProduct(input, by: req.sessionUser?.id ?? 0)
            return req.back("/products", msg: "Product created")
        } catch let e as FormError {
            let ctx = ProductFormContext(page: req.page("New product", "products").withError(e.message),
                                         heading: "New product", action: "/products", button: "Create product",
                                         product: nil, categories: try await req.store.categories(),
                                         draft: ProductDraft(form))
            return try await req.render("product-form", ctx)
        }
    }

    admin.get("products", ":id", "edit") { req async throws -> Response in
        guard let id = req.parameters.get("id", as: Int.self),
              let product = try await req.store.product(id: id) else { throw Abort(.notFound) }
        if !(try await req.store.isActive(id: id)) {
            return req.back("/products", err: "Archived products can't be edited. Restore the product first.")
        }
        let ctx = ProductFormContext(page: req.page("Edit product", "products"), heading: "Edit product",
                                     action: "/products/\(id)", button: "Save changes", product: product,
                                     categories: try await req.store.categories())
        return try await req.render("product-form", ctx)
    }

    admin.post("products", ":id") { req async throws -> Response in
        guard let id = req.parameters.get("id", as: Int.self) else { throw Abort(.badRequest) }
        if !(try await req.store.isActive(id: id)) {
            return req.back("/products", err: "Archived products can't be edited. Restore the product first.")
        }
        let form = try req.content.decode(ProductForm.self)
        do {
            let input = try form.parsed()
            try await ensureUniqueProductName(input.name, excluding: id, store: req.store)
            try await req.store.updateProduct(id: id, input, by: req.sessionUser?.id ?? 0)
            return req.back("/products", msg: "Product updated")
        } catch let e as FormError {
            let ctx = ProductFormContext(page: req.page("Edit product", "products").withError(e.message),
                                         heading: "Edit product", action: "/products/\(id)", button: "Save changes",
                                         product: nil, categories: try await req.store.categories(),
                                         draft: ProductDraft(form))
            return try await req.render("product-form", ctx)
        }
    }

    admin.post("products", ":id", "stock") { req async throws -> Response in
        struct StockForm: Content { var delta: String? }
        guard let id = req.parameters.get("id", as: Int.self) else { throw Abort(.badRequest) }
        let form = try req.content.decode(StockForm.self)
        guard let delta = Int(form.delta ?? ""), delta != 0, abs(delta) <= 100_000 else {
            return req.back("/products", err: "Enter a whole number to add (or a negative number to remove)")
        }
        do {
            try await req.store.adjustStock(id: id, delta: delta, by: req.sessionUser?.id ?? 0)
            return req.back("/products", msg: "Stock updated")
        } catch let e as FormError {
            return req.back("/products", err: e.message)
        }
    }

    admin.post("products", ":id", "archive") { req async throws -> Response in
        guard let id = req.parameters.get("id", as: Int.self) else { throw Abort(.badRequest) }
        try await req.store.setProductActive(id: id, active: false)
        return req.back("/products", msg: "Product archived — it no longer appears at the register")
    }

    admin.post("products", ":id", "restore") { req async throws -> Response in
        guard let id = req.parameters.get("id", as: Int.self) else { throw Abort(.badRequest) }
        try await req.store.setProductActive(id: id, active: true)
        return req.back("/products", msg: "Product restored")
    }

    admin.post("products", ":id", "delete") { req async throws -> Response in
        guard let id = req.parameters.get("id", as: Int.self) else { throw Abort(.badRequest) }
        do {
            try await req.store.deleteProduct(id: id)
            return req.back("/products", msg: "Product deleted")
        } catch let e as FormError {
            return req.back("/products", err: e.message)
        }
    }

    admin.post("categories") { req async throws -> Response in
        struct CategoryForm: Content { var name: String? }
        let form = try req.content.decode(CategoryForm.self)
        let name = (form.name ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !name.isEmpty, name.count <= 60 else { return req.back("/products", err: "Enter a category name") }
        do {
            let existing = try await req.store.categories()
            if existing.contains(where: { nameKey($0.name) == nameKey(name) }) {
                throw FormError(message: "A category named “\(name)” already exists. Category names must be unique, ignoring capital letters.")
            }
            try await req.store.addCategory(name: name)
            return req.back("/products", msg: "Category added")
        } catch let e as FormError {
            return req.back("/products", err: e.message)
        }
    }

    admin.post("categories", ":id", "delete") { req async throws -> Response in
        guard let id = req.parameters.get("id", as: Int.self) else { throw Abort(.badRequest) }
        try await req.store.deleteCategory(id: id)
        return req.back("/products", msg: "Category removed")
    }
}

// MARK: Reports (admin)

private func reportRoutes(_ admin: RoutesBuilder) {
    func range(_ req: Request) -> (String, String) {
        let store = req.store
        let from = req.dateParam("from", default: store.dateString(daysAgo: 6))
        let to = req.dateParam("to", default: store.dateString())
        return (min(from, to), max(from, to))
    }

    admin.get("closing") { req async throws -> Response in
        let store = req.store
        let date = req.dateParam("date", default: store.dateString())
        let summary = try await store.closingSummary(date: date)
        let saved = try await store.savedClosing(date: date)

        let openingFloat = saved?.openingFloat ?? 0
        let expected = Closing.expectedCash(openingFloat: openingFloat, cashSales: summary.cashSales)
        var statusLabel = "Not counted yet"
        var statusClass = ""
        if let s = saved {
            let st = Closing.status(difference: Closing.difference(counted: s.counted, expected: expected))
            statusLabel = st.label
            statusClass = st.cls
        }
        let paymentRows = summary.payments.map { p in
            ClosingPaymentRow(label: Store.methodLabel(p.method), orders: p.orders,
                              totalText: Money.format(p.total), isCash: p.method == "cash")
        }
        let ctx = ClosingContext(
            page: req.page("End of day", "closing"), date: date, isToday: date == store.dateString(),
            orders: summary.orders, grossText: Money.format(summary.gross),
            discountText: Money.format(summary.discount), taxText: Money.format(summary.tax),
            itemsSold: summary.items, payments: paymentRows, hasPayments: !paymentRows.isEmpty,
            voidCount: summary.voidCount, voidText: Money.format(summary.voidTotal), hasVoids: summary.voidCount > 0,
            cashSalesCents: summary.cashSales, cashSalesText: Money.format(summary.cashSales),
            floatInput: openingFloat == 0 ? "" : Money.plain(openingFloat), countedInput: saved.map { Money.plain($0.counted) } ?? "",
            noteText: saved?.note ?? "", hasSaved: saved != nil, savedBy: saved?.by ?? "", savedAt: saved?.at ?? "",
            expectedText: Money.format(expected), statusLabel: statusLabel, statusClass: statusClass
        )
        return try await req.render("closing", ctx)
    }

    admin.post("closing") { req async throws -> Response in
        struct ClosingForm: Content {
            var date: String?
            var openingFloat: String?
            var counted: String?
            var note: String?
        }
        let form = try req.content.decode(ClosingForm.self)
        guard let date = form.date, date.count == 10, DateTools.isValid(date) else {
            return req.back("/closing", err: "Pick a valid date")
        }
        let floatText = (form.openingFloat ?? "").trimmingCharacters(in: .whitespaces)
        let parsedFloat: Int? = floatText.isEmpty ? 0 : Money.parse(floatText)
        guard let opening = parsedFloat, opening < 100_000_000 else {
            return closingRedirect(date: date, err: "Enter the opening float as an amount, like 1000 or 1000.00")
        }
        guard let counted = Money.parse(form.counted), counted < 100_000_000 else {
            return closingRedirect(date: date, err: "Enter the cash you counted, like 5230.50")
        }
        let note = String((form.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        try await req.store.saveClosing(date: date, openingFloat: opening, counted: counted,
                                        note: note, userId: req.sessionUser?.id ?? 0)
        return closingRedirect(date: date, msg: "End-of-day count saved")
    }

    admin.get("stock") { req async throws -> Response in
        let store = req.store
        let from = req.dateParam("from", default: store.dateString(daysAgo: 29))
        let to = req.dateParam("to", default: store.dateString())
        let (lo, hi) = (min(from, to), max(from, to))
        let reasonText = req.query[String.self, at: "reason"] ?? ""
        let reason = StockReason.all.contains(reasonText) ? reasonText : ""
        let productId = req.query[Int.self, at: "product"]
        var productName: String? = nil
        if let pid = productId, let product = try await store.product(id: pid) {
            productName = product.name
        }
        let rows = try await store.stockMovements(from: lo, to: hi, reason: reason.isEmpty ? nil : reason,
                                                  productId: productId)
        let ctx = StockHistoryContext(
            page: req.page("Stock history", "stock"), from: lo, to: hi, reason: reason,
            reasons: StockReason.options(selected: reason), rows: rows, rowCount: rows.count,
            hasRows: !rows.isEmpty, hasProduct: productId != nil,
            productId: productId.map { String($0) } ?? "", productName: productName
        )
        return try await req.render("stock-history", ctx)
    }

    admin.get("reports") { req async throws -> Response in
        let (from, to) = range(req)
        let store = req.store
        let payments = try await store.paymentBreakdown(from: from, to: to)
        let top = try await store.topProducts(from: from, to: to, limit: 10)
        let ctx = ReportsContext(
            page: req.page("Reports", "reports"), from: from, to: to,
            summary: try await store.summary(from: from, to: to),
            bars: try await store.dailyBars(from: from, to: to),
            payments: payments,
            top: top,
            hasPayments: !payments.isEmpty,
            hasTop: !top.isEmpty
        )
        return try await req.render("reports", ctx)
    }

    admin.get("reports", "export.csv") { req async throws -> Response in
        let (from, to) = range(req)
        let csv = try await req.store.exportCSV(from: from, to: to)
        var headers = HTTPHeaders()
        headers.contentType = .init(type: "text", subType: "csv", parameters: ["charset": "utf-8"])
        headers.add(name: .contentDisposition, value: "attachment; filename=\"sales-\(from)-to-\(to).csv\"")
        return Response(status: .ok, headers: headers, body: .init(string: csv))
    }
}

// MARK: Staff (admin)

private func staffRoutes(_ admin: RoutesBuilder) {
    let accounts = admin.grouped(AccountChangeMiddleware())

    admin.get("staff") { req async throws -> Response in
        let ctx = StaffContext(page: req.page("Staff", "staff"), staff: try await req.store.staff(),
                               me: req.sessionUser?.id ?? 0)
        return try await req.render("staff", ctx)
    }

    accounts.post("staff") { req async throws -> Response in
        struct StaffForm: Content {
            var username: String?
            var fullName: String?
            var password: String?
            var role: String?
        }
        let form = try req.content.decode(StaffForm.self)
        let username = (form.username ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let fullName = (form.fullName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let password = form.password ?? ""
        let role = form.role ?? "cashier"

        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789._-")
        guard username.count >= 3, username.count <= 30, username.allSatisfy({ allowed.contains($0) }) else {
            return req.back("/staff", err: "Username must be 3–30 characters: letters, numbers, dot, dash or underscore")
        }
        guard !fullName.isEmpty, fullName.count <= 100 else { return req.back("/staff", err: "Enter the staff member's name") }
        if let problem = PasswordRules.problem(password) { return req.back("/staff", err: problem) }
        guard ["admin", "cashier"].contains(role) else { return req.back("/staff", err: "Invalid role") }

        do {
            try await req.store.createUser(username: username, fullName: fullName, password: password, role: role)
            return req.back("/staff", msg: "\(fullName) can now log in")
        } catch let e as FormError {
            return req.back("/staff", err: e.message)
        }
    }

    accounts.post("staff", ":id", "password") { req async throws -> Response in
        struct PasswordForm: Content { var password: String? }
        guard let id = req.parameters.get("id", as: Int.self) else { throw Abort(.badRequest) }
        let form = try req.content.decode(PasswordForm.self)
        if let problem = PasswordRules.problem(form.password ?? "") { return req.back("/staff", err: problem) }
        try await req.store.setPassword(userId: id, password: form.password ?? "")
        // Resetting your own password should not sign you out of this browser.
        if id == req.sessionUser?.id, let state = try await req.store.accountState(id: id) {
            req.session.data["stamp"] = state.stamp
        }
        return req.back("/staff", msg: "Password updated")
    }

    accounts.post("staff", ":id", "delete") { req async throws -> Response in
        guard let id = req.parameters.get("id", as: Int.self) else { throw Abort(.badRequest) }
        guard id != req.sessionUser?.id else { return req.back("/staff", err: "You can't delete your own account") }
        do {
            try await req.store.deleteUser(id: id)
            return req.back("/staff", msg: "Staff member removed")
        } catch {
            return req.back("/staff", err: "This person has sales on record, so they can't be deleted")
        }
    }
}

// MARK: Name rules

/// "Coffee", "COFFEE" and " coffee  " all count as the same name.
func nameKey(_ s: String) -> String {
    s.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").lowercased()
}

/// Staff and customers go by the product name, so two products can't share one,
/// even when the barcode differs or only the capitalisation is different.
private func ensureUniqueProductName(_ name: String, excluding id: Int?, store: Store) async throws {
    let key = nameKey(name)
    let all = try await store.products(search: "")
    if all.contains(where: { $0.id != id && nameKey($0.name) == key }) {
        throw FormError(message: "A product named “\(name)” already exists (it may be archived). Product names must be unique, ignoring capital letters.")
    }
}

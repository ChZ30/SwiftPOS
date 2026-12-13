import Vapor
import Foundation

// MARK: - Session user

struct SessionUser {
    let id: Int
    let username: String
    let fullName: String
    let role: String
    /// The demo role gets every admin feature; only real admins manage accounts.
    var isAdmin: Bool { role == "admin" || role == "demo" }
    var canManageStaff: Bool { role == "admin" }

    /// Cashiers can discount up to 10%; admins up to 100%.
    var maxDiscountPercent: Int { isAdmin ? 100 : 10 }
}

extension Request {
    var store: Store { application.store }

    var sessionUser: SessionUser? {
        guard let idText = session.data["userId"], let id = Int(idText),
              let username = session.data["username"] else { return nil }
        return SessionUser(
            id: id,
            username: username,
            fullName: session.data["fullName"] ?? username,
            role: session.data["role"] ?? "cashier"
        )
    }

    /// Redirect with an optional flash message in the query string.
    func back(_ path: String, msg: String = "", err: String = "") -> Response {
        var query: [String] = []
        if !msg.isEmpty { query.append("msg=" + Self.encode(msg)) }
        if !err.isEmpty { query.append("err=" + Self.encode(err)) }
        let url = query.isEmpty ? path : path + "?" + query.joined(separator: "&")
        return redirect(to: url)
    }

    private static func encode(_ s: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+#")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    func page(_ title: String, _ active: String) -> PageInfo {
        let user = sessionUser
        return PageInfo(
            title: title,
            active: active,
            business: store.config.businessName,
            username: user?.username ?? "",
            fullName: user?.fullName ?? "",
            initial: String((user?.fullName ?? "?").prefix(1)).uppercased(),
            role: user?.role ?? "",
            isAdmin: user?.isAdmin ?? false,
            msg: query[String.self, at: "msg"].flatMap { $0.isEmpty ? nil : $0 },
            err: query[String.self, at: "err"].flatMap { $0.isEmpty ? nil : $0 },
            taxRate: store.config.taxRate,
            csrf: CSRF.token(for: self)
        )
    }

    func render<C: Encodable>(_ template: String, _ context: C) async throws -> Response {
        let view = try await self.view.render(template, context)
        return try await view.encodeResponse(for: self).get()
    }

    /// Validated yyyy-MM-dd query parameter, or a fallback.
    func dateParam(_ name: String, default fallback: String) -> String {
        if let v = query[String.self, at: name], DateTools.isValid(v) { return v }
        return fallback
    }
}

struct PageInfo: Encodable {
    let title: String
    let active: String
    let business: String
    let username: String
    let fullName: String
    let initial: String
    let role: String
    let isAdmin: Bool
    let msg: String?
    let err: String?
    let taxRate: Int
    let csrf: String
}

// MARK: - Middleware

struct AuthMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: AsyncResponder) async throws -> Response {
        guard let user = request.sessionUser else {
            if request.url.path.hasPrefix("/api/") {
                throw Abort(.unauthorized, reason: "Your session expired — please log in again")
            }
            return request.redirect(to: "/login")
        }

        // Gone quiet for too long? Ask for the password again.
        let now = Int(Date().timeIntervalSince1970)
        let lastSeen = request.session.data["seen"].flatMap { Int($0) }
        if SessionPolicy.isExpired(lastSeen: lastSeen, now: now, idleSeconds: SessionPolicy.idleSeconds()) {
            return try endSession(request, why: "You were signed out after a period of inactivity")
        }

        // Is this still a real account, with the same role and the same password? Removing a person,
        // changing their role or resetting their password all end their old sessions.
        let state = try await request.store.accountState(id: user.id)
        guard let state = state, state.role == user.role,
              state.stamp == (request.session.data["stamp"] ?? "") else {
            return try endSession(request, why: "Your account was changed. Please sign in again")
        }

        request.session.data["seen"] = String(now)
        return try await next.respond(to: request)
    }

    private func endSession(_ request: Request, why: String) throws -> Response {
        request.session.destroy()
        if request.url.path.hasPrefix("/api/") {
            throw Abort(.unauthorized, reason: why)
        }
        return request.back("/login", err: why)
    }
}

struct AdminMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: AsyncResponder) async throws -> Response {
        guard let user = request.sessionUser, user.isAdmin else {
            throw Abort(.forbidden, reason: "This area is for administrators only")
        }
        return try await next.respond(to: request)
    }
}

/// Adding staff, resetting passwords and removing people are for real admins only.
/// The public demo role can look around but cannot touch accounts.
struct AccountChangeMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: AsyncResponder) async throws -> Response {
        guard let user = request.sessionUser else { throw Abort(.unauthorized) }
        guard user.canManageStaff else {
            return request.back("/staff", err: "Account changes are turned off in the demo")
        }
        return try await next.respond(to: request)
    }
}

// MARK: - Form input

struct ProductForm: Content {
    var sku: String?
    var name: String?
    var categoryId: String?
    var price: String?
    var cost: String?
    var stock: String?
    var lowStockAt: String?

    func parsed() throws -> ProductInput {
        let sku = (self.sku ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let name = (self.name ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !sku.isEmpty, sku.count <= 40 else { throw FormError(message: "SKU is required (max 40 characters)") }
        guard !name.isEmpty, name.count <= 120 else { throw FormError(message: "Name is required (max 120 characters)") }
        guard let price = Money.parse(self.price), price > 0, price < 100_000_000 else {
            throw FormError(message: "Enter a valid selling price")
        }
        let costText = (self.cost ?? "").trimmingCharacters(in: .whitespaces)
        let parsedCost: Int? = costText.isEmpty ? 0 : Money.parse(costText)
        guard let cost = parsedCost, cost >= 0 else { throw FormError(message: "Enter a valid cost") }
        let stockText = (self.stock ?? "").isEmpty ? "0" : self.stock!
        let lowText = (self.lowStockAt ?? "").isEmpty ? "5" : self.lowStockAt!
        guard let stock = Int(stockText), stock >= 0, stock < 1_000_000 else { throw FormError(message: "Stock must be a whole number") }
        guard let low = Int(lowText), low >= 0, low < 1_000_000 else { throw FormError(message: "Low-stock level must be a whole number") }
        return ProductInput(sku: sku, name: name, categoryId: Int(self.categoryId ?? ""), price: price,
                            cost: cost, stock: stock, lowStockAt: low)
    }
}

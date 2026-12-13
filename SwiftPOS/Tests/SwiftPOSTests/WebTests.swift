import XCTest
import XCTVapor
import MySQLKit
@testable import SwiftPOS

// Web tests: they start the REAL app (real routes, real login, real sessions) on the test database
// and talk to it the way a browser would. They are skipped unless TEST_DB_HOST is set, and they
// delete every table first, so the database name must contain "test" (see DatabaseTests.swift).

private struct WebTestSetup: Error, CustomStringConvertible {
    let description: String
}

private func wipeTestDatabase(host: String, port: Int, user: String, password: String, name: String) async throws {
    let configuration = MySQLConfiguration(
        hostname: host, port: port, username: user, password: password, database: name, tlsConfiguration: nil
    )
    let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    let pools = EventLoopGroupConnectionPool(source: MySQLConnectionSource(configuration: configuration), on: group)
    do {
        let db = pools.database(logger: Logger(label: "web-tests"))
        for table in ["stock_movements", "day_closings", "order_items", "orders", "products", "categories", "pos_users"] {
            _ = try await db.query("DROP TABLE IF EXISTS \(table)").get()
        }
    } catch {
        try? pools.syncShutdownGracefully()
        try? group.syncShutdownGracefully()
        throw error
    }
    try? pools.syncShutdownGracefully()
    try? group.syncShutdownGracefully()
}

private func makeTestApp() async throws -> Application {
    let env = ProcessInfo.processInfo.environment
    guard let host = env["TEST_DB_HOST"], !host.isEmpty else {
        throw XCTSkip("Web tests are skipped. Set TEST_DB_HOST to run them (see the top of DatabaseTests.swift).")
    }
    let name = env["TEST_DB_NAME"] ?? "swiftpos_test"
    guard name.lowercased().contains("test") else {
        throw WebTestSetup(description: "Refusing to run: TEST_DB_NAME must contain \"test\", because these tests delete every table.")
    }
    let port = Int(env["TEST_DB_PORT"] ?? "") ?? 3306
    let user = env["TEST_DB_USER"] ?? "root"
    let password = env["TEST_DB_PASSWORD"] ?? "secret"

    try await wipeTestDatabase(host: host, port: port, user: user, password: password, name: name)

    // Point the app at the test database and make sure no stray setting changes the sample accounts
    // (the app then creates admin / admin123 and cashier / cashier123).
    setenv("DB_HOST", host, 1)
    setenv("DB_PORT", String(port), 1)
    setenv("DB_USER", user, 1)
    setenv("DB_PASSWORD", password, 1)
    setenv("DB_NAME", name, 1)
    for key in ["DB_TLS", "ADMIN_PASSWORD", "CASHIER_PASSWORD", "DEMO_PASSWORD", "SESSION_IDLE_MINUTES"] {
        unsetenv(key)
    }

    let app = try await Application.make(.testing)
    do {
        // configure() waits for the database set-up, so run it off the async worker threads.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global().async {
                do {
                    try configure(app)
                    try routes(app)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    } catch {
        try await app.asyncShutdown()
        throw error
    }
    return app
}

/// What came back from one request.
private struct Reply {
    let status: HTTPStatus
    let location: String
    let setCookie: String
    let body: String
    /// The cookie the request was sent with (used when the reply does not set a new one).
    let sentCookie: String

    /// "vapor-session=abc..." (the part a browser sends back)
    var sessionCookie: String {
        let fresh = String(setCookie.split(separator: ";").first ?? "")
        return fresh.isEmpty ? sentCookie : fresh
    }
}

private func send(_ app: Application, _ method: HTTPMethod, _ path: String, cookie: String? = nil,
                  headers: [String: String] = [:], form: [String: String]? = nil) async throws -> Reply {
    var reply = Reply(status: .ok, location: "", setCookie: "", body: "", sentCookie: cookie ?? "")
    try await app.test(method, path, beforeRequest: { req in
        if let cookie = cookie {
            req.headers.add(name: .cookie, value: cookie)
        }
        for (name, value) in headers {
            req.headers.add(name: name, value: value)
        }
        if let form = form {
            try req.content.encode(form, as: .urlEncodedForm)
        }
    }, afterResponse: { res in
        reply = Reply(
            status: res.status,
            location: res.headers.first(name: .location) ?? "",
            setCookie: res.headers[.setCookie].first ?? "",
            body: res.body.string,
            sentCookie: cookie ?? ""
        )
    })
    return reply
}

/// The login page gives a browser its session cookie and its security token.
private struct LoginVisit {
    let cookie: String
    let token: String
    let setCookie: String
}

private func csrfToken(in html: String) -> String {
    let marker = "name=\"csrf-token\" content=\""
    guard let start = html.range(of: marker) else { return "" }
    let rest = html[start.upperBound...]
    guard let end = rest.firstIndex(of: "\"") else { return "" }
    return String(rest[..<end])
}

private func openLoginPage(_ app: Application) async throws -> LoginVisit {
    let page = try await send(app, .GET, "login")
    return LoginVisit(cookie: page.sessionCookie, token: csrfToken(in: page.body), setCookie: page.setCookie)
}

/// Opens the login page, then signs in the way a browser would: with the cookie and the token.
private func login(_ app: Application, _ username: String, _ password: String) async throws -> (reply: Reply, visit: LoginVisit) {
    let visit = try await openLoginPage(app)
    let reply = try await send(app, .POST, "login", cookie: visit.cookie,
                               form: ["username": username, "password": password, "_csrf": visit.token])
    return (reply, visit)
}

private func signIn(_ app: Application, _ username: String, _ password: String) async throws -> Reply {
    try await login(app, username, password).reply
}

final class WebTests: XCTestCase {

    /// Starts the real app on the test database, runs the test, then shuts the app down.
    private func withApp(_ body: (Application) async throws -> Void) async throws {
        let app = try await makeTestApp()
        do {
            try await body(app)
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    // MARK: Pages and sign-in

    func testTheLoginPageLoadsAndCarriesASecurityToken() async throws {
        try await withApp { app in
            let page = try await send(app, .GET, "login")
            XCTAssertEqual(page.status, .ok)
            XCTAssertTrue(page.body.contains("Sign in"))
            XCTAssertFalse(csrfToken(in: page.body).isEmpty, "the page must carry a token")
            XCTAssertTrue(page.body.contains("name=\"_csrf\""), "the form must send the token back")
        }
    }

    func testSignedOutVisitorsAreSentToTheLoginPage() async throws {
        try await withApp { app in
            let home = try await send(app, .GET, "/")
            XCTAssertEqual(home.status, .seeOther)
            XCTAssertEqual(home.location, "/login")

            let api = try await send(app, .GET, "api/products")
            XCTAssertEqual(api.status, .unauthorized)
        }
    }

    func testAdminAndCashierLandOnTheRightPage() async throws {
        try await withApp { app in
            let admin = try await signIn(app, "admin", "admin123")
            XCTAssertEqual(admin.status, .seeOther)
            XCTAssertEqual(admin.location, "/")

            let cashier = try await signIn(app, "cashier", "cashier123")
            XCTAssertEqual(cashier.status, .seeOther)
            XCTAssertEqual(cashier.location, "/pos")
        }
    }

    func testAWrongPasswordIsRefused() async throws {
        try await withApp { app in
            let reply = try await signIn(app, "admin", "not-the-password")
            XCTAssertEqual(reply.status, .seeOther)
            XCTAssertTrue(reply.location.hasPrefix("/login?err="))
            XCTAssertTrue(reply.location.contains("Wrong%20username%20or%20password"))
        }
    }

    // MARK: Roles

    func testACashierCannotOpenAdminPages() async throws {
        try await withApp { app in
            let cashier = try await signIn(app, "cashier", "cashier123")
            let cookie = cashier.sessionCookie
            XCTAssertFalse(cookie.isEmpty, "signing in should give a session cookie")

            for path in ["products", "reports", "staff", "stock", "closing"] {
                let page = try await send(app, .GET, path, cookie: cookie)
                XCTAssertEqual(page.status, .forbidden, "a cashier must not open /\(path)")
            }
            let register = try await send(app, .GET, "pos", cookie: cookie)
            XCTAssertEqual(register.status, .ok, "a cashier can use the register")
        }
    }

    func testAnAdminCanOpenAdminPages() async throws {
        try await withApp { app in
            let admin = try await signIn(app, "admin", "admin123")
            let cookie = admin.sessionCookie
            for path in ["products", "reports", "staff", "stock", "closing"] {
                let page = try await send(app, .GET, path, cookie: cookie)
                XCTAssertEqual(page.status, .ok, "an admin should open /\(path)")
            }
        }
    }

    // MARK: Session cookie

    func testTheSessionCookieIsHiddenFromPageScripts() async throws {
        try await withApp { app in
            let visit = try await openLoginPage(app)
            XCTAssertTrue(visit.setCookie.contains("HttpOnly"), "cookie was: \(visit.setCookie)")
            XCTAssertTrue(visit.setCookie.contains("SameSite=Lax"), "cookie was: \(visit.setCookie)")
        }
    }

    // MARK: Forged requests (CSRF)

    func testALoginWithoutTheTokenIsRefused() async throws {
        try await withApp { app in
            let visit = try await openLoginPage(app)
            let reply = try await send(app, .POST, "login", cookie: visit.cookie,
                                       form: ["username": "admin", "password": "admin123"])
            XCTAssertEqual(reply.status, .seeOther)
            XCTAssertTrue(reply.location.contains("out%20of%20date"), "location was: \(reply.location)")

            let afterwards = try await send(app, .GET, "pos", cookie: visit.cookie)
            XCTAssertEqual(afterwards.location, "/login", "nobody should be signed in")
        }
    }

    func testALoginWithTheWrongTokenIsRefused() async throws {
        try await withApp { app in
            let visit = try await openLoginPage(app)
            let reply = try await send(app, .POST, "login", cookie: visit.cookie,
                                       form: ["username": "admin", "password": "admin123", "_csrf": "not-the-token"])
            XCTAssertTrue(reply.location.contains("out%20of%20date"), "location was: \(reply.location)")
            let afterwards = try await send(app, .GET, "pos", cookie: visit.cookie)
            XCTAssertEqual(afterwards.location, "/login")
        }
    }

    func testAChangeWithoutTheTokenIsRefusedAndNothingHappens() async throws {
        try await withApp { app in
            let (reply, visit) = try await login(app, "admin", "admin123")
            let cookie = reply.sessionCookie

            // A forged "log out" has the cookie but not the token.
            let forged = try await send(app, .POST, "logout", cookie: cookie)
            XCTAssertEqual(forged.status, .seeOther)
            XCTAssertTrue(forged.location.contains("out%20of%20date"), "location was: \(forged.location)")
            let stillSignedIn = try await send(app, .GET, "pos", cookie: cookie)
            XCTAssertEqual(stillSignedIn.status, .ok, "the forged request must not sign anyone out")

            // The real button sends the token and works.
            let real = try await send(app, .POST, "logout", cookie: cookie, form: ["_csrf": visit.token])
            XCTAssertEqual(real.status, .seeOther)
            XCTAssertTrue(real.location.hasPrefix("/login"), "location was: \(real.location)")
            let signedOut = try await send(app, .GET, "pos", cookie: cookie)
            XCTAssertEqual(signedOut.location, "/login")
        }
    }

    func testScriptRequestsNeedTheTokenInAHeader() async throws {
        try await withApp { app in
            let (reply, visit) = try await login(app, "admin", "admin123")
            let cookie = reply.sessionCookie

            let without = try await send(app, .POST, "api/checkout", cookie: cookie)
            XCTAssertEqual(without.status, .forbidden)

            let with = try await send(app, .POST, "api/checkout", cookie: cookie, headers: ["X-CSRF-Token": visit.token])
            XCTAssertNotEqual(with.status, .forbidden, "with the token the request gets past the security check")
        }
    }

    // MARK: Guessing passwords

    func testFiveWrongPasswordsLockTheAccountEvenForTheRightPassword() async throws {
        try await withApp { app in
            for _ in 0..<5 {
                _ = try await signIn(app, "admin", "wrong-password")
            }
            let (attempt, visit) = try await login(app, "admin", "admin123")
            XCTAssertTrue(attempt.location.hasPrefix("/login?err="), "the right password must be refused while locked")
            XCTAssertTrue(attempt.location.contains("Too%20many"), "location was: \(attempt.location)")

            let afterwards = try await send(app, .GET, "pos", cookie: visit.cookie)
            XCTAssertEqual(afterwards.location, "/login", "nobody should be signed in while locked")
        }
    }

    func testLockingOneAccountDoesNotLockOthers() async throws {
        try await withApp { app in
            for _ in 0..<5 {
                _ = try await signIn(app, "admin", "wrong-password")
            }
            let cashier = try await signIn(app, "cashier", "cashier123")
            XCTAssertEqual(cashier.location, "/pos")
        }
    }

    func testASuccessfulSignInStartsTheCountAgain() async throws {
        try await withApp { app in
            for _ in 0..<4 {
                _ = try await signIn(app, "admin", "wrong-password")
            }
            let first = try await signIn(app, "admin", "admin123")
            XCTAssertEqual(first.location, "/")

            for _ in 0..<4 {
                _ = try await signIn(app, "admin", "wrong-password")
            }
            let second = try await signIn(app, "admin", "admin123")
            XCTAssertEqual(second.location, "/", "four wrong tries after a good sign-in must not lock the account")
        }
    }
}

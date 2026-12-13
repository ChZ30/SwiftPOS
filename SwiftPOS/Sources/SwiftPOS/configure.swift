import Vapor
import MySQLKit
import Leaf
import NIOSSL

extension Application {
    private struct StoreKey: StorageKey {
        typealias Value = Store
    }

    var store: Store {
        get {
            guard let store = storage[StoreKey.self] else { fatalError("Store not configured") }
            return store
        }
        set { storage[StoreKey.self] = newValue }
    }

    struct ConnectionPoolStorageKey: StorageKey {
        typealias Value = EventLoopGroupConnectionPool<MySQLConnectionSource>
    }
}

func configure(_ app: Application) throws {
    app.views.use(.leaf)
    app.middleware.use(FileMiddleware(publicDirectory: app.directory.publicDirectory))

    // The session cookie: hidden from page scripts (HttpOnly), not sent along with requests that
    // start on other websites (SameSite), and sent over HTTPS only in production (Secure).
    // This must be set before the sessions middleware is added below.
    let secureCookies = app.environment.isRelease
    app.sessions.configuration.cookieFactory = { sessionID in
        HTTPCookies.Value(
            string: sessionID.string,
            expires: Date(timeIntervalSinceNow: 60 * 60 * 24 * 7),
            maxAge: nil,
            domain: nil,
            path: "/",
            isSecure: secureCookies,
            isHTTPOnly: true,
            sameSite: .lax
        )
    }
    app.sessions.use(.memory)
    app.middleware.use(app.sessions.middleware)
    app.middleware.use(CSRFMiddleware())   // after sessions: it needs the session to find the token

    // TLS is required by hosted databases such as TiDB Cloud. Set DB_TLS=true to enable it.
    let useTLS = Environment.get("DB_TLS")?.lowercased() == "true"
    let tlsConfiguration: TLSConfiguration? = useTLS ? .makeClientConfiguration() : nil
    app.logger.info("Database TLS: \(useTLS ? "on" : "off")")

    let configuration = MySQLConfiguration(
        hostname: Environment.get("DB_HOST") ?? "127.0.0.1",
        port: Environment.get("DB_PORT").flatMap(Int.init) ?? 3306,
        username: Environment.get("DB_USER") ?? "root",
        password: Environment.get("DB_PASSWORD") ?? "secret",
        database: Environment.get("DB_NAME") ?? "testdb",
        tlsConfiguration: tlsConfiguration
    )

    let pools = EventLoopGroupConnectionPool(
        source: MySQLConnectionSource(configuration: configuration),
        on: app.eventLoopGroup
    )
    app.storage[Application.ConnectionPoolStorageKey.self] = pools
    app.lifecycle.use(ConnectionPoolCleanup())

    let db = pools.database(logger: app.logger)
    let store = Store(pools: pools, db: db, config: ShopConfig.load())
    app.store = store
    app.loginThrottle = LoginThrottle()

    // Create tables + demo data on first boot.
    // In production the built-in demo passwords are not allowed (see SecretsPolicy).
    let requireSecrets = app.environment.isRelease
    try blocking { try await store.migrate(requireSecrets: requireSecrets) }
    app.logger.info("SwiftPOS ready — database migrated")
}

struct ConnectionPoolCleanup: LifecycleHandler {
    func shutdown(_ application: Application) {
        try? application.storage[Application.ConnectionPoolStorageKey.self]?.syncShutdownGracefully()
    }
}

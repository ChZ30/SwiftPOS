import Vapor
import MySQLKit
import Leaf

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
    app.middleware.use(app.sessions.middleware)
    app.sessions.use(.memory)

    let configuration = MySQLConfiguration(
        hostname: Environment.get("DB_HOST") ?? "127.0.0.1",
        port: Environment.get("DB_PORT").flatMap(Int.init) ?? 3306,
        username: Environment.get("DB_USER") ?? "root",
        password: Environment.get("DB_PASSWORD") ?? "secret",
        database: Environment.get("DB_NAME") ?? "testdb",
        tlsConfiguration: nil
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

    // Create tables + demo data on first boot.
    try blocking { try await store.migrate() }
    app.logger.info("SwiftPOS ready — database migrated")
}

struct ConnectionPoolCleanup: LifecycleHandler {
    func shutdown(_ application: Application) {
        try? application.storage[Application.ConnectionPoolStorageKey.self]?.syncShutdownGracefully()
    }
}

// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SwiftPOS",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/vapor/vapor.git", from: "4.0.0"),
        .package(url: "https://github.com/vapor/mysql-kit.git", from: "4.0.0"),
        .package(url: "https://github.com/vapor/leaf.git", from: "4.0.0")
    ],
    targets: [
        .executableTarget(
            name: "SwiftPOS",
            dependencies: [
                .product(name: "Vapor", package: "vapor"),
                .product(name: "MySQLKit", package: "mysql-kit"),
                .product(name: "Leaf", package: "leaf")
            ],
            path: "Sources/SwiftPOS"
        ),
        .testTarget(
            name: "SwiftPOSTests",
            dependencies: [
                "SwiftPOS",
                .product(name: "Vapor", package: "vapor"),
                .product(name: "MySQLKit", package: "mysql-kit"),
                .product(name: "XCTVapor", package: "vapor")
            ]
        )
    ]
)

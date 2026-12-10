// swift-tools-version: 6.0
import PackageDescription

// The server is its own package so its dependencies never reach the app's build.
let package = Package(
    name: "FinancasServer",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "Financas", path: ".."),
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", from: "2.0.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"5.0.0"),
        // Already part of Hummingbird; named here because the server uses its header types directly.
        .package(url: "https://github.com/apple/swift-http-types.git", from: "1.0.0")
    ],
    targets: [
        .target(name: "FinancasServerKit", dependencies: [
            .product(name: "FinancasCore", package: "Financas"),
            .product(name: "CSQLite", package: "Financas"),
            .product(name: "Hummingbird", package: "hummingbird"),
            .product(name: "Crypto", package: "swift-crypto"),
            .product(name: "HTTPTypes", package: "swift-http-types")
        ]),
        .executableTarget(name: "financas-server", dependencies: ["FinancasServerKit"]),
        .testTarget(name: "FinancasServerTests", dependencies: [
            "FinancasServerKit",
            .product(name: "Crypto", package: "swift-crypto"),
            .product(name: "HummingbirdTesting", package: "hummingbird")
        // XCTest cases are not Sendable, and every request closure here captures the case.
        ], swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)

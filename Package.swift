// swift-tools-version: 5.10
import PackageDescription

// FinancasCore holds the money rules and builds on Linux, where the server runs.
// The app and its tests need SwiftUI, so they only exist on macOS.
var products: [Product] = [
    .library(name: "FinancasCore", targets: ["FinancasCore"]),
    // The server keeps the chat in its own SQLite file, outside the money rules.
    .library(name: "CSQLite", targets: ["CSQLite"])
]
var targets: [Target] = [
    .systemLibrary(name: "CSQLite", providers: [.apt(["libsqlite3-dev"])]),
    .target(name: "FinancasCore", dependencies: ["CSQLite"]),
    .testTarget(name: "FinancasCoreTests", dependencies: ["FinancasCore"])
]

#if os(macOS)
products.append(.executable(name: "Financas", targets: ["Financas"]))
targets += [
    .executableTarget(name: "Financas", dependencies: ["FinancasCore"], resources: [.copy("Fonts"), .copy("Art")]),
    .testTarget(name: "FinancasTests", dependencies: ["Financas"])
]
#endif

let package = Package(
    name: "Financas",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)

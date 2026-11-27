// swift-tools-version:5.9
// MyFinanceCore — the platform-independent financial engine.
// It has no UI and no third-party dependencies, so it builds and tests on
// macOS, iOS and Linux (CI). The SwiftUI app in App/ depends on it.
import PackageDescription

let package = Package(
    name: "MyFinanceCore",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "MyFinanceCore", targets: ["MyFinanceCore"])
    ],
    targets: [
        .target(name: "MyFinanceCore", path: "Sources/MyFinanceCore"),
        .testTarget(name: "MyFinanceCoreTests", dependencies: ["MyFinanceCore"], path: "Tests/MyFinanceCoreTests")
    ]
)

// swift-tools-version: 5.10
import PackageDescription

// Kip's model and networking: everything that talks to planloopd and holds the app's state.
// No SwiftUI here, so it builds and tests with `swift test` alone.
let package = Package(
    name: "KipKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "KipKit", targets: ["KipKit"]),
    ],
    dependencies: [
        // Yams (MIT): libyaml-backed YAML parser, used to read and rewrite sandbox policies.
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.3"),
    ],
    targets: [
        .target(name: "KipKit", dependencies: [.product(name: "Yams", package: "Yams")]),
        .testTarget(name: "KipKitTests", dependencies: ["KipKit"]),
    ]
)

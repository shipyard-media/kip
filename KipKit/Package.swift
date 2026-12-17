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
    targets: [
        .target(name: "KipKit"),
        .testTarget(name: "KipKitTests", dependencies: ["KipKit"]),
    ]
)

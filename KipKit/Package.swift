// swift-tools-version: 5.10
import PackageDescription

// Kip's model and networking: everything that talks to planloopd and holds the app's state.
// No SwiftUI here, so it builds and tests with `swift test` alone.
let package = Package(
    name: "KipKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "KipKit", targets: ["KipKit"]),
        // Kip for Mac's helper for Apple Contacts, Notes and Reminders. Kip's Xcode project
        // builds it from the same folder (project.yml) and puts it in Kip.app/Contents/Helpers.
        .executable(name: "kip-connections", targets: ["KipConnections"]),
        // What Kip can ask about the Messages history on a Mac, and the code that reads it. It
        // depends on nothing, because it's all there is in the one program with access.
        .library(name: "MessagesReading", targets: ["MessagesReading"]),
    ],
    dependencies: [
        // Yams (MIT): libyaml-backed YAML parser, used to read and rewrite sandbox policies.
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.1.3"),
    ],
    targets: [
        .target(name: "MessagesReading"),
        .target(name: "KipKit", dependencies: ["MessagesReading", .product(name: "Yams", package: "Yams")]),
        .executableTarget(name: "KipConnections", dependencies: ["KipKit"]),
        // Kip Messages.app, the reader (shipyard-media/kip#73).
        .executableTarget(name: "KipMessages", dependencies: ["MessagesReading"]),
        .testTarget(name: "KipKitTests", dependencies: ["KipKit", "MessagesReading"]),
    ]
)

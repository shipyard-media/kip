import XCTest
@testable import KipKit

#if os(macOS)

/// First-run setup on the Mac: default config.yaml for a fresh agent folder, and pairing Mac
/// Kip with the local agent it supervises. Everything uses temp folders; the real-binary test
/// runs its own planloopd on its own socket and port, never the live ~/Planloop or planloop.sock.
@MainActor
final class LocalMacSetupTests: XCTestCase {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kip-autopair-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeConfig(root: URL, port: Int = 1, socket: URL? = nil, healthTimeout: Duration = .milliseconds(300)) -> DaemonConfiguration {
        DaemonConfiguration(
            exeatStateDir: root.appendingPathComponent("exeat", isDirectory: true),
            exeatHealthURL: nil,
            musterbookHome: root.appendingPathComponent("Musterbook", isDirectory: true),
            planloopHome: root.appendingPathComponent("Planloop", isDirectory: true),
            planloopListen: "127.0.0.1:\(port)",
            planloopHealthURL: URL(string: "http://127.0.0.1:\(port)/v1/health")!,
            planloopSocket: socket,
            runtimeDir: root.appendingPathComponent("run", isDirectory: true),
            healthTimeout: healthTimeout,
            healthPollInterval: .milliseconds(50),
            processSettleDelay: .milliseconds(15),
            preflightTimeout: .seconds(2),
            gracefulShutdownTimeout: .seconds(2)
        )
    }

    // MARK: - config.yaml bootstrap

    func testFreshAgentFolderGetsTheDefaultConfig() throws {
        let root = try makeTempDir()
        let home = root.appendingPathComponent("Planloop", isDirectory: true)
        XCTAssertEqual(try PlanloopConfigBootstrap.ensureConfig(in: home), .created)
        let text = try String(contentsOf: home.appendingPathComponent("config.yaml"), encoding: .utf8)
        XCTAssertEqual(text, PlanloopConfigBootstrap.defaultConfig)
        XCTAssertTrue(text.contains("schema: 1"))
        XCTAssertTrue(text.contains("models:"))
        XCTAssertTrue(text.contains("aliases:"))
    }

    func testExistingConfigIsNeverOverwritten() throws {
        let root = try makeTempDir()
        let home = root.appendingPathComponent("Planloop", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let mine = "schema: 1\nmodels:\n  default: mine\n  aliases:\n    mine: { model: \"x\" }\n"
        let config = home.appendingPathComponent("config.yaml")
        try mine.write(to: config, atomically: true, encoding: .utf8)
        XCTAssertEqual(try PlanloopConfigBootstrap.ensureConfig(in: home), .alreadyPresent)
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), mine)
        XCTAssertEqual(try PlanloopConfigBootstrap.ensureConfig(in: home), .alreadyPresent)
        XCTAssertEqual(try String(contentsOf: config, encoding: .utf8), mine)
    }

    func testStartingHelpersBootstrapsAMissingConfigAndKeepsAnExistingOne() async throws {
        for existing in [false, true] {
            let root = try makeTempDir()
            let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
            let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
            try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
            for name in ["exeat", "musterbook", "planloopd"] {
                let bin = helpers.appendingPathComponent(name)
                try "#!/bin/sh\nexit 0\n".write(to: bin, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
            }
            let config = makeConfig(root: root)
            let configFile = config.planloopHome.appendingPathComponent("config.yaml")
            let mine = "schema: 1\n# mine\nmodels: { default: a, aliases: { a: { model: b } } }\n"
            if existing {
                try FileManager.default.createDirectory(at: config.planloopHome, withIntermediateDirectories: true)
                try mine.write(to: configFile, atomically: true, encoding: .utf8)
            }
            let manager = LocalDaemonManager(
                configuration: config,
                locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": "/usr/bin:/bin"]),
                healthProbe: AlwaysUnhealthyProbe(),
                launcher: NoopLauncher()
            )
            await manager.startAll()
            let text = try String(contentsOf: configFile, encoding: .utf8)
            if existing {
                XCTAssertEqual(text, mine)
            } else {
                XCTAssertEqual(text, PlanloopConfigBootstrap.defaultConfig)
            }
            await manager.stopAll()
        }
    }

    // MARK: - Auto-pair decision

    func testAutoPairOnlyWhenUnpairedNotDisconnectedAndLocalAgentRunning() {
        XCTAssertEqual(LocalMacAutoPair.decide(isPaired: false, disconnectedByUser: false, localAgentRunning: true), .pair)
        XCTAssertEqual(LocalMacAutoPair.decide(isPaired: true, disconnectedByUser: false, localAgentRunning: true), .alreadyPaired)
        XCTAssertEqual(LocalMacAutoPair.decide(isPaired: true, disconnectedByUser: true, localAgentRunning: true), .alreadyPaired)
        XCTAssertEqual(LocalMacAutoPair.decide(isPaired: false, disconnectedByUser: true, localAgentRunning: true), .disconnectedByUser)
        XCTAssertEqual(LocalMacAutoPair.decide(isPaired: false, disconnectedByUser: false, localAgentRunning: false), .localAgentNotRunning)
    }

    func testDisconnectMemoryRoundTrips() throws {
        let suite = "kip-autopair-tests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let memory = LocalMacDisconnectMemory(defaults: defaults)
        XCTAssertFalse(memory.disconnectedByUser)
        memory.setDisconnectedByUser(true)
        XCTAssertTrue(LocalMacDisconnectMemory(defaults: defaults).disconnectedByUser)
        memory.setDisconnectedByUser(false)
        XCTAssertFalse(memory.disconnectedByUser)
        XCTAssertFalse(LocalMacDisconnectMemory(defaults: nil).disconnectedByUser)
    }

    func testDevicesAddOutputParsingAndLocalURL() {
        let json = Data(##"{"device":{"id":"dev_1","name":"Mac","admin":true},"token":"abc123"}"##.utf8)
        XCTAssertEqual(LocalMacPairing.token(fromDevicesAddOutput: json), "abc123")
        XCTAssertNil(LocalMacPairing.token(fromDevicesAddOutput: Data("not json".utf8)))
        XCTAssertNil(LocalMacPairing.token(fromDevicesAddOutput: Data(##"{"token":""}"##.utf8)))
        XCTAssertEqual(LocalMacPairing.localURL(listen: "127.0.0.1:7878")?.absoluteString, "http://127.0.0.1:7878")
        XCTAssertEqual(LocalMacPairing.localURL(listen: "0.0.0.0:7900")?.absoluteString, "http://127.0.0.1:7900")
        XCTAssertEqual(LocalMacPairing.deviceName(hostName: "  "), "This Mac")
        XCTAssertEqual(LocalMacPairing.deviceName(hostName: "Studio"), "Studio")
    }

    func testConnectIfUnpairedLeavesAnExistingPairingAlone() async throws {
        let existing = AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: "existing")
        let store = ChatStore(service: DemoAgent(), address: existing)
        // Port 1 refuses connections: if it tried to connect, this would throw.
        let other = AgentAddress(url: URL(string: "http://127.0.0.1:1")!, token: "new")
        let changed = try await store.connectIfUnpaired(to: other)
        XCTAssertFalse(changed)
        XCTAssertEqual(store.address, existing)
    }

    // MARK: - Isolated end-to-end with the real planloopd

    private func realPlanloopd() -> URL? {
        let candidates = [
            ProcessInfo.processInfo.environment["KIP_TEST_PLANLOOPD"],
            "/Users/toddw/Code/gb55-rebuild/dd-mac/Build/Products/Debug/Kip.app/Contents/Helpers/planloopd",
            "/opt/homebrew/bin/planloopd",
            "/usr/local/bin/planloopd",
        ].compactMap { $0 }
        return candidates.map { URL(fileURLWithPath: $0) }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private func freePort() throws -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        addr.sin_port = 0
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bound == 0 else { throw XCTSkip("couldn't bind a loopback port") }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(fd, $0, &len) }
        }
        return Int(UInt16(bigEndian: addr.sin_port))
    }

    private func httpStatus(_ url: URL, token: String?) async throws -> Int {
        var request = URLRequest(url: url)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (_, response) = try await URLSession.shared.data(for: request)
        return (response as? HTTPURLResponse)?.statusCode ?? -1
    }

    func testE2EFreshMacBootstrapsConfigAndPairsItselfWithItsOwnPlanloopd() async throws {
        guard let binary = realPlanloopd() else { throw XCTSkip("no planloopd binary available for the isolated E2E test") }
        let root = try makeTempDir()
        let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        try FileManager.default.createDirectory(at: helpers, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: binary, to: helpers.appendingPathComponent("planloopd"))
        for name in ["exeat", "musterbook"] {
            let bin = helpers.appendingPathComponent(name)
            try "#!/bin/sh\nsleep 600\n".write(to: bin, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
        }
        // Short socket path: Unix socket paths are limited to about 103 bytes.
        let socketDir = URL(fileURLWithPath: "/tmp/kipap-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: socketDir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: socketDir) }
        let socket = socketDir.appendingPathComponent("planloop.sock")
        let port = try freePort()
        XCTAssertNotEqual(port, 7878)

        let config = makeConfig(root: root, port: port, socket: socket, healthTimeout: .seconds(15))
        let home = config.planloopHome
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("config.yaml").path))

        let environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": root.path,
            "PLANLOOP_HOME": home.path,
            "PLANLOOP_SOCKET": socket.path,
            "PLANLOOP_LISTEN": "127.0.0.1:\(port)",
        ]
        let manager = LocalDaemonManager(
            configuration: config,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: environment),
            launcher: LiveDaemonProcessLauncher()
        )
        await manager.startAll()

        // 1. Fresh folder got the default config.
        let written = try String(contentsOf: home.appendingPathComponent("config.yaml"), encoding: .utf8)
        XCTAssertEqual(written, PlanloopConfigBootstrap.defaultConfig)
        XCTAssertTrue(manager.status.state(for: .planloopd).isRunning, "isolated planloopd should be running: \(manager.status.state(for: .planloopd))")

        // 2. Fresh, unpaired Mac Kip pairs itself with that planloopd and the token works.
        let fresh = ChatStore()
        XCTAssertFalse(fresh.isSetUp)
        XCTAssertEqual(LocalMacAutoPair.decide(isPaired: fresh.isSetUp, disconnectedByUser: false, localAgentRunning: manager.status.state(for: .planloopd).isRunning), .pair)
        let address = try await manager.makeLocalAdminAddress()
        XCTAssertEqual(address.url.absoluteString, "http://127.0.0.1:\(port)")
        let paired = try await fresh.connectIfUnpaired(to: address)
        XCTAssertTrue(paired)
        XCTAssertEqual(fresh.address, address)
        XCTAssertTrue(fresh.isSetUp)
        let health = URL(string: "http://127.0.0.1:\(port)/v1/health")!
        let statusWithToken = try await httpStatus(health, token: address.token)
        XCTAssertEqual(statusWithToken, 200)
        let statusWithout = try await httpStatus(health, token: nil)
        XCTAssertEqual(statusWithout, 401)

        // The new device is an admin device in the isolated devices file, next to the isolated socket.
        let devices = try String(contentsOf: socketDir.appendingPathComponent("devices.json"), encoding: .utf8)
        XCTAssertTrue(devices.contains("\"admin\":true") || devices.contains("\"admin\": true"), devices)
        XCTAssertFalse(devices.contains(address.token), "devices.json stores only token hashes")

        // 3. An existing pairing is preserved.
        let again = try await fresh.connectIfUnpaired(to: AgentAddress(url: address.url, token: "someone-else"))
        XCTAssertFalse(again)
        XCTAssertEqual(fresh.address, address)

        fresh.stop()
        await manager.stopAll()
    }

    // MARK: - Fakes

    private final class AlwaysUnhealthyProbe: DaemonHealthProbing, @unchecked Sendable {
        func isHealthy(_ kind: DaemonKind) async -> Bool { false }
    }

    private final class NoopHandle: DaemonProcessHandle, @unchecked Sendable {
        let processIdentifier: Int32 = 4242
        var isRunning: Bool { true }
        var exitCode: Int32? { nil }
        func terminate() {}
        func forceKill() {}
    }

    private final class NoopLauncher: DaemonProcessLaunching, @unchecked Sendable {
        func runPreflight(executable: URL, arguments: [String], environment: [String: String], timeout: Duration) async throws {}

        func launch(
            kind: DaemonKind,
            executable: URL,
            arguments: [String],
            environment: [String: String],
            logFile: URL,
            onTerminate: @escaping @Sendable (Int32) -> Void
        ) throws -> any DaemonProcessHandle {
            NoopHandle()
        }
    }
}
#endif

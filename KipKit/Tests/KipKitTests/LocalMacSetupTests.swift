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
        let files = PlanloopConfigBootstrap.filesFolder(in: home)
        XCTAssertEqual(text, PlanloopConfigBootstrap.defaultConfig(files: files))
        XCTAssertTrue(text.contains("schema: 1"))
        XCTAssertTrue(text.contains("models:"))
        XCTAssertTrue(text.contains("aliases:"))
        // Memory and the workspace are on, not left as comments (kip#179).
        XCTAssertTrue(text.contains("\ntools:\n  mcp_servers:\n    musterbook: { command: \"musterbook\", args: [\"mcp\"], trust: host }\n"))
        XCTAssertTrue(text.contains("\nexeat:\n  tools: { project: \"\(files.path)\" }\n"))
        var isFolder: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: files.path, isDirectory: &isFolder) && isFolder.boolValue)
    }

    func testTheConfigQuotesAnOddFolderName() {
        XCTAssertEqual(PlanloopConfigBootstrap.yamlQuoted(#"/Users/a "b" \c/files"#), #""/Users/a \"b\" \\c/files""#)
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
                let files = PlanloopConfigBootstrap.filesFolder(in: config.planloopHome)
                XCTAssertEqual(text, PlanloopConfigBootstrap.defaultConfig(files: files))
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
        var candidates: [String] = []
        if let explicit = ProcessInfo.processInfo.environment["KIP_TEST_PLANLOOPD"] { candidates.append(explicit) }
        candidates += ["/opt/homebrew/bin/planloopd", "/usr/local/bin/planloopd"]
        // A sibling planloop checkout next to this kip checkout, if one was built.
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<4 { dir.deleteLastPathComponent() }
        for checkout in ["planloop", "planloop-wt-main"] {
            for profile in ["release", "debug"] {
                candidates.append(dir.appendingPathComponent("\(checkout)/target/\(profile)/planloopd").path)
            }
        }
        // Newest first, so an old build without the devices command isn't picked over a current one.
        return candidates
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.isExecutableFile(atPath: $0.path) }
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return l > r
            }
            .first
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
        XCTAssertEqual(written, PlanloopConfigBootstrap.defaultConfig(files: PlanloopConfigBootstrap.filesFolder(in: home)))
        XCTAssertTrue(manager.status.state(for: .planloopd).isRunning, "isolated planloopd should be running: \(manager.status.state(for: .planloopd))")

        // 2. Fresh, unpaired Mac Kip pairs itself with that planloopd and the token works.
        let fresh = ChatStore()
        XCTAssertFalse(fresh.isSetUp)
        XCTAssertEqual(LocalMacAutoPair.decide(isPaired: fresh.isSetUp, disconnectedByUser: false, localAgentRunning: manager.status.state(for: .planloopd).isRunning), .pair)
        let address = try await LocalMacPairing.makeLocalAdminDevice(
            planloopd: helpers.appendingPathComponent("planloopd"),
            configuration: config,
            environment: environment
        ).address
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


    // MARK: - Loopback enforcement on PLANLOOP_LISTEN

    func testLocalURLAcceptsOnlyLoopbackListeners() {
        let accepted: [(String, String)] = [
            ("127.0.0.1:7878", "http://127.0.0.1:7878"),
            (" 127.0.0.1:7878 ", "http://127.0.0.1:7878"),
            ("127.0.0.2:7878", "http://127.0.0.2:7878"),
            ("localhost:7878", "http://localhost:7878"),
            ("LOCALHOST:7878", "http://localhost:7878"),
            ("[::1]:7878", "http://[::1]:7878"),
            (":7878", "http://127.0.0.1:7878"),
            ("0.0.0.0:7878", "http://127.0.0.1:7878"),
            ("[::]:7878", "http://[::1]:7878"),
            ("127.0.0.1:1", "http://127.0.0.1:1"),
            ("127.0.0.1:65535", "http://127.0.0.1:65535"),
        ]
        for (listen, expected) in accepted {
            XCTAssertEqual(LocalMacPairing.localURL(listen: listen)?.absoluteString, expected, listen)
        }

        let rejected = [
            "", "   ", "127.0.0.1", "localhost", ":0", "127.0.0.1:0", "127.0.0.1:65536", "127.0.0.1:abc",
            "127.0.0.1:", ":7878:1", "192.168.1.10:7878", "10.0.0.5:7878", "100.64.0.7:7878",
            "evil.example:7878", "localhost.evil.example:7878", "127.0.0.1.evil.example:7878",
            "127.0.0.1@evil.example:7878", "user@127.0.0.1:7878", "user:pass@localhost:7878",
            "127.0.0.1:7878/path", "127.0.0.1:7878?x=1", "127.0.0.1:7878#frag",
            "http://127.0.0.1:7878", "[::1]", "::1:7878", "[fe80::1]:7878", "[::ffff:127.0.0.1]:7878",
            "127.0.0.256:7878", "0x7f.0.0.1:7878",
        ]
        for listen in rejected {
            XCTAssertNil(LocalMacPairing.localURL(listen: listen), listen)
        }
    }

    func testDeviceNameNeverStartsWithADash() {
        XCTAssertEqual(LocalMacPairing.deviceName(hostName: "-rf"), "Mac -rf")
        XCTAssertEqual(LocalMacPairing.deviceName(hostName: "--admin"), "Mac --admin")
        XCTAssertEqual(LocalMacPairing.deviceName(hostName: "Studio"), "Studio")
    }

    func testDevicesAddOutputGivesDeviceID() {
        let json = Data(##"{"device":{"id":"dev_42","name":"Mac","admin":true},"token":"abc123"}"##.utf8)
        let parsed = LocalMacPairing.device(fromDevicesAddOutput: json)
        XCTAssertEqual(parsed?.token, "abc123")
        XCTAssertEqual(parsed?.id, "dev_42")
    }

    // MARK: - Failed auto-pair: retry bounding and orphan cleanup (fake planloopd)

    /// A stand-in for planloopd's devices commands that keeps its devices in a JSON file.
    private func makeFakePlanloopd(in root: URL, hangOnAdd: Bool = false) throws -> (binary: URL, devices: URL, log: URL) {
        let devices = root.appendingPathComponent("fake-devices.json")
        let log = root.appendingPathComponent("fake-planloopd.log")
        try "[]".write(to: devices, atomically: true, encoding: .utf8)
        let script = ##"""
        #!/usr/bin/python3
        import json, sys, os
        devices_path = "##DEVICES##"
        log_path = "##LOG##"
        args = sys.argv[1:]
        with open(log_path, "a") as f: f.write(" ".join(args) + "\n")
        devices = json.load(open(devices_path))
        if args[:2] == ["devices", "add"]:
            if ##HANG##:
                import time; time.sleep(120)
            n = len(devices) + 1
            dev = {"id": "dev_%d" % n, "name": args[3], "admin": "--admin" in args}
            devices.append(dev)
            json.dump(devices, open(devices_path, "w"))
            print(json.dumps({"device": dev, "token": "tok_%d" % n}))
        elif args[:2] == ["devices", "remove"]:
            devices = [d for d in devices if d["id"] != args[2]]
            json.dump(devices, open(devices_path, "w"))
        elif args[:2] == ["devices", "list"]:
            print(json.dumps({"devices": devices}))
        """##
            .replacingOccurrences(of: "##DEVICES##", with: devices.path)
            .replacingOccurrences(of: "##LOG##", with: log.path)
            .replacingOccurrences(of: "##HANG##", with: hangOnAdd ? "True" : "False")
        let binary = root.appendingPathComponent("planloopd")
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return (binary, devices, log)
    }

    private func deviceCount(_ file: URL) throws -> Int {
        let data = try Data(contentsOf: file)
        return (try JSONSerialization.jsonObject(with: data) as? [[String: Any]])?.count ?? -1
    }

    private func addCount(_ log: URL) -> Int {
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").filter { $0.hasPrefix("devices add") }.count
    }

    /// An unpaired store that keeps its address in memory only (never the Keychain).
    private func unpairedStore() -> ChatStore { ChatStore() }

    func testFailedPairRemovesTheMintedDeviceAndDoesNotMintAgainUntilTheAgentRestarts() async throws {
        let root = try makeTempDir()
        let fake = try makeFakePlanloopd(in: root)
        // Nothing listens on port 1, so the minted token can never connect.
        let config = makeConfig(root: root, port: 1)
        let pairer = LocalMacAutoPairer(
            configuration: config,
            planloopd: fake.binary,
            environment: ["PATH": "/usr/bin:/bin"],
            httpAnswers: { _ in true } // the address answers, but rejects the token
        )
        let store = unpairedStore()

        let first = await pairer.pairIfNeeded(store: store, localAgentRunning: true)
        XCTAssertEqual(first, .failedAndCleanedUp)
        XCTAssertFalse(store.isSetUp)
        XCTAssertEqual(addCount(fake.log), 1)
        XCTAssertEqual(try deviceCount(fake.devices), 0, "the minted device is removed again")

        // Later activations don't mint more devices while the agent keeps running.
        for _ in 0..<3 {
            pairer.noteLocalAgentRunning(true)
            let again = await pairer.pairIfNeeded(store: store, localAgentRunning: true)
            XCTAssertEqual(again, .waitingForAgentRestart)
        }
        XCTAssertEqual(addCount(fake.log), 1)
        XCTAssertEqual(try deviceCount(fake.devices), 0)

        // After the agent stops and runs again, one more attempt is allowed.
        pairer.noteLocalAgentRunning(false)
        pairer.noteLocalAgentRunning(true)
        let afterRestart = await pairer.pairIfNeeded(store: store, localAgentRunning: true)
        XCTAssertEqual(afterRestart, .failedAndCleanedUp)
        XCTAssertEqual(addCount(fake.log), 2)
        XCTAssertEqual(try deviceCount(fake.devices), 0)
    }

    func testNoDeviceIsMintedWhenTheLocalHTTPAddressDoesNotAnswer() async throws {
        let root = try makeTempDir()
        let fake = try makeFakePlanloopd(in: root)
        let pairer = LocalMacAutoPairer(
            configuration: makeConfig(root: root, port: 1),
            planloopd: fake.binary,
            environment: ["PATH": "/usr/bin:/bin"],
            httpAnswers: { _ in false }
        )
        let store = unpairedStore()
        for _ in 0..<3 {
            let outcome = await pairer.pairIfNeeded(store: store, localAgentRunning: true)
            XCTAssertEqual(outcome, .localHTTPUnreachable)
        }
        XCTAssertEqual(addCount(fake.log), 0)
        XCTAssertEqual(try deviceCount(fake.devices), 0)

        // The real probe agrees that nothing answers on port 1.
        let answers = await LocalMacPairing.localHTTPAnswers(URL(string: "http://127.0.0.1:1")!, timeout: 1)
        XCTAssertFalse(answers)
    }

    func testNonLoopbackListenNeverMintsADevice() async throws {
        let root = try makeTempDir()
        let fake = try makeFakePlanloopd(in: root)
        let base = makeConfig(root: root)
        let config = DaemonConfiguration(
            exeatStateDir: base.exeatStateDir,
            musterbookHome: base.musterbookHome,
            planloopHome: base.planloopHome,
            planloopListen: "127.0.0.1@evil.example:7878",
            runtimeDir: base.runtimeDir
        )
        let pairer = LocalMacAutoPairer(configuration: config, planloopd: fake.binary, environment: [:], httpAnswers: { _ in true })
        let outcome = await pairer.pairIfNeeded(store: unpairedStore(), localAgentRunning: true)
        XCTAssertEqual(outcome, .notLoopback)
        XCTAssertEqual(addCount(fake.log), 0)
    }

    func testHangingDevicesAddTimesOutEvenWhenStdoutStaysOpen() async throws {
        let root = try makeTempDir()
        let fake = try makeFakePlanloopd(in: root, hangOnAdd: true)
        let started = Date()
        do {
            _ = try await LocalMacPairing.makeLocalAdminDevice(
                planloopd: fake.binary,
                configuration: makeConfig(root: root, port: 7878),
                environment: ["PATH": "/usr/bin:/bin"],
                timeout: 1
            )
            XCTFail("expected a timeout")
        } catch {
            XCTAssertEqual(error as? LocalMacPairing.Failure, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testE2ESuccessfulAutoPairKeepsItsDeviceAndPairedStoreIsLeftAlone() async throws {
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
        let socketDir = URL(fileURLWithPath: "/tmp/kipap-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: socketDir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: socketDir) }
        let socket = socketDir.appendingPathComponent("planloop.sock")
        let port = try freePort()
        let config = makeConfig(root: root, port: port, socket: socket, healthTimeout: .seconds(15))
        let environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": root.path,
            "PLANLOOP_HOME": config.planloopHome.path,
            "PLANLOOP_SOCKET": socket.path,
            "PLANLOOP_LISTEN": "127.0.0.1:\(port)",
        ]
        let manager = LocalDaemonManager(
            configuration: config,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: environment),
            launcher: LiveDaemonProcessLauncher()
        )
        await manager.startAll()
        XCTAssertTrue(manager.status.state(for: .planloopd).isRunning)

        let url = try XCTUnwrap(LocalMacPairing.localURL(listen: config.planloopListen))
        let answers = await LocalMacPairing.localHTTPAnswers(url)
        XCTAssertTrue(answers, "a running planloopd answers on its loopback HTTP address")

        let pairer = LocalMacAutoPairer(configuration: config, planloopd: helpers.appendingPathComponent("planloopd"), environment: environment)
        let store = unpairedStore()
        let outcome = await pairer.pairIfNeeded(store: store, localAgentRunning: true)
        XCTAssertEqual(outcome, .paired)
        XCTAssertTrue(store.isSetUp)
        XCTAssertEqual(store.address?.url, url)

        func listedDevices() throws -> [[String: Any]] {
            let text = try String(contentsOf: socketDir.appendingPathComponent("devices.json"), encoding: .utf8)
            let object = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
            return object?["devices"] as? [[String: Any]] ?? []
        }
        XCTAssertEqual(try listedDevices().count, 1, "a successful auto-pair keeps its device")

        // Already paired: nothing new is minted.
        let again = await pairer.pairIfNeeded(store: store, localAgentRunning: true)
        XCTAssertEqual(again, .skipped)
        XCTAssertEqual(try listedDevices().count, 1)

        store.stop()
        await manager.stopAll()
    }

    // MARK: - kip#108: pairing as soon as the agent runs, Connect to This Mac, and why it can't

    /// A stand-in for planloopd that behaves like the real one for pairing: `devices add/list/
    /// remove` keep devices in devices.json next to PLANLOOP_SOCKET; run with no arguments it
    /// answers /v1/health on its Unix socket without a token, and on PLANLOOP_LISTEN only with a
    /// token from devices.json. Admin devices can list devices and make pairing codes (what
    /// Settings > Devices > Pair iPhone or iPad… does).
    private static let fakeAgentScript = #"""
    #!/usr/bin/env python3
    import http.server, json, os, secrets, signal, socket, sys, threading
    sock_path = os.environ["PLANLOOP_SOCKET"]
    devices_path = os.path.join(os.path.dirname(sock_path), "devices.json")
    def load():
        try:
            with open(devices_path) as f: return json.load(f)
        except Exception: return []
    def save(devs):
        with open(devices_path, "w") as f: json.dump(devs, f)
    def public(d): return {k: v for k, v in d.items() if k != "token"}
    args = sys.argv[1:]
    if args[:1] == ["devices"]:
        devs = load()
        if args[1:2] == ["add"]:
            name = args[args.index("--name") + 1]
            dev = {"id": "dev_%d" % (len(devs) + 1), "name": name, "admin": "--admin" in args}
            token = "tok_" + secrets.token_hex(8)
            devs.append(dict(dev, token=token)); save(devs)
            print(json.dumps({"device": dev, "token": token}))
        elif args[1:2] == ["remove"]:
            save([d for d in devs if d["id"] != args[2]])
        else:
            print(json.dumps({"devices": [public(d) for d in devs]}))
        sys.exit(0)
    if os.path.exists(sock_path): os.unlink(sock_path)
    unix_sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    unix_sock.bind(sock_path)
    unix_sock.listen(5)
    def serve_unix():
        while True:
            try:
                conn, _ = unix_sock.accept()
                _ = conn.recv(1024)
                conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 11\r\n\r\n{\"ok\":true}")
                conn.close()
            except Exception:
                break
    threading.Thread(target=serve_unix, daemon=True).start()
    host, port_s = os.environ["PLANLOOP_LISTEN"].rsplit(":", 1)
    class H(http.server.BaseHTTPRequestHandler):
        def caller(self):
            auth = self.headers.get("Authorization", "")
            token = auth[7:] if auth.startswith("Bearer ") else None
            return next((d for d in load() if token and d.get("token") == token), None)
        def reply(self, code, obj):
            body = json.dumps(obj).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            if code == 401: self.send_header("WWW-Authenticate", 'Bearer realm="planloop"')
            self.end_headers()
            self.wfile.write(body)
        def do_GET(self):
            me = self.caller()
            if me is None: return self.reply(401, {"error": "unpaired", "code": "unpaired"})
            if self.path == "/v1/health":
                return self.reply(200, {"name": "planloop", "version": "0.0.0-test", "capabilities": []})
            if self.path == "/v1/devices" and me["admin"]:
                return self.reply(200, {"devices": [dict(public(d), current=(d["id"] == me["id"])) for d in load()]})
            return self.reply(404, {"error": "not found"})
        def do_POST(self):
            length = int(self.headers.get("Content-Length") or 0)
            if length: self.rfile.read(length)
            me = self.caller()
            if me is None: return self.reply(401, {"error": "unpaired", "code": "unpaired"})
            if self.path == "/v1/devices/pairing" and me["admin"]:
                return self.reply(200, {"code": "123456"})
            return self.reply(404, {"error": "not found"})
        def log_message(self, *args): pass
    srv = http.server.ThreadingHTTPServer((host, int(port_s)), H)
    srv.daemon_threads = True
    def stop(_sig, _frame):
        try: os.unlink(sock_path)
        except Exception: pass
        os._exit(0)
    signal.signal(signal.SIGTERM, stop)
    srv.serve_forever()
    """#

    private static let fakeExeatScript = #"""
    #!/usr/bin/env python3
    import os, signal, socket, sys
    if len(sys.argv) > 1 and sys.argv[1] in ("init", "policy"):
        sys.exit(0)
    sock_path = os.path.join(os.environ["EXEAT_STATE_DIR"], "exeat.sock")
    if os.path.exists(sock_path): os.unlink(sock_path)
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.bind(sock_path)
    s.listen(5)
    def stop(_sig, _frame):
        try: os.unlink(sock_path)
        except Exception: pass
        os._exit(0)
    signal.signal(signal.SIGTERM, stop)
    while True:
        conn, _ = s.accept()
        _ = conn.recv(1024)
        conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 11\r\n\r\n{\"ok\":true}")
        conn.close()
    """#

    private func writeExecutable(_ contents: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// A fresh Mac: Kip.app with the stand-in helpers, its own short socket folder and port.
    private func makeFakeMac() throws -> (config: DaemonConfiguration, manager: LocalDaemonManager, planloopd: URL, environment: [String: String], socketDir: URL) {
        let root = try makeTempDir()
        let helpers = root.appendingPathComponent("Kip.app/Contents/Helpers", isDirectory: true)
        try writeExecutable(Self.fakeAgentScript, to: helpers.appendingPathComponent("planloopd"))
        try writeExecutable(Self.fakeExeatScript, to: helpers.appendingPathComponent("exeat"))
        try writeExecutable("#!/bin/sh\nfor a in \"$@\"; do [ \"$a\" = init ] && exit 0; done\ntrap 'exit 0' TERM INT\nwhile true; do sleep 1; done\n", to: helpers.appendingPathComponent("musterbook"))
        let socketDir = URL(fileURLWithPath: "/tmp/kip108-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: socketDir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: socketDir) }
        let socket = socketDir.appendingPathComponent("planloop.sock")
        let port = try freePort()
        let base = makeConfig(root: root, port: port, socket: socket, healthTimeout: .seconds(10))
        let config = DaemonConfiguration(
            exeatStateDir: socketDir.appendingPathComponent("exeat", isDirectory: true),
            exeatHealthURL: nil,
            musterbookHome: base.musterbookHome,
            planloopHome: base.planloopHome,
            planloopListen: base.planloopListen,
            planloopHealthURL: base.planloopHealthURL,
            planloopSocket: socket,
            runtimeDir: base.runtimeDir,
            healthTimeout: .seconds(10),
            healthPollInterval: .milliseconds(50),
            processSettleDelay: .milliseconds(15),
            preflightTimeout: .seconds(5),
            gracefulShutdownTimeout: .seconds(2)
        )
        try FileManager.default.createDirectory(at: config.exeatStateDir, withIntermediateDirectories: true)
        let environment = [
            "PATH": "/usr/bin:/bin",
            "HOME": root.path,
            "PLANLOOP_HOME": config.planloopHome.path,
            "PLANLOOP_SOCKET": socket.path,
            "PLANLOOP_LISTEN": config.planloopListen,
        ]
        let manager = LocalDaemonManager(
            configuration: config,
            locator: DaemonBinaryLocator(bundleURL: root.appendingPathComponent("Kip.app", isDirectory: true), homeDirectory: root, environment: environment),
            launcher: LiveDaemonProcessLauncher()
        )
        addTeardownBlock { await manager.stopAll() }
        return (config, manager, helpers.appendingPathComponent("planloopd"), environment, socketDir)
    }

    func testFreshUnpairedMacPairsWithItsRunningAgentAndCanPairPhonesStraightAway() async throws {
        let mac = try makeFakeMac()
        await mac.manager.startAll()
        XCTAssertTrue(mac.manager.status.state(for: .planloopd).isRunning, "\(mac.manager.status.state(for: .planloopd))")

        let pairer = LocalMacAutoPairer(configuration: mac.config, planloopd: mac.planloopd, environment: mac.environment)
        let store = unpairedStore()
        let outcome = await pairer.pairIfNeeded(store: store, localAgentRunning: true)
        XCTAssertEqual(outcome, .paired)
        XCTAssertNil(pairer.lastProblem)
        XCTAssertTrue(store.isSetUp, "Settings shows its tabs, Devices among them, only once this is true")

        // Settings > Devices lists this Mac as an admin device, and Pair iPhone or iPad… gets a code.
        let devices = try await store.pairedDevices()
        XCTAssertEqual(devices.count, 1)
        XCTAssertEqual(devices.first?.admin, true)
        XCTAssertEqual(devices.first?.current, true)
        let offer = try await store.newPairingCode()
        XCTAssertEqual(offer.code, "123456")
        store.stop()
    }

    func testAgentThatStartsAfterLaunchIsPairedWhenItRuns() async throws {
        let mac = try makeFakeMac()
        let pairer = LocalMacAutoPairer(configuration: mac.config, planloopd: mac.planloopd, environment: mac.environment)
        let store = unpairedStore()

        // At launch the agent isn't running yet: nothing to pair with.
        let atLaunch = await pairer.pairIfNeeded(store: store, localAgentRunning: mac.manager.status.state(for: .planloopd).isRunning)
        XCTAssertEqual(atLaunch, .skipped)
        XCTAssertFalse(store.isSetUp)

        // It finishes starting later; the app pairs on that change, not only at launch.
        await mac.manager.startAll()
        let running = mac.manager.status.state(for: .planloopd).isRunning
        XCTAssertTrue(running)
        pairer.noteLocalAgentRunning(running)
        let later = await pairer.pairIfNeeded(store: store, localAgentRunning: running)
        XCTAssertEqual(later, .paired)
        XCTAssertTrue(store.isSetUp)
        store.stop()
    }

    func testConnectToThisMacPairsEvenAfterTheyChoseDisconnect() async throws {
        let mac = try makeFakeMac()
        await mac.manager.startAll()
        let suite = "kip108-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let store = unpairedStore()
        store.localDisconnectMemory = LocalMacDisconnectMemory(defaults: defaults)
        store.localDisconnectMemory.setDisconnectedByUser(true)

        let pairer = LocalMacAutoPairer(configuration: mac.config, planloopd: mac.planloopd, environment: mac.environment)
        // By itself, Kip respects Disconnect...
        let auto = await pairer.pairIfNeeded(store: store, localAgentRunning: true)
        XCTAssertEqual(auto, .skipped)
        XCTAssertFalse(store.isSetUp)
        // ...and Connect to This Mac pairs with one click, no pairing link.
        let manual = await pairer.connectNow(store: store, localAgentRunning: true)
        XCTAssertEqual(manual, .paired)
        XCTAssertTrue(store.isSetUp)
        let devices = try await store.pairedDevices()
        XCTAssertEqual(devices.count, 1)
        store.stop()
    }

    func testConnectToThisMacTriesAgainAfterAFailedAttemptAndSaysWhy() async throws {
        let root = try makeTempDir()
        let fake = try makeFakePlanloopd(in: root)
        let pairer = LocalMacAutoPairer(
            configuration: makeConfig(root: root, port: 1),
            planloopd: fake.binary,
            environment: ["PATH": "/usr/bin:/bin"],
            httpAnswers: { _ in true }
        )
        let store = unpairedStore()
        let first = await pairer.pairIfNeeded(store: store, localAgentRunning: true)
        XCTAssertEqual(first, .failedAndCleanedUp)
        XCTAssertNotNil(pairer.lastProblem)
        let waiting = await pairer.pairIfNeeded(store: store, localAgentRunning: true)
        XCTAssertEqual(waiting, .waitingForAgentRestart)
        XCTAssertNotNil(pairer.lastProblem, "waiting keeps the reason from the attempt it waits on")

        // The person asks: one more attempt, still one device at most, still cleaned up.
        let manual = await pairer.connectNow(store: store, localAgentRunning: true)
        XCTAssertEqual(manual, .failedAndCleanedUp)
        XCTAssertEqual(addCount(fake.log), 2)
        XCTAssertEqual(try deviceCount(fake.devices), 0)
        guard case .couldNotFinish(let detail) = pairer.lastProblem else {
            return XCTFail("expected couldNotFinish, got \(String(describing: pairer.lastProblem))")
        }
        XCTAssertNotNil(detail, "the connection error is passed on")
    }

    func testConnectToThisMacSaysTheAgentIsntRunning() async throws {
        let root = try makeTempDir()
        let fake = try makeFakePlanloopd(in: root)
        let pairer = LocalMacAutoPairer(configuration: makeConfig(root: root, port: 1), planloopd: fake.binary, environment: [:], httpAnswers: { _ in false })
        let store = unpairedStore()
        let auto = await pairer.pairIfNeeded(store: store, localAgentRunning: false)
        XCTAssertEqual(auto, .skipped)
        let manual = await pairer.connectNow(store: store, localAgentRunning: false)
        XCTAssertEqual(manual, .localAgentNotRunning)
        XCTAssertEqual(pairer.lastProblem, .agentNotRunning)
        XCTAssertEqual(addCount(fake.log), 0)
    }

    func testConnectToThisMacNamesTheAddressWhenSomethingElseHoldsItAndTheAgentCantRun() async throws {
        // This Mac's agent couldn't start (its address is taken), yet something answers there.
        let root = try makeTempDir()
        let fake = try makeFakePlanloopd(in: root)
        let pairer = LocalMacAutoPairer(configuration: makeConfig(root: root, port: 7979), planloopd: fake.binary, environment: [:], httpAnswers: { _ in true })
        let store = unpairedStore()
        let manual = await pairer.connectNow(store: store, localAgentRunning: false)
        XCTAssertEqual(manual, .addressInUse)
        XCTAssertEqual(pairer.lastProblem, .addressTakenByAnotherAgent(URL(string: "http://127.0.0.1:7979")!))
        XCTAssertTrue(pairer.lastProblem?.message().contains("127.0.0.1:7979") == true)
        XCTAssertEqual(addCount(fake.log), 0, "nothing is minted while the agent isn't running")
        // By itself, Kip doesn't look: it waits for the agent to run.
        let auto = await pairer.pairIfNeeded(store: store, localAgentRunning: false)
        XCTAssertEqual(auto, .skipped)
    }

    func testConnectToThisMacWaitsForAnAttemptAlreadyUnderWay() async throws {
        let mac = try makeFakeMac()
        await mac.manager.startAll()
        let gate = Gate()
        let pairer = LocalMacAutoPairer(
            configuration: mac.config, planloopd: mac.planloopd, environment: mac.environment,
            httpAnswers: { url in
                await gate.wait()
                return await LocalMacPairing.localHTTPAnswers(url)
            }
        )
        let store = unpairedStore()
        let auto = Task { await pairer.pairIfNeeded(store: store, localAgentRunning: true) }
        try await Task.sleep(for: .milliseconds(200))
        let manual = Task { await pairer.connectNow(store: store, localAgentRunning: true) }
        try await Task.sleep(for: .milliseconds(200))
        await gate.open()
        let autoOutcome = await auto.value
        let manualOutcome = await manual.value
        XCTAssertEqual(autoOutcome, .paired)
        XCTAssertEqual(manualOutcome, .paired, "the click reports the pairing that was under way, not nothing")
        XCTAssertNil(pairer.lastProblem)
        let devices = try await store.pairedDevices()
        XCTAssertEqual(devices.count, 1, "no second device")
        store.stop()
    }

    /// Holds callers until opened.
    private actor Gate {
        private var isOpen = false
        private var waiters: [CheckedContinuation<Void, Never>] = []
        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiters.append($0) }
        }
        func open() {
            isOpen = true
            waiters.forEach { $0.resume() }
            waiters = []
        }
    }

    func testAnotherAgentOnTheSamePortIsNeitherRunningNorPairedWith() async throws {
        let root = try makeTempDir()
        let port = try freePort()
        // Something else (a test agent, say) holds the port and rejects every token.
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        other.arguments = ["python3", "-c", """
        import http.server
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(401)
                self.send_header("WWW-Authenticate", 'Bearer realm="planloop"')
                self.send_header("Content-Length", "0")
                self.end_headers()
            def log_message(self, *a): pass
        http.server.HTTPServer(("127.0.0.1", \(port)), H).serve_forever()
        """]
        other.standardOutput = FileHandle.nullDevice
        other.standardError = FileHandle.nullDevice
        try other.run()
        addTeardownBlock { other.terminate(); other.waitUntilExit() }
        let url = URL(string: "http://127.0.0.1:\(port)")!
        var up = false
        for _ in 0..<50 where !up {
            up = await LocalMacPairing.localHTTPAnswers(url, timeout: 1)
            if !up { try await Task.sleep(for: .milliseconds(100)) }
        }
        XCTAssertTrue(up, "the other agent should answer")

        // This Mac's own socket isn't there, so this Mac's agent doesn't count as running,
        // even though something on its port answers like an agent.
        let socket = URL(fileURLWithPath: "/tmp/kip108-missing-\(UUID().uuidString.prefix(8)).sock")
        let config = makeConfig(root: root, port: port, socket: socket)
        let probe = LiveDaemonHealthProbe(configuration: config)
        let healthy = await probe.isHealthy(.planloopd)
        XCTAssertFalse(healthy)

        // Asked to connect anyway, Kip mints a device, the other agent rejects it, the device is
        // removed again, and the reason names the address in use.
        let fake = try makeFakePlanloopd(in: root)
        let pairer = LocalMacAutoPairer(configuration: config, planloopd: fake.binary, environment: ["PATH": "/usr/bin:/bin"])
        let store = unpairedStore()
        let outcome = await pairer.connectNow(store: store, localAgentRunning: true)
        XCTAssertEqual(outcome, .failedAndCleanedUp)
        XCTAssertFalse(store.isSetUp)
        XCTAssertEqual(try deviceCount(fake.devices), 0)
        XCTAssertEqual(pairer.lastProblem, .addressTakenByAnotherAgent(url))
        XCTAssertTrue(pairer.lastProblem?.message().contains("127.0.0.1:\(port)") == true)
    }

    func testPairingProblemsNeverNameTheBuildingBlocks() {
        let problems: [LocalMacPairingProblem] = [
            .agentNotRunning, .agentNotAnswering, .addressTakenByAnotherAgent(URL(string: "http://127.0.0.1:7878")!),
            .notLoopback, .helpersMissing, .couldNotFinish(nil), .couldNotFinish("Kip can't reach your Mac."),
        ]
        for problem in problems {
            for elsewhere in [false, true] {
                let text = problem.message(agentStartedElsewhere: elsewhere)
                XCTAssertFalse(text.isEmpty)
                for word in ["planloop", "exeat", "musterbook", "daemon", "socket", "token"] {
                    XCTAssertFalse(text.lowercased().contains(word), "\(problem): \(text)")
                }
            }
        }
        XCTAssertNotEqual(
            LocalMacPairingProblem.agentNotAnswering.message(agentStartedElsewhere: true),
            LocalMacPairingProblem.agentNotAnswering.message(agentStartedElsewhere: false)
        )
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

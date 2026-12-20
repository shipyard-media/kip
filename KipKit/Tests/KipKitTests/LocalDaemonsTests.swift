import Foundation
import XCTest
@testable import KipKit

final class LocalDaemonsTests: XCTestCase {

    // MARK: - Cross-platform status model tests

    func testStartupAndShutdownOrder() {
        XCTAssertEqual(DaemonKind.allCases, [.exeat, .musterbook, .planloopd])
        XCTAssertEqual(DaemonKind.shutdownOrder, [.planloopd, .musterbook, .exeat])
    }

    func testPlainEnglishStatusSummary() {
        XCTAssertEqual(LocalServicesStatus.stopped.headline, "Off")
        XCTAssertTrue(LocalServicesStatus.stopped.isAllStopped)
        XCTAssertFalse(LocalServicesStatus.stopped.isHealthy)

        XCTAssertEqual(LocalServicesStatus.allRunning.headline, "Running")
        XCTAssertTrue(LocalServicesStatus.allRunning.isHealthy)
        XCTAssertFalse(LocalServicesStatus.allRunning.hasProblem)

        let allExternal = LocalServicesStatus(states: [
            .exeat: .running(ownership: .external),
            .musterbook: .running(ownership: .external),
            .planloopd: .running(ownership: .external),
        ])
        XCTAssertTrue(allExternal.isHealthy)
        XCTAssertEqual(allExternal.headline, "Running")
        XCTAssertTrue(allExternal.detail.contains("already running"))

        let starting = LocalServicesStatus(states: [
            .exeat: .running(ownership: .managed),
            .musterbook: .starting,
            .planloopd: .stopped,
        ])
        XCTAssertEqual(starting.headline, "Starting\u{2026}")
        XCTAssertTrue(starting.isBusy)

        let restarting = LocalServicesStatus(states: [
            .exeat: .running(ownership: .managed),
            .musterbook: .running(ownership: .managed),
            .planloopd: .restarting(attempt: 2),
        ])
        XCTAssertEqual(restarting.headline, "Starting\u{2026}")
        XCTAssertTrue(restarting.detail.contains("Restarting agent"))

        let missing = LocalServicesStatus(states: [
            .exeat: .unavailable("exeat was not found on this Mac."),
            .musterbook: .running(ownership: .managed),
            .planloopd: .running(ownership: .managed),
        ])
        XCTAssertEqual(missing.headline, "Needs attention")
        XCTAssertTrue(missing.hasProblem)
        XCTAssertTrue(missing.detail.contains("Sandbox"))
    }

#if os(macOS)

    // MARK: - Test doubles

    private final class FakeHandle: DaemonProcessHandle, @unchecked Sendable {
        let kind: DaemonKind
        let processIdentifier: Int32
        private let lock = NSLock()
        private var _isRunning = true
        private var _terminated = false
        private var _forceKilled = false
        private let onTerminate: @Sendable (Int32) -> Void
        private let onStopRecord: @Sendable (DaemonKind) -> Void
        var ignoreSIGTERM = false

        init(
            kind: DaemonKind,
            pid: Int32,
            onTerminate: @escaping @Sendable (Int32) -> Void,
            onStopRecord: @escaping @Sendable (DaemonKind) -> Void
        ) {
            self.kind = kind
            self.processIdentifier = pid
            self.onTerminate = onTerminate
            self.onStopRecord = onStopRecord
        }

        var isRunning: Bool {
            lock.withLock { _isRunning }
        }

        var wasTerminated: Bool {
            lock.withLock { _terminated }
        }

        var wasForceKilled: Bool {
            lock.withLock { _forceKilled }
        }

        func terminate() {
            let shouldNotify: Bool = lock.withLock {
                _terminated = true
                if !ignoreSIGTERM && _isRunning {
                    _isRunning = false
                    return true
                }
                return false
            }
            onStopRecord(kind)
            if shouldNotify {
                onTerminate(0)
            }
        }

        func forceKill() {
            let shouldNotify: Bool = lock.withLock {
                _forceKilled = true
                if _isRunning {
                    _isRunning = false
                    return true
                }
                return false
            }
            if shouldNotify {
                onTerminate(9)
            }
        }

        func simulateCrash(exitStatus: Int32 = 1) {
            let shouldNotify: Bool = lock.withLock {
                guard _isRunning else { return false }
                _isRunning = false
                return true
            }
            if shouldNotify {
                onTerminate(exitStatus)
            }
        }
    }

    private final class FakeHealthProbe: DaemonHealthProbing, @unchecked Sendable {
        private let lock = NSLock()
        private var healthyKinds: Set<DaemonKind> = []

        func setHealthy(_ kind: DaemonKind, _ value: Bool) {
            lock.withLock {
                if value { healthyKinds.insert(kind) } else { healthyKinds.remove(kind) }
            }
        }

        func isHealthy(_ kind: DaemonKind) async -> Bool {
            lock.withLock { healthyKinds.contains(kind) }
        }
    }

    private final class FakeLauncher: DaemonProcessLaunching, @unchecked Sendable {
        struct LaunchRecord: Sendable {
            let kind: DaemonKind
            let executable: URL
            let arguments: [String]
            let environment: [String: String]
        }

        private let lock = NSLock()
        private var nextPID: Int32 = 40_000
        private(set) var preflights: [(URL, [String])] = []
        private(set) var launches: [LaunchRecord] = []
        private(set) var stopOrder: [DaemonKind] = []
        private(set) var handlesByKind: [DaemonKind: [FakeHandle]] = [:]
        var markHealthyOnLaunch = true
        var neverHealthyKinds: Set<DaemonKind> = []
        weak var healthProbe: FakeHealthProbe?

        func runPreflight(executable: URL, arguments: [String], environment: [String: String]) async throws {
            lock.withLock { preflights.append((executable, arguments)) }
        }

        func launch(
            kind: DaemonKind,
            executable: URL,
            arguments: [String],
            environment: [String: String],
            logFile: URL,
            onTerminate: @escaping @Sendable (Int32) -> Void
        ) throws -> any DaemonProcessHandle {
            let pid: Int32 = lock.withLock {
                defer { nextPID += 1 }
                return nextPID
            }
            let handle = FakeHandle(kind: kind, pid: pid, onTerminate: onTerminate) { [weak self] stoppedKind in
                self?.lock.withLock { self?.stopOrder.append(stoppedKind) }
            }
            lock.withLock {
                launches.append(LaunchRecord(kind: kind, executable: executable, arguments: arguments, environment: environment))
                handlesByKind[kind, default: []].append(handle)
            }
            if markHealthyOnLaunch && !neverHealthyKinds.contains(kind) {
                healthProbe?.setHealthy(kind, true)
            }
            return handle
        }

        func launchOrder() -> [DaemonKind] {
            lock.withLock { launches.map(\.kind) }
        }

        func latestHandle(for kind: DaemonKind) -> FakeHandle? {
            lock.withLock { handlesByKind[kind]?.last }
        }

        func launchCount(for kind: DaemonKind) -> Int {
            lock.withLock { handlesByKind[kind]?.count ?? 0 }
        }
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kip-daemons-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeExecutable(at url: URL, contents: String = "#!/bin/sh\nexit 0\n") throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    private func makeTestConfig(root: URL) -> DaemonConfiguration {
        DaemonConfiguration(
            exeatStateDir: root.appendingPathComponent("exeat", isDirectory: true),
            exeatHealthURL: nil,
            musterbookHome: root.appendingPathComponent("Musterbook", isDirectory: true),
            planloopListen: "127.0.0.1:0",
            planloopHealthURL: URL(string: "http://127.0.0.1:1/v1/health")!,
            planloopSocket: nil,
            runtimeDir: root.appendingPathComponent("run", isDirectory: true),
            healthTimeout: .milliseconds(250),
            healthPollInterval: .milliseconds(15),
            processSettleDelay: .milliseconds(15),
            gracefulShutdownTimeout: .milliseconds(150),
            maxRestartAttempts: 3,
            restartBackoffBase: .milliseconds(20),
            maxRestartBackoff: .milliseconds(80)
        )
    }

    // MARK: - Binary discovery tests

    func testBinaryLocatorPrefersBundledHelpersOverExternalPaths() throws {
        let root = try makeTempDir()
        let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
        let helpersDir = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        let localBin = root.appendingPathComponent("home/.local/bin", isDirectory: true)

        let bundledExeat = helpersDir.appendingPathComponent("exeat")
        let userExeat = localBin.appendingPathComponent("exeat")
        let userMusterbook = localBin.appendingPathComponent("musterbook")
        try makeExecutable(at: bundledExeat)
        try makeExecutable(at: userExeat)
        try makeExecutable(at: userMusterbook)

        // Non-executable file should be skipped.
        let nonExecPlanloop = helpersDir.appendingPathComponent("planloopd")
        try "not executable".write(to: nonExecPlanloop, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: nonExecPlanloop.path)

        let locator = DaemonBinaryLocator(
            bundleURL: bundle,
            homeDirectory: root.appendingPathComponent("home", isDirectory: true),
            environment: ["PATH": ""]
        )

        XCTAssertEqual(locator.locate(.exeat)?.standardizedFileURL, bundledExeat.standardizedFileURL)
        XCTAssertEqual(locator.locate(.musterbook)?.standardizedFileURL, userMusterbook.standardizedFileURL)
        XCTAssertNil(locator.locate(.planloopd))
    }

    func testBinaryLocatorRespectsEnvOverride() throws {
        let root = try makeTempDir()
        let custom = root.appendingPathComponent("custom-planloopd")
        try makeExecutable(at: custom)

        let locator = DaemonBinaryLocator(
            bundleURL: nil,
            homeDirectory: root,
            environment: ["KIP_PLANLOOPD_BIN": custom.path]
        )
        XCTAssertEqual(locator.locate(.planloopd)?.standardizedFileURL, custom.standardizedFileURL)
    }

    func testStandardConfigurationUsesStandalonePathsWithNoShipyardBranding() {
        let home = URL(fileURLWithPath: "/Users/example", isDirectory: true)
        let cfg = DaemonConfiguration.standard(homeDirectory: home, environment: [:])
        XCTAssertEqual(cfg.exeatStateDir.path, "/Users/example/.exeat")
        XCTAssertEqual(cfg.musterbookHome.path, "/Users/example/Musterbook")
        XCTAssertEqual(cfg.planloopListen, "127.0.0.1:7878")
        XCTAssertEqual(cfg.runtimeDir.path, "/Users/example/Library/Application Support/Kip/run")
        for path in [cfg.exeatStateDir.path, cfg.musterbookHome.path, cfg.runtimeDir.path, cfg.planloopSocket?.path ?? ""] {
            XCTAssertFalse(path.lowercased().contains("shipyard"), "Path must not contain Shipyard branding: \(path)")
        }
    }

    func testExponentialBackoffCapsAtMax() throws {
        let root = try makeTempDir()
        let cfg = makeTestConfig(root: root)
        XCTAssertEqual(cfg.restartDelay(forAttempt: 1), .milliseconds(20))
        XCTAssertEqual(cfg.restartDelay(forAttempt: 2), .milliseconds(40))
        XCTAssertEqual(cfg.restartDelay(forAttempt: 3), .milliseconds(80))
        XCTAssertEqual(cfg.restartDelay(forAttempt: 4), .milliseconds(80))
    }

    // MARK: - Supervisor lifecycle tests

    @MainActor
    func testStartAllStartsInDependencyOrderAndStopsInReverseOrder() async throws {
        let root = try makeTempDir()
        let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        for kind in DaemonKind.allCases {
            try makeExecutable(at: helpers.appendingPathComponent(kind.binaryName))
        }

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe

        let manager = LocalDaemonManager(
            configuration: makeTestConfig(root: root),
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": "/usr/bin"]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()

        XCTAssertEqual(launcher.launchOrder(), [.exeat, .musterbook, .planloopd])
        XCTAssertEqual(launcher.preflights.count, 1)
        XCTAssertEqual(launcher.preflights[0].1.last, "init")
        XCTAssertTrue(manager.status.isHealthy)
        XCTAssertEqual(manager.status.headline, "Running")

        // planloopd PATH must include the helpers directory so it finds bundled exeat & musterbook.
        let planloopLaunch = try XCTUnwrap(launcher.launches.first { $0.kind == .planloopd })
        XCTAssertTrue(planloopLaunch.environment["PATH"]?.hasPrefix(helpers.standardizedFileURL.path) == true)

        await manager.stopAll()
        XCTAssertEqual(launcher.stopOrder, [.planloopd, .musterbook, .exeat])
        XCTAssertTrue(manager.status.isAllStopped)
    }

    @MainActor
    func testAlreadyRunningDaemonsAreAdoptedWithoutSpawningDuplicatesOrStoppingOnQuit() async throws {
        let root = try makeTempDir()
        let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        for kind in DaemonKind.allCases {
            try makeExecutable(at: helpers.appendingPathComponent(kind.binaryName))
        }

        let probe = FakeHealthProbe()
        probe.setHealthy(.exeat, true)
        probe.setHealthy(.planloopd, true)

        let launcher = FakeLauncher()
        launcher.healthProbe = probe

        let manager = LocalDaemonManager(
            configuration: makeTestConfig(root: root),
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()

        // Only musterbook should have been launched; exeat and planloopd were already running.
        XCTAssertEqual(launcher.launchOrder(), [.musterbook])
        XCTAssertEqual(manager.states[.exeat], .running(ownership: .external))
        XCTAssertEqual(manager.states[.musterbook], .running(ownership: .managed))
        XCTAssertEqual(manager.states[.planloopd], .running(ownership: .external))
        XCTAssertTrue(manager.status.isHealthy)

        // Stopping must only stop Kip-managed musterbook and leave external daemons untouched.
        await manager.stopAll()
        XCTAssertEqual(launcher.stopOrder, [.musterbook])
        XCTAssertEqual(manager.states[.exeat], .running(ownership: .external))
        XCTAssertEqual(manager.states[.musterbook], .stopped)
        XCTAssertEqual(manager.states[.planloopd], .running(ownership: .external))
    }

    @MainActor
    func testHealthCheckTimeoutStopsProcessAndMarksFailed() async throws {
        let root = try makeTempDir()
        let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        for kind in DaemonKind.allCases {
            try makeExecutable(at: helpers.appendingPathComponent(kind.binaryName))
        }

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe
        launcher.neverHealthyKinds = [.planloopd]

        let manager = LocalDaemonManager(
            configuration: makeTestConfig(root: root),
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()

        XCTAssertEqual(manager.states[.exeat], .running(ownership: .managed))
        XCTAssertEqual(manager.states[.musterbook], .running(ownership: .managed))
        if case .failed(let reason) = manager.states[.planloopd] {
            XCTAssertTrue(reason.contains("Did not respond"))
        } else {
            XCTFail("Expected planloopd to fail on health timeout, got \(String(describing: manager.states[.planloopd]))")
        }
        XCTAssertTrue(launcher.latestHandle(for: .planloopd)?.wasTerminated == true)
        XCTAssertEqual(manager.status.headline, "Needs attention")

        await manager.stopAll()
    }

    @MainActor
    func testCrashTriggersAutomaticRestartAndRecovers() async throws {
        let root = try makeTempDir()
        let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        for kind in DaemonKind.allCases {
            try makeExecutable(at: helpers.appendingPathComponent(kind.binaryName))
        }

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe

        let manager = LocalDaemonManager(
            configuration: makeTestConfig(root: root),
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()
        XCTAssertEqual(launcher.launchCount(for: .planloopd), 1)

        // Simulate unexpected crash of planloopd.
        probe.setHealthy(.planloopd, false)
        launcher.latestHandle(for: .planloopd)?.simulateCrash(exitStatus: 1)

        // Wait for automatic restart to complete.
        let deadline = ContinuousClock().now.advanced(by: .seconds(2))
        while ContinuousClock().now < deadline {
            if launcher.launchCount(for: .planloopd) >= 2 && manager.states[.planloopd] == .running(ownership: .managed) {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertEqual(launcher.launchCount(for: .planloopd), 2)
        XCTAssertEqual(manager.states[.planloopd], .running(ownership: .managed))

        await manager.stopAll()
    }

    @MainActor
    func testRepeatedCrashesStopAfterMaxAttempts() async throws {
        let root = try makeTempDir()
        let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        for kind in DaemonKind.allCases {
            try makeExecutable(at: helpers.appendingPathComponent(kind.binaryName))
        }

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe

        let cfg = DaemonConfiguration(
            exeatStateDir: root.appendingPathComponent("exeat", isDirectory: true),
            exeatHealthURL: nil,
            musterbookHome: root.appendingPathComponent("Musterbook", isDirectory: true),
            planloopListen: "127.0.0.1:0",
            planloopHealthURL: URL(string: "http://127.0.0.1:1/v1/health")!,
            planloopSocket: nil,
            runtimeDir: root.appendingPathComponent("run", isDirectory: true),
            healthTimeout: .seconds(2),
            healthPollInterval: .milliseconds(10),
            processSettleDelay: .milliseconds(10),
            gracefulShutdownTimeout: .milliseconds(100),
            maxRestartAttempts: 2,
            restartBackoffBase: .milliseconds(10),
            maxRestartBackoff: .milliseconds(20)
        )

        let manager = LocalDaemonManager(
            configuration: cfg,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()
        // Crash immediately on every subsequent launch (simulating a crash loop).
        launcher.markHealthyOnLaunch = false
        probe.setHealthy(.exeat, false)

        for expectedLaunches in 2...3 {
            launcher.latestHandle(for: .exeat)?.simulateCrash(exitStatus: 2)
            let deadline = ContinuousClock().now.advanced(by: .seconds(2))
            while ContinuousClock().now < deadline && launcher.launchCount(for: .exeat) < expectedLaunches {
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        // Wait a beat for the third handle to register, then crash it to exceed maxRestartAttempts (2).
        try await Task.sleep(for: .milliseconds(5))
        launcher.latestHandle(for: .exeat)?.simulateCrash(exitStatus: 2)
        let deadline = ContinuousClock().now.advanced(by: .seconds(1))
        while ContinuousClock().now < deadline {
            if case .failed = manager.states[.exeat] { break }
            try await Task.sleep(for: .milliseconds(15))
        }

        if case .failed(let reason) = manager.states[.exeat] {
            XCTAssertTrue(reason.contains("2 restarts"))
        } else {
            XCTFail("Expected exeat to enter failed state after exceeding max restarts, got \(String(describing: manager.states[.exeat]))")
        }

        await manager.stopAll()
    }

    // MARK: - Isolated real-process end-to-end test (ephemeral port & temp dir)

    @MainActor
    func testRealProcessLaunchHealthCheckAndGracefulShutdownInIsolatedTempDir() async throws {
        let shortID = String(UUID().uuidString.prefix(8))
        let root = URL(fileURLWithPath: "/tmp/kip-dt-\(shortID)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        let exeatState = root.appendingPathComponent("exeat", isDirectory: true)
        let runtimeDir = root.appendingPathComponent("run", isDirectory: true)
        try FileManager.default.createDirectory(at: exeatState, withIntermediateDirectories: true)

        // Pick a free ephemeral localhost port for the mock planloopd HTTP /v1/health server.
        let port = try findFreeLoopbackPort()

        // Mock exeat: serves HTTP 200 on Unix domain socket exeat.sock for /v1/health.
        let exeatScript = #"""
        #!/usr/bin/env python3
        import os, signal, socket, sys
        sock_path = os.path.join(os.environ["EXEAT_STATE_DIR"], "exeat.sock")
        if os.path.exists(sock_path):
            os.unlink(sock_path)
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.bind(sock_path)
        s.listen(5)
        def stop(_sig, _frame):
            try: s.close()
            except Exception: pass
            try: os.unlink(sock_path)
            except Exception: pass
            sys.exit(0)
        signal.signal(signal.SIGTERM, stop)
        while True:
            conn, _ = s.accept()
            _ = conn.recv(1024)
            conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 11\r\n\r\n{\"ok\":true}")
            conn.close()
        """#
        try makeExecutable(at: helpers.appendingPathComponent("exeat"), contents: exeatScript)

        // Mock musterbook: handles `init` and sleeps on `watch` until SIGTERM.
        let musterbookScript = """
        #!/bin/sh
        for arg in "$@"; do
          if [ "$arg" = "init" ]; then exit 0; fi
        done
        trap "exit 0" TERM INT
        while true; do sleep 1; done
        """
        try makeExecutable(at: helpers.appendingPathComponent("musterbook"), contents: musterbookScript)

        // Mock planloopd: serves HTTP 200 on 127.0.0.1:<port>/v1/health until SIGTERM.
        let planloopScript = #"""
        #!/usr/bin/env python3
        import http.server, os, signal, sys
        host, port_s = os.environ["PLANLOOP_LISTEN"].split(":")
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b"{\"ok\":true}")
            def log_message(self, *args): pass
        srv = http.server.HTTPServer((host, int(port_s)), H)
        signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
        srv.serve_forever()
        """#
        try makeExecutable(at: helpers.appendingPathComponent("planloopd"), contents: planloopScript)

        let config = DaemonConfiguration(
            exeatStateDir: exeatState,
            exeatHealthURL: nil,
            musterbookHome: root.appendingPathComponent("Musterbook", isDirectory: true),
            planloopListen: "127.0.0.1:\(port)",
            planloopHealthURL: URL(string: "http://127.0.0.1:\(port)/v1/health")!,
            planloopSocket: nil,
            runtimeDir: runtimeDir,
            healthTimeout: .seconds(5),
            healthPollInterval: .milliseconds(50),
            processSettleDelay: .milliseconds(80),
            gracefulShutdownTimeout: .seconds(2)
        )

        let manager = LocalDaemonManager(
            configuration: config,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": "/usr/bin:/bin"]),
            healthProbe: LiveDaemonHealthProbe(configuration: config),
            launcher: LiveDaemonProcessLauncher()
        )

        await manager.startAll()
        if !manager.status.isHealthy {
            for kind in DaemonKind.allCases {
                let log = (try? String(contentsOf: config.logFileURL(for: kind), encoding: .utf8)) ?? "<no log>"
                print("LOG [\(kind.rawValue)]: \(log)")
            }
        }
        XCTAssertTrue(manager.status.isHealthy, "Expected all three isolated mock daemons healthy, got: \(manager.states)")
        XCTAssertEqual(manager.states[.exeat], .running(ownership: .managed))
        XCTAssertEqual(manager.states[.musterbook], .running(ownership: .managed))
        XCTAssertEqual(manager.states[.planloopd], .running(ownership: .managed))

        // PID files should exist for all three.
        for kind in DaemonKind.allCases {
            XCTAssertTrue(LiveDaemonHealthProbe.isPIDFileAlive(config.pidFileURL(for: kind)))
        }

        await manager.stopAll()
        XCTAssertTrue(manager.status.isAllStopped)
        for kind in DaemonKind.allCases {
            XCTAssertFalse(FileManager.default.fileExists(atPath: config.pidFileURL(for: kind).path))
        }
    }

    private func findFreeLoopbackPort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw NSError(domain: "Test", code: 1) }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { throw NSError(domain: "Test", code: 2) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        return UInt16(bigEndian: addr.sin_port)
    }
#endif
}

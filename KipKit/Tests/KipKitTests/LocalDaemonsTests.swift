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
        private var _exitCode: Int32? = nil
        private var _terminated = false
        private var _forceKilled = false
        private let onTerminate: @Sendable (Int32) -> Void
        private let onStopRecord: @Sendable (DaemonKind) -> Void
        var ignoreSIGTERM = false
        var deferTerminateCallback = false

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

        var isRunning: Bool { lock.withLock { _isRunning } }
        var exitCode: Int32? { lock.withLock { _exitCode } }
        var wasTerminated: Bool { lock.withLock { _terminated } }
        var wasForceKilled: Bool { lock.withLock { _forceKilled } }

        func terminate() {
            let shouldNotify: Bool = lock.withLock {
                _terminated = true
                if !ignoreSIGTERM && _isRunning {
                    _isRunning = false
                    _exitCode = 0
                    return !deferTerminateCallback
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
                    _exitCode = 9
                    return !deferTerminateCallback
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
                _exitCode = exitStatus
                return true
            }
            if shouldNotify {
                onTerminate(exitStatus)
            }
        }

        func fireLateTerminationCallback(exitStatus: Int32 = 15) {
            onTerminate(exitStatus)
        }
    }

    private final class FakeHealthProbe: DaemonHealthProbing, @unchecked Sendable {
        private let lock = NSLock()
        private var healthyKinds: Set<DaemonKind> = []
        var onProbe: (@Sendable (DaemonKind) async -> Bool?)? = nil

        func setHealthy(_ kind: DaemonKind, _ value: Bool) {
            lock.withLock {
                if value { healthyKinds.insert(kind) } else { healthyKinds.remove(kind) }
            }
        }

        func isHealthy(_ kind: DaemonKind) async -> Bool {
            if let onProbe, let override = await onProbe(kind) {
                return override
            }
            return lock.withLock { healthyKinds.contains(kind) }
        }
    }

    private final class FakeProcessInspector: DaemonProcessInspecting, @unchecked Sendable {
        private let lock = NSLock()
        private var pidCommands: [Int32: String] = [:]
        private var extraCommands: [String] = []

        func setProcess(pid: Int32, command: String) {
            lock.withLock { pidCommands[pid] = command }
        }

        func setExtraCommands(_ commands: [String]) {
            lock.withLock { extraCommands = commands }
        }

        func isProcessMatching(pid: Int32, expectedCommandTokens: [String]) async -> Bool {
            let cmd = lock.withLock { pidCommands[pid] }
            guard let cmd else { return false }
            return LiveDaemonProcessInspector.commandLine(cmd, matches: expectedCommandTokens)
        }

        func hasRunningProcess(matchingCommandTokens: [String]) async -> Bool {
            let all: [String] = lock.withLock { Array(pidCommands.values) + extraCommands }
            return all.contains { LiveDaemonProcessInspector.commandLine($0, matches: matchingCommandTokens) }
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
        var deferTerminateCallback = false
        var onPreflightHook: (@Sendable () async -> Void)? = nil
        var onLaunchHook: (@Sendable (DaemonKind, FakeHandle, Int) -> Void)? = nil
        weak var healthProbe: FakeHealthProbe?

        func runPreflight(executable: URL, arguments: [String], environment: [String: String], timeout: Duration) async throws {
            lock.withLock { preflights.append((executable, arguments)) }
            if let hook = onPreflightHook {
                await hook()
            }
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
            handle.deferTerminateCallback = deferTerminateCallback
            let count: Int = lock.withLock {
                launches.append(LaunchRecord(kind: kind, executable: executable, arguments: arguments, environment: environment))
                handlesByKind[kind, default: []].append(handle)
                return handlesByKind[kind]?.count ?? 1
            }
            if markHealthyOnLaunch && !neverHealthyKinds.contains(kind) {
                healthProbe?.setHealthy(kind, true)
            }
            onLaunchHook?(kind, handle, count)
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

    private func makeBundledHelpers(in root: URL) throws -> URL {
        let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        for kind in DaemonKind.allCases {
            try makeExecutable(at: helpers.appendingPathComponent(kind.binaryName))
        }
        return bundle
    }

    private func makeTestConfig(root: URL) -> DaemonConfiguration {
        DaemonConfiguration(
            exeatStateDir: root.appendingPathComponent("exeat", isDirectory: true),
            exeatHealthURL: nil,
            musterbookHome: root.appendingPathComponent("Musterbook", isDirectory: true),
            planloopHome: root.appendingPathComponent("Planloop", isDirectory: true),
            planloopListen: "127.0.0.1:0",
            planloopHealthURL: URL(string: "http://127.0.0.1:1/v1/health")!,
            planloopSocket: nil,
            runtimeDir: root.appendingPathComponent("run", isDirectory: true),
            healthTimeout: .milliseconds(300),
            healthPollInterval: .milliseconds(15),
            processSettleDelay: .milliseconds(15),
            preflightTimeout: .seconds(2),
            gracefulShutdownTimeout: .milliseconds(150),
            maxRestartAttempts: 3,
            restartBackoffBase: .milliseconds(20),
            maxRestartBackoff: .milliseconds(80),
            stabilityWindow: .seconds(10)
        )
    }

    // MARK: - Binary discovery & configuration tests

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
        XCTAssertEqual(cfg.planloopSocket?.path, "/Users/example/Library/Application Support/Planloop/planloop.sock")
        XCTAssertEqual(cfg.runtimeDir.path, "/Users/example/Library/Application Support/Kip/run")
        for path in [cfg.exeatStateDir.path, cfg.musterbookHome.path, cfg.runtimeDir.path, cfg.planloopSocket?.path ?? ""] {
            XCTAssertFalse(path.lowercased().contains("shipyard"), "Path must not contain Shipyard branding: \(path)")
        }
    }

    func testMacOSEntitlementsDisableAppSandboxForLocalDaemons() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KipKitTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // KipKit
            .deletingLastPathComponent() // repo root
        let entitlementsURL = repoRoot.appendingPathComponent("Kip/Resources/Kip.entitlements")
        let data = try Data(contentsOf: entitlementsURL)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        XCTAssertEqual(plist?["com.apple.security.app-sandbox"] as? Bool, false,
                       "macOS entitlements must disable app-sandbox so Kip can launch and talk to local helpers outside a container")
    }

    func testExponentialBackoffCapsAtMax() throws {
        let root = try makeTempDir()
        let cfg = makeTestConfig(root: root)
        XCTAssertEqual(cfg.restartDelay(forAttempt: 1), .milliseconds(20))
        XCTAssertEqual(cfg.restartDelay(forAttempt: 2), .milliseconds(40))
        XCTAssertEqual(cfg.restartDelay(forAttempt: 3), .milliseconds(80))
        XCTAssertEqual(cfg.restartDelay(forAttempt: 4), .milliseconds(80))
    }

    // MARK: - External musterbook & stale PID tests

    func testExternalMusterbookWatchDetectedWithoutPIDFileAndStalePIDRejected() async throws {
        let root = try makeTempDir()
        let cfg = makeTestConfig(root: root)
        try FileManager.default.createDirectory(at: cfg.runtimeDir, withIntermediateDirectories: true)

        let inspector = FakeProcessInspector()
        let probe = LiveDaemonHealthProbe(configuration: cfg, processInspector: inspector)

        // 1. Stale PID file belonging to a completely unrelated process must be rejected.
        try "12345\n".write(to: cfg.pidFileURL(for: .musterbook), atomically: true, encoding: .utf8)
        inspector.setProcess(pid: 12345, command: "/usr/bin/sleep 3600")
        let staleResult = await probe.isHealthy(.musterbook)
        XCTAssertFalse(staleResult, "A reused PID belonging to another process must not false-positive as musterbook")

        // 2. Externally started musterbook watch with NO PID file in Kip/run must be detected.
        try? FileManager.default.removeItem(at: cfg.pidFileURL(for: .musterbook))
        inspector.setExtraCommands(["/opt/homebrew/bin/musterbook watch --root /Users/example/Musterbook"])
        let externalResult = await probe.isHealthy(.musterbook)
        XCTAssertTrue(externalResult, "An externally started musterbook watch must be detected even without a Kip PID file")
    }

    // MARK: - Supervisor lifecycle & concurrency race tests

    @MainActor
    func testStartAllStartsInDependencyOrderAndStopsInReverseOrder() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)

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

        let planloopLaunch = try XCTUnwrap(launcher.launches.first { $0.kind == .planloopd })
        XCTAssertTrue(planloopLaunch.environment["PATH"]?.hasPrefix(helpers.standardizedFileURL.path) == true)

        await manager.stopAll()
        XCTAssertEqual(launcher.stopOrder, [.planloopd, .musterbook, .exeat])
        XCTAssertTrue(manager.status.isAllStopped)
    }

    @MainActor
    func testAlreadyRunningDaemonsAreAdoptedWithoutSpawningDuplicatesOrStoppingOnQuit() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)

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

        XCTAssertEqual(launcher.launchOrder(), [.musterbook])
        XCTAssertEqual(manager.states[.exeat], .running(ownership: .external))
        XCTAssertEqual(manager.states[.musterbook], .running(ownership: .managed))
        XCTAssertEqual(manager.states[.planloopd], .running(ownership: .external))
        XCTAssertTrue(manager.status.isHealthy)

        await manager.stopAll()
        XCTAssertEqual(launcher.stopOrder, [.musterbook])
        XCTAssertEqual(manager.states[.exeat], .running(ownership: .external))
        XCTAssertEqual(manager.states[.musterbook], .stopped)
        XCTAssertEqual(manager.states[.planloopd], .running(ownership: .external))
    }

    @MainActor
    func testHealthCheckTimeoutStopsProcessAndMarksFailed() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)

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
    func testBackoffRestartCompletesWithoutSelfCancelling() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe

        // On restart of planloopd, require two polls with a real Task.sleep and assert the task is NOT cancelled.
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var restartPolls = 0
            var sawCancellation = false
            var inRestartPhase = false
            func recordPoll() -> Int { lock.withLock { restartPolls += 1; return restartPolls } }
            func markCancelled() { lock.withLock { sawCancellation = true } }
            func enableRestartPhase() { lock.withLock { inRestartPhase = true } }
            func isRestartPhase() -> Bool { lock.withLock { inRestartPhase } }
        }
        let counter = Counter()
        probe.onProbe = { kind in
            guard kind == .planloopd, counter.isRestartPhase() else { return nil }
            if Task.isCancelled { counter.markCancelled() }
            let poll = counter.recordPoll()
            // Poll 1 is the pre-launch external check (false); poll 2 is first waitForHealth check (false); poll 3 succeeds.
            if poll <= 2 { return false }
            return !Task.isCancelled
        }

        let manager = LocalDaemonManager(
            configuration: makeTestConfig(root: root),
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()
        XCTAssertEqual(launcher.launchCount(for: .planloopd), 1)

        counter.enableRestartPhase()
        probe.setHealthy(.planloopd, false)
        launcher.latestHandle(for: .planloopd)?.simulateCrash(exitStatus: 1)

        let deadline = ContinuousClock().now.advanced(by: .seconds(2))
        while ContinuousClock().now < deadline {
            if launcher.launchCount(for: .planloopd) >= 2 && manager.states[.planloopd] == .running(ownership: .managed) {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertFalse(counter.sawCancellation, "Restart task must not cancel itself while calling startDaemon")
        XCTAssertEqual(launcher.launchCount(for: .planloopd), 2)
        XCTAssertEqual(manager.states[.planloopd], .running(ownership: .managed))

        await manager.stopAll()
    }

    @MainActor
    func testLateTerminationFromSupersededLaunchDoesNotDisturbNewerLaunch() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe
        launcher.deferTerminateCallback = true

        let manager = LocalDaemonManager(
            configuration: makeTestConfig(root: root),
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()
        let firstHandle = try XCTUnwrap(launcher.latestHandle(for: .planloopd))

        // Restart brings up a brand new planloopd handle (launch #2).
        await manager.stopAll()
        probe.setHealthy(.planloopd, false)
        await manager.startAll()
        XCTAssertEqual(launcher.launchCount(for: .planloopd), 2)
        XCTAssertEqual(manager.states[.planloopd], .running(ownership: .managed))

        // Now deliver a stale, late termination callback from launch #1.
        firstHandle.fireLateTerminationCallback(exitStatus: 15)
        try await Task.sleep(for: .milliseconds(50))

        // Launch #2 must remain untouched and no launch #3 should be spawned.
        XCTAssertEqual(launcher.launchCount(for: .planloopd), 2)
        XCTAssertEqual(manager.states[.planloopd], .running(ownership: .managed))

        await manager.stopAll()
    }

    @MainActor
    func testCrashDuringStartupBeforeHealthSucceedsTriggersRestart() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe
        launcher.markHealthyOnLaunch = false

        // First launch of exeat crashes immediately before health; second launch succeeds.
        launcher.onLaunchHook = { kind, handle, count in
            if kind == .exeat && count == 1 {
                handle.simulateCrash(exitStatus: 1)
            } else {
                probe.setHealthy(kind, true)
            }
        }

        let manager = LocalDaemonManager(
            configuration: makeTestConfig(root: root),
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()

        let deadline = ContinuousClock().now.advanced(by: .seconds(2))
        while ContinuousClock().now < deadline {
            if launcher.launchCount(for: .exeat) >= 2 && manager.states[.exeat] == .running(ownership: .managed) {
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertEqual(launcher.launchCount(for: .exeat), 2)
        XCTAssertEqual(manager.states[.exeat], .running(ownership: .managed))

        await manager.stopAll()
    }

    @MainActor
    func testStopAllRacingInFlightStartAllNeverSpawnsOrLeavesRunningProcess() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe

        // Pause inside musterbook preflight so stopAll() runs while startAll() is suspended.
        let preflightEntered = expectation(description: "entered musterbook preflight")
        launcher.onPreflightHook = {
            preflightEntered.fulfill()
            try? await Task.sleep(for: .milliseconds(150))
        }

        let manager = LocalDaemonManager(
            configuration: makeTestConfig(root: root),
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        let startTask = Task { await manager.startAll() }
        await fulfillment(of: [preflightEntered], timeout: 2.0)

        await manager.stopAll()
        await startTask.value

        // musterbook and planloopd must NEVER have been spawned after stopAll().
        XCTAssertEqual(launcher.launchCount(for: .musterbook), 0)
        XCTAssertEqual(launcher.launchCount(for: .planloopd), 0)
        XCTAssertTrue(manager.status.isAllStopped)
    }

    @MainActor
    func testStabilityWindowPreventsInfiniteCrashLoopAfterBriefHealth() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe

        let cfg = DaemonConfiguration(
            exeatStateDir: root.appendingPathComponent("exeat", isDirectory: true),
            exeatHealthURL: nil,
            musterbookHome: root.appendingPathComponent("Musterbook", isDirectory: true),
            planloopHome: root.appendingPathComponent("Planloop", isDirectory: true),
            planloopListen: "127.0.0.1:0",
            planloopHealthURL: URL(string: "http://127.0.0.1:1/v1/health")!,
            planloopSocket: nil,
            runtimeDir: root.appendingPathComponent("run", isDirectory: true),
            healthTimeout: .seconds(2),
            healthPollInterval: .milliseconds(10),
            processSettleDelay: .milliseconds(10),
            preflightTimeout: .seconds(2),
            gracefulShutdownTimeout: .milliseconds(100),
            maxRestartAttempts: 2,
            restartBackoffBase: .milliseconds(15),
            maxRestartBackoff: .milliseconds(30),
            stabilityWindow: .seconds(30)
        )

        let manager = LocalDaemonManager(
            configuration: cfg,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()
        // Even though each restarted launch briefly passes health, crashing again before the 30s
        // stabilityWindow elapses must NOT reset restartAttempts, so attempt 3 enters .failed.
        for expectedLaunches in 2...3 {
            probe.setHealthy(.exeat, false)
            launcher.latestHandle(for: .exeat)?.simulateCrash(exitStatus: 2)
            let deadline = ContinuousClock().now.advanced(by: .seconds(2))
            while ContinuousClock().now < deadline {
                if launcher.launchCount(for: .exeat) >= expectedLaunches && manager.states[.exeat] == .running(ownership: .managed) {
                    break
                }
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(launcher.launchCount(for: .exeat), expectedLaunches)
        }

        // Third crash exceeds maxRestartAttempts (2).
        probe.setHealthy(.exeat, false)
        launcher.latestHandle(for: .exeat)?.simulateCrash(exitStatus: 2)
        let deadline = ContinuousClock().now.advanced(by: .seconds(1))
        while ContinuousClock().now < deadline {
            if case .failed = manager.states[.exeat] { break }
            try await Task.sleep(for: .milliseconds(10))
        }

        if case .failed(let reason) = manager.states[.exeat] {
            XCTAssertTrue(reason.contains("2 restarts"))
        } else {
            XCTFail("Expected exeat to enter failed state after exceeding max restarts, got \(String(describing: manager.states[.exeat]))")
        }

        await manager.stopAll()
    }

    // MARK: - Isolated real-process end-to-end test (Unix sockets + 401 TCP + temp dir)

    @MainActor
    func testRealProcessLaunchProbesPlanloopdUnixSocketFirstAndShutsDownGracefully() async throws {
        let shortID = String(UUID().uuidString.prefix(8))
        let root = URL(fileURLWithPath: "/tmp/kip-dt-\(shortID)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }

        let bundle = root.appendingPathComponent("Kip.app", isDirectory: true)
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        let exeatState = root.appendingPathComponent("exeat", isDirectory: true)
        let planloopSocket = root.appendingPathComponent("planloop.sock", isDirectory: false)
        let runtimeDir = root.appendingPathComponent("run", isDirectory: true)
        try FileManager.default.createDirectory(at: exeatState, withIntermediateDirectories: true)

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

        // Mock musterbook: handles init and sleeps on watch until SIGTERM.
        let musterbookScript = """
        #!/bin/sh
        for arg in "$@"; do
          if [ "$arg" = "init" ]; then exit 0; fi
        done
        trap "exit 0" TERM INT
        while true; do sleep 1; done
        """
        try makeExecutable(at: helpers.appendingPathComponent("musterbook"), contents: musterbookScript)

        // Mock planloopd: mirrors real planloopd by returning 200 OK on PLANLOOP_SOCKET (Unix socket)
        // and 401 Unauthorized on unauthenticated TCP.
        let planloopScript = #"""
        #!/usr/bin/env python3
        import http.server, os, signal, socket, sys, threading
        sock_path = os.environ["PLANLOOP_SOCKET"]
        if os.path.exists(sock_path):
            os.unlink(sock_path)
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
        host, port_s = os.environ["PLANLOOP_LISTEN"].split(":")
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(401)
                self.end_headers()
                self.wfile.write(b"{\"error\":\"unpaired\"}")
            def log_message(self, *args): pass
        srv = http.server.HTTPServer((host, int(port_s)), H)
        def stop(_sig, _frame):
            try: unix_sock.close()
            except Exception: pass
            try: os.unlink(sock_path)
            except Exception: pass
            sys.exit(0)
        signal.signal(signal.SIGTERM, stop)
        srv.serve_forever()
        """#
        try makeExecutable(at: helpers.appendingPathComponent("planloopd"), contents: planloopScript)

        let config = DaemonConfiguration(
            exeatStateDir: exeatState,
            exeatHealthURL: nil,
            musterbookHome: root.appendingPathComponent("Musterbook", isDirectory: true),
            planloopHome: root.appendingPathComponent("Planloop", isDirectory: true),
            planloopListen: "127.0.0.1:\(port)",
            planloopHealthURL: URL(string: "http://127.0.0.1:\(port)/v1/health")!,
            planloopSocket: planloopSocket,
            runtimeDir: runtimeDir,
            healthTimeout: .seconds(5),
            healthPollInterval: .milliseconds(50),
            processSettleDelay: .milliseconds(80),
            gracefulShutdownTimeout: .seconds(2)
        )

        // Use an isolated FakeProcessInspector so the test never inspects or interferes with Todd's host processes.
        let probe = LiveDaemonHealthProbe(configuration: config, processInspector: FakeProcessInspector())
        let manager = LocalDaemonManager(
            configuration: config,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": "/usr/bin:/bin"]),
            healthProbe: probe,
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

        for kind in DaemonKind.allCases {
            XCTAssertTrue(LiveDaemonHealthProbe.isPIDFileAlive(config.pidFileURL(for: kind)))
        }

        await manager.stopAll()
        XCTAssertTrue(manager.status.isAllStopped)
        for kind in DaemonKind.allCases {
            XCTAssertFalse(FileManager.default.fileExists(atPath: config.pidFileURL(for: kind).path))
        }
    }


    // MARK: - Review 6427286607 regression tests

    @MainActor
    func testRepeatedStartAllKeepsCrashSupervision() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)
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
        // Repeated starts (e.g. Settings "Start Services", a second window) must not spawn duplicates.
        await manager.startAll()
        await manager.startAll()
        for kind in DaemonKind.allCases {
            XCTAssertEqual(launcher.launchCount(for: kind), 1)
        }
        XCTAssertTrue(manager.status.isHealthy)

        // A crash after repeated starts must still be restarted.
        probe.setHealthy(.planloopd, false)
        launcher.latestHandle(for: .planloopd)?.simulateCrash(exitStatus: 1)
        let deadline = ContinuousClock().now.advanced(by: .seconds(2))
        while ContinuousClock().now < deadline {
            if launcher.launchCount(for: .planloopd) >= 2 && manager.states[.planloopd] == .running(ownership: .managed) {
                break
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertEqual(launcher.launchCount(for: .planloopd), 2)
        XCTAssertEqual(manager.states[.planloopd], .running(ownership: .managed))

        await manager.stopAll()
    }

    @MainActor
    func testConcurrentStartAllDoesNotDuplicateOrKillRunningHelpers() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)
        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe

        // Hold the first startAll inside musterbook preflight while a second startAll runs.
        let entered = expectation(description: "preflight entered")
        entered.assertForOverFulfill = false
        launcher.onPreflightHook = {
            entered.fulfill()
            try? await Task.sleep(for: .milliseconds(150))
        }

        let manager = LocalDaemonManager(
            configuration: makeTestConfig(root: root),
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        let first = Task { await manager.startAll() }
        await fulfillment(of: [entered], timeout: 2.0)
        await manager.startAll()
        await first.value
        try await Task.sleep(for: .milliseconds(100))

        for kind in DaemonKind.allCases {
            XCTAssertEqual(launcher.launchCount(for: kind), 1, "\(kind) should be launched exactly once")
            XCTAssertFalse(launcher.latestHandle(for: kind)?.wasTerminated ?? true, "\(kind) must not be killed by an overlapping start")
            XCTAssertEqual(manager.states[kind], .running(ownership: .managed))
        }

        // Supervision still works after concurrent starts.
        probe.setHealthy(.exeat, false)
        launcher.latestHandle(for: .exeat)?.simulateCrash(exitStatus: 1)
        let deadline = ContinuousClock().now.advanced(by: .seconds(2))
        while ContinuousClock().now < deadline {
            if launcher.launchCount(for: .exeat) >= 2 && manager.states[.exeat] == .running(ownership: .managed) { break }
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertEqual(launcher.launchCount(for: .exeat), 2)
        XCTAssertEqual(manager.states[.exeat], .running(ownership: .managed))

        await manager.stopAll()
    }

    @MainActor
    func testRestartAllDoesNotStartAgainAfterQuit() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)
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
        for kind in DaemonKind.allCases {
            launcher.latestHandle(for: kind)?.ignoreSIGTERM = true
        }
        let before = Dictionary(uniqueKeysWithValues: DaemonKind.allCases.map { ($0, launcher.launchCount(for: $0)) })

        // Restart is suspended inside stopAll waiting for helpers that ignore SIGTERM.
        let restart = Task { await manager.restartAll() }
        try await Task.sleep(for: .milliseconds(40))
        // App quit while restartAll is stopping.
        manager.stopAllSynchronously()
        await restart.value
        try await Task.sleep(for: .milliseconds(50))

        for kind in DaemonKind.allCases {
            XCTAssertEqual(launcher.launchCount(for: kind), before[kind], "\(kind) must not be spawned during quit")
            XCTAssertFalse(launcher.latestHandle(for: kind)?.isRunning ?? false)
        }
        await manager.startAll()
        for kind in DaemonKind.allCases {
            XCTAssertEqual(launcher.launchCount(for: kind), before[kind], "startAll after quit must be a no-op")
        }
    }

    @MainActor
    func testQuitForceKillsLaunchStillExitingFromStop() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)
        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe

        var cfg = makeTestConfig(root: root)
        cfg = DaemonConfiguration(
            exeatStateDir: cfg.exeatStateDir,
            exeatHealthURL: nil,
            musterbookHome: cfg.musterbookHome,
            planloopHome: cfg.planloopHome,
            planloopListen: cfg.planloopListen,
            planloopHealthURL: cfg.planloopHealthURL,
            planloopSocket: nil,
            runtimeDir: cfg.runtimeDir,
            healthTimeout: .milliseconds(300),
            healthPollInterval: .milliseconds(15),
            processSettleDelay: .milliseconds(15),
            gracefulShutdownTimeout: .seconds(3)
        )

        let manager = LocalDaemonManager(
            configuration: cfg,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()
        for kind in DaemonKind.allCases {
            launcher.latestHandle(for: kind)?.ignoreSIGTERM = true
        }
        let handles = Dictionary(uniqueKeysWithValues: DaemonKind.allCases.map { ($0, launcher.latestHandle(for: $0)!) })

        let stop = Task { await manager.stopAll() }
        try await Task.sleep(for: .milliseconds(60))
        // Helpers are still exiting (ignoring SIGTERM) and must still be tracked.
        for kind in DaemonKind.allCases {
            XCTAssertTrue(handles[kind]!.isRunning)
        }
        manager.stopAllSynchronously()
        for kind in DaemonKind.allCases {
            XCTAssertTrue(handles[kind]!.wasForceKilled, "quit must force-kill \(kind) while it is still exiting")
            XCTAssertFalse(handles[kind]!.isRunning)
        }
        await stop.value
    }

    @MainActor
    func testStartDuringStopWaitsAndKeepsNewLaunchPIDFileAndState() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)
        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe

        let base = makeTestConfig(root: root)
        let cfg = DaemonConfiguration(
            exeatStateDir: base.exeatStateDir,
            exeatHealthURL: nil,
            musterbookHome: base.musterbookHome,
            planloopHome: base.planloopHome,
            planloopListen: base.planloopListen,
            planloopHealthURL: base.planloopHealthURL,
            planloopSocket: nil,
            runtimeDir: base.runtimeDir,
            healthTimeout: .milliseconds(300),
            healthPollInterval: .milliseconds(15),
            processSettleDelay: .milliseconds(15),
            gracefulShutdownTimeout: .milliseconds(600)
        )

        let manager = LocalDaemonManager(
            configuration: cfg,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
            healthProbe: probe,
            launcher: launcher
        )

        await manager.startAll()
        for kind in DaemonKind.allCases {
            launcher.latestHandle(for: kind)?.ignoreSIGTERM = true
        }
        let oldHandles = Dictionary(uniqueKeysWithValues: DaemonKind.allCases.map { ($0, launcher.latestHandle(for: $0)!) })

        let stop = Task { await manager.stopAll() }
        try await Task.sleep(for: .milliseconds(50))
        // The old helpers are exiting, so health probes no longer see them.
        for kind in DaemonKind.allCases { probe.setHealthy(kind, false) }
        // Start again while the old helpers are still exiting.
        let start = Task { await manager.startAll() }
        await stop.value
        await start.value
        try await Task.sleep(for: .milliseconds(100))

        for kind in DaemonKind.allCases {
            XCTAssertFalse(oldHandles[kind]!.isRunning, "old \(kind) should have exited")
            XCTAssertEqual(launcher.launchCount(for: kind), 2, "\(kind) should be relaunched once after stop")
            XCTAssertEqual(manager.states[kind], .running(ownership: .managed), "\(kind) state must not be clobbered by the old stop")
            let pidFile = cfg.pidFileURL(for: kind)
            let recorded = LiveDaemonHealthProbe.readPID(from: pidFile)
            XCTAssertEqual(recorded, launcher.latestHandle(for: kind)?.processIdentifier, "\(kind) PID file must belong to the new launch")
        }

        await manager.stopAll()
    }

    func testMusterbookCommandMatchingUsesWholeTokens() {
        XCTAssertTrue(LiveDaemonProcessInspector.commandLine("/opt/homebrew/bin/musterbook watch", matches: ["musterbook", "watch"]))
        XCTAssertTrue(LiveDaemonProcessInspector.commandLine("musterbook --root /Users/example/Musterbook watch", matches: ["musterbook", "watch"]))
        XCTAssertFalse(LiveDaemonProcessInspector.commandLine("less /tmp/musterbook/watch.log", matches: ["musterbook", "watch"]))
        XCTAssertFalse(LiveDaemonProcessInspector.commandLine("vim musterbook-watch.md", matches: ["musterbook", "watch"]))
        XCTAssertFalse(LiveDaemonProcessInspector.commandLine("/opt/homebrew/bin/musterbook mcp", matches: ["musterbook", "watch"]))
        XCTAssertFalse(LiveDaemonProcessInspector.commandLine("musterbook watchful", matches: ["musterbook", "watch"]))
    }

    func testPreflightCancelledBeforeStartDoesNotHang() async throws {
        let root = try makeTempDir()
        let script = root.appendingPathComponent("slow-init")
        try makeExecutable(at: script, contents: "#!/bin/sh\nsleep 5\n")
        let launcher = LiveDaemonProcessLauncher()
        let task = Task {
            // Make sure the task is cancelled before runPreflight stores its continuation.
            while !Task.isCancelled { await Task.yield() }
            try await launcher.runPreflight(executable: script, arguments: [], environment: [:], timeout: .seconds(10))
        }
        task.cancel()
        let finished = expectation(description: "preflight returned")
        Task {
            _ = try? await task.value
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 3.0)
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

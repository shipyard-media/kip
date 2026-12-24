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
        XCTAssertEqual(restarting.headline, "Restarting\u{2026}")
        XCTAssertTrue(restarting.detail.contains("Restarting assistant"))

        // kip#150: Restart Services shows restarting from the press, even while the old
        // helpers still read as running, and can't be pressed again meanwhile.
        let pressed = LocalServicesStatus(states: LocalServicesStatus.allRunning.states, restarting: true)
        XCTAssertFalse(pressed.isHealthy)
        XCTAssertTrue(pressed.isBusy)
        XCTAssertEqual(pressed.headline, "Restarting\u{2026}")
        XCTAssertEqual(pressed.detail, "Restarting your Mac\u{2019}s background services\u{2026}")

        let missing = LocalServicesStatus(states: [
            .exeat: .unavailable("exeat was not found on this Mac."),
            .musterbook: .running(ownership: .managed),
            .planloopd: .running(ownership: .managed),
        ])
        XCTAssertEqual(missing.headline, "Needs attention")
        XCTAssertTrue(missing.hasProblem)
        XCTAssertTrue(missing.detail.contains("Workspace"))

        // Settings never shows the helpers' names or raw reasons, only plain words (#122).
        let missingMemory = LocalServicesStatus(states: [
            .exeat: .running(ownership: .managed),
            .musterbook: .unavailable("musterbook was not found on this Mac."),
            .planloopd: .running(ownership: .managed),
        ])
        XCTAssertTrue(missingMemory.detail.hasPrefix("Memory is missing"), missingMemory.detail)
        let failed = LocalServicesStatus(states: [
            .exeat: .failed("Could not prepare the sandbox policy for the local agent: exeat init exited with status 1"),
            .musterbook: .running(ownership: .managed),
            .planloopd: .running(ownership: .managed),
        ])
        XCTAssertEqual(failed.detail, "Workspace isn\u{2019}t running. Open Doctor to fix it.")
        for status in [missing, missingMemory, failed, restarting, starting, allExternal, LocalServicesStatus.stopped] {
            for word in ["planloop", "exeat", "musterbook", "sandbox policy", "status 1"] {
                XCTAssertFalse(status.detail.lowercased().contains(word), "\(word) in: \(status.detail)")
            }
        }
        XCTAssertEqual(DaemonKind.allCases.map(\.displayName), ["Workspace", "Memory", "Assistant"])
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

        func hasRunningProcess(matchingCommandTokens: [String], rootArgument: String) async -> Bool {
            let all: [String] = lock.withLock { Array(pidCommands.values) + extraCommands }
            return all.contains {
                LiveDaemonProcessInspector.commandLine($0, matches: matchingCommandTokens)
                    && LiveDaemonProcessInspector.commandLine($0, passesRoot: rootArgument)
            }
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

        // 2. A watch of another folder (a stray or test watcher) must not stand in for Kip's own.
        try? FileManager.default.removeItem(at: cfg.pidFileURL(for: .musterbook))
        inspector.setExtraCommands(["/opt/homebrew/bin/musterbook --root /Users/example/Musterbook watch"])
        let otherFolder = await probe.isHealthy(.musterbook)
        XCTAssertFalse(otherFolder, "A musterbook watching another folder is not Kip's memory")

        // 3. Externally started musterbook watch of Kip's own folder, with NO PID file, is adopted.
        inspector.setExtraCommands(["/opt/homebrew/bin/musterbook --root \(cfg.musterbookHome.path) watch"])
        let externalResult = await probe.isHealthy(.musterbook)
        XCTAssertTrue(externalResult, "An externally started musterbook watch of Kip's folder must be detected even without a Kip PID file")
    }

    func testSandboxDropsCompanionPoliciesOnlyWhenItDiesStarting() {
        // exeat#59: one conflicting companion policy stops the sandbox at startup.
        XCTAssertTrue(LocalDaemonManager.shouldDropCompanions(loadedPolicyCount: 3, stateWhenItExited: .starting, alreadyDropped: false))
        XCTAssertFalse(LocalDaemonManager.shouldDropCompanions(loadedPolicyCount: 1, stateWhenItExited: .starting, alreadyDropped: false),
                       "with the main policy alone there is nothing to leave out")
        XCTAssertFalse(LocalDaemonManager.shouldDropCompanions(loadedPolicyCount: 3, stateWhenItExited: .running(ownership: .managed), alreadyDropped: false),
                       "a crash after it was running isn't a policy conflict")
        XCTAssertFalse(LocalDaemonManager.shouldDropCompanions(loadedPolicyCount: 3, stateWhenItExited: .starting, alreadyDropped: true))
    }

    func testMusterbookRootMatchingNeedsTheExactFolder() {
        let line = "/opt/homebrew/bin/musterbook --root /Users/todd/Musterbook watch"
        XCTAssertTrue(LiveDaemonProcessInspector.commandLine(line, passesRoot: "/Users/todd/Musterbook"))
        XCTAssertTrue(LiveDaemonProcessInspector.commandLine(line, passesRoot: "/Users/todd/Musterbook/"))
        XCTAssertTrue(LiveDaemonProcessInspector.commandLine("musterbook --root=/Users/todd/Musterbook watch", passesRoot: "/Users/todd/Musterbook"))
        XCTAssertTrue(LiveDaemonProcessInspector.commandLine("musterbook --root /Users/todd/My Notes watch", passesRoot: "/Users/todd/My Notes"))
        XCTAssertFalse(LiveDaemonProcessInspector.commandLine(line, passesRoot: "/Users/todd/Musterbook-test"))
        XCTAssertFalse(LiveDaemonProcessInspector.commandLine("musterbook --root /Users/todd/Musterbook-test watch", passesRoot: "/Users/todd/Musterbook"))
        XCTAssertFalse(LiveDaemonProcessInspector.commandLine("musterbook watch", passesRoot: "/Users/todd/Musterbook"))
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
        XCTAssertEqual(launcher.preflights.count, 2)
        XCTAssertEqual(launcher.preflights[0].1.first, "init")
        XCTAssertEqual(launcher.preflights[1].1.last, "init")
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
        if len(sys.argv) > 1 and sys.argv[1] in ("init", "policy"):
            sys.exit(0)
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
        // Meanwhile it reads as restarting, and the agent not answering isn't a reason to quit.
        XCTAssertTrue(manager.isRestarting)
        XCTAssertEqual(manager.status.headline, "Restarting\u{2026}")
        XCTAssertTrue(LocalServicesActivity.comingUp)
        XCTAssertFalse(AgentError.reason(for: .cannotConnectToHost, onThisMac: true).contains("Quit Kip"))
        // App quit while restartAll is stopping.
        manager.stopAllSynchronously()
        await restart.value
        XCTAssertFalse(manager.isRestarting)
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

    /// The first start on a Mac downloads what the workspace is built from, which takes longer
    /// than an ordinary start may. Kip waits for it, and only for the one it started (exeat#76).
    @MainActor
    func testFirstStartWaitsWhileTheWorkspaceIsBeingBuilt() async throws {
        for (own, started) in [(true, true), (false, false)] {
            let root = try makeTempDir()
            let bundle = try makeBundledHelpers(in: root)
            let probe = FakeHealthProbe()
            let launcher = FakeLauncher()
            launcher.healthProbe = probe
            launcher.neverHealthyKinds = [.exeat]
            let cfg = makeTestConfig(root: root)
            let marker = cfg.exeatPreparingURL
            launcher.onLaunchHook = { kind, handle, _ in
                guard kind == .exeat else { return }
                try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
                let pid = own ? handle.processIdentifier : handle.processIdentifier + 1000
                try? "\(pid)".write(to: marker, atomically: true, encoding: .utf8)
                // Three times as long as an ordinary start may take (makeTestConfig).
                Task {
                    try? await Task.sleep(for: .milliseconds(900))
                    try? FileManager.default.removeItem(at: marker)
                    if handle.isRunning { probe.setHealthy(.exeat, true) }
                }
            }
            let manager = LocalDaemonManager(
                configuration: cfg,
                locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": ""]),
                healthProbe: probe,
                launcher: launcher
            )
            await manager.startAll()
            if started {
                XCTAssertEqual(manager.states[.exeat], .running(ownership: .managed))
                XCTAssertEqual(launcher.launchCount(for: .exeat), 1)
            } else {
                XCTAssertEqual(manager.states[.exeat]?.hasProblem, true, "a file left by another one says nothing about this one")
            }
            await manager.stopAll()
        }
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

    // MARK: - Sandbox policy for the local agent (#80)

    /// The Claude policy that exeat 0.1.0 init writes: has the tools agent, no clients.
    private static let stockExeatClaudePolicy = ExeatPlanloopPolicy.stockClaudePolicy

    /// An older policy without the tools agent and without clients.
    private static let legacyClaudePolicy = """
    version: 1
    default: deny
    agents:
      claude:
        image: exeat-claude:local
        command: ["claude"]
    secrets:
      - id: anthropic
        kind: api-key
        env: ANTHROPIC_API_KEY
        header: x-api-key
        hosts: ["api.anthropic.com"]
        optional: true
    hosts: []

    """

    private func writePolicy(_ text: String, stateDir: URL, name: String = "claude.yaml") throws -> URL {
        let dir = ExeatPlanloopPolicy.policiesDirectory(stateDir: stateDir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func testStockPolicyDetectionFindsToolsAgentButNoPlanloopdClient() {
        XCTAssertTrue(ExeatPlanloopPolicy.hasToolsAgent(Self.stockExeatClaudePolicy))
        XCTAssertFalse(ExeatPlanloopPolicy.hasPlanloopdClient(Self.stockExeatClaudePolicy))
        XCTAssertFalse(ExeatPlanloopPolicy.isPlanloopReady(Self.stockExeatClaudePolicy))
        XCTAssertFalse(ExeatPlanloopPolicy.hasToolsAgent(Self.legacyClaudePolicy))
    }

    func testFreshBootstrapWritesPlanloopPolicyWithClientAndToolsAgent() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        let claude = try writePolicy(Self.stockExeatClaudePolicy, stateDir: state)
        let before = try Data(contentsOf: claude)

        let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        XCTAssertEqual(chosen.lastPathComponent, "planloop.yaml")
        let text = try String(contentsOf: chosen, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix(ExeatPlanloopPolicy.managedHeader))
        XCTAssertTrue(ExeatPlanloopPolicy.hasPlanloopdClient(text), text)
        XCTAssertTrue(ExeatPlanloopPolicy.hasToolsAgent(text), text)
        XCTAssertTrue(text.contains("image: exeat-claude:local"), "keeps the base policy's agents")
        for id in ["anthropic", "openai", "xai", "groq", "openrouter", "gemini"] {
            XCTAssertTrue(ExeatPlanloopPolicy.secretIDs(in: text).contains(id), "missing secret \(id)")
        }
        XCTAssertEqual(try Data(contentsOf: claude), before, "claude.yaml must not change")

        // Idempotent: a second start reuses the same file.
        let again = ExeatPlanloopPolicy.preparePolicy(stateDir: state)
        XCTAssertEqual(again, chosen)
        XCTAssertEqual(try String(contentsOf: chosen, encoding: .utf8), text)
    }

    func testBootstrapAddsToolsAgentWhenBasePolicyLacksIt() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(Self.legacyClaudePolicy, stateDir: state)
        let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        let text = try String(contentsOf: chosen, encoding: .utf8)
        XCTAssertTrue(ExeatPlanloopPolicy.isPlanloopReady(text), text)
        XCTAssertTrue(text.contains("image: exeat-claude:local"))
    }

    func testBootstrapWithoutAnyPolicyUsesStockPolicy() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        XCTAssertEqual(chosen.lastPathComponent, "planloop.yaml")
        let text = try String(contentsOf: chosen, encoding: .utf8)
        XCTAssertTrue(ExeatPlanloopPolicy.isPlanloopReady(text), text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ExeatPlanloopPolicy.defaultPolicyURL(stateDir: state).path))
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: chosen.deletingLastPathComponent().path)
        XCTAssertEqual(leftovers, ["planloop.yaml"], "no temp files left behind")
    }

    func testReadyClaudePolicyIsUsedUnchangedAndNoManagedFileIsWritten() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        let ready = Self.stockExeatClaudePolicy + "\nclients:\n  planloopd:\n    providers: [anthropic]\n    models: [\"claude-*\"]\n"
        let claude = try writePolicy(ready, stateDir: state)
        let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        XCTAssertEqual(chosen.standardizedFileURL, claude.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: claude, encoding: .utf8), ready)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ExeatPlanloopPolicy.managedPolicyURL(stateDir: state).path))
    }

    func testExistingManagedPolicyIsNeverOverwritten() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(Self.stockExeatClaudePolicy, stateDir: state)
        let ready = try XCTUnwrap(ExeatPlanloopPolicy.makePlanloopReady(Self.stockExeatClaudePolicy))
        let custom = "# my own planloop policy\n" + ready
        let managed = try writePolicy(custom, stateDir: state, name: "planloop.yaml")
        let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        XCTAssertEqual(chosen.standardizedFileURL, managed.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: managed, encoding: .utf8), custom)
    }

    func testNewPlanloopdRuleListsConnectionsAndSearch() throws {
        let text = try XCTUnwrap(ExeatPlanloopPolicy.makePlanloopReady(Self.stockExeatClaudePolicy))
        for provider in ["github", "google", "tavily", "exa", "brave", "anthropic"] {
            XCTAssertTrue(text.contains(provider), "\(provider) missing:\n\(text)")
        }
    }

    func testExistingClientsSectionGetsPlanloopdWithoutDroppingOtherClients() throws {
        let base = Self.stockExeatClaudePolicy + "\nclients:\n  other:\n    providers: [openai]\n"
        let text = try XCTUnwrap(ExeatPlanloopPolicy.makePlanloopReady(base))
        XCTAssertTrue(ExeatPlanloopPolicy.childKeys(of: "clients", in: text).contains("other"), text)
        XCTAssertTrue(text.contains("providers: [openai]") || text.contains("providers:\n    - openai"), text)
        XCTAssertTrue(ExeatPlanloopPolicy.hasPlanloopdClient(text), text)
    }

    func testLaunchArgumentsPassPolicyOnlyWhenPrepared() {
        let state = URL(fileURLWithPath: "/Users/example/.exeat", isDirectory: true)
        let cfg = DaemonConfiguration.standard(homeDirectory: URL(fileURLWithPath: "/Users/example"), environment: ["EXEAT_STATE_DIR": state.path])
        XCTAssertEqual(cfg.launchArguments(for: .exeat), ["daemon", "--state", state.path, "--backend", "apple"])
        let policy = state.appendingPathComponent("policies/planloop.yaml")
        XCTAssertEqual(cfg.launchArguments(for: .exeat, exeatPolicy: policy), ["daemon", "--state", state.path, "--backend", "apple", "--policy", policy.path])
        XCTAssertEqual(cfg.launchArguments(for: .planloopd, exeatPolicy: policy), [])
        XCTAssertEqual(cfg.preflightArguments(for: .exeat), ["init", "--state", state.path])
    }

    @MainActor
    func testStartAllInitializesSandboxAndLaunchesItWithPlanloopPolicy() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)
        let config = makeTestConfig(root: root)
        try writePolicy(Self.stockExeatClaudePolicy, stateDir: config.exeatStateDir)

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe
        let manager = LocalDaemonManager(
            configuration: config,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": "/usr/bin"]),
            healthProbe: probe,
            launcher: launcher
        )
        await manager.startAll()

        let exeatPreflight = try XCTUnwrap(launcher.preflights.first { $0.0.lastPathComponent == "exeat" })
        XCTAssertEqual(exeatPreflight.1, ["init", "--state", config.exeatStateDir.path])

        let launch = try XCTUnwrap(launcher.launches.first { $0.kind == .exeat })
        let managed = ExeatPlanloopPolicy.managedPolicyURL(stateDir: config.exeatStateDir)
        XCTAssertEqual(launch.arguments, ["daemon", "--state", config.exeatStateDir.path, "--backend", "apple", "--policy", managed.path])
        let text = try String(contentsOf: managed, encoding: .utf8)
        XCTAssertTrue(ExeatPlanloopPolicy.isPlanloopReady(text), text)

        await manager.stopAll()
    }

    /// Isolated end-to-end check with the real exeat binary, when one is available
    /// (KIP_TEST_EXEAT_BIN, a bundled helper, or PATH). Uses a temporary state directory and a
    /// separate API port, and never touches ~/.exeat or a running daemon.
    @MainActor
    func testRealExeatLoadsBootstrappedPolicyInIsolatedState() async throws {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        var candidates: [String] = []
        if let override = env["KIP_TEST_EXEAT_BIN"] { candidates.append(override) }
        candidates += ["/opt/homebrew/bin/exeat", "/usr/local/bin/exeat"]
        guard let exeat = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("No real exeat binary available; set KIP_TEST_EXEAT_BIN.")
        }

        let root = URL(fileURLWithPath: "/tmp/kip-exeat-policy-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let state = root.appendingPathComponent("exeat", isDirectory: true)
        try fm.createDirectory(at: state, withIntermediateDirectories: true)
        addTeardownBlock { try? fm.removeItem(at: root) }

        // Never inherit provider API keys, so this test can never make an outbound model call.
        let scrubbed = Self.environmentWithoutProviderKeys(env)

        func run(_ args: [String]) throws -> (Int32, String) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: exeat)
            p.arguments = args
            var e = scrubbed
            e["EXEAT_STATE_DIR"] = state.path
            e["HOME"] = root.path
            p.environment = e
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            try p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (p.terminationStatus, String(decoding: data, as: UTF8.self))
        }

        let initResult = try run(["init", "--state", state.path])
        XCTAssertEqual(initResult.0, 0, initResult.1)
        let stock = try String(contentsOf: ExeatPlanloopPolicy.defaultPolicyURL(stateDir: state), encoding: .utf8)
        XCTAssertFalse(ExeatPlanloopPolicy.hasPlanloopdClient(stock), "shipped policy unexpectedly lists planloopd")

        let policy = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        XCTAssertEqual(policy.lastPathComponent, "planloop.yaml")
        let check = try run(["policy", "check", "--policy", policy.path])
        XCTAssertEqual(check.0, 0, check.1)

        // Starting it takes Apple's container tool and the one network port its firewall lets
        // through, so quit Kip first and ask for it.
        guard env["KIP_TEST_EXEAT_DAEMON"] == "1" else {
            throw XCTSkip("The policy check passed. Set KIP_TEST_EXEAT_DAEMON=1, with Kip quit, to start the daemon too.")
        }
        let port = try findFreeLoopbackPort()
        let daemon = Process()
        daemon.executableURL = URL(fileURLWithPath: exeat)
        daemon.arguments = ["daemon", "--state", state.path, "--policy", policy.path, "--api", "127.0.0.1:\(port)", "--backend", "apple"]
        var e = scrubbed
        e["EXEAT_STATE_DIR"] = state.path
        e["HOME"] = root.path
        daemon.environment = e
        let log = Pipe()
        daemon.standardOutput = log
        daemon.standardError = log
        try daemon.run()
        defer {
            if daemon.isRunning { daemon.terminate() }
            daemon.waitUntilExit()
        }

        // Ask the daemon which agents its loaded policy defines, over its Unix socket.
        let socketPath = state.appendingPathComponent("exeat.sock").path
        var setup: [String: Any]?
        // It can take 10-20 seconds to bring up its proxy network.
        for _ in 0..<450 {
            if let data = Self.unixSocketGET(path: socketPath, requestPath: "/v1/setup"),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                setup = json
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        let loaded = try XCTUnwrap(setup, "isolated exeat daemon did not answer /v1/setup")
        // /v1/setup reports the policy file the daemon loaded (the tools agent is not listed there).
        XCTAssertEqual((loaded["policy"] as? String).map { URL(fileURLWithPath: $0).standardizedFileURL.path },
                       policy.standardizedFileURL.path)
        let loadedText = try String(contentsOf: policy, encoding: .utf8)
        XCTAssertTrue(ExeatPlanloopPolicy.hasToolsAgent(loadedText), loadedText)

        // Frontier egress for planloopd must get past the client check.
        let body = #"{"model":"claude-haiku-5-5","max_tokens":1,"messages":[{"role":"user","content":"hi"}]}"#
        let response = try XCTUnwrap(Self.unixSocketPOST(
            path: socketPath,
            requestPath: "/v1/egress/anthropic/v1/messages",
            headers: ["x-exeat-client": "planloopd", "x-api-key": "exeat-egress-anthropic-placeholder", "anthropic-version": "2023-06-01", "content-type": "application/json"],
            body: body
        ), "no egress response")
        XCTAssertFalse(response.contains("client_not_allowed"), response)
    }


    /// Copy of the environment with provider credentials removed (any *_API_KEY, *_TOKEN,
    /// *_SECRET, and the known provider key names).
    static func environmentWithoutProviderKeys(_ env: [String: String]) -> [String: String] {
        let explicit: Set<String> = [
            "ANTHROPIC_API_KEY", "CLAUDE_CODE_OAUTH_TOKEN", "OPENAI_API_KEY", "CODEX_API_KEY",
            "XAI_API_KEY", "GROQ_API_KEY", "OPENROUTER_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY",
            "GH_TOKEN", "GITHUB_TOKEN",
        ]
        return env.filter { key, _ in
            let upper = key.uppercased()
            if explicit.contains(upper) { return false }
            return !(upper.hasSuffix("_API_KEY") || upper.hasSuffix("_TOKEN") || upper.hasSuffix("_SECRET") || upper.hasSuffix("_KEY"))
        }
    }

    private static func unixSocketGET(path: String, requestPath: String) -> Data? {
        unixSocketRequest(path: path, request: "GET \(requestPath) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
    }

    private static func unixSocketPOST(path: String, requestPath: String, headers: [String: String], body: String) -> String? {
        var request = "POST \(requestPath) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\nContent-Length: \(body.utf8.count)\r\n"
        for (k, v) in headers { request += "\(k): \(v)\r\n" }
        request += "\r\n" + body
        guard let data = unixSocketRequest(path: path, request: request) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    private static func unixSocketRequest(path: String, request: String) -> Data? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, len) }
        }
        guard connected == 0 else { return nil }
        let out = Array(request.utf8)
        _ = out.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        var result = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            result.append(buffer, count: n)
        }
        // Return the body only.
        if let range = result.range(of: Data("\r\n\r\n".utf8)) {
            return result.subdata(in: range.upperBound..<result.count)
        }
        return result
    }


    // MARK: - Review 6433504815 (skipperd alias, YAML shapes, validation, fail closed)

    private static let skipperdClients = "clients:\n  skipperd:\n    providers: [anthropic]\n    models: [\"claude-haiku-*\"]\n    daily_token_cap: 1000\n"

    /// The Claude policy the bundled exeat 0.1.0 writes with init, subscription entries included.
    private static let exeatInitClaudePolicy = """
    # Policy for Claude Code. Your real credential stays on the host.
    #
    # Two ways to sign Claude Code in, most preferred first:
    #   claude-subscription  your Claude Pro/Max login. `exeat login claude` runs
    #                        `claude setup-token` and stores the one-year token in
    #                        ~/.exeat/secrets.env as CLAUDE_CODE_OAUTH_TOKEN.
    #   anthropic            an API key, ANTHROPIC_API_KEY in the same file.
    version: 1
    default: deny
    agents:
      tools:
        image: exeat-tools:local
        command: ["sleep", "infinity"]
        exec: true
      claude:
        image: exeat-claude:local
        command: ["claude"]
        auth: ["claude-subscription", "anthropic"]
    secrets:
      - id: claude-subscription
        kind: claude-subscription
        env: CLAUDE_CODE_OAUTH_TOKEN
        header: authorization
        prefix: "Bearer "
        hosts: ["api.anthropic.com"]
        optional: true
      - id: anthropic
        kind: api-key
        env: ANTHROPIC_API_KEY
        header: x-api-key
        hosts: ["api.anthropic.com"]
        optional: true
    hosts:
      - host: api.anthropic.com
        action: allow
        secrets: ["claude-subscription", "anthropic"]
        methods: ["GET", "POST", "HEAD"]

    """

    /// Legacy policy with secrets written as unindented sequence items ("- id:" at column 0).
    private static let unindentedSecretsPolicy = """
    version: 1
    default: deny
    agents:
      claude:
        image: exeat-claude:local
        command: ["claude"]
    secrets:
    - id: anthropic
      env: ANTHROPIC_API_KEY
      header: x-api-key
      hosts: [api.anthropic.com]
      optional: true
    hosts: []

    """

    /// Rewrites 2-space nesting to 4-space nesting, keeping "- " as one level (valid YAML).
    private static func fourSpaceIndented(_ s: String) -> String {
        s.components(separatedBy: "\n").map { line -> String in
            var rest = Substring(line)
            var level = 0
            while rest.hasPrefix("  ") { level += 1; rest = rest.dropFirst(2) }
            if rest.hasPrefix("- ") {
                return String(repeating: "    ", count: level) + "-   " + rest.dropFirst(2)
            }
            return String(repeating: "    ", count: level) + rest
        }.joined(separator: "\n")
    }

    private static func crlf(_ s: String) -> String {
        s.replacingOccurrences(of: "\n", with: "\r\n")
    }

    private static func quotedTopLevelKeys(_ s: String) -> String {
        s.replacingOccurrences(of: "\nagents:", with: "\n\"agents\":")
            .replacingOccurrences(of: "\nsecrets:", with: "\n'secrets':")
            + "\"clients\": {}\n"
    }

    private static func inlineComments(_ s: String) -> String {
        s.replacingOccurrences(of: "- id: anthropic", with: "- id: anthropic # mine") + "clients: {} # comment\n"
    }

    private func yamlShapes() -> [(String, String)] {
        [
            ("stock", Self.stockExeatClaudePolicy),
            ("legacy", Self.legacyClaudePolicy),
            ("four-space indent", Self.fourSpaceIndented(Self.legacyClaudePolicy)),
            ("four-space indent stock", Self.fourSpaceIndented(Self.stockExeatClaudePolicy)),
            ("unindented secrets", Self.unindentedSecretsPolicy),
            ("CRLF", Self.crlf(Self.legacyClaudePolicy)),
            ("CRLF stock", Self.crlf(Self.stockExeatClaudePolicy)),
            ("quoted top-level keys", Self.quotedTopLevelKeys(Self.legacyClaudePolicy)),
            ("inline comments", Self.inlineComments(Self.legacyClaudePolicy)),
            ("inline comment on empty clients", Self.stockExeatClaudePolicy + "clients: {} # comment\n"),
            ("document end marker", Self.legacyClaudePolicy + "...\n"),
            ("document end marker stock", Self.stockExeatClaudePolicy + "\n...\n"),
            ("secret id with comment matching egress id", Self.legacyClaudePolicy.replacingOccurrences(of: "hosts: []", with: "") + ""),
        ]
    }

    func testSkipperdAliasCountsAsPlanloopdClient() {
        let withTools = Self.stockExeatClaudePolicy + Self.skipperdClients
        XCTAssertTrue(ExeatPlanloopPolicy.hasPlanloopdClient(withTools))
        XCTAssertTrue(ExeatPlanloopPolicy.isPlanloopReady(withTools))

        let quotedAlias = Self.stockExeatClaudePolicy + "clients:\n  \"skipperd\":\n    providers: [anthropic]\n"
        XCTAssertTrue(ExeatPlanloopPolicy.hasPlanloopdClient(quotedAlias))

        let withoutTools = Self.legacyClaudePolicy + Self.skipperdClients
        XCTAssertTrue(ExeatPlanloopPolicy.hasPlanloopdClient(withoutTools))
        XCTAssertFalse(ExeatPlanloopPolicy.isPlanloopReady(withoutTools))
    }

    func testSkipperdClaudePolicyWithToolsIsUsedAsIs() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        let text = Self.stockExeatClaudePolicy + Self.skipperdClients
        let claude = try writePolicy(text, stateDir: state)
        let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        XCTAssertEqual(chosen.standardizedFileURL, claude.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: claude, encoding: .utf8), text)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ExeatPlanloopPolicy.managedPolicyURL(stateDir: state).path))
    }

    func testSkipperdClaudePolicyWithoutToolsKeepsSkipperdRestrictions() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        let text = Self.legacyClaudePolicy + Self.skipperdClients
        try writePolicy(text, stateDir: state)
        let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        XCTAssertEqual(chosen.lastPathComponent, "planloop.yaml")
        let out = try String(contentsOf: chosen, encoding: .utf8)
        XCTAssertTrue(ExeatPlanloopPolicy.hasToolsAgent(out), out)
        let flow = flowView(out)
        XCTAssertTrue(flow.contains("skipperd:\n    providers: [anthropic]\n    models: [\"claude-haiku-*\"]\n    daily_token_cap: 1000"), out)
        XCTAssertFalse(ExeatPlanloopPolicy.childKeys(of: "clients", in: out).contains("planloopd"), "must not add a broader planloopd entry: \(out)")
    }

    func testGeneratedPolicyHandlesEveryYAMLShape() throws {
        for (name, input) in yamlShapes() {
            let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
            try writePolicy(input, stateDir: state)
            let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state), name)
            XCTAssertEqual(chosen.lastPathComponent, "planloop.yaml", name)
            let out = try String(contentsOf: chosen, encoding: .utf8)
            XCTAssertTrue(ExeatPlanloopPolicy.isPlanloopReady(out), "\(name): \(out)")
            XCTAssertTrue(ExeatPlanloopPolicy.structurallySound(out), "\(name): \(out)")
            let clients = ExeatPlanloopPolicy.childKeys(of: "clients", in: out)
            XCTAssertTrue(clients.contains("planloopd"), "\(name): \(out)")
            for id in ["anthropic", "openai", "xai", "groq", "openrouter", "gemini"] {
                XCTAssertTrue(ExeatPlanloopPolicy.secretIDs(in: out).contains(id), "\(name): missing \(id)")
            }
            // No duplicate secret ids.
            let ids = out.components(separatedBy: "\n").compactMap { line -> String? in
                var t = line.trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("- ") { t = String(t.dropFirst(2)) }
                guard t.hasPrefix("id:") else { return nil }
                return t.dropFirst(3).components(separatedBy: "#")[0].trimmingCharacters(in: .whitespaces)
            }
            XCTAssertEqual(ids.count, Set(ids).count, "\(name): duplicate secret ids \(ids)")
            XCTAssertEqual(try String(contentsOf: ExeatPlanloopPolicy.defaultPolicyURL(stateDir: state), encoding: .utf8), input, "\(name): claude.yaml changed")
            if name.hasPrefix("CRLF") {
                XCTAssertTrue(out.contains("\r\n"), "CRLF preserved")
                let lfOnly = Array(out.unicodeScalars).enumerated().contains { i, s in
                    s == "\n" && (i == 0 || Array(out.unicodeScalars)[i - 1] != "\r")
                }
                XCTAssertFalse(lfOnly, "no bare LF in CRLF output")
            }
            if name.hasPrefix("document end") {
                // Yams re-emits the document; the end marker carries no data, so it is not kept.
                XCTAssertTrue(ExeatPlanloopPolicy.structurallySound(out), name)
            }
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: chosen.deletingLastPathComponent().path).sorted()
            XCTAssertEqual(leftovers, ["claude.yaml", "planloop.yaml"], "\(name): temp files left behind")
        }
    }

    func testInlineCommentOnSecretIDDoesNotDuplicateIt() throws {
        let input = Self.stockExeatClaudePolicy
            .replacingOccurrences(of: "  - id: anthropic\n", with: "  - id: anthropic # mine\n")
            .replacingOccurrences(of: "hosts:\n", with: "  - id: openai # also mine\n    env: OPENAI_API_KEY\n    header: authorization\n    hosts: [api.openai.com]\n    optional: true\nhosts:\n")
        let out = try XCTUnwrap(ExeatPlanloopPolicy.makePlanloopReady(input))
        // Comments are not kept by the YAML emitter; ids must still not be duplicated.
        let ids = ExeatPlanloopPolicy.secretIDs(in: out)
        XCTAssertTrue(ids.contains("openai") && ids.contains("anthropic"), out)
        XCTAssertEqual(out.components(separatedBy: "id: openai").count - 1, 1, out)
        XCTAssertEqual(out.components(separatedBy: "id: anthropic").count - 1, 1, out)
    }

    func testFlowStyleClientsAreExtendedWithoutDroppingOtherClients() throws {
        let input = Self.stockExeatClaudePolicy + "clients: {other: {providers: [openai]}}\n"
        let text = try XCTUnwrap(ExeatPlanloopPolicy.makePlanloopReady(input))
        XCTAssertEqual(ExeatPlanloopPolicy.childKeys(of: "clients", in: text), ["other", "planloopd"], text)
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(input, stateDir: state)
        let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        XCTAssertEqual(chosen.lastPathComponent, "planloop.yaml")
        XCTAssertEqual(try String(contentsOf: ExeatPlanloopPolicy.defaultPolicyURL(stateDir: state), encoding: .utf8), input)
    }

    func testUnreadableClaudePolicyFailsClosed() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        let dir = ExeatPlanloopPolicy.policiesDirectory(stateDir: state)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Not valid UTF-8.
        try Data([0xff, 0xfe, 0x76, 0x65, 0x72, 0x73, 0x69, 0x6f, 0x6e]).write(to: ExeatPlanloopPolicy.defaultPolicyURL(stateDir: state))
        XCTAssertNil(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ExeatPlanloopPolicy.managedPolicyURL(stateDir: state).path))

        // Exists but unreadable (a directory in its place).
        let state2 = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try FileManager.default.createDirectory(at: ExeatPlanloopPolicy.defaultPolicyURL(stateDir: state2), withIntermediateDirectories: true)
        XCTAssertNil(ExeatPlanloopPolicy.preparePolicy(stateDir: state2))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ExeatPlanloopPolicy.managedPolicyURL(stateDir: state2).path))
    }

    func testFailingValidationPreventsLinkingPlanloopPolicy() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(Self.stockExeatClaudePolicy, stateDir: state)
        var checked: [String] = []
        let chosen = ExeatPlanloopPolicy.preparePolicy(stateDir: state, validator: { url in
            checked.append(url.lastPathComponent)
            return false
        })
        XCTAssertNil(chosen)
        XCTAssertEqual(checked.count, 1)
        XCTAssertTrue(checked[0].hasPrefix(".planloop.yaml."), "validates the temp candidate, got \(checked)")
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: ExeatPlanloopPolicy.policiesDirectory(stateDir: state).path)
        XCTAssertEqual(leftovers, ["claude.yaml"], "nothing linked and no temp file left")

        // Passing validation links the file, and the validator saw the candidate contents.
        var sawReady = false
        let ok = ExeatPlanloopPolicy.preparePolicy(stateDir: state, validator: { url in
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            sawReady = ExeatPlanloopPolicy.isPlanloopReady(text)
            return true
        })
        XCTAssertEqual(ok?.lastPathComponent, "planloop.yaml")
        XCTAssertTrue(sawReady)
    }

    func testExistingManagedPolicyRejectedByValidatorIsNotPassed() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(Self.stockExeatClaudePolicy, stateDir: state)
        let broken = "clients: [\n"
        let managed = try writePolicy(broken, stateDir: state, name: "planloop.yaml")
        XCTAssertNil(ExeatPlanloopPolicy.preparePolicy(stateDir: state, validator: { _ in false }))
        XCTAssertEqual(try String(contentsOf: managed, encoding: .utf8), broken, "never overwritten")
        // A malformed existing planloop.yaml is never passed, even if the validator would accept it.
        XCTAssertNil(ExeatPlanloopPolicy.preparePolicy(stateDir: state, validator: { _ in true }))
        XCTAssertEqual(try String(contentsOf: managed, encoding: .utf8), broken, "never overwritten")
    }

    /// Finds a real exeat binary for tests, if one is available.
    private func realExeatBinary() -> String? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        var candidates: [String] = []
        if let override = env["KIP_TEST_EXEAT_BIN"] { candidates.append(override) }
        candidates += ["/opt/homebrew/bin/exeat", "/usr/local/bin/exeat"]
        return candidates.first(where: { fm.isExecutableFile(atPath: $0) })
    }

    func testRealExeatPolicyCheckAcceptsEveryGeneratedShape() throws {
        guard let exeat = realExeatBinary() else {
            throw XCTSkip("No real exeat binary available; set KIP_TEST_EXEAT_BIN.")
        }
        let validator = ExeatPlanloopPolicy.exeatPolicyValidator(executable: URL(fileURLWithPath: exeat))
        for (name, input) in yamlShapes() {
            let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
            try writePolicy(input, stateDir: state)
            let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state, validator: validator), name)
            XCTAssertEqual(chosen.lastPathComponent, "planloop.yaml", name)
            XCTAssertTrue(validator(chosen), "\(name): exeat policy check rejected the generated policy")
        }
        // skipperd without tools: generated file keeps skipperd and passes the check.
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(Self.legacyClaudePolicy + Self.skipperdClients, stateDir: state)
        let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state, validator: validator))
        XCTAssertTrue(validator(chosen))

        // The real check rejects a malformed candidate, so it is never linked.
        let bad = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(Self.stockExeatClaudePolicy, stateDir: bad)
        let managed = try writePolicy("clients: [\n", stateDir: bad, name: "planloop.yaml")
        XCTAssertFalse(validator(managed))
        XCTAssertNil(ExeatPlanloopPolicy.preparePolicy(stateDir: bad, validator: validator))
    }


    // MARK: - No consumer subscription tokens in policies Kip writes

    func testStockAndGeneratedPoliciesNeverReferenceClaudeSubscription() throws {
        for forbidden in ["claude-subscription", "CLAUDE_CODE_OAUTH_TOKEN"] {
            XCTAssertFalse(ExeatPlanloopPolicy.stockClaudePolicy.contains(forbidden), "stockClaudePolicy contains \(forbidden)")
        }
        XCTAssertTrue(ExeatPlanloopPolicy.stockClaudePolicy.contains("auth: [\"anthropic\"]"))
        XCTAssertTrue(ExeatPlanloopPolicy.stockClaudePolicy.contains("secrets: [\"anthropic\"]"))

        let minimal = """
        version: 1
        default: deny
        agents:
          claude:
            image: exeat-claude:local
            command: ["claude"]
        hosts: []

        """
        let bases: [(String, String?)] = [("no claude.yaml", nil), ("stock", Self.stockExeatClaudePolicy), ("minimal", minimal), ("legacy", Self.legacyClaudePolicy), ("shipped by exeat init", Self.exeatInitClaudePolicy)]
        for (name, base) in bases {
            let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
            if let base { try writePolicy(base, stateDir: state) }
            let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state), name)
            XCTAssertEqual(chosen.lastPathComponent, "planloop.yaml", name)
            let out = try String(contentsOf: chosen, encoding: .utf8)
            for forbidden in ["claude-subscription", "CLAUDE_CODE_OAUTH_TOKEN"] {
                XCTAssertFalse(out.contains(forbidden), "\(name): generated policy contains \(forbidden)")
            }
            XCTAssertTrue(ExeatPlanloopPolicy.secretIDs(in: out).contains("anthropic"), "\(name): anthropic API key binding missing")
            XCTAssertTrue(out.contains("env: ANTHROPIC_API_KEY"), name)
            XCTAssertFalse(out.contains("setup-token"), "\(name): generated policy mentions setup-token")
            if let base { XCTAssertEqual(try String(contentsOf: ExeatPlanloopPolicy.defaultPolicyURL(stateDir: state), encoding: .utf8), base, "\(name): claude.yaml changed") }
        }
    }

    func testEnvironmentScrubRemovesProviderKeys() {
        let env = [
            "PATH": "/usr/bin", "HOME": "/Users/example",
            "ANTHROPIC_API_KEY": "x", "OPENAI_API_KEY": "x", "XAI_API_KEY": "x", "GROQ_API_KEY": "x",
            "OPENROUTER_API_KEY": "x", "GEMINI_API_KEY": "x", "GOOGLE_API_KEY": "x",
            "CLAUDE_CODE_OAUTH_TOKEN": "x", "GH_TOKEN": "x", "SOME_SECRET": "x",
        ]
        let out = Self.environmentWithoutProviderKeys(env)
        XCTAssertEqual(out, ["PATH": "/usr/bin", "HOME": "/Users/example"])
    }


    // MARK: - Review 6433855161 (subscription stripping, fail closed, dangling symlink)

    /// Builds a claude.yaml with the tools agent, optional auth, secrets, and hosts.
    private static func subscriptionPolicy(auth: String = "[\"anthropic\"]", secrets: String, hosts: String) -> String {
        """
        version: 1
        default: deny
        agents:
          tools:
            image: exeat-tools:local
            command: ["sleep", "infinity"]
            exec: true
          claude:
            image: exeat-claude:local
            command: ["claude"]
            auth: \(auth)
        secrets:
        \(secrets)
        hosts:
        \(hosts)

        """
    }

    private static let anthropicSecretItem = "  - id: anthropic\n    env: ANTHROPIC_API_KEY\n    header: x-api-key\n    hosts: [\"api.anthropic.com\"]"

    /// Generates planloop.yaml from input and returns its text, or nil when Kip refused.
    private func generatedPolicy(from input: String) throws -> String? {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(input, stateDir: state)
        guard let chosen = ExeatPlanloopPolicy.preparePolicy(stateDir: state) else { return nil }
        guard chosen.lastPathComponent == "planloop.yaml" else { return "<claude.yaml>" }
        return flowView(try String(contentsOf: chosen, encoding: .utf8))
    }

    /// Yams writes sequences in block style, so compare against a flow-style view of the output.
    private func flowView(_ out: String) -> String {
        var lines = out.components(separatedBy: "\n")
        var result: [String] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasSuffix(":") || trimmed.hasPrefix("- ") && trimmed.hasSuffix(":") {
                let indent = line.prefix(while: { $0 == " " }).count
                var items: [String] = []
                var j = i + 1
                while j < lines.count {
                    let t = lines[j].trimmingCharacters(in: .whitespaces)
                    let ind = lines[j].prefix(while: { $0 == " " }).count
                    guard t.hasPrefix("- "), ind <= indent + 2, !t.dropFirst(2).contains(": ") , !t.dropFirst(2).hasSuffix(":") else { break }
                    items.append(String(t.dropFirst(2)))
                    j += 1
                }
                if !items.isEmpty {
                    result.append(line + " [" + items.joined(separator: ", ") + "]")
                    i = j
                    continue
                }
            }
            result.append(line)
            i += 1
        }
        return result.joined(separator: "\n")
    }

    private func assertNoSubscription(_ out: String, _ name: String, removedIDs: [String] = [], file: StaticString = #filePath, line: UInt = #line) {
        for forbidden in ["claude-subscription", "CLAUDE_CODE_OAUTH_TOKEN", "setup-token"] + removedIDs {
            XCTAssertFalse(out.contains(forbidden), "\(name): contains \(forbidden)\n\(out)", file: file, line: line)
        }
        XCTAssertFalse(out.replacingOccurrences(of: " ", with: "").contains("secrets:[]"), "\(name): empty secrets list\n\(out)", file: file, line: line)
        XCTAssertTrue(ExeatPlanloopPolicy.subscriptionFree(out), "\(name): guard failed\n\(out)", file: file, line: line)
    }

    func testAnthropicHostWithOnlySubscriptionSecretIsBoundToAnthropicAPIKey() throws {
        for list in ["[\"claude-subscription\"]", "['claude-subscription']"] {
            let input = Self.subscriptionPolicy(
                secrets: "  - id: claude-subscription\n    kind: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization\n" + Self.anthropicSecretItem,
                hosts: "  - host: api.anthropic.com\n    action: allow\n    secrets: \(list)"
            )
            let out = try XCTUnwrap(generatedPolicy(from: input), list)
            assertNoSubscription(out, list)
            XCTAssertTrue(out.contains("- anthropic") || out.contains("secrets: [anthropic]") || out.contains("secrets: [\"anthropic\"]"), out)
        }
        // No anthropic secret defined at all: it is added.
        let input = Self.subscriptionPolicy(
            secrets: "  - id: claude-subscription\n    kind: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization",
            hosts: "  - host: api.anthropic.com\n    action: allow\n    secrets: [\"claude-subscription\"]"
        )
        let out = try XCTUnwrap(generatedPolicy(from: input))
        assertNoSubscription(out, "no anthropic secret")
        XCTAssertTrue(out.contains("- anthropic") || out.contains("secrets: [anthropic]") || out.contains("secrets: [\"anthropic\"]"), out)
        XCTAssertTrue(ExeatPlanloopPolicy.secretIDs(in: out).contains("anthropic"), out)
        XCTAssertTrue(out.contains("env: ANTHROPIC_API_KEY"), out)
    }

    func testOtherAllowHostLeftWithoutCredentialsIsRefused() throws {
        let input = Self.subscriptionPolicy(
            secrets: "  - id: claude-subscription\n    kind: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization\n" + Self.anthropicSecretItem,
            hosts: "  - host: api.anthropic.com\n    action: allow\n    secrets: [\"anthropic\"]\n  - host: example.com\n    action: allow\n    secrets: [\"claude-subscription\"]"
        )
        XCTAssertNil(try generatedPolicy(from: input))
        let scalar = Self.subscriptionPolicy(
            secrets: "  - id: claude-subscription\n    kind: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization\n" + Self.anthropicSecretItem,
            hosts: "  - host: example.com\n    action: allow\n    secret: claude-subscription"
        )
        XCTAssertNil(try generatedPolicy(from: scalar))
    }

    func testSubscriptionSecretDetectedInEverySpelling() throws {
        let host = "  - host: api.anthropic.com\n    action: allow\n    secrets: [\"claude-subscription\", \"anthropic\"]"
        let shapes: [(String, String)] = [
            ("reversed keys", "  - kind: claude-subscription\n    id: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization\n" + Self.anthropicSecretItem),
            ("bare dash", "  -\n    id: claude-subscription\n    kind: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization\n" + Self.anthropicSecretItem),
            ("blank line inside item", "  - id: claude-subscription\n\n    kind: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n\n" + Self.anthropicSecretItem),
            ("kind only", "  - id: claude-subscription\n    kind: claude-subscription\n" + Self.anthropicSecretItem),
        ]
        for (name, secrets) in shapes {
            let out = try XCTUnwrap(generatedPolicy(from: Self.subscriptionPolicy(secrets: secrets, hosts: host)), name)
            assertNoSubscription(out, name)
            XCTAssertTrue(out.contains("- anthropic") || out.contains("secrets: [anthropic]") || out.contains("secrets: [\"anthropic\"]"), "\(name): \(out)")
            XCTAssertTrue(ExeatPlanloopPolicy.secretIDs(in: out).contains("anthropic"), "\(name): \(out)")
        }
    }

    func testCustomIDSubscriptionSecretsAndTheirReferencesAreRemoved() throws {
        let secrets = "  - id: my-claude-oauth\n    kind: claude-subscription\n    env: SOME_TOKEN\n    header: authorization\n"
            + "  - id: other-oauth\n    env: SOMETHING\n    also_env: [\"CLAUDE_CODE_OAUTH_TOKEN\"]\n    header: authorization\n"
            + "  - id: third-oauth\n    env: X\n    also_env:\n      - CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization\n"
            + Self.anthropicSecretItem
        let hosts = "  - host: api.anthropic.com\n    action: allow\n    secrets:\n      - my-claude-oauth\n      - other-oauth\n      - third-oauth\n      - anthropic"
        let input = Self.subscriptionPolicy(auth: "[\"my-claude-oauth\", \"anthropic\"]", secrets: secrets, hosts: hosts)
        let out = try XCTUnwrap(generatedPolicy(from: input))
        assertNoSubscription(out, "custom ids", removedIDs: ["my-claude-oauth", "other-oauth", "third-oauth"])
        XCTAssertTrue(out.contains("secrets: [anthropic]"), out)

        // Scalar reference to a custom subscription id on api.anthropic.com binds anthropic.
        let scalar = Self.subscriptionPolicy(
            secrets: "  - id: my-claude-oauth\n    kind: claude-subscription\n    header: authorization\n" + Self.anthropicSecretItem,
            hosts: "  - host: api.anthropic.com\n    action: allow\n    secret: my-claude-oauth"
        )
        let scalarOut = try XCTUnwrap(generatedPolicy(from: scalar))
        assertNoSubscription(scalarOut, "custom scalar", removedIDs: ["my-claude-oauth"])
        XCTAssertTrue(scalarOut.contains("secret: anthropic"), scalarOut)
    }

    func testSubscriptionReferencesInEveryListStyleAreRemoved() throws {
        let secrets = "  - id: claude-subscription\n    kind: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization\n" + Self.anthropicSecretItem
        let shapes: [(String, String, String)] = [
            ("block secrets", "[\"anthropic\"]", "  - host: api.anthropic.com\n    action: allow\n    secrets:\n      - claude-subscription\n      - anthropic"),
            ("block secrets only subscription", "[\"anthropic\"]", "  - host: api.anthropic.com\n    action: allow\n    secrets:\n      - claude-subscription"),
            ("block auth", "\n      - claude-subscription\n      - anthropic", "  - host: api.anthropic.com\n    action: allow\n    secrets: [\"anthropic\"]"),
            ("scalar secret", "[\"anthropic\"]", "  - host: api.anthropic.com\n    action: allow\n    secret: claude-subscription"),
            ("multi-line flow secrets", "[\"anthropic\"]", "  - host: api.anthropic.com\n    action: allow\n    secrets: [\n      \"claude-subscription\",\n      \"anthropic\"\n    ]"),
            ("multi-line flow auth", "[\n      \"claude-subscription\",\n      \"anthropic\"\n    ]", "  - host: api.anthropic.com\n    action: allow\n    secrets: [\"anthropic\"]"),
            ("comment with bracket", "[\"anthropic\"]", "  - host: api.anthropic.com\n    action: allow\n    secrets: [\"claude-subscription\", \"anthropic\"] # [note]"),
            ("single quotes", "[\"anthropic\"]", "  - host: api.anthropic.com\n    action: allow\n    secrets: ['claude-subscription', 'anthropic']"),
        ]
        for (name, auth, hosts) in shapes {
            let out = try XCTUnwrap(generatedPolicy(from: Self.subscriptionPolicy(auth: auth, secrets: secrets, hosts: hosts)), name)
            assertNoSubscription(out, name)
            XCTAssertTrue(out.contains("anthropic"), "\(name): \(out)")
        }
    }

    func testSubscriptionFreeGuardRejectsLeftovers() {
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("secrets:\n  - id: claude-subscription\n"))
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("secrets:\n  - id: x\n    env: CLAUDE_CODE_OAUTH_TOKEN\n"))
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: api.anthropic.com\n    action: allow\n    secrets: []\n"))
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: a.com\n    action: allow\n    secrets:\n  - host: b.com\n    action: deny\n"))
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("auth: [\"my-oauth\"]\n", removedIDs: ["claude-subscription", "my-oauth"]))
        XCTAssertTrue(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: a.com\n    action: deny\n    secrets: []\n"))
        XCTAssertTrue(ExeatPlanloopPolicy.subscriptionFree(ExeatPlanloopPolicy.stockClaudePolicy))
    }

    func testDanglingClaudeSymlinkFailsClosed() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        let dir = ExeatPlanloopPolicy.policiesDirectory(stateDir: state)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let link = ExeatPlanloopPolicy.defaultPolicyURL(stateDir: state)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.appendingPathComponent("missing.yaml"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: link.path), "precondition: fileExists is false for a dangling symlink")
        XCTAssertNil(ExeatPlanloopPolicy.preparePolicy(stateDir: state))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ExeatPlanloopPolicy.managedPolicyURL(stateDir: state).path))
    }

    /// Real exeat must accept every generated output for the subscription shapes.
    func testRealExeatAcceptsSubscriptionStrippedPolicies() throws {
        guard let exeat = realExeatBinary() else {
            throw XCTSkip("No real exeat binary available; set KIP_TEST_EXEAT_BIN.")
        }
        let validator = ExeatPlanloopPolicy.exeatPolicyValidator(executable: URL(fileURLWithPath: exeat))
        let secrets = "  - id: claude-subscription\n    kind: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization\n    hosts: [\"api.anthropic.com\"]\n" + Self.anthropicSecretItem
        let inputs = [
            Self.subscriptionPolicy(secrets: secrets, hosts: "  - host: api.anthropic.com\n    action: allow\n    secrets: [\"claude-subscription\"]"),
            Self.subscriptionPolicy(secrets: "  -\n    kind: claude-subscription\n    id: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization\n" + Self.anthropicSecretItem, hosts: "  - host: api.anthropic.com\n    action: allow\n    secret: claude-subscription"),
            Self.subscriptionPolicy(auth: "\n      - claude-subscription\n      - anthropic", secrets: secrets, hosts: "  - host: api.anthropic.com\n    action: allow\n    secrets: [\n      \"claude-subscription\",\n      \"anthropic\"\n    ] # [note]"),
            Self.subscriptionPolicy(secrets: secrets, hosts: "  - host: api.anthropic.com\n    action: allow\n    secrets: [\"claude-subscription\"]").replacingOccurrences(of: Self.anthropicSecretItem, with: ""),
        ]
        for (n, input) in inputs.enumerated() {
            let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
            try writePolicy(input, stateDir: state)
            let chosen = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state, validator: validator), "input \(n)")
            let out = try String(contentsOf: chosen, encoding: .utf8)
            assertNoSubscription(out, "input \(n)")
            XCTAssertTrue(validator(chosen), "input \(n)")
        }
    }


    // MARK: Bosun review 6433947571

    private static let subSecretItem = "  - id: claude-subscription\n    kind: claude-subscription\n    env: CLAUDE_CODE_OAUTH_TOKEN\n    header: authorization\n"

    func testNestedRoutesActionDoesNotOverrideHostAction() throws {
        let routes = "    routes:\n      - prefix_path: /blocked\n        action: deny"
        let anthropic = Self.subscriptionPolicy(
            secrets: Self.subSecretItem + Self.anthropicSecretItem,
            hosts: "  - host: api.anthropic.com\n    action: allow\n    secrets: [\"claude-subscription\"]\n" + routes
        )
        let out = try XCTUnwrap(generatedPolicy(from: anthropic), "nested routes deny must not hide the host's allow")
        assertNoSubscription(out, "nested routes anthropic")
        XCTAssertTrue(out.contains("- anthropic") || out.contains("secrets: [anthropic]") || out.contains("secrets: [\"anthropic\"]"), out)

        let other = Self.subscriptionPolicy(
            secrets: Self.subSecretItem + Self.anthropicSecretItem,
            hosts: "  - host: example.com\n    action: allow\n    secrets: [\"claude-subscription\"]\n" + routes
        )
        XCTAssertNil(try generatedPolicy(from: other), "allow host left without credentials must fail closed")

        // A nested routes allow must not turn a denied host into an allow host.
        let denied = Self.subscriptionPolicy(
            secrets: Self.subSecretItem + Self.anthropicSecretItem,
            hosts: "  - host: api.anthropic.com\n    action: deny\n    secrets: [\"claude-subscription\"]\n    routes:\n      - prefix_path: /open\n        action: allow"
        )
        if let out = try generatedPolicy(from: denied) {
            // The host is denied, so an emptied list there is not an open pass-through.
            XCTAssertFalse(out.contains("claude-subscription"), out)
            XCTAssertFalse(out.contains("CLAUDE_CODE_OAUTH_TOKEN"), out)
            XCTAssertTrue(out.contains("action: deny"), out)
            XCTAssertTrue(ExeatPlanloopPolicy.subscriptionFree(out), out)
        }
    }

    func testSecretsAsFirstKeyDoesNotScanPastHostBoundary() throws {
        let input = Self.subscriptionPolicy(
            secrets: Self.subSecretItem + Self.anthropicSecretItem,
            hosts: "  - secrets:\n      - claude-subscription\n    host: api.anthropic.com\n    action: allow\n  - host: example.com\n    action: allow\n    secrets:\n      - anthropic"
        )
        let out = try XCTUnwrap(generatedPolicy(from: input), "first host should be bound to anthropic")
        assertNoSubscription(out, "- secrets: first key")
        XCTAssertTrue(out.contains("anthropic"), out)
        XCTAssertFalse(out.replacingOccurrences(of: " ", with: "").contains("secrets:\n-host"), out)
        // The second host's own block list is untouched.
        XCTAssertTrue(out.contains("- secrets: [anthropic]"), out)
        XCTAssertEqual(out.components(separatedBy: "secrets: [anthropic]").count - 1, 2, out)

        // First host is a non-anthropic allow host whose only secret is the subscription:
        // its emptied list must fail closed even though the next host has credentials.
        let other = Self.subscriptionPolicy(
            secrets: Self.subSecretItem + Self.anthropicSecretItem,
            hosts: "  - secrets:\n      - claude-subscription\n    host: example.com\n    action: allow\n  - host: api.anthropic.com\n    action: allow\n    secrets:\n      - anthropic"
        )
        XCTAssertNil(try generatedPolicy(from: other), "emptied first host must not borrow the next host's credentials")
    }

    func testQuotedAndSpacedSecretKeysAreHandledWithoutCrashing() throws {
        for key in ["\"secret\"", "'secret'", "secret "] {
            let input = Self.subscriptionPolicy(
                secrets: Self.subSecretItem + Self.anthropicSecretItem,
                hosts: "  - host: example.com\n    action: allow\n    \(key): claude-subscription"
            )
            // example.com allow host left without credentials: refused, no crash.
            XCTAssertNil(try generatedPolicy(from: input), key)

            let anthropic = Self.subscriptionPolicy(
                secrets: Self.subSecretItem + Self.anthropicSecretItem,
                hosts: "  - host: api.anthropic.com\n    action: allow\n    \(key): claude-subscription"
            )
            let out = try XCTUnwrap(generatedPolicy(from: anthropic), key)
            assertNoSubscription(out, key)
            XCTAssertTrue(out.contains("anthropic"), out)

            let denied = Self.subscriptionPolicy(
                secrets: Self.subSecretItem + Self.anthropicSecretItem,
                hosts: "  - host: example.com\n    action: deny\n    \(key): claude-subscription"
            )
            let deniedOut = try XCTUnwrap(generatedPolicy(from: denied), key)
            assertNoSubscription(deniedOut, key)
        }
    }

    func testEscapedDoubleQuotedScalarsInSecretDefinitionsAreStripped() throws {
        for (id, env) in [("\"claude-\\x73ubscription\"", "SOME_TOKEN"), ("custom-sub", "\"CLAUDE_CODE_OAUTH_\\x54OKEN\"")] {
            let input = Self.subscriptionPolicy(
                secrets: "  - id: \(id)\n    kind: claude-subscription\n    env: \(env)\n    header: authorization\n" + Self.anthropicSecretItem,
                hosts: "  - host: api.anthropic.com\n    action: allow\n    secrets: [anthropic]"
            )
            let out = try XCTUnwrap(generatedPolicy(from: input), id)
            assertNoSubscription(out, id, removedIDs: ["custom-sub"])
        }
    }


    // MARK: - Review 6434027472 (Yams parser, emptied credential lists, fail-closed launch)

    func testApostrophesInPlainScalarsDoNotHideEscapedSubscriptionValues() throws {
        let cases: [(String, String, String)] = [
            ("apostrophe in also_env flow list", "  - id: custom-sub\n    env: SOME_TOKEN\n    also_env: [a'b, \"CLAUDE_CODE_OAUTH_\\x54OKEN\"]\n    header: authorization\n" + Self.anthropicSecretItem, "custom-sub"),
            ("apostrophe in flow mapping", "  - {id: sub'1, kind: \"claude-\\x73ubscription\", env: SOME_TOKEN, header: authorization}\n" + Self.anthropicSecretItem, "sub'1"),
            ("apostrophe plain id", "  - id: sub'1\n    kind: \"claude-\\x73ubscription\"\n    header: authorization\n" + Self.anthropicSecretItem, "sub'1"),
        ]
        for (name, secrets, id) in cases {
            let input = Self.subscriptionPolicy(
                auth: "[\"\(id)\", \"anthropic\"]",
                secrets: secrets,
                hosts: "  - host: api.anthropic.com\n    action: allow\n    secrets: [\"\(id)\", \"anthropic\"]"
            )
            let out = try XCTUnwrap(generatedPolicy(from: input), name)
            assertNoSubscription(out, name, removedIDs: [id])
            XCTAssertFalse(out.contains(id), "\(name): contains \(id)\n\(out)")
            XCTAssertTrue(out.contains("anthropic"), "\(name): \(out)")
        }
    }

    func testEmptiedCredentialListsAreAllowedOnlyForDenyOrBoundAnthropic() throws {
        let secrets = Self.subSecretItem + Self.anthropicSecretItem
        let refused: [(String, String)] = [
            ("action ask other host", "  - host: example.com\n    action: ask\n    secrets: [\"claude-subscription\"]"),
            ("comment on host dash line", "  - # comment\n    host: example.com\n    action: allow\n    secrets: [\"claude-subscription\"]"),
            ("multi-line flow mapping host", "  - {\n      host: example.com,\n      action: allow,\n      secrets: [\"claude-subscription\"]\n    }"),
            ("missing action", "  - host: example.com\n    secrets: [\"claude-subscription\"]"),
            ("missing action anthropic host", "  - host: api.anthropic.com\n    secrets: [\"claude-subscription\"]"),
            ("action on next line is fine? no: tagged", "  - host: example.com\n    action: !!str allow\n    secrets: [\"claude-subscription\"]"),
            ("scalar secret ask", "  - host: example.com\n    action: ask\n    secret: claude-subscription"),
        ]
        for (name, hosts) in refused {
            let input = Self.subscriptionPolicy(secrets: secrets, hosts: hosts)
            XCTAssertNil(try generatedPolicy(from: input), name)
        }
        // action value on the next line is still read as the host's action.
        let nextLine = Self.subscriptionPolicy(secrets: secrets, hosts: "  - host: example.com\n    action:\n      deny\n    secrets: [\"claude-subscription\"]")
        if let out = try generatedPolicy(from: nextLine) {
            // Denied host: an emptied list is allowed there.
            XCTAssertFalse(out.contains("claude-subscription"), out)
            XCTAssertTrue(ExeatPlanloopPolicy.subscriptionFree(out), out)
        }

        let denied = Self.subscriptionPolicy(secrets: secrets, hosts: "  - host: example.com\n    action: deny\n    secrets: [\"claude-subscription\"]")
        let deniedOut = try XCTUnwrap(generatedPolicy(from: denied))
        XCTAssertFalse(deniedOut.contains("claude-subscription"), deniedOut)
        XCTAssertTrue(ExeatPlanloopPolicy.subscriptionFree(deniedOut), deniedOut)

        for action in ["allow", "ask"] {
            let anthropic = Self.subscriptionPolicy(secrets: secrets, hosts: "  - host: api.anthropic.com\n    action: \(action)\n    secrets: [\"claude-subscription\"]")
            let out = try XCTUnwrap(generatedPolicy(from: anthropic), action)
            assertNoSubscription(out, "anthropic \(action)")
            XCTAssertTrue(out.contains("secrets: [anthropic]") || out.contains("secrets: [\"anthropic\"]"), out)
        }
    }

    func testGuardRefusesEmptiedListsUnlessActionIsDeny() {
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: a.com\n    action: ask\n    secrets: []\n"))
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - # c\n    host: a.com\n    secrets: []\n"))
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - {host: a.com, action: allow, secrets: []}\n"))
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: a.com\n    secrets: []\n"))
        XCTAssertTrue(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: a.com\n    action: deny\n    secrets: []\n"))
        // Escaped spellings are decoded before matching.
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("secrets:\n  - id: \"claude-\\x73ubscription\"\n"))
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("secrets:\n  - id: x\n    also_env: [a'b, \"CLAUDE_CODE_OAUTH_\\x54OKEN\"]\n"))
    }

    func testLegitimateBackslashesAndBlockScalarsAreAccepted() throws {
        // Backslashes, block scalars, and apostrophes in fields exeat's schema knows.
        let input = Self.stockExeatClaudePolicy
            .replacingOccurrences(of: "description: Sandbox for the exeat mcp tools", with: """
            description: |
                  Block scalar with "quotes", a backslash \\d and ' apostrophes, path C:\\Users\\me.
                  Regex "^/v1/\\d+$".
            """)
            .replacingOccurrences(of: "description: Claude Code CLI", with: #"description: it's \"quoted\" C:\\tools\\claude"#)
        XCTAssertTrue(input.contains("Block scalar"), input)
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(input, stateDir: state)
        let validator: ExeatPlanloopPolicy.PolicyValidator? = realExeatBinary().map { ExeatPlanloopPolicy.exeatPolicyValidator(executable: URL(fileURLWithPath: $0)) }
        let result = ExeatPlanloopPolicy.prepare(stateDir: state, validator: validator)
        guard case .ready(let chosen) = result else { return XCTFail("legitimate backslashes refused: \(result)") }
        XCTAssertEqual(chosen.lastPathComponent, "planloop.yaml")
        let out = try String(contentsOf: chosen, encoding: .utf8)
        XCTAssertTrue(out.contains(#"/v1/\\d+"#) || out.contains(#"/v1/\d+"#), out)
        XCTAssertTrue(out.contains(#"C:\\Users"#) || out.contains(#"C:\Users"#), out)
        XCTAssertTrue(out.contains("apostrophes"), out)
        if let validator { XCTAssertTrue(validator(chosen)) }

        // Malformed YAML fails closed.
        let bad = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy("agents: [\n", stateDir: bad)
        guard case .failed = ExeatPlanloopPolicy.prepare(stateDir: bad) else { return XCTFail("malformed claude.yaml accepted") }
    }

    @MainActor
    func testExeatIsNotLaunchedWhenPolicyPreparationFails() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)
        let config = makeTestConfig(root: root)
        // claude.yaml exists but is not valid YAML: preparation fails.
        try writePolicy("agents: [\n", stateDir: config.exeatStateDir)

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe
        let manager = LocalDaemonManager(
            configuration: config,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": "/usr/bin"]),
            healthProbe: probe,
            launcher: launcher
        )
        await manager.startAll()

        XCTAssertFalse(launcher.launches.contains { $0.kind == .exeat }, "exeat must not start without a prepared --policy")
        guard case .failed(let reason)? = manager.states[.exeat] else {
            return XCTFail("expected exeat failed, got \(String(describing: manager.states[.exeat]))")
        }
        XCTAssertTrue(reason.contains("sandbox policy"), reason)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ExeatPlanloopPolicy.managedPolicyURL(stateDir: config.exeatStateDir).path))
        await manager.stopAll()
    }

    // MARK: - Review 6434159370 (deny host with allow/ask routes)

    func testDeniedHostWithNonDenyRouteIsNotTreatedAsDenied() throws {
        let secrets = Self.subSecretItem + Self.anthropicSecretItem
        for routeAction in ["allow", "ask"] {
            let routes = "    routes:\n      - prefix_path: /v1/open\n        action: \(routeAction)"
            let other = Self.subscriptionPolicy(
                secrets: secrets,
                hosts: "  - host: example.com\n    action: deny\n    secrets: [\"claude-subscription\"]\n" + routes
            )
            XCTAssertNil(try generatedPolicy(from: other), "example.com deny + route \(routeAction)")
            XCTAssertFalse(
                ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: example.com\n    action: deny\n    secrets: []\n" + routes + "\n"),
                "guard: example.com deny + route \(routeAction)"
            )

            let anthropic = Self.subscriptionPolicy(
                secrets: secrets,
                hosts: "  - host: api.anthropic.com\n    action: deny\n    secrets: [\"claude-subscription\"]\n" + routes
            )
            let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
            try writePolicy(anthropic, stateDir: state)
            let validator = realExeatBinary().map { ExeatPlanloopPolicy.exeatPolicyValidator(executable: URL(fileURLWithPath: $0)) }
            guard case .ready(let chosen) = ExeatPlanloopPolicy.prepare(stateDir: state, validator: validator) else {
                return XCTFail("api.anthropic.com deny + route \(routeAction) should bind anthropic")
            }
            XCTAssertEqual(chosen.lastPathComponent, "planloop.yaml")
            let out = flowView(try String(contentsOf: chosen, encoding: .utf8))
            assertNoSubscription(out, "anthropic deny + route \(routeAction)")
            XCTAssertTrue(out.contains("secrets: [anthropic]") || out.contains("secrets: [\"anthropic\"]"), out)
            XCTAssertTrue(ExeatPlanloopPolicy.secretIDs(in: out).contains("anthropic"), out)
            if let validator { XCTAssertTrue(validator(chosen), "exeat policy check, route \(routeAction)") }
        }

        // Scalar secret reference behaves the same way.
        let scalar = Self.subscriptionPolicy(
            secrets: secrets,
            hosts: "  - host: example.com\n    action: deny\n    secret: claude-subscription\n    routes:\n      - prefix_path: /open\n        action: allow"
        )
        XCTAssertNil(try generatedPolicy(from: scalar))

        // Every route denied: the emptied list is allowed.
        let allDeny = Self.subscriptionPolicy(
            secrets: secrets,
            hosts: "  - host: example.com\n    action: deny\n    secrets: [\"claude-subscription\"]\n    routes:\n      - prefix_path: /a\n        action: deny\n      - prefix_path: /b\n        action: deny"
        )
        let out = try XCTUnwrap(generatedPolicy(from: allDeny))
        XCTAssertFalse(out.contains("claude-subscription"), out)
        XCTAssertTrue(ExeatPlanloopPolicy.subscriptionFree(out), out)
        XCTAssertTrue(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: example.com\n    action: deny\n    secrets: []\n    routes:\n      - prefix_path: /a\n        action: deny\n"))
        XCTAssertTrue(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: example.com\n    action: deny\n    secrets: []\n    routes: []\n"))
        // Routes that are not a list of mappings, or a route without an action, are not plainly denied.
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: example.com\n    action: deny\n    secrets: []\n    routes:\n      - prefix_path: /a\n"))
        XCTAssertFalse(ExeatPlanloopPolicy.subscriptionFree("hosts:\n  - host: example.com\n    action: deny\n    secrets: []\n    routes: {path: /a}\n"))
    }

    func testExeatMultiPolicyPreparesCompanionsAndFallsBackWhenUnsupported() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(Self.stockExeatClaudePolicy, stateDir: state)
        try writePolicy("version: 1\ndefault: deny\nagents:\n  agy:\n    image: exeat-agy:local\n", stateDir: state, name: "agy.yaml")
        try writePolicy("version: 1\ndefault: deny\nagents:\n  codex:\n    image: exeat-codex:local\n", stateDir: state, name: "codex.yaml")

        // Accepted when multiValidator succeeds.
        let accepted = ExeatPlanloopPolicy.prepareMultiPolicy(
            stateDir: state,
            validator: { _ in true },
            multiValidator: { urls in urls.count == 3 }
        )
        guard case .ready(let urls) = accepted else {
            return XCTFail("expected ready, got \(accepted)")
        }
        XCTAssertEqual(urls.map(\.lastPathComponent), ["planloop.yaml", "agy.yaml", "codex.yaml"])

        // Launch arguments emit repeatable --policy flags.
        let config = makeTestConfig(root: try makeTempDir())
        let args = config.launchArguments(for: .exeat, exeatPolicies: urls)
        XCTAssertEqual(args, [
            "daemon", "--state", config.exeatStateDir.path, "--backend", "apple",
            "--policy", urls[0].path,
            "--policy", urls[1].path,
            "--policy", urls[2].path,
        ])

        // Falls back cleanly to [planloop.yaml] when multiValidator rejects repeatable --policy.
        let fallback = ExeatPlanloopPolicy.prepareMultiPolicy(
            stateDir: state,
            validator: { _ in true },
            multiValidator: { _ in false }
        )
        guard case .ready(let fallbackURLs) = fallback else {
            return XCTFail("expected fallback ready, got \(fallback)")
        }
        XCTAssertEqual(fallbackURLs.map(\.lastPathComponent), ["planloop.yaml"])

        // Unsafe companion policy (referencing CLAUDE_CODE_OAUTH_TOKEN) is skipped.
        let unsafeState = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        try writePolicy(Self.stockExeatClaudePolicy, stateDir: unsafeState)
        try writePolicy("version: 1\nsecrets:\n  - id: bad\n    env: CLAUDE_CODE_OAUTH_TOKEN\n", stateDir: unsafeState, name: "agy.yaml")
        let safeOnly = ExeatPlanloopPolicy.prepareMultiPolicy(stateDir: unsafeState, validator: { _ in true })
        XCTAssertEqual(safeOnly.urls?.map(\.lastPathComponent), ["planloop.yaml"])
    }

    @MainActor
    func testReloadExeatIfPoliciesChangedRestartsManagedOnly() async throws {
        let root = try makeTempDir()
        let bundle = try makeBundledHelpers(in: root)
        // Mock PR #50+ exeat advertising --policy-dir in `daemon --help`.
        let exeatURL = bundle.appendingPathComponent("Contents/Helpers/exeat", isDirectory: false)
        try makeExecutable(at: exeatURL, contents: """
        #!/bin/sh
        if [ "$1" = "daemon" ] && [ "$2" = "--help" ]; then
          echo "Usage: exeat daemon [--policy <file>] [--policy-dir <dir>]"
        fi
        exit 0
        """)
        let config = makeTestConfig(root: root)
        try writePolicy(Self.stockExeatClaudePolicy, stateDir: config.exeatStateDir)

        let probe = FakeHealthProbe()
        let launcher = FakeLauncher()
        launcher.healthProbe = probe
        probe.onProbe = { kind in
            launcher.latestHandle(for: kind)?.isRunning ?? false
        }
        let manager = LocalDaemonManager(
            configuration: config,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": "/usr/bin"]),
            healthProbe: probe,
            launcher: launcher
        )
        await manager.startAll()

        let initialExeatLaunches = launcher.launches.filter { $0.kind == .exeat }
        XCTAssertEqual(initialExeatLaunches.count, 1)
        XCTAssertEqual(initialExeatLaunches[0].arguments.filter { $0 == "--policy" }.count, 1)

        // Unchanged policies -> no restart.
        await manager.reloadExeatIfPoliciesChanged()
        XCTAssertEqual(launcher.launches.filter { $0.kind == .exeat }.count, 1)

        // Adding agy.yaml -> restarts managed exeat with both planloop.yaml and agy.yaml.
        try writePolicy("version: 1\ndefault: deny\nagents:\n  agy:\n    image: exeat-agy:local\n", stateDir: config.exeatStateDir, name: "agy.yaml")
        await manager.reloadExeatIfPoliciesChanged()
        let reloadedExeatLaunches = launcher.launches.filter { $0.kind == .exeat }
        XCTAssertEqual(reloadedExeatLaunches.count, 2)
        XCTAssertEqual(reloadedExeatLaunches[1].arguments.filter { $0 == "--policy" }.count, 2)
        XCTAssertTrue(reloadedExeatLaunches[1].arguments.contains(where: { $0.hasSuffix("/agy.yaml") }))

        await manager.stopAll()

        // External exeat is never restarted or stopped by reloadExeatIfPoliciesChanged().
        let extProbe = FakeHealthProbe()
        for kind in DaemonKind.allCases { extProbe.setHealthy(kind, true) }
        let extLauncher = FakeLauncher()
        extLauncher.healthProbe = extProbe
        let extManager = LocalDaemonManager(
            configuration: config,
            locator: DaemonBinaryLocator(bundleURL: bundle, homeDirectory: root, environment: ["PATH": "/usr/bin"]),
            healthProbe: extProbe,
            launcher: extLauncher
        )
        await extManager.startAll()
        XCTAssertEqual(extManager.states[.exeat], .running(ownership: .external))
        try writePolicy("version: 1\ndefault: deny\nagents:\n  codex:\n    image: exeat-codex:local\n", stateDir: config.exeatStateDir, name: "codex.yaml")
        await extManager.reloadExeatIfPoliciesChanged()
        XCTAssertTrue(extLauncher.launches.isEmpty)
        await extManager.stopAll()
    }

    func testCompanionPoliciesSkipsSymlinksAndDetectsMultiPolicyViaHelpProbe() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        _ = try writePolicy(Self.stockExeatClaudePolicy, stateDir: state)

        let outside = try makeTempDir().appendingPathComponent("outside.yaml", isDirectory: false)
        try "version: 1\ndefault: deny\nagents:\n  agy:\n    image: exeat-agy:local\n".write(to: outside, atomically: true, encoding: .utf8)

        let policiesDir = ExeatPlanloopPolicy.policiesDirectory(stateDir: state)
        let symlinkURL = policiesDir.appendingPathComponent("agy.yaml", isDirectory: false)
        try FileManager.default.createSymbolicLink(at: symlinkURL, withDestinationURL: outside)
        _ = try writePolicy("version: 1\ndefault: deny\nagents:\n  codex:\n    image: exeat-codex:local\n", stateDir: state, name: "codex.yaml")

        let companions = ExeatPlanloopPolicy.companionPolicies(stateDir: state)
        XCTAssertEqual(companions.map(\.lastPathComponent), ["codex.yaml"], "symlinks must be skipped, never followed")

        // Older exeat binary: `policy check --policy p1 --policy p2` exits 0, but `daemon --help` / `--help` lacks `--policy-dir`.
        let binDir = try makeTempDir()
        let oldExeat = binDir.appendingPathComponent("exeat-old", isDirectory: false)
        try makeExecutable(at: oldExeat, contents: """
        #!/bin/sh
        if [ "$1" = "daemon" ] && [ "$2" = "--help" ]; then
          echo "unknown daemon flag --help" >&2
          exit 1
        fi
        if [ "$1" = "--help" ]; then
          echo "exeat daemon [--policy ~/.exeat/policies/claude.yaml]"
          exit 0
        fi
        exit 0
        """)
        XCTAssertFalse(ExeatPlanloopPolicy.supportsMultiPolicy(executable: oldExeat))
        let oldResult = ExeatPlanloopPolicy.prepareMultiPolicy(stateDir: state, executable: oldExeat)
        XCTAssertEqual(oldResult.urls?.map(\.lastPathComponent), ["planloop.yaml"])

        // PR #50+ exeat binary: advertises `--policy-dir` in `daemon --help` and accepts valid companions.
        let newExeat = binDir.appendingPathComponent("exeat-new", isDirectory: false)
        try makeExecutable(at: newExeat, contents: """
        #!/bin/sh
        if [ "$1" = "daemon" ] && [ "$2" = "--help" ]; then
          echo "exeat daemon [--policy FILE]... [--policy-dir DIR]"
          exit 0
        fi
        exit 0
        """)
        XCTAssertTrue(ExeatPlanloopPolicy.supportsMultiPolicy(executable: newExeat))
        let newResult = ExeatPlanloopPolicy.prepareMultiPolicy(stateDir: state, executable: newExeat)
        XCTAssertEqual(newResult.urls?.map(\.lastPathComponent), ["planloop.yaml", "codex.yaml"])
    }

    func testPlanloopPolicyAlignsWithExeatCompanionsAndSkipsConflictingCompanions() throws {
        let state = try makeTempDir().appendingPathComponent("exeat", isDirectory: true)
        let primary = try XCTUnwrap(ExeatPlanloopPolicy.preparePolicy(stateDir: state))

        // Compatible codex.yaml & agy.yaml matching exeat's shipped schemas (gemini x-goog-api-key, openai CODEX_API_KEY, 127.0.0.1 description).
        let codex = """
        version: 1
        default: deny
        agents:
          codex:
            image: exeat-codex:local
            command: ["codex"]
            prompt_args: ["exec"]
            secrets: ["openai"]
        secrets:
          - id: openai
            env: OPENAI_API_KEY
            also_env: [CODEX_API_KEY]
            header: authorization
            prefix: "Bearer "
            hosts: ["api.openai.com"]
            optional: true
        hosts:
          - host: 127.0.0.1
            action: allow
            upstream: ollama
            description: Local model server on this Mac. Only a local run may use it, and only this one port.
        """
        let agy = """
        version: 1
        default: deny
        agents:
          agy:
            image: exeat-agy:local
        secrets:
          - id: gemini
            kind: api-key
            env: GEMINI_API_KEY
            header: x-goog-api-key
            hosts: ["generativelanguage.googleapis.com"]
            optional: true
        hosts:
          - host: 127.0.0.1
            action: allow
            upstream: ollama
            description: Local model server on this Mac. Only a local run may use it, and only this one port.
        """
        _ = try writePolicy(codex, stateDir: state, name: "codex.yaml")
        _ = try writePolicy(agy, stateDir: state, name: "agy.yaml")

        let alignedResult = ExeatPlanloopPolicy.prepareMultiPolicy(stateDir: state, validator: { _ in true })
        XCTAssertEqual(alignedResult.urls?.map(\.lastPathComponent), ["planloop.yaml", "agy.yaml", "codex.yaml"])

        // If an older planloop.yaml or mismatched agy.yaml has a conflicting gemini secret header, only the conflicting companion is excluded.
        let conflictingAgy = agy.replacingOccurrences(of: "header: x-goog-api-key", with: "header: authorization\n    prefix: \"Bearer \"")
        _ = try writePolicy(conflictingAgy, stateDir: state, name: "agy.yaml")
        let filteredResult = ExeatPlanloopPolicy.prepareMultiPolicy(stateDir: state, validator: { _ in true })
        XCTAssertEqual(filteredResult.urls, [primary, ExeatPlanloopPolicy.policiesDirectory(stateDir: state).appendingPathComponent("codex.yaml", isDirectory: false)])
    }
#endif
}

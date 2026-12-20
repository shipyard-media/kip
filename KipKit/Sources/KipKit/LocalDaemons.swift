import Foundation
#if os(macOS)
import Darwin
#endif

// MARK: - Cross-platform status model

/// The three local background helpers Kip manages on your Mac, in startup order.
/// Exeat starts first (sandbox and egress proxy), then Musterbook (shared memory index),
/// then planloopd (the agent server that talks to both).
public enum DaemonKind: String, CaseIterable, Sendable, Hashable, Identifiable, Codable {
    case exeat
    case musterbook
    case planloopd

    public var id: String { rawValue }

    /// Exact executable name on disk.
    public var binaryName: String { rawValue }

    /// Environment variable that overrides binary discovery (useful for tests and local builds).
    public var binaryEnvOverride: String {
        switch self {
        case .exeat: return "KIP_EXEAT_BIN"
        case .musterbook: return "KIP_MUSTERBOOK_BIN"
        case .planloopd: return "KIP_PLANLOOPD_BIN"
        }
    }

    /// Plain-English label shown in the details view.
    public var displayName: String {
        switch self {
        case .exeat: return "Sandbox"
        case .musterbook: return "Memory"
        case .planloopd: return "Agent"
        }
    }

    /// Reverse order for graceful shutdown so planloopd stops before its dependencies.
    public static var shutdownOrder: [DaemonKind] {
        Array(allCases.reversed())
    }
}

/// Whether Kip started a helper itself or found it already running on this Mac.
public enum DaemonOwnership: String, Equatable, Sendable, Codable {
    /// Started and supervised by Kip; restarted on crash and stopped when Kip quits.
    case managed
    /// Already running when Kip started; Kip will not spawn a duplicate or stop it on quit.
    case external
}

/// Lifecycle state of a single local helper.
public enum DaemonState: Equatable, Sendable {
    case stopped
    case starting
    case running(ownership: DaemonOwnership)
    case restarting(attempt: Int)
    case unavailable(String)
    case failed(String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    public var isBusy: Bool {
        switch self {
        case .starting, .restarting: return true
        default: return false
        }
    }

    public var hasProblem: Bool {
        switch self {
        case .unavailable, .failed: return true
        default: return false
        }
    }

    /// Plain-English status for an individual helper row.
    public var label: String {
        switch self {
        case .stopped:
            return "Off"
        case .starting:
            return "Starting\u{2026}"
        case .running(.managed):
            return "Running"
        case .running(.external):
            return "Running (external)"
        case .restarting(let attempt):
            return "Restarting (attempt \(attempt))\u{2026}"
        case .unavailable:
            return "Not installed"
        case .failed:
            return "Stopped unexpectedly"
        }
    }
}

/// One plain-English summary across all three local helpers.
public struct LocalServicesStatus: Equatable, Sendable {
    public let states: [DaemonKind: DaemonState]

    public init(states: [DaemonKind: DaemonState]) {
        self.states = states
    }

    public static var stopped: LocalServicesStatus {
        LocalServicesStatus(states: Dictionary(uniqueKeysWithValues: DaemonKind.allCases.map { ($0, .stopped) }))
    }

    public static var allRunning: LocalServicesStatus {
        LocalServicesStatus(states: Dictionary(uniqueKeysWithValues: DaemonKind.allCases.map { ($0, .running(ownership: .managed)) }))
    }

    public func state(for kind: DaemonKind) -> DaemonState {
        states[kind] ?? .stopped
    }

    private var orderedStates: [(DaemonKind, DaemonState)] {
        DaemonKind.allCases.map { ($0, state(for: $0)) }
    }

    public var isHealthy: Bool {
        orderedStates.allSatisfy { $0.1.isRunning }
    }

    public var isBusy: Bool {
        orderedStates.contains { $0.1.isBusy }
    }

    public var hasProblem: Bool {
        orderedStates.contains { $0.1.hasProblem }
    }

    public var isAllStopped: Bool {
        orderedStates.allSatisfy { $0.1 == .stopped }
    }

    /// One plain-English headline for Settings.
    public var headline: String {
        if isHealthy { return "Running" }
        if isBusy { return "Starting\u{2026}" }
        if hasProblem { return "Needs attention" }
        if isAllStopped { return "Off" }
        return "Partially running"
    }

    /// One concise plain-English sentence explaining the current state.
    public var detail: String {
        if isHealthy {
            let allExternal = orderedStates.allSatisfy {
                if case .running(.external) = $0.1 { return true }
                return false
            }
            if allExternal {
                return "Your Mac\u{2019}s background services were already running, so Kip connected to them automatically."
            }
            return "Kip is running your Mac\u{2019}s background services and will restart them automatically if one stops."
        }
        if isBusy {
            if let restarting = orderedStates.first(where: { if case .restarting = $0.1 { return true }; return false }) {
                return "Restarting \(restarting.0.displayName.lowercased()) automatically\u{2026}"
            }
            return "Starting your Mac\u{2019}s background services\u{2026}"
        }
        if let firstProblem = orderedStates.first(where: { $0.1.hasProblem }) {
            switch firstProblem.1 {
            case .unavailable(let reason), .failed(let reason):
                return "\(firstProblem.0.displayName): \(reason)"
            default:
                break
            }
        }
        if isAllStopped {
            return "Background services are turned off."
        }
        return "Some background services are not running yet."
    }
}

#if os(macOS)

// MARK: - Binary discovery

/// Locates helper executables inside the app bundle first, then standalone user/system paths.
public struct DaemonBinaryLocator: Sendable {
    public let bundleURL: URL?
    public let homeDirectory: URL
    public let environment: [String: String]
    public let extraSearchDirectories: [URL]

    public init(
        bundleURL: URL? = Bundle.main.bundleURL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        extraSearchDirectories: [URL] = []
    ) {
        self.bundleURL = bundleURL
        self.homeDirectory = homeDirectory
        self.environment = environment
        self.extraSearchDirectories = extraSearchDirectories
    }

    /// Directories searched in priority order for a helper binary.
    public var searchDirectories: [URL] {
        var dirs: [URL] = []
        if let bundleURL {
            dirs.append(bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true))
            dirs.append(bundleURL.appendingPathComponent("Contents/MacOS", isDirectory: true))
        }
        dirs.append(contentsOf: extraSearchDirectories)
        dirs.append(homeDirectory.appendingPathComponent(".local/bin", isDirectory: true))
        dirs.append(URL(fileURLWithPath: "/opt/homebrew/bin", isDirectory: true))
        dirs.append(URL(fileURLWithPath: "/usr/local/bin", isDirectory: true))
        if let pathEnv = environment["PATH"] {
            for entry in pathEnv.split(separator: ":").map(String.init) where !entry.isEmpty {
                dirs.append(URL(fileURLWithPath: entry, isDirectory: true))
            }
        }
        var seen: Set<String> = []
        return dirs.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    /// Finds the executable for a helper, returning nil if not installed anywhere on the search path.
    public func locate(_ kind: DaemonKind, fileManager: FileManager = .default) -> URL? {
        if let override = environment[kind.binaryEnvOverride]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !override.isEmpty {
            let url = URL(fileURLWithPath: override)
            return fileManager.isExecutableFile(atPath: url.path) ? url : nil
        }

        for dir in searchDirectories {
            let candidate = dir.appendingPathComponent(kind.binaryName, isDirectory: false)
            if fileManager.isExecutableFile(atPath: candidate.path) {
                return candidate
            }
        }
        return nil
    }

    /// Builds a PATH string with the directories of resolved binaries prepended so planloopd
    /// automatically discovers bundled exeat and musterbook binaries.
    public func augmentedPath(for resolved: [DaemonKind: URL]) -> String {
        var entries: [String] = []
        var seen: Set<String> = []
        for kind in DaemonKind.allCases {
            if let url = resolved[kind] {
                let dir = url.deletingLastPathComponent().standardizedFileURL.path
                if seen.insert(dir).inserted {
                    entries.append(dir)
                }
            }
        }
        if let existing = environment["PATH"] {
            for piece in existing.split(separator: ":").map(String.init) where !piece.isEmpty {
                if seen.insert(piece).inserted {
                    entries.append(piece)
                }
            }
        }
        for fallback in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"] {
            if seen.insert(fallback).inserted {
                entries.append(fallback)
            }
        }
        return entries.joined(separator: ":")
    }
}

// MARK: - Configuration

/// Standalone paths, endpoints, and timing parameters for supervising the three local daemons.
public struct DaemonConfiguration: Sendable {
    public let exeatStateDir: URL
    public let exeatHealthURL: URL?
    public let musterbookHome: URL
    public let planloopListen: String
    public let planloopHealthURL: URL
    public let planloopSocket: URL?
    public let runtimeDir: URL
    public let healthTimeout: Duration
    public let healthPollInterval: Duration
    public let processSettleDelay: Duration
    public let gracefulShutdownTimeout: Duration
    public let maxRestartAttempts: Int
    public let restartBackoffBase: Duration
    public let maxRestartBackoff: Duration

    public init(
        exeatStateDir: URL,
        exeatHealthURL: URL? = URL(string: "http://127.0.0.1:17331/v1/health"),
        musterbookHome: URL,
        planloopListen: String = "127.0.0.1:7878",
        planloopHealthURL: URL? = nil,
        planloopSocket: URL? = nil,
        runtimeDir: URL,
        healthTimeout: Duration = .seconds(15),
        healthPollInterval: Duration = .milliseconds(250),
        processSettleDelay: Duration = .milliseconds(250),
        gracefulShutdownTimeout: Duration = .seconds(5),
        maxRestartAttempts: Int = 5,
        restartBackoffBase: Duration = .seconds(1),
        maxRestartBackoff: Duration = .seconds(30)
    ) {
        self.exeatStateDir = exeatStateDir
        self.exeatHealthURL = exeatHealthURL
        self.musterbookHome = musterbookHome
        self.planloopListen = planloopListen
        self.planloopHealthURL = planloopHealthURL
            ?? URL(string: "http://\(planloopListen)/v1/health")
            ?? URL(string: "http://127.0.0.1:7878/v1/health")!
        self.planloopSocket = planloopSocket
        self.runtimeDir = runtimeDir
        self.healthTimeout = healthTimeout
        self.healthPollInterval = healthPollInterval
        self.processSettleDelay = processSettleDelay
        self.gracefulShutdownTimeout = gracefulShutdownTimeout
        self.maxRestartAttempts = maxRestartAttempts
        self.restartBackoffBase = restartBackoffBase
        self.maxRestartBackoff = maxRestartBackoff
    }

    /// Standard standalone paths on macOS, respecting standard daemon environment variables.
    public static func standard(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> DaemonConfiguration {
        let appSupport = homeDirectory
            .appendingPathComponent("Library/Application Support", isDirectory: true)

        let exeatStateDir = environment["EXEAT_STATE_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? homeDirectory.appendingPathComponent(".exeat", isDirectory: true)

        let musterbookHome = environment["MUSTERBOOK_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? homeDirectory.appendingPathComponent("Musterbook", isDirectory: true)

        let planloopListen = environment["PLANLOOP_LISTEN"].flatMap { $0.isEmpty ? nil : $0 }
            ?? "127.0.0.1:7878"

        let planloopSocket = environment["PLANLOOP_SOCKET"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? appSupport.appendingPathComponent("Planloop/planloop.sock", isDirectory: false)

        let runtimeDir = appSupport.appendingPathComponent("Kip/run", isDirectory: true)

        return DaemonConfiguration(
            exeatStateDir: exeatStateDir,
            exeatHealthURL: URL(string: "http://127.0.0.1:17331/v1/health"),
            musterbookHome: musterbookHome,
            planloopListen: planloopListen,
            planloopHealthURL: URL(string: "http://\(planloopListen)/v1/health"),
            planloopSocket: planloopSocket,
            runtimeDir: runtimeDir
        )
    }

    public var exeatSocketURL: URL {
        exeatStateDir.appendingPathComponent("exeat.sock", isDirectory: false)
    }

    public func pidFileURL(for kind: DaemonKind) -> URL {
        runtimeDir.appendingPathComponent("\(kind.rawValue).pid", isDirectory: false)
    }

    public func logFileURL(for kind: DaemonKind) -> URL {
        runtimeDir.appendingPathComponent("\(kind.rawValue).log", isDirectory: false)
    }

    /// CLI arguments for launching each helper.
    public func launchArguments(for kind: DaemonKind) -> [String] {
        switch kind {
        case .exeat:
            return ["daemon", "--state", exeatStateDir.path]
        case .musterbook:
            return ["--root", musterbookHome.path, "watch"]
        case .planloopd:
            return []
        }
    }

    /// Optional one-shot idempotent setup command run before starting a helper.
    public func preflightArguments(for kind: DaemonKind) -> [String]? {
        switch kind {
        case .musterbook:
            return ["--root", musterbookHome.path, "init"]
        case .exeat, .planloopd:
            return nil
        }
    }

    /// Environment passed to a launched helper.
    public func launchEnvironment(
        for kind: DaemonKind,
        baseEnvironment: [String: String],
        augmentedPath: String
    ) -> [String: String] {
        var env = baseEnvironment
        env["PATH"] = augmentedPath
        switch kind {
        case .exeat:
            env["EXEAT_STATE_DIR"] = exeatStateDir.path
        case .musterbook:
            env["MUSTERBOOK_HOME"] = musterbookHome.path
        case .planloopd:
            if env["PLANLOOP_LISTEN"] == nil || env["PLANLOOP_LISTEN"]?.isEmpty == true {
                env["PLANLOOP_LISTEN"] = planloopListen
            }
            env["EXEAT_STATE_DIR"] = exeatStateDir.path
            env["MUSTERBOOK_HOME"] = musterbookHome.path
        }
        return env
    }

    /// Exponential backoff delay for restart attempt (1-based).
    public func restartDelay(forAttempt attempt: Int) -> Duration {
        let clampedAttempt = max(1, min(attempt, 10))
        let multiplier = Int64(1 << (clampedAttempt - 1))
        let baseNanos = durationToNanoseconds(restartBackoffBase)
        let maxNanos = durationToNanoseconds(maxRestartBackoff)
        let (product, overflow) = baseNanos.multipliedReportingOverflow(by: multiplier)
        let target = overflow ? maxNanos : min(product, maxNanos)
        return .nanoseconds(target)
    }

    private func durationToNanoseconds(_ duration: Duration) -> Int64 {
        let (seconds, attoseconds) = duration.components
        let secNanos = seconds.multipliedReportingOverflow(by: 1_000_000_000)
        let subNanos = attoseconds / 1_000_000_000
        if secNanos.overflow { return Int64.max }
        let total = secNanos.partialValue.addingReportingOverflow(subNanos)
        return total.overflow ? Int64.max : total.partialValue
    }
}

// MARK: - Health probing

/// Checks whether a local helper is already running and healthy.
public protocol DaemonHealthProbing: Sendable {
    func isHealthy(_ kind: DaemonKind) async -> Bool
}

/// Real health probe using Unix sockets, localhost HTTP /v1/health, and PID files.
public struct LiveDaemonHealthProbe: DaemonHealthProbing {
    public let configuration: DaemonConfiguration
    private let session: URLSession

    public init(configuration: DaemonConfiguration) {
        self.configuration = configuration
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 1.5
        sessionConfig.timeoutIntervalForResource = 2.0
        self.session = URLSession(configuration: sessionConfig)
    }

    public func isHealthy(_ kind: DaemonKind) async -> Bool {
        switch kind {
        case .exeat:
            if Self.probeUnixSocketHealth(path: configuration.exeatSocketURL.path) {
                return true
            }
            if let url = configuration.exeatHealthURL {
                return await probeHTTPHealth(url: url)
            }
            return false

        case .planloopd:
            if await probeHTTPHealth(url: configuration.planloopHealthURL) {
                return true
            }
            if let socket = configuration.planloopSocket,
               Self.probeUnixSocketHealth(path: socket.path) {
                return true
            }
            return false

        case .musterbook:
            return Self.isPIDFileAlive(configuration.pidFileURL(for: .musterbook))
        }
    }

    private func probeHTTPHealth(url: URL) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 1.5
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200..<300).contains(http.statusCode)
        } catch {
            return false
        }
    }

    /// Sends a minimal HTTP/1.1 GET /v1/health over a local Unix domain socket.
    public static func probeUnixSocketHealth(path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        withUnsafePointer(to: &timeout) { ptr in
            _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
            _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = Array(path.utf8)
        guard pathBytes.count < maxLen else { return false }
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
            rawBuf.copyBytes(from: pathBytes)
            rawBuf[pathBytes.count] = 0
        }

        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return false }

        let req = "GET /v1/health HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n"
        let sent = req.withCString { cstr in
            send(fd, cstr, strlen(cstr), 0)
        }
        guard sent > 0 else { return false }

        var buffer = [UInt8](repeating: 0, count: 512)
        let count = recv(fd, &buffer, buffer.count, 0)
        guard count > 0 else { return false }
        let response = String(decoding: buffer[0..<count], as: UTF8.self)
        return response.hasPrefix("HTTP/1.1 200") || response.hasPrefix("HTTP/1.0 200")
    }

    /// True when the PID file contains a positive PID whose process is currently alive.
    public static func isPIDFileAlive(_ url: URL) -> Bool {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 0 else {
            return false
        }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }
}

// MARK: - Process launching abstraction

/// A handle to a single launched child process.
public protocol DaemonProcessHandle: AnyObject, Sendable {
    var processIdentifier: Int32 { get }
    var isRunning: Bool { get }
    func terminate()
    func forceKill()
}

/// Launches long-running daemons and one-shot preflight commands.
public protocol DaemonProcessLaunching: Sendable {
    func runPreflight(
        executable: URL,
        arguments: [String],
        environment: [String: String]
    ) async throws

    func launch(
        kind: DaemonKind,
        executable: URL,
        arguments: [String],
        environment: [String: String],
        logFile: URL,
        onTerminate: @escaping @Sendable (Int32) -> Void
    ) throws -> any DaemonProcessHandle
}

/// Production Foundation.Process handle.
public final class LiveDaemonProcessHandle: DaemonProcessHandle, @unchecked Sendable {
    private let process: Process
    private let logHandle: FileHandle?

    init(process: Process, logHandle: FileHandle?) {
        self.process = process
        self.logHandle = logHandle
    }

    public var processIdentifier: Int32 { process.processIdentifier }
    public var isRunning: Bool { process.isRunning }

    public func terminate() {
        if process.isRunning {
            process.terminate()
        }
    }

    public func forceKill() {
        let pid = process.processIdentifier
        if process.isRunning, pid > 0 {
            kill(pid, SIGKILL)
        }
    }

    func closeLog() {
        try? logHandle?.close()
    }
}

/// Production process launcher backed by Foundation.Process.
public struct LiveDaemonProcessLauncher: DaemonProcessLaunching {
    public init() {}

    public func runPreflight(
        executable: URL,
        arguments: [String],
        environment: [String: String]
    ) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = environment
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { proc in
                if proc.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: NSError(
                        domain: "KipLocalDaemons",
                        code: Int(proc.terminationStatus),
                        userInfo: [NSLocalizedDescriptionKey: "\(executable.lastPathComponent) init exited with status \(proc.terminationStatus)"]
                    ))
                }
            }
            do {
                try process.run()
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    public func launch(
        kind: DaemonKind,
        executable: URL,
        arguments: [String],
        environment: [String: String],
        logFile: URL,
        onTerminate: @escaping @Sendable (Int32) -> Void
    ) throws -> any DaemonProcessHandle {
        let fm = FileManager.default
        let logDir = logFile.deletingLastPathComponent()
        try fm.createDirectory(at: logDir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: logFile.path) {
            fm.createFile(atPath: logFile.path, contents: nil)
        }
        let logHandle = try FileHandle(forWritingTo: logFile)
        try logHandle.seekToEnd()

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardOutput = logHandle
        process.standardError = logHandle

        let handle = LiveDaemonProcessHandle(process: process, logHandle: logHandle)
        process.terminationHandler = { proc in
            handle.closeLog()
            onTerminate(proc.terminationStatus)
        }

        try process.run()
        return handle
    }
}

// MARK: - Supervisor

/// Starts, monitors, restarts on crash, and gracefully stops exeat, musterbook, and planloopd.
/// Detects already-running daemons so Kip never spawns duplicates or stops processes it does not own.
@Observable
@MainActor
public final class LocalDaemonManager {
    public private(set) var states: [DaemonKind: DaemonState]
    public private(set) var lastUpdated: Date?

    public var status: LocalServicesStatus {
        LocalServicesStatus(states: states)
    }

    public let configuration: DaemonConfiguration
    private let locator: DaemonBinaryLocator
    private let healthProbe: any DaemonHealthProbing
    private let launcher: any DaemonProcessLaunching

    private var handles: [DaemonKind: any DaemonProcessHandle] = [:]
    private var restartTasks: [DaemonKind: Task<Void, Never>] = [:]
    private var restartAttempts: [DaemonKind: Int] = [:]
    private var isActive = false
    private var isShuttingDown = false
    private var isStartingAll = false

    public init(
        configuration: DaemonConfiguration = .standard(),
        locator: DaemonBinaryLocator = DaemonBinaryLocator(),
        healthProbe: (any DaemonHealthProbing)? = nil,
        launcher: any DaemonProcessLaunching = LiveDaemonProcessLauncher()
    ) {
        self.configuration = configuration
        self.locator = locator
        self.healthProbe = healthProbe ?? LiveDaemonHealthProbe(configuration: configuration)
        self.launcher = launcher
        self.states = Dictionary(uniqueKeysWithValues: DaemonKind.allCases.map { ($0, .stopped) })
    }

    /// Starts all three helpers in dependency order (exeat -> musterbook -> planloopd).
    /// Safe to call repeatedly; already-running helpers are adopted without spawning duplicates.
    public func startAll() async {
        guard !isStartingAll else { return }
        isStartingAll = true
        isShuttingDown = false
        isActive = true
        defer {
            isStartingAll = false
            lastUpdated = Date()
        }

        try? FileManager.default.createDirectory(at: configuration.runtimeDir, withIntermediateDirectories: true)

        let resolved = resolveAllBinaries()
        let augmentedPath = locator.augmentedPath(for: resolved)

        for kind in DaemonKind.allCases {
            if isShuttingDown { break }
            await startDaemon(kind, resolvedBinaries: resolved, augmentedPath: augmentedPath)
        }
    }

    /// Stops all Kip-managed helpers gracefully in reverse order (planloopd -> musterbook -> exeat).
    /// Externally running helpers are left untouched.
    public func stopAll() async {
        isShuttingDown = true
        isActive = false
        cancelAllRestartTasks()

        for kind in DaemonKind.shutdownOrder {
            await stopManagedDaemon(kind)
        }

        restartAttempts.removeAll()
        isShuttingDown = false
        lastUpdated = Date()
    }

    /// Synchronous best-effort shutdown for NSApplication.willTerminateNotification.
    public func stopAllSynchronously() {
        isShuttingDown = true
        isActive = false
        cancelAllRestartTasks()

        for kind in DaemonKind.shutdownOrder {
            guard let handle = handles.removeValue(forKey: kind) else { continue }
            handle.terminate()
            let deadline = Date().addingTimeInterval(0.5)
            while handle.isRunning && Date() < deadline {
                usleep(20_000)
            }
            if handle.isRunning {
                handle.forceKill()
            }
            removePIDFile(for: kind)
            states[kind] = .stopped
        }
        restartAttempts.removeAll()
        lastUpdated = Date()
    }

    /// Restarts Kip-managed helpers and re-probes any external ones.
    public func restartAll() async {
        await stopAll()
        await startAll()
    }

    /// Refreshes status by probing health of each helper without spawning new processes.
    public func refreshStatus() async {
        for kind in DaemonKind.allCases {
            if let handle = handles[kind], handle.isRunning {
                let healthy: Bool
                if kind == .musterbook {
                    healthy = true
                } else {
                    healthy = await healthProbe.isHealthy(kind)
                }
                if healthy {
                    states[kind] = .running(ownership: .managed)
                    continue
                }
            }
            if await healthProbe.isHealthy(kind) {
                states[kind] = .running(ownership: .external)
            } else if case .running = states[kind] {
                states[kind] = .stopped
            }
        }
        lastUpdated = Date()
    }

    // MARK: - Internal lifecycle

    private func resolveAllBinaries() -> [DaemonKind: URL] {
        var result: [DaemonKind: URL] = [:]
        for kind in DaemonKind.allCases {
            if let url = locator.locate(kind) {
                result[kind] = url
            }
        }
        return result
    }

    private func startDaemon(
        _ kind: DaemonKind,
        resolvedBinaries: [DaemonKind: URL],
        augmentedPath: String
    ) async {
        restartTasks[kind]?.cancel()
        restartTasks[kind] = nil

        if let existing = handles[kind], existing.isRunning {
            states[kind] = .running(ownership: .managed)
            return
        }

        if await healthProbe.isHealthy(kind) {
            states[kind] = .running(ownership: .external)
            restartAttempts[kind] = 0
            return
        }

        guard let executable = resolvedBinaries[kind] ?? locator.locate(kind) else {
            states[kind] = .unavailable("\(kind.binaryName) was not found on this Mac.")
            return
        }

        states[kind] = .starting

        let env = configuration.launchEnvironment(
            for: kind,
            baseEnvironment: locator.environment,
            augmentedPath: augmentedPath
        )

        if let preflightArgs = configuration.preflightArguments(for: kind) {
            _ = try? await launcher.runPreflight(
                executable: executable,
                arguments: preflightArgs,
                environment: env
            )
        }

        let logFile = configuration.logFileURL(for: kind)
        let args = configuration.launchArguments(for: kind)

        do {
            let handle = try launcher.launch(
                kind: kind,
                executable: executable,
                arguments: args,
                environment: env,
                logFile: logFile
            ) { [weak self] exitStatus in
                Task { @MainActor [weak self] in
                    self?.handleProcessTermination(kind: kind, exitStatus: exitStatus)
                }
            }
            handles[kind] = handle
            writePIDFile(handle.processIdentifier, for: kind)

            let becameHealthy = await waitForHealth(kind: kind, handle: handle)
            if isShuttingDown { return }

            if becameHealthy {
                states[kind] = .running(ownership: .managed)
                restartAttempts[kind] = 0
            } else if !handle.isRunning {
                handles[kind] = nil
                removePIDFile(for: kind)
                if case .restarting = states[kind] {
                    // Termination handler already scheduled a restart.
                } else if case .failed = states[kind] {
                    // Already marked failed.
                } else {
                    states[kind] = .failed("Exited before becoming ready.")
                }
            } else {
                await stopManagedDaemon(kind)
                states[kind] = .failed("Did not respond in time.")
            }
        } catch {
            states[kind] = .failed(error.localizedDescription)
        }
    }

    private func waitForHealth(kind: DaemonKind, handle: any DaemonProcessHandle) async -> Bool {
        if kind == .musterbook {
            try? await Task.sleep(for: configuration.processSettleDelay)
            return handle.isRunning && !isShuttingDown
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: configuration.healthTimeout)
        while clock.now < deadline {
            if isShuttingDown || !handle.isRunning {
                return false
            }
            if await healthProbe.isHealthy(kind) {
                return true
            }
            try? await Task.sleep(for: configuration.healthPollInterval)
        }
        guard handle.isRunning else { return false }
        return await healthProbe.isHealthy(kind)
    }

    private func stopManagedDaemon(_ kind: DaemonKind) async {
        restartTasks[kind]?.cancel()
        restartTasks[kind] = nil

        guard let handle = handles.removeValue(forKey: kind) else {
            if case .running(.external) = states[kind] {
                return
            }
            states[kind] = .stopped
            return
        }

        handle.terminate()

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: configuration.gracefulShutdownTimeout)
        while handle.isRunning && clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        if handle.isRunning {
            handle.forceKill()
        }

        removePIDFile(for: kind)
        states[kind] = .stopped
    }

    private func handleProcessTermination(kind: DaemonKind, exitStatus: Int32) {
        guard handles[kind] != nil else { return }
        handles[kind] = nil
        removePIDFile(for: kind)

        guard isActive && !isShuttingDown else {
            states[kind] = .stopped
            return
        }

        let nextAttempt = (restartAttempts[kind] ?? 0) + 1
        restartAttempts[kind] = nextAttempt

        guard nextAttempt <= configuration.maxRestartAttempts else {
            states[kind] = .failed("Stopped unexpectedly (exit \(exitStatus)) after \(configuration.maxRestartAttempts) restarts.")
            lastUpdated = Date()
            return
        }

        states[kind] = .restarting(attempt: nextAttempt)
        lastUpdated = Date()

        let delay = configuration.restartDelay(forAttempt: nextAttempt)
        restartTasks[kind]?.cancel()
        restartTasks[kind] = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, self.isActive, !self.isShuttingDown else { return }
            let resolved = self.resolveAllBinaries()
            let augmentedPath = self.locator.augmentedPath(for: resolved)
            await self.startDaemon(kind, resolvedBinaries: resolved, augmentedPath: augmentedPath)
            self.lastUpdated = Date()
        }
    }

    private func cancelAllRestartTasks() {
        for task in restartTasks.values {
            task.cancel()
        }
        restartTasks.removeAll()
    }

    private func writePIDFile(_ pid: Int32, for kind: DaemonKind) {
        guard pid > 0 else { return }
        let url = configuration.pidFileURL(for: kind)
        try? FileManager.default.createDirectory(at: configuration.runtimeDir, withIntermediateDirectories: true)
        try? "\(pid)\n".write(to: url, atomically: true, encoding: .utf8)
    }

    private func removePIDFile(for kind: DaemonKind) {
        try? FileManager.default.removeItem(at: configuration.pidFileURL(for: kind))
    }
}

#endif

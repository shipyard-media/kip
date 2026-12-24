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
        case .exeat: return "Workspace"
        case .musterbook: return "Memory"
        case .planloopd: return "Assistant"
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
    /// Kip is restarting all of them (Restart Services, the Doctor): until each answers again,
    /// they're restarting, not running, even while an old one is still on its way out (kip#150).
    public let restarting: Bool

    public init(states: [DaemonKind: DaemonState], restarting: Bool = false) {
        self.states = states
        self.restarting = restarting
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
        !restarting && orderedStates.allSatisfy { $0.1.isRunning }
    }

    public var isBusy: Bool {
        restarting || orderedStates.contains { $0.1.isBusy }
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
        if restarting || orderedStates.contains(where: { if case .restarting = $0.1 { return true }; return false }) {
            return "Restarting\u{2026}"
        }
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
        if restarting {
            return "Restarting your Mac\u{2019}s background services\u{2026}"
        }
        if isBusy {
            if let restarting = orderedStates.first(where: { if case .restarting = $0.1 { return true }; return false }) {
                return "Restarting \(restarting.0.displayName.lowercased()) automatically\u{2026}"
            }
            return "Starting your Mac\u{2019}s background services\u{2026}"
        }
        if let firstProblem = orderedStates.first(where: { $0.1.hasProblem }) {
            // Plain words only: the reason names Kip's helpers and goes to the Doctor's
            // diagnostics, never into Settings.
            switch firstProblem.1 {
            case .unavailable:
                return "\(firstProblem.0.displayName) is missing from this copy of Kip. Open Doctor to see how to fix it."
            case .failed:
                return "\(firstProblem.0.displayName) isn\u{2019}t running. Open Doctor to fix it."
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

    /// Kip's own helper for Apple Contacts, Notes and Reminders, in this app only
    /// (`Contents/Helpers/kip-connections`). The agent starts it, so Kip tells it where.
    public func connectionsHelper(fileManager: FileManager = .default) -> URL? {
        guard let bundleURL else { return nil }
        let helper = bundleURL.appendingPathComponent("Contents/Helpers/kip-connections", isDirectory: false)
        return fileManager.isExecutableFile(atPath: helper.path) ? helper : nil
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
    /// The agent's home folder (PLANLOOP_HOME, default ~/Planloop), which holds config.yaml.
    public let planloopHome: URL
    public let planloopListen: String
    public let planloopHealthURL: URL
    public let planloopSocket: URL?
    public let runtimeDir: URL
    public let healthTimeout: Duration
    /// The longest a first start may take while the workspace says it's still building what it
    /// needs. That is a download, so it takes minutes on a slow connection (exeat#76).
    public let firstStartTimeout: Duration
    public let healthPollInterval: Duration
    public let processSettleDelay: Duration
    public let preflightTimeout: Duration
    public let gracefulShutdownTimeout: Duration
    public let maxRestartAttempts: Int
    public let restartBackoffBase: Duration
    public let maxRestartBackoff: Duration
    public let stabilityWindow: Duration

    public init(
        exeatStateDir: URL,
        exeatHealthURL: URL? = URL(string: "http://127.0.0.1:17331/v1/health"),
        musterbookHome: URL,
        planloopHome: URL? = nil,
        planloopListen: String = "127.0.0.1:7878",
        planloopHealthURL: URL? = nil,
        planloopSocket: URL? = nil,
        runtimeDir: URL,
        healthTimeout: Duration = .seconds(15),
        healthPollInterval: Duration = .milliseconds(250),
        processSettleDelay: Duration = .milliseconds(250),
        preflightTimeout: Duration = .seconds(10),
        gracefulShutdownTimeout: Duration = .seconds(5),
        maxRestartAttempts: Int = 5,
        restartBackoffBase: Duration = .seconds(1),
        maxRestartBackoff: Duration = .seconds(30),
        stabilityWindow: Duration = .seconds(30),
        firstStartTimeout: Duration = .seconds(20 * 60)
    ) {
        self.exeatStateDir = exeatStateDir
        self.exeatHealthURL = exeatHealthURL
        self.musterbookHome = musterbookHome
        self.planloopHome = planloopHome
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Planloop", isDirectory: true)
        self.planloopListen = planloopListen
        self.planloopHealthURL = planloopHealthURL
            ?? URL(string: "http://\(planloopListen)/v1/health")
            ?? URL(string: "http://127.0.0.1:7878/v1/health")!
        self.planloopSocket = planloopSocket
        self.runtimeDir = runtimeDir
        self.healthTimeout = healthTimeout
        self.firstStartTimeout = firstStartTimeout
        self.healthPollInterval = healthPollInterval
        self.processSettleDelay = processSettleDelay
        self.preflightTimeout = preflightTimeout
        self.gracefulShutdownTimeout = gracefulShutdownTimeout
        self.maxRestartAttempts = maxRestartAttempts
        self.restartBackoffBase = restartBackoffBase
        self.maxRestartBackoff = maxRestartBackoff
        self.stabilityWindow = stabilityWindow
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

        let planloopHome = environment["PLANLOOP_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? homeDirectory.appendingPathComponent("Planloop", isDirectory: true)

        let planloopListen = environment["PLANLOOP_LISTEN"].flatMap { $0.isEmpty ? nil : $0 }
            ?? "127.0.0.1:7878"

        let planloopSocket = environment["PLANLOOP_SOCKET"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? appSupport.appendingPathComponent("Planloop/planloop.sock", isDirectory: false)

        let runtimeDir = appSupport.appendingPathComponent("Kip/run", isDirectory: true)

        return DaemonConfiguration(
            exeatStateDir: exeatStateDir,
            exeatHealthURL: URL(string: "http://127.0.0.1:17331/v1/health"),
            musterbookHome: musterbookHome,
            planloopHome: planloopHome,
            planloopListen: planloopListen,
            planloopHealthURL: URL(string: "http://\(planloopListen)/v1/health"),
            planloopSocket: planloopSocket,
            runtimeDir: runtimeDir
        )
    }

    /// There while the workspace builds what it needs before it can answer; holds the process id
    /// of the one building.
    public var exeatPreparingURL: URL {
        exeatStateDir.appendingPathComponent("preparing", isDirectory: false)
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
            return launchArguments(for: kind, exeatPolicy: nil)
        case .musterbook:
            return ["--root", musterbookHome.path, "watch"]
        case .planloopd:
            return []
        }
    }

    /// CLI arguments for launching a helper, passing the prepared sandbox policy to exeat.
    public func launchArguments(for kind: DaemonKind, exeatPolicy: URL?) -> [String] {
        launchArguments(for: kind, exeatPolicies: exeatPolicy.map { [$0] } ?? [])
    }

    /// CLI arguments for launching a helper, passing one or more prepared sandbox policies to exeat.
    public func launchArguments(for kind: DaemonKind, exeatPolicies: [URL]) -> [String] {
        switch kind {
        case .exeat:
            // Always Apple's container tool: when it can't be used, the sandbox says so and the
            // Doctor offers the fix. Kip never runs on anything else.
            var args = ["daemon", "--state", exeatStateDir.path, "--backend", "apple"]
            for policy in exeatPolicies {
                args += ["--policy", policy.path]
            }
            return args
        case .musterbook, .planloopd:
            return launchArguments(for: kind)
        }
    }

    /// Optional one-shot idempotent setup command run before starting a helper.
    public func preflightArguments(for kind: DaemonKind) -> [String]? {
        switch kind {
        case .musterbook:
            return ["--root", musterbookHome.path, "init"]
        case .exeat:
            // Writes the stock policies and a secrets file when missing; never overwrites.
            return ["init", "--state", exeatStateDir.path]
        case .planloopd:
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
            if env["PLANLOOP_HOME"] == nil || env["PLANLOOP_HOME"]?.isEmpty == true {
                env["PLANLOOP_HOME"] = planloopHome.path
            }
            if env["PLANLOOP_LISTEN"] == nil || env["PLANLOOP_LISTEN"]?.isEmpty == true {
                env["PLANLOOP_LISTEN"] = planloopListen
            }
            if let planloopSocket, env["PLANLOOP_SOCKET"] == nil || env["PLANLOOP_SOCKET"]?.isEmpty == true {
                env["PLANLOOP_SOCKET"] = planloopSocket.path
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

// MARK: - Process inspection (external daemon & PID identity validation)

/// Inspects live OS processes to verify PID identity and detect externally started helpers.
public protocol DaemonProcessInspecting: Sendable {
    /// True when the given PID is alive AND its command line contains every expected token.
    func isProcessMatching(pid: Int32, expectedCommandTokens: [String]) async -> Bool
    /// True when any live process on this Mac has a command line containing every expected token.
    func hasRunningProcess(matchingCommandTokens: [String]) async -> Bool
    /// Like `hasRunningProcess(matchingCommandTokens:)`, and the command line also passes
    /// `--root <rootArgument>` (or `--root=<rootArgument>`).
    func hasRunningProcess(matchingCommandTokens: [String], rootArgument: String) async -> Bool
}

public extension DaemonProcessInspecting {
    /// Test doubles that only know tokens: match on the tokens alone.
    func hasRunningProcess(matchingCommandTokens: [String], rootArgument: String) async -> Bool {
        await hasRunningProcess(matchingCommandTokens: matchingCommandTokens)
    }
}

/// Production process inspector backed by /bin/ps run off the main actor (no shell).
public struct LiveDaemonProcessInspector: DaemonProcessInspecting {
    public init() {}

    public func isProcessMatching(pid: Int32, expectedCommandTokens: [String]) async -> Bool {
        guard pid > 0 else { return false }
        return await Task.detached(priority: .utility) {
            guard kill(pid, 0) == 0 || errno == EPERM else { return false }
            guard let output = Self.runPS(arguments: ["-p", String(pid), "-o", "command="]) else {
                return false
            }
            let line = output.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return false }
            return Self.commandLine(line, matches: expectedCommandTokens)
        }.value
    }

    public func hasRunningProcess(matchingCommandTokens: [String]) async -> Bool {
        return await Task.detached(priority: .utility) {
            guard let output = Self.runPS(arguments: ["-eo", "command="]) else {
                return false
            }
            for rawLine in output.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if Self.commandLine(line, matches: matchingCommandTokens) {
                    return true
                }
            }
            return false
        }.value
    }

    public func hasRunningProcess(matchingCommandTokens: [String], rootArgument: String) async -> Bool {
        return await Task.detached(priority: .utility) {
            guard let output = Self.runPS(arguments: ["-eo", "command="]) else {
                return false
            }
            for rawLine in output.split(whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
                if Self.commandLine(line, matches: matchingCommandTokens),
                   Self.commandLine(line, passesRoot: rootArgument) {
                    return true
                }
            }
            return false
        }.value
    }

    /// True when the command line passes `--root <path>` or `--root=<path>` for this exact
    /// folder (a trailing slash aside). Checked on the text, so a folder with spaces still
    /// matches.
    public static func commandLine(_ line: String, passesRoot root: String) -> Bool {
        var wanted = root
        while wanted.count > 1, wanted.hasSuffix("/") { wanted.removeLast() }
        guard !wanted.isEmpty else { return false }
        for form in ["--root \(wanted)", "--root=\(wanted)", "--root \(wanted)/", "--root=\(wanted)/"] {
            var search = line[...]
            while let found = search.range(of: form) {
                let after = found.upperBound
                if after == line.endIndex || line[after] == " " || line[after] == "\t" {
                    return true
                }
                search = line[after...]
            }
        }
        return false
    }

    /// Matches a command line on whole whitespace-separated tokens: the executable's file name
    /// must equal the first token (e.g. "musterbook"), and each remaining token must appear as a
    /// whole argument (e.g. "watch"). Plain substring matching would wrongly match unrelated
    /// commands such as "less /tmp/musterbook/watch.log".
    public static func commandLine(_ line: String, matches tokens: [String]) -> Bool {
        guard !line.isEmpty, !tokens.isEmpty else { return false }
        let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let executable = parts.first else { return false }
        let executableName = (executable as NSString).lastPathComponent.lowercased()
        guard executableName == tokens[0].lowercased() else { return false }
        let arguments = Set(parts.dropFirst().map { $0.lowercased() })
        return tokens.dropFirst().allSatisfy { arguments.contains($0.lowercased()) }
    }

    private static func runPS(arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - Health probing

/// Checks whether a local helper is already running and healthy.
public protocol DaemonHealthProbing: Sendable {
    func isHealthy(_ kind: DaemonKind) async -> Bool
}

/// Real health probe using Unix sockets (off main actor, SO_NOSIGPIPE), localhost HTTP, and process inspection.
public struct LiveDaemonHealthProbe: DaemonHealthProbing {
    public let configuration: DaemonConfiguration
    private let session: URLSession
    private let processInspector: any DaemonProcessInspecting

    public init(
        configuration: DaemonConfiguration,
        processInspector: any DaemonProcessInspecting = LiveDaemonProcessInspector()
    ) {
        self.configuration = configuration
        self.processInspector = processInspector
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 1.5
        sessionConfig.timeoutIntervalForResource = 2.0
        self.session = URLSession(configuration: sessionConfig)
    }

    public func isHealthy(_ kind: DaemonKind) async -> Bool {
        switch kind {
        case .exeat:
            if await Self.probeUnixSocketHealthAsync(path: configuration.exeatSocketURL.path) {
                return true
            }
            if let url = configuration.exeatHealthURL {
                return await probeHTTPHealth(url: url, acceptPlanloopUnauthorized: false)
            }
            return false

        case .planloopd:
            // Probe the local Unix domain socket: planloopd serves /v1/health with 200 OK
            // without bearer auth on its Unix socket, whereas its TCP listener requires a token.
            // With a socket configured, only the socket counts: another planloopd (a test one, or
            // one with its own folder) answering on the same TCP port isn't this Mac's agent, and
            // counting it as running left Kip unable to pair while showing "Running" (kip#108).
            if let socket = configuration.planloopSocket {
                return await Self.probeUnixSocketHealthAsync(path: socket.path)
            }
            return await probeHTTPHealth(url: configuration.planloopHealthURL, acceptPlanloopUnauthorized: true)

        case .musterbook:
            // First validate our own PID file (rejecting stale/reused PIDs belonging to another process).
            if let pid = Self.readPID(from: configuration.pidFileURL(for: .musterbook)) {
                if await processInspector.isProcessMatching(pid: pid, expectedCommandTokens: ["musterbook", "watch"]) {
                    return true
                }
            }
            // Also adopt a musterbook watch started outside Kip, but only one watching Kip's own
            // memory folder: a stray or test watcher of another folder must not stand in for it,
            // or notes saved in Kip's folder would go unindexed.
            return await processInspector.hasRunningProcess(
                matchingCommandTokens: ["musterbook", "watch"],
                rootArgument: configuration.musterbookHome.path
            )
        }
    }

    private func probeHTTPHealth(url: URL, acceptPlanloopUnauthorized: Bool) async -> Bool {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 1.5
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            if (200..<300).contains(http.statusCode) { return true }
            if acceptPlanloopUnauthorized && http.statusCode == 401 {
                let challenge = http.value(forHTTPHeaderField: "WWW-Authenticate")?.lowercased() ?? ""
                if challenge.contains("planloop") {
                    return true
                }
            }
            return false
        } catch {
            return false
        }
    }

    /// Runs the blocking Unix socket health check off the main actor.
    public static func probeUnixSocketHealthAsync(path: String) async -> Bool {
        await Task.detached(priority: .utility) {
            Self.probeUnixSocketHealth(path: path)
        }.value
    }

    /// Sends a minimal HTTP/1.1 GET /v1/health over a local Unix domain socket.
    /// Sets SO_NOSIGPIPE so a peer closing between connect() and send() never kills the process.
    public static func probeUnixSocketHealth(path: String) -> Bool {
        guard FileManager.default.fileExists(atPath: path) else { return false }

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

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

    /// Reads a positive PID from a PID file, or nil if missing/invalid.
    public static func readPID(from url: URL) -> Int32? {
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 0 else {
            return nil
        }
        return pid
    }

    /// True when the PID file contains a positive PID whose process is currently alive.
    public static func isPIDFileAlive(_ url: URL) -> Bool {
        guard let pid = readPID(from: url) else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }
}

// MARK: - Process launching abstraction

/// A handle to a single launched child process.
public protocol DaemonProcessHandle: AnyObject, Sendable {
    var processIdentifier: Int32 { get }
    var isRunning: Bool { get }
    var exitCode: Int32? { get }
    func terminate()
    func forceKill()
}

/// Launches long-running daemons and one-shot preflight commands.
public protocol DaemonProcessLaunching: Sendable {
    func runPreflight(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        timeout: Duration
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
    public var exitCode: Int32? { process.isRunning ? nil : process.terminationStatus }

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
        environment: [String: String],
        timeout: Duration
    ) async throws {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        final class OnceBox: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Void, Error>?
            /// A result that arrived before the continuation was stored (e.g. cancellation).
            private var earlyResult: Result<Void, Error>?
            private var finished = false
            func set(_ c: CheckedContinuation<Void, Error>) {
                let early: Result<Void, Error>? = lock.withLock {
                    defer { earlyResult = nil }
                    return earlyResult
                }
                if let early {
                    c.resume(with: early)
                } else {
                    lock.withLock { continuation = c }
                }
            }
            func resume(with result: Result<Void, Error>) {
                let cont: CheckedContinuation<Void, Error>? = lock.withLock {
                    guard !finished else { return nil }
                    finished = true
                    defer { continuation = nil }
                    if continuation == nil { earlyResult = result }
                    return continuation
                }
                cont?.resume(with: result)
            }
        }

        let box = OnceBox()
        let timeoutTask = Task {
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled && process.isRunning {
                process.terminate()
                box.resume(with: .failure(NSError(
                    domain: "KipLocalDaemons",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: "\(executable.lastPathComponent) preflight timed out"]
                )))
            }
        }
        defer { timeoutTask.cancel() }

        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                box.set(continuation)
                // If the task was already cancelled before the continuation was stored, the
                // cancellation handler ran with nothing to resume; don't start the process and hang.
                if Task.isCancelled {
                    box.resume(with: .failure(CancellationError()))
                    return
                }
                process.terminationHandler = { proc in
                    if proc.terminationStatus == 0 {
                        box.resume(with: .success(()))
                    } else {
                        box.resume(with: .failure(NSError(
                            domain: "KipLocalDaemons",
                            code: Int(proc.terminationStatus),
                            userInfo: [NSLocalizedDescriptionKey: "\(executable.lastPathComponent) init exited with status \(proc.terminationStatus)"]
                        )))
                    }
                }
                do {
                    try process.run()
                } catch {
                    box.resume(with: .failure(error))
                    return
                }
                // Cancelled while launching: stop it so termination resumes promptly.
                if Task.isCancelled, process.isRunning {
                    process.terminate()
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
            box.resume(with: .failure(CancellationError()))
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
        do {
            try logHandle.seekToEnd()
        } catch {
            try? logHandle.close()
            throw error
        }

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

        do {
            try process.run()
        } catch {
            handle.closeLog()
            throw error
        }
        return handle
    }
}

// MARK: - Supervisor

/// Starts, monitors, restarts on crash, and gracefully stops exeat, musterbook, and planloopd.
/// Detects already-running daemons so Kip never spawns duplicates or stops processes it does not own.
@Observable
@MainActor
public final class LocalDaemonManager {
    public private(set) var states: [DaemonKind: DaemonState] {
        didSet { noteServicesComingUp() }
    }
    public private(set) var lastUpdated: Date?
    /// Restart Services (or the Doctor) is under way: from the press until it's done.
    public private(set) var isRestarting = false {
        didSet { noteServicesComingUp() }
    }

    public var status: LocalServicesStatus {
        LocalServicesStatus(states: states, restarting: isRestarting)
    }

    /// While Kip itself starts or restarts the helpers, not reaching the agent on this Mac is
    /// expected: Kip says it's reconnecting, not to quit (kip#150).
    private func noteServicesComingUp() {
        LocalServicesActivity.comingUp = isRestarting || states.values.contains { $0.isBusy }
    }

    public let configuration: DaemonConfiguration
    private let locator: DaemonBinaryLocator
    private let healthProbe: any DaemonHealthProbing
    private let launcher: any DaemonProcessLaunching

    private struct ManagedLaunch {
        let id: UUID
        let handle: any DaemonProcessHandle
        let generation: UInt64
        /// True while this launch is being stopped on purpose; its exit must not trigger a restart.
        var stopping: Bool = false
    }

    private var activeLaunches: [DaemonKind: ManagedLaunch] = [:]
    private var loadedExeatPolicies: [URL] = []
    /// The sandbox wouldn't start with its companion policies (one disagrees with the main
    /// policy, exeat#59), so it runs with the main policy alone until the next restart.
    private var exeatWithoutCompanions = false
    /// Companion policies (like `agy.yaml`) left out of the running sandbox, by file name.
    public private(set) var exeatPoliciesLeftOut: [String] = []
    private var restartTasks: [DaemonKind: (id: UUID, task: Task<Void, Never>)] = [:]
    private var stabilityTasks: [DaemonKind: Task<Void, Never>] = [:]
    private var restartAttempts: [DaemonKind: Int] = [:]
    private var lifecycleGeneration: UInt64 = 0
    private var isActive = false
    /// Terminal: set by stopAllSynchronously() on quit. Nothing starts afterwards.
    private var isTerminating = false
    /// Kinds whose startDaemon is currently in progress, so concurrent starts never spawn duplicates.
    private var startsInProgress: Set<DaemonKind> = []
    private var startWaiters: [DaemonKind: [CheckedContinuation<Void, Never>]] = [:]
    /// Number of stopAll() calls still waiting for helpers to exit.
    private var stopsInFlight = 0
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []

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
        // A start requested while stopAll() is still waiting for helpers to exit runs after the
        // stop finishes, so the stop can't adopt-then-kill or clobber the new launches.
        while stopsInFlight > 0 {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                stopWaiters.append(cont)
            }
        }
        guard !isTerminating else { return }
        // Only bump the generation on a stopped -> active transition. Repeated or concurrent
        // startAll() calls while already active keep the current generation, so existing launches
        // stay supervised and an earlier in-flight start never sees itself as stale.
        if !isActive {
            lifecycleGeneration &+= 1
            isActive = true
        }
        let generation = lifecycleGeneration
        defer { lastUpdated = Date() }

        try? FileManager.default.createDirectory(at: configuration.runtimeDir, withIntermediateDirectories: true)

        let resolved = resolveAllBinaries()
        let augmentedPath = locator.augmentedPath(for: resolved)

        for kind in DaemonKind.allCases {
            guard isCurrentGeneration(generation) else { break }
            await startDaemon(
                kind,
                generation: generation,
                resolvedBinaries: resolved,
                augmentedPath: augmentedPath
            )
        }
    }

    /// Stops all Kip-managed helpers gracefully in reverse order (planloopd -> musterbook -> exeat).
    /// Externally running helpers are left untouched.
    public func stopAll() async {
        stopsInFlight += 1
        lifecycleGeneration &+= 1
        isActive = false
        cancelAllBackgroundTasks()

        for kind in DaemonKind.shutdownOrder {
            await stopManagedDaemon(kind)
        }

        restartAttempts.removeAll()
        lastUpdated = Date()
        stopsInFlight -= 1
        if stopsInFlight == 0 {
            let waiters = stopWaiters
            stopWaiters.removeAll()
            for waiter in waiters { waiter.resume() }
        }
    }

    /// Synchronous best-effort shutdown for NSApplication.willTerminateNotification.
    public func stopAllSynchronously() {
        isTerminating = true
        let quitWaiters = stopWaiters
        stopWaiters.removeAll()
        for waiter in quitWaiters { waiter.resume() }
        lifecycleGeneration &+= 1
        isActive = false
        cancelAllBackgroundTasks()

        for kind in DaemonKind.shutdownOrder {
            guard let launch = activeLaunches.removeValue(forKey: kind) else { continue }
            let handle = launch.handle
            // Also covers launches still exiting from an in-progress stopManagedDaemon.
            handle.terminate()
            let deadline = Date().addingTimeInterval(0.5)
            while handle.isRunning && Date() < deadline {
                usleep(20_000)
            }
            if handle.isRunning {
                handle.forceKill()
            }
            removePIDFile(for: kind)
            if kind == .exeat { loadedExeatPolicies = [] }
            states[kind] = .stopped
        }
        restartAttempts.removeAll()
        lastUpdated = Date()
    }

    /// Reloads managed `exeat` cleanly if companion policy files (`agy.yaml`, `codex.yaml`) were
    /// added or removed on disk. Never interrupts externally owned `exeat`.
    public func reloadExeatIfPoliciesChanged() async {
        guard !isTerminating, isActive else { return }
        guard case .running(ownership: .managed) = states[.exeat] else { return }
        guard let executable = locator.locate(.exeat) else { return }
        let result = await Self.prepareExeatPolicies(stateDir: configuration.exeatStateDir, executable: executable)
        guard !isTerminating, isActive, case .running(ownership: .managed) = states[.exeat] else { return }
        guard case .ready(let prepared) = result else { return }
        let target = usableExeatPolicies(prepared)
        let targetPaths = target.map { $0.standardizedFileURL.path }
        let currentPaths = loadedExeatPolicies.map { $0.standardizedFileURL.path }
        guard targetPaths != currentPaths else { return }

        let generation = lifecycleGeneration
        await stopManagedDaemon(.exeat)
        guard isCurrentGeneration(generation), !isTerminating else { return }
        let resolved = resolveAllBinaries()
        let augmentedPath = locator.augmentedPath(for: resolved)
        await startDaemon(
            .exeat,
            generation: generation,
            resolvedBinaries: resolved,
            augmentedPath: augmentedPath
        )
        lastUpdated = Date()
    }

    /// Restarts Kip-managed helpers and re-probes any external ones.
    public func restartAll() async {
        guard !isTerminating, !isRestarting else { return }
        isRestarting = true
        defer { isRestarting = false }
        // A restart tries the companion policies again; they may agree by now.
        exeatWithoutCompanions = false
        let generationBeforeStop = lifecycleGeneration
        await stopAll()
        // If quit (stopAllSynchronously) or another stop/start happened while stopping, don't
        // spawn helpers again.
        guard !isTerminating else { return }
        guard !isActive, lifecycleGeneration == generationBeforeStop &+ 1 else { return }
        await startAll()
    }

    /// Refreshes status by probing health of each helper without spawning new processes.
    public func refreshStatus() async {
        for kind in DaemonKind.allCases {
            if let launch = activeLaunches[kind], launch.handle.isRunning {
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

    private func isCurrentGeneration(_ generation: UInt64) -> Bool {
        isActive && lifecycleGeneration == generation
    }

    private func resolveAllBinaries() -> [DaemonKind: URL] {
        var result: [DaemonKind: URL] = [:]
        for kind in DaemonKind.allCases {
            if let url = locator.locate(kind) {
                result[kind] = url
            }
        }
        return result
    }

    private func beginStart(_ kind: DaemonKind) async {
        while startsInProgress.contains(kind) {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                startWaiters[kind, default: []].append(cont)
            }
        }
        startsInProgress.insert(kind)
    }

    private func endStart(_ kind: DaemonKind) {
        startsInProgress.remove(kind)
        let waiters = startWaiters.removeValue(forKey: kind) ?? []
        for waiter in waiters { waiter.resume() }
    }

    /// Waits (bounded) until a launch that is being stopped has finished exiting.
    private func waitForStoppingLaunchToExit(_ kind: DaemonKind, launchID: UUID) async {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: configuration.gracefulShutdownTimeout + .seconds(1))
        while clock.now < deadline, let current = activeLaunches[kind], current.id == launchID {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func startDaemon(
        _ kind: DaemonKind,
        generation: UInt64,
        resolvedBinaries: [DaemonKind: URL],
        augmentedPath: String,
        fromRestartTaskID: UUID? = nil
    ) async {
        guard isCurrentGeneration(generation) else { return }
        await beginStart(kind)
        defer { endStart(kind) }
        guard isCurrentGeneration(generation) else { return }

        // A previous launch may still be exiting from a stop; wait for it before starting anew.
        if let existing = activeLaunches[kind], existing.stopping {
            await waitForStoppingLaunchToExit(kind, launchID: existing.id)
            guard isCurrentGeneration(generation) else { return }
        }

        // Never cancel the restart task currently executing this call; only cancel other pending tasks.
        if let existing = restartTasks[kind] {
            if let fromRestartTaskID, existing.id == fromRestartTaskID {
                restartTasks[kind] = nil
            } else {
                existing.task.cancel()
                restartTasks[kind] = nil
            }
        }
        stabilityTasks[kind]?.cancel()
        stabilityTasks[kind] = nil

        if let existing = activeLaunches[kind], existing.handle.isRunning {
            states[kind] = .running(ownership: .managed)
            return
        }

        if kind == .planloopd {
            bootstrapPlanloopConfig()
        }

        if await healthProbe.isHealthy(kind) {
            guard isCurrentGeneration(generation) else { return }
            states[kind] = .running(ownership: .external)
            restartAttempts[kind] = 0
            return
        }
        guard isCurrentGeneration(generation) else { return }

        guard let executable = resolvedBinaries[kind] ?? locator.locate(kind) else {
            states[kind] = .unavailable("\(kind.binaryName) was not found on this Mac.")
            return
        }

        states[kind] = .starting

        var env = configuration.launchEnvironment(
            for: kind,
            baseEnvironment: locator.environment,
            augmentedPath: augmentedPath
        )
        if kind == .planloopd, env["KIP_CONNECTIONS_BIN"]?.isEmpty ?? true, let helper = locator.connectionsHelper() {
            env["KIP_CONNECTIONS_BIN"] = helper.path
        }

        if let preflightArgs = configuration.preflightArguments(for: kind) {
            _ = try? await launcher.runPreflight(
                executable: executable,
                arguments: preflightArgs,
                environment: env,
                timeout: configuration.preflightTimeout
            )
            guard isCurrentGeneration(generation) else { return }
        }

        let logFile = configuration.logFileURL(for: kind)
        var exeatPolicies: [URL] = []
        if kind == .exeat {
            // Fail closed: without --policy the daemon would load the person's own claude.yaml,
            // so if no safe policy can be prepared, exeat is not started at all.
            let prepared = await Self.prepareExeatPolicies(stateDir: configuration.exeatStateDir, executable: executable)
            guard isCurrentGeneration(generation) else { return }
            switch prepared {
            case .ready(let prepared):
                let urls = usableExeatPolicies(prepared)
                exeatPolicies = urls
                loadedExeatPolicies = urls
            case .failed(let reason):
                loadedExeatPolicies = []
                states[kind] = .failed("Could not prepare the sandbox policy for the local agent: \(reason)")
                return
            }
        }
        let args = configuration.launchArguments(for: kind, exeatPolicies: exeatPolicies)
        let launchID = UUID()

        do {
            let handle = try launcher.launch(
                kind: kind,
                executable: executable,
                arguments: args,
                environment: env,
                logFile: logFile
            ) { [weak self] exitStatus in
                Task { @MainActor [weak self] in
                    self?.handleProcessTermination(kind: kind, launchID: launchID, exitStatus: exitStatus)
                }
            }

            activeLaunches[kind] = ManagedLaunch(id: launchID, handle: handle, generation: generation)
            writePIDFile(handle.processIdentifier, for: kind)

            guard isCurrentGeneration(generation) else {
                // A stop raced the spawn: keep it tracked (as stopping) until it exits, so quit
                // can still force-kill it.
                await stopManagedDaemon(kind, expectedLaunchID: launchID)
                return
            }

            let becameHealthy = await waitForHealth(kind: kind, launchID: launchID, generation: generation, handle: handle)

            // If stopAll() or a newer startAll() ran while we waited, terminate this handle cleanly.
            guard isCurrentGeneration(generation) else {
                if activeLaunches[kind]?.id == launchID {
                    await stopManagedDaemon(kind, expectedLaunchID: launchID)
                }
                return
            }

            // If termination already fired and handled this launchID, do not overwrite its state.
            guard activeLaunches[kind]?.id == launchID else { return }

            if becameHealthy {
                states[kind] = .running(ownership: .managed)
                scheduleStabilityReset(for: kind, launchID: launchID, generation: generation)
            } else if !handle.isRunning {
                // Process exited during startup before the async termination callback ran on MainActor.
                handleProcessTermination(kind: kind, launchID: launchID, exitStatus: handle.exitCode ?? 1)
            } else {
                await stopManagedDaemon(kind, expectedLaunchID: launchID)
                if isCurrentGeneration(generation) {
                    states[kind] = .failed("Did not respond in time.")
                }
            }
        } catch {
            guard isCurrentGeneration(generation) else { return }
            states[kind] = .failed(error.localizedDescription)
        }
    }

    /// A fresh agent folder has no config.yaml, and without one every message fails with
    /// "no config.yaml … run planloop init". Write the default when it is missing; never
    /// touch one that is already there. Runs before starting planloopd and when adopting one
    /// that is already running (planloopd re-reads config.yaml on every message).
    private func bootstrapPlanloopConfig() {
        do {
            try PlanloopConfigBootstrap.ensureConfig(in: configuration.planloopHome)
        } catch {
            // Not fatal: planloopd still starts, and reports the missing config itself.
        }
    }

    private func waitForHealth(
        kind: DaemonKind,
        launchID: UUID,
        generation: UInt64,
        handle: any DaemonProcessHandle
    ) async -> Bool {
        if kind == .musterbook {
            try? await Task.sleep(for: configuration.processSettleDelay)
            guard isCurrentGeneration(generation), activeLaunches[kind]?.id == launchID else { return false }
            return handle.isRunning
        }

        let clock = ContinuousClock()
        let started = clock.now
        var deadline = started.advanced(by: configuration.healthTimeout)
        while clock.now < deadline {
            // Its first start on a Mac isn't stuck, only busy: the time to answer counts from
            // when it's done.
            if kind == .exeat, clock.now < started.advanced(by: configuration.firstStartTimeout),
               LiveDaemonHealthProbe.readPID(from: configuration.exeatPreparingURL) == handle.processIdentifier {
                deadline = clock.now.advanced(by: configuration.healthTimeout)
            }
            if !isCurrentGeneration(generation) || activeLaunches[kind]?.id != launchID || !handle.isRunning {
                return false
            }
            if await healthProbe.isHealthy(kind) {
                guard isCurrentGeneration(generation), activeLaunches[kind]?.id == launchID else { return false }
                return handle.isRunning
            }
            try? await Task.sleep(for: configuration.healthPollInterval)
        }
        guard isCurrentGeneration(generation), activeLaunches[kind]?.id == launchID, handle.isRunning else {
            return false
        }
        return await healthProbe.isHealthy(kind)
    }

    private func scheduleStabilityReset(for kind: DaemonKind, launchID: UUID, generation: UInt64) {
        stabilityTasks[kind]?.cancel()
        guard (restartAttempts[kind] ?? 0) > 0 else {
            stabilityTasks[kind] = nil
            return
        }
        let window = configuration.stabilityWindow
        stabilityTasks[kind] = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: window)
            } catch {
                return
            }
            guard let self,
                  self.isCurrentGeneration(generation),
                  let current = self.activeLaunches[kind],
                  current.id == launchID,
                  current.handle.isRunning else { return }
            self.restartAttempts[kind] = 0
        }
    }

    private func stopManagedDaemon(_ kind: DaemonKind, expectedLaunchID: UUID? = nil) async {
        if let existing = restartTasks.removeValue(forKey: kind) {
            existing.task.cancel()
        }
        stabilityTasks.removeValue(forKey: kind)?.cancel()

        guard var current = activeLaunches[kind] else {
            if expectedLaunchID == nil {
                if case .running(.external) = states[kind] {
                    return
                }
                states[kind] = .stopped
            }
            return
        }
        if let expectedLaunchID, current.id != expectedLaunchID {
            return
        }

        // Keep the exiting launch tracked until it has actually exited, so quit
        // (stopAllSynchronously) can still force-kill it and its exit callback is recognized.
        let alreadyStopping = current.stopping
        current.stopping = true
        activeLaunches[kind] = current
        let handle = current.handle
        let pid = handle.processIdentifier
        if !alreadyStopping {
            handle.terminate()
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: configuration.gracefulShutdownTimeout)
        while handle.isRunning && clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        if handle.isRunning {
            handle.forceKill()
            let killDeadline = clock.now.advanced(by: .seconds(1))
            while handle.isRunning && clock.now < killDeadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        // Only clean up if this launch is still the tracked one; a newer launch (or quit)
        // may have replaced or removed it meanwhile.
        guard activeLaunches[kind]?.id == current.id else { return }
        activeLaunches.removeValue(forKey: kind)
        if kind == .exeat { loadedExeatPolicies = [] }
        removePIDFile(for: kind, ownedBy: pid)
        if expectedLaunchID == nil || !isActive {
            if case .running(.external) = states[kind] { return }
            states[kind] = .stopped
        }
    }

    /// The sandbox exited before it ever answered while it had companion policies: one of them
    /// most likely disagrees with the main policy, and exeat refuses the whole set (exeat#59).
    /// The next start leaves them out, so the workspace runs.
    nonisolated static func shouldDropCompanions(loadedPolicyCount: Int, stateWhenItExited: DaemonState, alreadyDropped: Bool) -> Bool {
        guard !alreadyDropped, loadedPolicyCount > 1 else { return false }
        return stateWhenItExited == .starting
    }

    /// The prepared policies, or only the main one while the companions are left out.
    /// Checks the policies exeat will load. That runs exeat itself (with 5 to 10 second
    /// timeouts), so it runs off the main actor: a slow exeat never freezes Kip's window (kip#115).
    private nonisolated static func prepareExeatPolicies(
        stateDir: URL,
        executable: URL
    ) async -> ExeatPlanloopPolicy.MultiPolicyPreparationResult {
        await Task.detached(priority: .userInitiated) {
            ExeatPlanloopPolicy.prepareMultiPolicy(stateDir: stateDir, executable: executable)
        }.value
    }

    private func usableExeatPolicies(_ prepared: [URL]) -> [URL] {
        guard exeatWithoutCompanions, prepared.count > 1 else {
            exeatPoliciesLeftOut = []
            return prepared
        }
        exeatPoliciesLeftOut = prepared.dropFirst().map(\.lastPathComponent)
        return [prepared[0]]
    }

    private func handleProcessTermination(kind: DaemonKind, launchID: UUID, exitStatus: Int32) {
        // Ignore late exit callbacks from superseded or already-stopped launches.
        guard let current = activeLaunches[kind], current.id == launchID else { return }
        if current.stopping {
            // Being stopped on purpose; stopManagedDaemon (or quit) finishes cleanup.
            return
        }
        let generation = current.generation
        activeLaunches.removeValue(forKey: kind)
        if kind == .exeat {
            if Self.shouldDropCompanions(
                loadedPolicyCount: loadedExeatPolicies.count,
                stateWhenItExited: states[kind] ?? .stopped,
                alreadyDropped: exeatWithoutCompanions
            ) {
                exeatWithoutCompanions = true
            }
            loadedExeatPolicies = []
        }
        stabilityTasks.removeValue(forKey: kind)?.cancel()
        removePIDFile(for: kind, ownedBy: current.handle.processIdentifier)

        guard isCurrentGeneration(generation) else {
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
        let taskID = UUID()
        if let existing = restartTasks[kind] {
            existing.task.cancel()
        }
        let task = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard let self, self.isCurrentGeneration(generation) else { return }
            let resolved = self.resolveAllBinaries()
            let augmentedPath = self.locator.augmentedPath(for: resolved)
            await self.startDaemon(
                kind,
                generation: generation,
                resolvedBinaries: resolved,
                augmentedPath: augmentedPath,
                fromRestartTaskID: taskID
            )
            self.lastUpdated = Date()
        }
        restartTasks[kind] = (id: taskID, task: task)
    }

    private func cancelAllBackgroundTasks() {
        for entry in restartTasks.values {
            entry.task.cancel()
        }
        restartTasks.removeAll()
        for task in stabilityTasks.values {
            task.cancel()
        }
        stabilityTasks.removeAll()
    }

    private func writePIDFile(_ pid: Int32, for kind: DaemonKind) {
        guard pid > 0 else { return }
        let url = configuration.pidFileURL(for: kind)
        try? FileManager.default.createDirectory(at: configuration.runtimeDir, withIntermediateDirectories: true)
        try? "\(pid)\n".write(to: url, atomically: true, encoding: .utf8)
    }

    private func removePIDFile(for kind: DaemonKind, ownedBy pid: Int32? = nil) {
        let url = configuration.pidFileURL(for: kind)
        if let pid, let recorded = LiveDaemonHealthProbe.readPID(from: url), recorded != pid {
            // A newer launch wrote this PID file; leave it alone.
            return
        }
        try? FileManager.default.removeItem(at: url)
    }
}

#endif

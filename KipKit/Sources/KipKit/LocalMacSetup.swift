import Foundation
#if os(macOS)
import Darwin

// MARK: - First-run setup for the local agent on this Mac

/// Writes the agent's default `config.yaml` into a fresh agent folder, the same file
/// `planloop init` writes, and never replaces one that is already there.
public enum PlanloopConfigBootstrap {
    public enum Outcome: Equatable, Sendable {
        /// There was no `config.yaml`, so the default was written.
        case created
        /// A `config.yaml` was already there and was left untouched.
        case alreadyPresent
    }

    /// The default `config.yaml` from `planloop init`: local model aliases, with the optional
    /// tools and frontier-model sections left commented out for the person to edit.
    public static let defaultConfig = #"""
# Planloop model aliases. Never put keys here: frontier models go through exeat's egress, which holds them.
schema: 1
models:
  default: local/coder
  aliases:
    # Ollama: `ollama serve`, then `ollama pull <model>`
    local/coder: { base_url: "http://127.0.0.1:11434/v1", model: "qwen2.5-coder:7b" }
    # mlx_lm.server: `mlx_lm.server --model <repo> --port 8080`
    local/fast:  { base_url: "http://127.0.0.1:8080/v1",  model: "mlx-community/Qwen2.5-7B-Instruct-4bit" }
    # LM Studio: Developer tab, Start Server (port 1234); use the model id it shows
    local/chat:  { base_url: "http://127.0.0.1:1234/v1",  model: "qwen2.5-7b-instruct" }
    # Frontier models through exeat (needs exeat with egress for that provider; see `planloop models`):
    # frontier/claude: { via: exeat, provider: anthropic, model: "claude-sonnet-4-5" }
    # frontier/gpt:    { via: exeat, provider: openai,    model: "gpt-5" }
    # frontier/grok:   { via: exeat, provider: xai,       model: "grok-4" }
    # frontier/gemini: { via: exeat, provider: gemini,    model: "<a Gemini model id from `planloop models`>" }
  fallback: []
# Tools (optional). planloopd starts `trust: host` MCP servers itself, per run.
# Memory writes always wait for you: `planloop approve tc_…` or `planloop deny tc_…`.
# tools:
#   mcp_servers:
#     musterbook:  { command: "musterbook", args: ["mcp"], trust: host }
#     hashmark: { command: "hashmark", args: ["mcp"], trust: host }   # DMG/Homebrew builds
#   approvals: { "musterbook.memory.write": ask }   # allow | ask | deny; memory writes are always at least ask
#   max_steps: 25
#   approval_timeout_secs: 300
#   toolsets: { mail: ["gmail.*"] }    # add or replace named sets; built in: files, web, exec, delegate, memory, ask, notify
#   default_toolsets: [files, memory, ask, notify]   # what a run gets when it names none; absent: every tool
# The model can always ask you a question (user.ask) or send you a message (user.notify); deny them under approvals.
# Sandboxed work through exeat (socket ~/.exeat/exeat.sock or $EXEAT_SOCKET). No projects, no exeat.run tool.
# exeat:
#   projects: ["/Users/you/code/app"]
#   default_agent: claude # exeat.run's coding agent when the request names none (Claude Code)
#   tools: { project: "/Users/you/code/app" }   # exeat.read/write/edit/glob/grep/exec/web_fetch, run by `exeat mcp`
"""#

    /// Creates `home/config.yaml` with the default when it is missing. The file is created with
    /// `O_EXCL`, so a `config.yaml` that exists (even one written a moment ago) is never overwritten.
    @discardableResult
    public static func ensureConfig(in home: URL, contents: String = defaultConfig) throws -> Outcome {
        let config = home.appendingPathComponent("config.yaml", isDirectory: false)
        if FileManager.default.fileExists(atPath: config.path) {
            return .alreadyPresent
        }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let fd = open(config.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o644)
        if fd < 0 {
            if errno == EEXIST { return .alreadyPresent }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        try handle.write(contentsOf: Data(contents.utf8))
        return .created
    }
}

/// Decides whether Mac Kip should pair itself with the local agent, and remembers when the
/// person chose Disconnect on this Mac so auto-pairing doesn't undo that choice.
public enum LocalMacAutoPair {
    /// What auto-pairing decided.
    public enum Decision: Equatable, Sendable {
        case pair
        /// Already paired with an agent: leave that connection alone.
        case alreadyPaired
        /// The person disconnected on this Mac: stay unpaired until they pair again.
        case disconnectedByUser
        /// The local agent isn't running, so there is nothing to pair with yet.
        case localAgentNotRunning
    }

    public static func decide(isPaired: Bool, disconnectedByUser: Bool, localAgentRunning: Bool) -> Decision {
        if isPaired { return .alreadyPaired }
        if disconnectedByUser { return .disconnectedByUser }
        if !localAgentRunning { return .localAgentNotRunning }
        return .pair
    }
}

/// Remembers, in this app's defaults, that the person disconnected Mac Kip from its agent.
public struct LocalMacDisconnectMemory {
    public static let key = "localAgentDisconnectedOnThisMac"
    private let defaults: UserDefaults?

    /// Pass nil to remember nothing (previews, tests without a suite).
    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    public var disconnectedByUser: Bool {
        defaults?.bool(forKey: Self.key) ?? false
    }

    public func setDisconnectedByUser(_ value: Bool) {
        guard let defaults else { return }
        if value {
            defaults.set(true, forKey: Self.key)
        } else {
            defaults.removeObject(forKey: Self.key)
        }
    }
}

/// Gives this Mac's Kip its own admin device on the local agent, the way the README's manual
/// step does (`planloopd devices add --name … --admin`), and returns where to reach it.
public enum LocalMacPairing {
    public enum Failure: Error, Equatable {
        case commandFailed(Int32)
        case timedOut
        case badOutput
        /// `PLANLOOP_LISTEN` isn't a loopback address, so auto-pairing is skipped.
        case notLoopback
    }

    /// A device this Mac's Kip made for itself: where to reach the agent, the token, and the
    /// device id, so the device can be removed again if pairing doesn't complete.
    public struct LocalAdminDevice: Equatable, Sendable {
        public var address: AgentAddress
        public var deviceID: String?

        public init(address: AgentAddress, deviceID: String?) {
            self.address = address
            self.deviceID = deviceID
        }
    }

    /// The name this Mac's own device gets in the agent's device list. A name starting with
    /// `-` gets "Mac " in front, so it can never be read as a command-line flag.
    public static func deviceName(hostName: String? = Host.current().localizedName) -> String {
        let trimmed = hostName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { return "This Mac" }
        if trimmed.hasPrefix("-") { return "Mac " + trimmed }
        return trimmed
    }

    /// The agent's address on this Mac, only when `PLANLOOP_LISTEN` names a loopback
    /// listener: `127.0.0.0/8`, `::1` or `localhost` with a port. Wildcard listeners
    /// (`0.0.0.0`, `[::]`) and a bare `:port` are reached on loopback. Anything else,
    /// such as a LAN address, another host name, user info (`127.0.0.1@evil.example:7878`),
    /// a path, query, fragment, or a missing or invalid port, returns nil so auto-pairing is
    /// skipped and the admin token is never sent anywhere but this Mac.
    public static func localURL(listen: String) -> URL? {
        var listen = listen.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !listen.isEmpty else { return nil }
        if listen.hasPrefix(":") { listen = "127.0.0.1" + listen }
        // User info, paths, queries and fragments never appear in a listen address.
        guard !listen.contains("@"), !listen.contains("/"), !listen.contains("?"), !listen.contains("#") else { return nil }

        let host: String
        let portText: String
        if listen.hasPrefix("[") {
            guard let close = listen.firstIndex(of: "]") else { return nil }
            host = String(listen[listen.index(after: listen.startIndex)..<close]).lowercased()
            let rest = listen[listen.index(after: close)...]
            guard rest.hasPrefix(":") else { return nil }
            portText = String(rest.dropFirst())
        } else {
            let parts = listen.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil } // bare IPv6 without brackets is ambiguous
            host = parts[0].lowercased()
            portText = String(parts[1])
        }
        guard !portText.isEmpty, portText.allSatisfy({ $0.isASCII && $0.isNumber }),
              let port = Int(portText), (1...65535).contains(port)
        else { return nil }

        let mappedHost: String
        switch host {
        case "0.0.0.0": mappedHost = "127.0.0.1"
        case "::": mappedHost = "[::1]"
        case "::1": mappedHost = "[::1]"
        default: mappedHost = host
        }
        guard let url = URL(string: "http://\(mappedHost):\(port)"),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == "http",
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty,
              components.port == port,
              PrivateNetworkAddress.isLocalAgent(url)
        else { return nil }
        return url
    }

    /// Whether the local HTTP address answers at all (any HTTP status, including 401 for a
    /// request without a token). False when nothing listens there or it doesn't answer in time.
    public static func localHTTPAnswers(_ url: URL, timeout: TimeInterval = 3) async -> Bool {
        guard PrivateNetworkAddress.isLocalAgent(url) else { return false }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url.appendingPathComponent("v1/health"))
        request.timeoutInterval = timeout
        do {
            let (_, response) = try await session.data(for: request)
            return response is HTTPURLResponse
        } catch {
            return false
        }
    }

    /// Reads the token and device id out of `planloopd devices add` output
    /// (`{"device":{"id":…},"token":"…"}`).
    public static func device(fromDevicesAddOutput data: Data) -> (token: String, id: String?)? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = object["token"] as? String,
              !token.isEmpty
        else { return nil }
        let id = (object["device"] as? [String: Any])?["id"] as? String
        return (token, (id?.isEmpty == false) ? id : nil)
    }

    public static func token(fromDevicesAddOutput data: Data) -> String? {
        device(fromDevicesAddOutput: data)?.token
    }

    static func environment(configuration: DaemonConfiguration, base: [String: String]) -> [String: String] {
        var env = base
        env["PLANLOOP_HOME"] = configuration.planloopHome.path
        if let socket = configuration.planloopSocket { env["PLANLOOP_SOCKET"] = socket.path }
        return env
    }

    /// Runs `planloopd devices add --name <name> --admin` with the same paths the local agent
    /// uses, and returns this Mac's address, its new admin token and the device id. The token is
    /// never logged. Throws `notLoopback` without running anything when `PLANLOOP_LISTEN`
    /// isn't a loopback address.
    public static func makeLocalAdminDevice(
        planloopd: URL,
        configuration: DaemonConfiguration,
        environment base: [String: String],
        deviceName: String = LocalMacPairing.deviceName(),
        timeout: TimeInterval = 10
    ) async throws -> LocalAdminDevice {
        guard let url = localURL(listen: configuration.planloopListen) else { throw Failure.notLoopback }
        let output = try await runCapturingOutput(
            executable: planloopd,
            arguments: ["devices", "add", "--name", deviceName, "--admin"],
            environment: environment(configuration: configuration, base: base),
            timeout: timeout
        )
        guard output.status == 0 else { throw Failure.commandFailed(output.status) }
        guard let parsed = device(fromDevicesAddOutput: output.stdout) else { throw Failure.badOutput }
        return LocalAdminDevice(address: AgentAddress(url: url, token: parsed.token), deviceID: parsed.id)
    }

    /// The ids of the paired admin devices ("planloopd devices list"), or nil if they can't be read.
    public static func deviceIDs(
        planloopd: URL,
        configuration: DaemonConfiguration,
        environment base: [String: String],
        timeout: TimeInterval = 10
    ) async -> Set<String>? {
        guard let output = try? await runCapturingOutput(
            executable: planloopd,
            arguments: ["devices", "list"],
            environment: environment(configuration: configuration, base: base),
            timeout: timeout
        ), output.status == 0,
            let object = try? JSONSerialization.jsonObject(with: output.stdout) as? [String: Any],
            let devices = object["devices"] as? [[String: Any]]
        else { return nil }
        // Only admin devices: a phone that pairs at the same moment is never an admin device,
        // so it is never mistaken for a device this Mac minted.
        return Set(devices.filter { ($0["admin"] as? Bool) == true }.compactMap { $0["id"] as? String })
    }

    /// Removes a device this Mac made for itself (`planloopd devices remove <id>`), so a
    /// failed auto-pair doesn't leave an unused admin device behind.
    @discardableResult
    public static func removeDevice(
        id: String,
        planloopd: URL,
        configuration: DaemonConfiguration,
        environment base: [String: String],
        timeout: TimeInterval = 10
    ) async -> Bool {
        guard !id.isEmpty, !id.hasPrefix("-") else { return false }
        guard let output = try? await runCapturingOutput(
            executable: planloopd,
            arguments: ["devices", "remove", id],
            environment: environment(configuration: configuration, base: base),
            timeout: timeout
        ) else { return false }
        return output.status == 0
    }

    struct CommandOutput: Sendable {
        var status: Int32
        var stdout: Data
    }

    /// Runs a short command and captures stdout. Stdout is read as it arrives, and the timeout
    /// is enforced even when the child hangs without closing stdout: at the deadline the child
    /// is terminated (then killed if it lingers), which also closes the pipe.
    static func runCapturingOutput(
        executable: URL,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval
    ) async throws -> CommandOutput {
        try await Task.detached(priority: .utility) {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = environment
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice

            let collector = OutputCollector()
            let handle = pipe.fileHandleForReading
            handle.readabilityHandler = { fileHandle in
                let chunk = fileHandle.availableData
                if chunk.isEmpty {
                    fileHandle.readabilityHandler = nil
                } else {
                    collector.append(chunk)
                }
            }
            defer { handle.readabilityHandler = nil }

            try process.run()

            func waitForExit(until deadline: Date) -> Bool {
                while process.isRunning && Date() < deadline {
                    usleep(20_000)
                }
                return !process.isRunning
            }

            var timedOut = false
            if !waitForExit(until: Date().addingTimeInterval(timeout)) {
                timedOut = true
                process.terminate()
                if !waitForExit(until: Date().addingTimeInterval(2)) {
                    kill(process.processIdentifier, SIGKILL)
                    _ = waitForExit(until: Date().addingTimeInterval(2))
                }
            }
            process.waitUntilExit()
            // Drain anything the readability handler hasn't delivered yet.
            handle.readabilityHandler = nil
            if let rest = try? handle.readToEnd() { collector.append(rest) }
            if timedOut { throw Failure.timedOut }
            return CommandOutput(status: process.terminationStatus, stdout: collector.data)
        }.value
    }
}

/// Collects a child's stdout and enforces the timeout by terminating the child.
final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    var data: Data { lock.withLock { buffer } }

    func append(_ chunk: Data) {
        lock.withLock { buffer.append(chunk) }
    }

}

/// Pairs Mac Kip with the local agent it supervises, without leaving unused admin devices
/// behind and without minting a new device on every retry.
///
/// One attempt mints at most one admin device, and only after the local HTTP address has
/// answered. After an attempt that minted a device but didn't end paired, no new device is
/// minted until the local agent stops and runs again (or Kip relaunches). If pairing doesn't
/// complete, the device just minted is removed again.
@MainActor
public final class LocalMacAutoPairer {
    public enum Outcome: Equatable, Sendable {
        case paired
        /// Not eligible right now (already paired, disconnected by the person, agent not running).
        case skipped
        /// PLANLOOP_LISTEN isn't a loopback address.
        case notLoopback
        /// The local HTTP address didn't answer, so no device was minted.
        case localHTTPUnreachable
        /// An earlier attempt this daemon run didn't complete; waiting for the agent to restart.
        case waitingForAgentRestart
        /// A device was minted but pairing didn't complete; the device was removed again.
        case failedAndCleanedUp
        /// planloopd isn't installed, so nothing was minted.
        case agentBinaryMissing
    }

    private let configuration: DaemonConfiguration
    private let planloopd: URL?
    private let environment: [String: String]
    private let httpAnswers: @Sendable (URL) async -> Bool
    /// Set after an attempt minted a device without ending paired.
    private var mintedWithoutPairing = false
    private var inFlight = false

    public init(
        configuration: DaemonConfiguration,
        planloopd: URL?,
        environment: [String: String],
        httpAnswers: @escaping @Sendable (URL) async -> Bool = { await LocalMacPairing.localHTTPAnswers($0) }
    ) {
        self.configuration = configuration
        self.planloopd = planloopd
        self.environment = environment
        self.httpAnswers = httpAnswers
    }

    /// Call when the local agent's status is refreshed. When the agent isn't running, the next
    /// run may try again.
    public func noteLocalAgentRunning(_ running: Bool) {
        if !running { mintedWithoutPairing = false }
    }

    public func pairIfNeeded(store: ChatStore, localAgentRunning: Bool) async -> Outcome {
        guard !inFlight else { return .skipped }
        inFlight = true
        defer { inFlight = false }

        guard LocalMacAutoPair.decide(
            isPaired: store.isSetUp,
            disconnectedByUser: store.localAgentDisconnectedByUser,
            localAgentRunning: localAgentRunning
        ) == .pair else { return .skipped }
        guard let url = LocalMacPairing.localURL(listen: configuration.planloopListen) else { return .notLoopback }
        guard !mintedWithoutPairing else { return .waitingForAgentRestart }
        guard let planloopd else { return .agentBinaryMissing }
        guard await httpAnswers(url) else { return .localHTTPUnreachable }

        // Re-check after the await: the person may have paired or disconnected meanwhile.
        guard LocalMacAutoPair.decide(
            isPaired: store.isSetUp,
            disconnectedByUser: store.localAgentDisconnectedByUser,
            localAgentRunning: localAgentRunning
        ) == .pair else { return .skipped }

        let disconnectsBefore = store.localDisconnectCount
        // If "devices add" fails or times out after writing the device, its id is unknown;
        // compare the device list before and after to find and remove it.
        let idsBefore = await LocalMacPairing.deviceIDs(planloopd: planloopd, configuration: configuration, environment: environment)
        let minted: LocalMacPairing.LocalAdminDevice
        do {
            minted = try await LocalMacPairing.makeLocalAdminDevice(
                planloopd: planloopd,
                configuration: configuration,
                environment: environment
            )
        } catch {
            // A failed or timed-out add may still have written a device whose id we never saw,
            // so don't try again until the agent restarts.
            mintedWithoutPairing = true
            if let idsBefore,
               let idsAfter = await LocalMacPairing.deviceIDs(planloopd: planloopd, configuration: configuration, environment: environment) {
                for id in idsAfter.subtracting(idsBefore) {
                    await LocalMacPairing.removeDevice(id: id, planloopd: planloopd, configuration: configuration, environment: environment)
                }
            }
            return .failedAndCleanedUp
        }

        // Output that couldn't be parsed may still name no id; fall back to the list difference.
        var device = minted
        if device.deviceID == nil,
           let idsBefore,
           let idsAfter = await LocalMacPairing.deviceIDs(planloopd: planloopd, configuration: configuration, environment: environment),
           idsAfter.subtracting(idsBefore).count == 1 {
            device.deviceID = idsAfter.subtracting(idsBefore).first
        }

        var paired = false
        if store.localDisconnectCount == disconnectsBefore {
            paired = (try? await store.connectIfUnpaired(to: device.address)) ?? false
        }
        if paired { return .paired }

        mintedWithoutPairing = true
        if let id = device.deviceID {
            await LocalMacPairing.removeDevice(
                id: id,
                planloopd: planloopd,
                configuration: configuration,
                environment: environment
            )
        }
        return .failedAndCleanedUp
    }
}
#endif

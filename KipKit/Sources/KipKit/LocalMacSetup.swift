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
    }

    /// The name this Mac's own device gets in the agent's device list.
    public static func deviceName(hostName: String? = Host.current().localizedName) -> String {
        let trimmed = hostName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "This Mac" : trimmed
    }

    /// The agent's address on this Mac: `http://` plus its listen address.
    public static func localURL(listen: String) -> URL? {
        var listen = listen.trimmingCharacters(in: .whitespacesAndNewlines)
        // A wildcard listen address is reached on loopback.
        if listen.hasPrefix("0.0.0.0:") { listen = "127.0.0.1:" + listen.dropFirst("0.0.0.0:".count) }
        if listen.hasPrefix("[::]:") { listen = "127.0.0.1:" + listen.dropFirst("[::]:".count) }
        return URL(string: "http://\(listen)")
    }

    /// Reads the token out of `planloopd devices add` output (`{"device":…,"token":"…"}`).
    public static func token(fromDevicesAddOutput data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = object["token"] as? String,
              !token.isEmpty
        else { return nil }
        return token
    }

    /// Runs `planloopd devices add --name <name> --admin` with the same paths the local agent
    /// uses, and returns this Mac's address and its new admin token. The token is never logged.
    public static func makeLocalAdminAddress(
        planloopd: URL,
        configuration: DaemonConfiguration,
        environment: [String: String],
        deviceName: String = LocalMacPairing.deviceName(),
        timeout: TimeInterval = 10
    ) async throws -> AgentAddress {
        guard let url = localURL(listen: configuration.planloopListen) else { throw Failure.badOutput }
        var env = environment
        env["PLANLOOP_HOME"] = configuration.planloopHome.path
        if let socket = configuration.planloopSocket { env["PLANLOOP_SOCKET"] = socket.path }
        let output = try await runCapturingOutput(
            executable: planloopd,
            arguments: ["devices", "add", "--name", deviceName, "--admin"],
            environment: env,
            timeout: timeout
        )
        guard output.status == 0 else { throw Failure.commandFailed(output.status) }
        guard let token = token(fromDevicesAddOutput: output.stdout) else { throw Failure.badOutput }
        return AgentAddress(url: url, token: token)
    }

    private struct CommandOutput: Sendable {
        var status: Int32
        var stdout: Data
    }

    private static func runCapturingOutput(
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
            try process.run()
            let deadline = Date().addingTimeInterval(timeout)
            // Output is small (one JSON line), so reading to EOF before waiting can't fill the pipe.
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            while process.isRunning && Date() < deadline {
                usleep(20_000)
            }
            if process.isRunning {
                process.terminate()
                throw Failure.timedOut
            }
            process.waitUntilExit()
            return CommandOutput(status: process.terminationStatus, stdout: data)
        }.value
    }
}
#endif

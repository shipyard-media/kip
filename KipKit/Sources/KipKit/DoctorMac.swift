#if os(macOS)
import Darwin
import Foundation

// MARK: - What the Doctor looks at on the Mac

/// The checks behind Kip's Doctor that look past Kip's own helpers: Apple's container
/// tool, which the workspace runs on, the workspace's image, and whether another app holds the address
/// Kip's assistant needs. Everything here runs off the main actor and gives up quickly.
public struct DoctorMacProbe: Sendable {
    /// The image Kip's workspace runs code in (the sandbox policy's `tools` profile).
    public static let workspaceImage = "exeat-tools:local"
    /// Apple's page with the newest installer package of its container tool.
    public static let engineDownload = URL(string: "https://github.com/apple/container/releases/latest")!

    public let configuration: DaemonConfiguration
    public let environment: [String: String]
    public let bundleResources: URL?

    public init(
        configuration: DaemonConfiguration,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundleResources: URL? = Bundle.main.resourceURL
    ) {
        self.configuration = configuration
        self.environment = environment
        self.bundleResources = bundleResources
    }

    /// What the workspace helper says about Apple's container tool.
    public struct EngineReport: Equatable, Sendable {
        public var engine: DoctorInputs.Engine
        /// The helper's own words, for diagnostics only.
        public var detail: String
    }

    /// Asks the workspace helper whether Apple's container tool can run the workspace. The
    /// helper answers without running as a service, so this also works while it can't start.
    /// nil when it isn't there, or is too old to say.
    public func engineReport(helper: URL?) async -> EngineReport? {
        guard let helper else { return nil }
        let result = await DoctorCommand.run(
            helper, ["engine", "--state", configuration.exeatStateDir.path],
            environment: commandEnvironment(for: helper), timeout: .seconds(20)
        )
        guard let result, result.status == 0 else { return nil }
        let answer = result.output.split(whereSeparator: \.isNewline).last { $0.hasPrefix("{") } ?? ""
        return Self.engineReport(from: Data(answer.utf8))
    }

    /// Reads the workspace helper's `engine` answer.
    public static func engineReport(from data: Data) -> EngineReport? {
        struct Answer: Decodable {
            var state: String
            var detail: String?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        let engine: DoctorInputs.Engine
        switch answer.state {
        case "unsupported": engine = .unsupported
        case "not_installed": engine = .notInstalled
        case "not_running": engine = .notRunning
        case "unprotected": engine = .unprotected
        case "ready": engine = .running
        default: engine = .unknown
        }
        return EngineReport(engine: engine, detail: answer.detail ?? "")
    }

    /// Apple's `container` command: where its installer and Homebrew put it, or on the PATH.
    /// The same order as the workspace helper's, so both use the same one.
    public var engineTool: URL? {
        var dirs = ["/usr/local/bin", "/opt/homebrew/bin"]
        dirs += (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        for dir in dirs {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent("container")
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    /// Whether the workspace's image is there. nil when it couldn't be checked.
    public func workspaceImagePresent() async -> Bool? {
        guard let tool = engineTool else { return nil }
        let result = await DoctorCommand.run(
            tool, ["image", "inspect", Self.workspaceImage],
            environment: commandEnvironment(for: tool), timeout: .seconds(8)
        )
        guard let result else { return nil }
        return result.status == 0
    }

    /// The folder this copy of Kip carries to build the workspace image from, if any.
    public var workspaceBuildContext: URL? {
        guard let resources = bundleResources else { return nil }
        let context = resources.appendingPathComponent("WorkspaceImage", isDirectory: true)
        let dockerfile = context.appendingPathComponent("images/Dockerfile.tools")
        return FileManager.default.fileExists(atPath: dockerfile.path) ? context : nil
    }

    /// Something answers HTTP on the address the assistant listens on, though the assistant
    /// itself isn't running: another app (or another copy of the assistant) holds it.
    public func addressHeldByAnotherApp() async -> Bool {
        guard let url = LocalMacPairing.localURL(listen: configuration.planloopListen) else { return false }
        return await LocalMacPairing.localHTTPAnswers(url, timeout: 1.5)
    }

    // MARK: Fixes

    /// Starts Apple's container tool. The first start downloads the Linux it runs, which Kip
    /// asks about before; a later one downloads nothing. True when it was started.
    public func startEngine(firstTime: Bool) async -> Bool {
        guard let tool = engineTool else { return false }
        let result = await DoctorCommand.run(
            tool, ["system", "start", firstTime ? "--enable-kernel-install" : "--disable-kernel-install"],
            environment: commandEnvironment(for: tool), timeout: .seconds(firstTime ? 600 : 60),
            log: setupLog
        )
        return result?.status == 0
    }

    public enum Protection: Equatable, Sendable {
        case on
        /// The password prompt was closed.
        case cancelled
        case failed
    }

    /// Turns on the firewall rule that keeps the workspace in. macOS shows its own password
    /// prompt with Kip's reason in it; Kip never sees the password.
    public func protectWorkspace(helper: URL) async -> Protection {
        // Without the password first: this brings up the network the rule names.
        let prepared = await DoctorCommand.run(
            helper, ["prepare-network"],
            environment: commandEnvironment(for: helper), timeout: .seconds(180), log: setupLog
        )
        guard prepared?.status == 0 else { return .failed }
        let result = await DoctorCommand.run(
            URL(fileURLWithPath: "/usr/bin/osascript"), ["-e", Self.protectScript(helper: helper.path)],
            environment: environment, timeout: .seconds(300)
        )
        guard let result else { return .failed }
        if result.status == 0 { return .on }
        // -128: "User canceled."
        return result.output.contains("-128") ? .cancelled : .failed
    }

    /// The AppleScript that runs one command with an administrator's password.
    static func protectScript(helper: String) -> String {
        let shell = "'" + helper.replacingOccurrences(of: "'", with: "'\\''") + "' setup-firewall"
        func literal(_ text: String) -> String {
            "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }
        let reason = "Kip wants to add a firewall rule that keeps its workspace from reaching your Mac and your network except through Kip."
        return "do shell script \(literal(shell)) with prompt \(literal(reason)) with administrator privileges"
    }

    /// Builds the workspace image from what this copy of Kip carries. Its output goes to the
    /// Doctor's log, for diagnostics. True when the image was built.
    public func buildWorkspaceImage() async -> Bool {
        guard let context = workspaceBuildContext, let tool = engineTool else { return false }
        let args = ["build", "-f", context.appendingPathComponent("images/Dockerfile.tools").path,
                    "-t", Self.workspaceImage, context.path]
        let result = await DoctorCommand.run(
            tool, args, environment: commandEnvironment(for: tool),
            timeout: .seconds(45 * 60), log: setupLog
        )
        return result?.status == 0
    }

    private var setupLog: URL { configuration.runtimeDir.appendingPathComponent("workspace-setup.log") }

    /// The tool's own folder first on PATH, so it finds the programs beside it.
    private func commandEnvironment(for tool: URL) -> [String: String] {
        var env = environment
        let dir = tool.deletingLastPathComponent().path
        let rest = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = rest.split(separator: ":").contains(Substring(dir)) ? rest : "\(dir):\(rest)"
        return env
    }

    /// The last lines of a helper's log, for diagnostics.
    public func recentLog(_ kind: DaemonKind, lines: Int = 40) -> String {
        Self.tail(of: configuration.logFileURL(for: kind), lines: lines)
    }

    public func recentWorkspaceSetupLog(lines: Int = 30) -> String {
        Self.tail(of: setupLog, lines: lines)
    }

    static func tail(of url: URL, lines: Int, maxBytes: Int = 64 * 1024) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "(no log)" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        let all = text.split(separator: "\n", omittingEmptySubsequences: false)
        return all.suffix(lines).joined(separator: "\n")
    }
}

// MARK: - Running a command

/// Runs a short command off the main actor and gives up after a time limit.
public enum DoctorCommand {
    public struct Result: Sendable {
        public var status: Int32
        public var output: String
    }

    /// nil when the command couldn't start or ran past `timeout` (it is stopped then).
    public static func run(
        _ executable: URL,
        _ arguments: [String],
        environment: [String: String],
        timeout: Duration,
        log: URL? = nil
    ) async -> Result? {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        let pipe = Pipe()
        var logHandle: FileHandle?
        if let log {
            try? FileManager.default.createDirectory(at: log.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: log.path, contents: nil)
            logHandle = try? FileHandle(forWritingTo: log)
        }
        let collected = OutputBox()
        if let logHandle {
            process.standardOutput = logHandle
            process.standardError = logHandle
        } else {
            process.standardOutput = pipe
            process.standardError = pipe
            pipe.fileHandleForReading.readabilityHandler = { handle in
                collected.append(handle.availableData)
            }
        }
        let timedOut = Flag()
        let status: Int32? = await withCheckedContinuation { (continuation: CheckedContinuation<Int32?, Never>) in
            process.terminationHandler = { proc in
                continuation.resume(returning: proc.terminationStatus)
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(returning: nil)
                return
            }
            Task.detached {
                try? await Task.sleep(for: timeout)
                guard process.isRunning else { return }
                timedOut.set()
                process.terminate()
                try? await Task.sleep(for: .seconds(2))
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
            }
        }
        pipe.fileHandleForReading.readabilityHandler = nil
        try? logHandle?.close()
        guard let status, !timedOut.isSet else { return nil }
        if logHandle == nil {
            collected.append((try? pipe.fileHandleForReading.readToEnd()) ?? Data())
        }
        return Result(status: status, output: collected.text)
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.withLock { value = true } }
        var isSet: Bool { lock.withLock { value } }
    }

    private final class OutputBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func append(_ chunk: Data) {
            guard !chunk.isEmpty else { return }
            lock.withLock {
                if data.count < 256 * 1024 { data.append(chunk) }
            }
        }
        var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
    }
}
#endif

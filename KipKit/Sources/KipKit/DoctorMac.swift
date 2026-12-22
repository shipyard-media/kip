#if os(macOS)
import Darwin
import Foundation

// MARK: - What the Doctor looks at on the Mac

/// The checks behind Kip's Doctor that look past Kip's own helpers: the app that runs the
/// workspace's containers, the workspace's image, and whether another app holds the address
/// Kip's assistant needs. Everything here runs off the main actor and gives up quickly.
public struct DoctorMacProbe: Sendable {
    /// The image Kip's workspace runs code in (the sandbox policy's `tools` profile).
    public static let workspaceImage = "exeat-tools:local"
    /// Where Docker Desktop installs itself.
    public static let dockerApp = URL(fileURLWithPath: "/Applications/Docker.app", isDirectory: true)
    /// The page to download Docker Desktop for Mac.
    public static let dockerDownload = URL(string: "https://www.docker.com/products/docker-desktop/")!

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

    /// What the workspace helper says about its container app, from its `/v1/setup`.
    public struct EngineReport: Equatable, Sendable {
        public var kind: DoctorInputs.EngineKind
        public var running: Bool
        /// The helper's own words, for diagnostics only.
        public var detail: String
    }

    /// Asks the workspace helper which container app it uses and whether that's running.
    /// nil when the helper doesn't answer.
    public func engineReport() async -> EngineReport? {
        let socket = configuration.exeatSocketURL.path
        guard let response = await LocalSocketHTTP.get(socketPath: socket, path: "/v1/setup", timeout: 8),
              response.status == 200 else { return nil }
        return Self.engineReport(fromSetup: response.body)
    }

    /// Reads `backend` out of the workspace helper's `/v1/setup`.
    public static func engineReport(fromSetup data: Data) -> EngineReport? {
        struct Setup: Decodable {
            struct Backend: Decodable {
                var name: String?
                var running: Bool?
                var detail: String?
            }
            var backend: Backend?
        }
        guard let setup = try? JSONDecoder().decode(Setup.self, from: data),
              let backend = setup.backend else { return nil }
        let name = (backend.name ?? "").lowercased()
        let kind: DoctorInputs.EngineKind = (name == "apple" || name == "container") ? .apple : .docker
        return EngineReport(kind: kind, running: backend.running ?? false, detail: backend.detail ?? "")
    }

    /// Where a command-line tool is: the PATH, Homebrew, /usr/local, and Docker Desktop's own
    /// folder (which isn't on PATH until Docker Desktop has run once).
    public func tool(_ name: String) -> URL? {
        var dirs: [String] = []
        if let path = environment["PATH"] {
            dirs += path.split(separator: ":").map(String.init)
        }
        dirs += ["/usr/local/bin", "/opt/homebrew/bin", "/usr/bin",
                 Self.dockerApp.appendingPathComponent("Contents/Resources/bin").path]
        var seen = Set<String>()
        for dir in dirs where seen.insert(dir).inserted && !dir.isEmpty {
            let candidate = URL(fileURLWithPath: dir).appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    public var dockerInstalled: Bool {
        FileManager.default.fileExists(atPath: Self.dockerApp.path) || tool("docker") != nil
    }

    /// The command that talks to the container app.
    private func engineTool(_ kind: DoctorInputs.EngineKind) -> URL? {
        tool(kind == .docker ? "docker" : "container")
    }

    /// Whether the workspace's image is there. nil when it couldn't be checked.
    public func workspaceImagePresent(engine: DoctorInputs.EngineKind) async -> Bool? {
        guard let tool = engineTool(engine) else { return nil }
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

    /// Opens Docker Desktop, or starts Apple's container service. True when it was started.
    public func startEngine(_ kind: DoctorInputs.EngineKind) async -> Bool {
        switch kind {
        case .docker:
            let open = URL(fileURLWithPath: "/usr/bin/open")
            let result = await DoctorCommand.run(open, ["-g", "-a", "Docker"], environment: environment, timeout: .seconds(15))
            return result?.status == 0
        case .apple:
            guard let tool = engineTool(.apple) else { return false }
            let result = await DoctorCommand.run(tool, ["system", "start"], environment: commandEnvironment(for: tool), timeout: .seconds(120))
            return result?.status == 0
        }
    }

    /// Waits until the container app answers, up to `timeout`.
    public func waitForEngine(_ kind: DoctorInputs.EngineKind, timeout: Duration = .seconds(90)) async -> Bool {
        guard let tool = engineTool(kind) else { return false }
        let args = kind == .docker ? ["info"] : ["system", "status"]
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if Task.isCancelled { return false }
            if let result = await DoctorCommand.run(tool, args, environment: commandEnvironment(for: tool), timeout: .seconds(5)),
               result.status == 0 {
                return true
            }
            try? await Task.sleep(for: .seconds(3))
        }
        return false
    }

    /// Builds the workspace image from what this copy of Kip carries. Its output goes to the
    /// Doctor's log, for diagnostics. True when the image was built.
    public func buildWorkspaceImage(engine: DoctorInputs.EngineKind) async -> Bool {
        guard let context = workspaceBuildContext, let tool = engineTool(engine) else { return false }
        let log = configuration.runtimeDir.appendingPathComponent("workspace-setup.log")
        let args = ["build", "-f", context.appendingPathComponent("images/Dockerfile.tools").path,
                    "-t", Self.workspaceImage, context.path]
        let result = await DoctorCommand.run(
            tool, args, environment: commandEnvironment(for: tool),
            timeout: .seconds(45 * 60), log: log
        )
        return result?.status == 0
    }

    /// The tool's own folder first on PATH, so Docker finds its credential helpers.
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
        Self.tail(of: configuration.runtimeDir.appendingPathComponent("workspace-setup.log"), lines: lines)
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

// MARK: - HTTP over a Unix socket

/// A small GET over a local Unix domain socket, for the helpers that only listen there.
public enum LocalSocketHTTP {
    public struct Response: Sendable {
        public var status: Int
        public var body: Data
    }

    public static func get(socketPath: String, path: String, timeout: Int = 3) async -> Response? {
        await Task.detached(priority: .utility) {
            getBlocking(socketPath: socketPath, path: path, timeout: timeout)
        }.value
    }

    static func getBlocking(socketPath: String, path: String, timeout: Int) -> Response? {
        guard FileManager.default.fileExists(atPath: socketPath) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        withUnsafePointer(to: &tv) { ptr in
            _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
            _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, ptr, socklen_t(MemoryLayout<timeval>.size))
        }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return nil }
        let request = "GET \(path) HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n"
        let sent = request.withCString { send(fd, $0, strlen($0), 0) }
        guard sent > 0 else { return nil }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        while data.count < 1024 * 1024 {
            let n = recv(fd, &buffer, buffer.count, 0)
            if n <= 0 { break }
            data.append(contentsOf: buffer[0..<n])
        }
        return parse(data)
    }

    /// Splits a raw HTTP/1.x response into its status and body, undoing chunked encoding.
    public static func parse(_ data: Data) -> Response? {
        let separator = Data("\r\n\r\n".utf8)
        guard let split = data.range(of: separator) else { return nil }
        let head = String(decoding: data[..<split.lowerBound], as: UTF8.self)
        var body = Data(data[split.upperBound...])
        let lines = head.components(separatedBy: "\r\n")
        guard let statusLine = lines.first else { return nil }
        let parts = statusLine.split(separator: " ")
        guard parts.count >= 2, parts[0].hasPrefix("HTTP/1"), let status = Int(parts[1]) else { return nil }
        let chunked = lines.dropFirst().contains {
            $0.lowercased().hasPrefix("transfer-encoding:") && $0.lowercased().contains("chunked")
        }
        if chunked { body = dechunk(body) }
        return Response(status: status, body: body)
    }

    static func dechunk(_ data: Data) -> Data {
        var out = Data()
        var rest = data[...]
        let crlf = Data("\r\n".utf8)
        while let line = rest.range(of: crlf) {
            let sizeText = String(decoding: rest[..<line.lowerBound], as: UTF8.self)
                .split(separator: ";").first.map(String.init) ?? ""
            guard let size = Int(sizeText.trimmingCharacters(in: .whitespaces), radix: 16), size > 0 else { break }
            let start = line.upperBound
            guard let end = rest.index(start, offsetBy: size, limitedBy: rest.endIndex) else {
                out.append(rest[start...])
                break
            }
            out.append(rest[start..<end])
            rest = rest[end...]
            if rest.starts(with: crlf) { rest = rest.dropFirst(2) }
        }
        return out
    }
}
#endif

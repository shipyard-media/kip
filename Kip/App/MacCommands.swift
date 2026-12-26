#if os(macOS)
import AppKit
import KipKit
import Observation
import os

/// Runs the commands you allowed on this Mac, in your own login (kip#226).
///
/// The agent asks; Kip here waits for it, says that it's there, and hands an allowed command to a
/// short-lived program inside Kip.app. That program checks your OK itself before anything runs:
/// Allow pressed on this Mac's screen, or a proof only your linked iPhone, or your own login's
/// agent, can make. So the agent alone, or anything in Kip's workspace, can't run one.
@MainActor
@Observable
final class MacCommands {
    static let log = Logger(subsystem: "com.toddw.Kip", category: "MacCommands")
    private static let offKey = "KipCommandsOnThisMacOff"

    /// Whether Kip may ask to run commands here. On unless you turn it off.
    var isOn: Bool {
        didSet {
            UserDefaults.standard.set(!isOn, forKey: Self.offKey)
            if !isOn { stopAll() }
            // The agent hears of it with the next question; asked again right away.
            restart()
        }
    }

    /// Whether Kip asks before every command, or only before risky ones (kip#238). Kept beside the
    /// record on this Mac: only the program that checks a command goes by it.
    private(set) var ask: MacAnswers.Ask

    func setAsk(_ new: MacAnswers.Ask) {
        guard new != ask else { return }
        do {
            try Self.answers.setAsk(new)
            ask = new
            // The agent hears of it with the next question; asked again right away.
            restart()
        } catch {
            Self.log.error("Couldn't keep when to ask about commands")
        }
    }

    /// The agent runs in this very login, so Allow on any of the owner's devices counts and no
    /// iPhone has to be linked.
    private(set) var sharesLoginWithAgent = false

    @ObservationIgnored private weak var store: ChatStore?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var activity: NSObjectProtocol?
    /// What runs now, by the ask's id: closing the pipe stops it.
    @ObservationIgnored private var running: [String: FileHandle] = [:]
    @ObservationIgnored private let configuration = DaemonConfiguration.standard()
    @ObservationIgnored let runner = AgentClient.installID()

    init() {
        isOn = !UserDefaults.standard.bool(forKey: Self.offKey)
        ask = Self.answers.ask
        sharesLoginWithAgent = Self.key(at: Self.loginKey(configuration)) != nil
    }

    static var macName: String { Host.current().localizedName ?? String(localized: "This Mac") }

    /// The record of what ran, on this Mac only.
    static var record: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Kip/Commands/ran.jsonl", isDirectory: false)
    }

    static var answers: MacAnswers { MacAnswers(folder: record.deletingLastPathComponent()) }

    /// Starts listening. Safe to call again.
    func start(with store: ChatStore) {
        self.store = store
        store.keepsChatOk = { try Self.answers.keep($0) }
        guard loop == nil, ProcessInfo.processInfo.environment["KIP_DEMO"] != "1" else { return }
        restart()
    }

    private func restart() {
        guard store != nil else { return }
        loop?.cancel()
        // Kip answers "are you there?" within seconds, also when its window is behind others.
        if isOn, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Answering when Kip asks for this Mac")
        } else if !isOn, let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        loop = Task { [weak self] in await self?.listen() }
    }

    private func listen() async {
        var heard = ContinuousClock.now
        while !Task.isCancelled {
            guard let store, store.isConnected else {
                if heard.duration(to: .now) > .seconds(30) { stopAll() }
                try? await Task.sleep(for: .seconds(5))
                continue
            }
            do {
                let job = try await store.nextMacJob(hello())
                heard = .now
                if let job { take(job) }
            } catch AgentError.notAllowed, AgentError.needsUpdate {
                // An older agent, or one that doesn't take this Mac.
                heard = .now
                try? await Task.sleep(for: .seconds(60))
            } catch {
                if Task.isCancelled { return }
                // Nobody could reach this Mac to stop a command, so none goes on.
                if heard.duration(to: .now) > .seconds(30) { stopAll() }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func hello() -> MacHello {
        let key = Self.key(at: Self.loginKey(configuration))
        if sharesLoginWithAgent != (key != nil) { sharesLoginWithAgent = key != nil }
        return MacHello(runner: runner, name: Self.macName, login: NSUserName(),
                        commands: isOn && Self.helper() != nil,
                        loginProof: key.flatMap { CommandProof.login(key: $0, mac: runner) }, asks: ask)
    }

    // MARK: One job

    private func take(_ job: MacJob) {
        switch job.type {
        case "check":
            report(job.id, ["state": "here"])
        case "stop":
            stop(job.id)
        case "run":
            Task { await run(job) }
        case "forget":
            guard let chat = job.chat else { return }
            // Never earlier than now by much: an old answer must not come back.
            let now = Int64(Date().timeIntervalSince1970)
            do { try Self.answers.forget(chat, at: job.at.map { max(now - 60, min($0, now)) } ?? now) } catch {
                Self.log.error("Couldn't forget that a chat's commands were allowed")
            }
        default:
            break
        }
    }

    private func run(_ job: MacJob) async {
        let allowedHere = store?.takeCommandAllowedHere(job.id)
        guard isOn else { return refuse(job.id, String(localized: "Commands are off on this Mac")) }
        guard running[job.id] == nil, let helper = Self.helper(),
              let order = MacOrder(job: job, thisMac: runner, allowedHere: allowedHere,
                                   linked: CommandKeys.shared.devices,
                                   loginKey: Self.loginKey(configuration), log: Self.record,
                                   protect: [configuration.exeatStateDir, configuration.planloopHome,
                                             configuration.musterbookHome, configuration.runtimeDir],
                                   ports: Self.ports(configuration)),
              let line = try? order.line()
        else { return refuse(job.id, String(localized: "Kip on this Mac couldn\u{2019}t start it")) }

        let process = Process()
        process.executableURL = helper
        process.arguments = ["run-on-this-mac"]
        // Nothing of Kip's own environment goes along.
        process.environment = [
            "HOME": NSHomeDirectory(),
            "USER": NSUserName(),
            "LOGNAME": NSUserName(),
            "TMPDIR": NSTemporaryDirectory(),
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
        ]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let write = input.fileHandleForWriting
        // It may end before it reads: an error here, never a signal that ends Kip.
        _ = fcntl(write.fileDescriptor, F_SETNOSIGPIPE, 1)
        do {
            try process.run()
            // This side of the pipe stays open while it may run: closing it is Stop, also when
            // Kip quits.
            running[job.id] = write
            try write.write(contentsOf: line)
        } catch {
            stop(job.id)
            return refuse(job.id, String(localized: "Kip on this Mac couldn\u{2019}t start it"))
        }
        report(job.id, ["state": "started"])
        Self.log.notice("Running an allowed command")
        let read = output.fileHandleForReading
        let result = await Task.detached { (try? read.readToEnd()) ?? Data() }.value
        stop(job.id)
        guard let object = try? JSONSerialization.jsonObject(with: result), object is [String: Any] else {
            return refuse(job.id, String(localized: "Kip on this Mac couldn\u{2019}t read what came back, so it may have run"))
        }
        await send(job.id, result)
    }

    /// Ends one, if it still runs.
    private func stop(_ id: String) {
        try? running.removeValue(forKey: id)?.close()
    }

    private func stopAll() {
        for id in running.keys { stop(id) }
    }

    private func refuse(_ id: String, _ why: String) { report(id, ["state": "refused", "why": why]) }

    private func report(_ id: String, _ result: [String: String]) {
        guard let data = try? JSONEncoder().encode(result) else { return }
        Task { await send(id, data) }
    }

    /// Tried a few times: the agent waits for it, and the command won't run twice.
    private func send(_ id: String, _ result: Data) async {
        for pause in [0, 1, 3] {
            if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
            guard let store else { return }
            if (try? await store.reportMacJob(id, result: result)) != nil { return }
        }
        Self.log.error("Couldn't tell the agent what came of a command")
    }

    // MARK: Where things are

    /// The program that checks and runs a command: only the one inside this Kip, never another
    /// copy found on the Mac.
    private static func helper() -> URL? {
        let kind = DaemonKind.planloopd
        if ProcessInfo.processInfo.environment[kind.binaryEnvOverride] != nil {
            return DaemonBinaryLocator().locate(kind)
        }
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(kind.binaryName)", isDirectory: false)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    /// The key this login's own agent keeps beside its socket, when it runs one here.
    private static func loginKey(_ configuration: DaemonConfiguration) -> URL? {
        guard let url = configuration.planloopSocket?.deletingLastPathComponent()
            .appendingPathComponent("mac-login.key", isDirectory: false),
            FileManager.default.isReadableFile(atPath: url.path)
        else { return nil }
        return url
    }

    private static func key(at url: URL?) -> String? {
        guard let url, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return key.isEmpty ? nil : key
    }

    private static func ports(_ configuration: DaemonConfiguration) -> [UInt16] {
        [configuration.planloopHealthURL.port, configuration.exeatHealthURL?.port]
            .compactMap { $0.flatMap { UInt16(exactly: $0) } }
    }
}
#endif

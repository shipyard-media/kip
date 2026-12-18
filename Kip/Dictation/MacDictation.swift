#if os(macOS)
import Foundation
import KipKit
import Network
import Observation
#if canImport(WhisperKit)
import WhisperKit
#endif

/// Dictation on the Mac itself, for Kip on this Mac and for iPhones and iPads that ask for it.
///
/// - The model: OpenAI's Whisper large-v3 turbo (September 2024), compressed to 632 MB in
///   Argmax's WhisperKit form, which runs on the Mac's Neural Engine. On an Apple silicon
///   MacBook Air it hears a few seconds of speech in well under a second, so text keeps up with
///   you. It's downloaded once, the first time you turn this on, into Kip's own Application
///   Support folder and left out of backups.
/// - Phones reach it through Kip's private network door on `DictationWire.networkPort`, which
///   Kip passes to a WebSocket listener on this Mac's loopback address (`DictationServer`).
///   Before it takes any audio, the Mac asks its agent whether the phone's token belongs to a
///   paired device.
/// - Audio stays in memory and is dropped as soon as its words have settled. Nothing is saved.
enum MacDictationModel {
    static let variant = "openai_whisper-large-v3-v20240930_turbo_632MB"
    static let downloadMB = 632

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appending(path: "Dictation", directoryHint: .isDirectory)
    }

    static var isAvailable: Bool {
        #if canImport(WhisperKit)
        true
        #else
        false
        #endif
    }
}

// MARK: The model

/// The loaded model. One dictation at a time uses it; the others wait their turn.
final class WhisperEngine: @unchecked Sendable {
    #if canImport(WhisperKit)
    private let kit: WhisperKit
    #endif
    private let turns = TurnTaker()

    #if canImport(WhisperKit)
    private init(kit: WhisperKit) {
        self.kit = kit
    }
    #endif

    /// Downloads the model the first time, then loads it. `progress` goes from 0 to 1 during
    /// the download.
    static func load(progress: @escaping @Sendable (Double) -> Void) async throws -> WhisperEngine {
        #if canImport(WhisperKit)
        let dir = MacDictationModel.directory
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = dir
        try? mutable.setResourceValues(values)
        let folder = try await WhisperKit.download(variant: MacDictationModel.variant, downloadBase: dir) { p in
            progress(p.fractionCompleted)
        }
        let config = WhisperKitConfig(
            model: MacDictationModel.variant,
            downloadBase: dir,
            modelFolder: folder.path(percentEncoded: false),
            verbose: false,
            prewarm: true,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        return WhisperEngine(kit: kit)
        #else
        throw DictationProblem.languageUnavailable
        #endif
    }

    /// The speech in `samples` (16 kHz mono) after `seconds`, as segments timed from the
    /// start of `samples`.
    func transcribe(_ samples: [Float], after seconds: Float, language: String?) async throws -> [SpokenSegment] {
        #if canImport(WhisperKit)
        await turns.begin()
        do {
            let options = DecodingOptions(
                verbose: false,
                task: .transcribe,
                language: language,
                temperature: 0,
                temperatureFallbackCount: 2,
                usePrefillPrompt: language != nil,
                detectLanguage: language == nil,
                skipSpecialTokens: true,
                withoutTimestamps: false,
                clipTimestamps: [max(0, seconds)]
            )
            let results = try await kit.transcribe(audioArray: samples, decodeOptions: options)
            await turns.end()
            return results.flatMap(\.segments).map {
                SpokenSegment(start: $0.start, end: $0.end, text: $0.text)
            }
        } catch {
            await turns.end()
            throw error
        }
        #else
        return []
        #endif
    }
}

/// Lets one caller at a time through, in the order they asked.
private actor TurnTaker {
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func begin() async {
        if busy {
            await withCheckedContinuation { waiting.append($0) }
        } else {
            busy = true
        }
    }

    func end() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

// MARK: One dictation

/// One live dictation: audio in (`feed`), text out as it settles (`onUpdate`), everything
/// heard when it ends (`finish`). The model hears the unsettled audio again about once a
/// second; settled audio is dropped.
final class WhisperStream: @unchecked Sendable {
    private let input: AsyncStream<[Float]>.Continuation
    private let runner: Task<String, Never>

    init(engine: WhisperEngine, language: String?, onUpdate: @escaping @Sendable (LiveTranscript) -> Void) {
        let (stream, input) = AsyncStream.makeStream(of: [Float].self)
        self.input = input
        runner = Task.detached(priority: .userInitiated) {
            await Self.run(stream, engine: engine, language: language, onUpdate: onUpdate)
        }
    }

    /// Adds 16 kHz mono samples.
    func feed(_ samples: [Float]) {
        input.yield(samples)
    }

    /// No more audio: waits for the last words and returns everything said.
    func finish() async -> String {
        input.finish()
        return await runner.value
    }

    func cancel() {
        input.finish()
        runner.cancel()
    }

    private static let rate = Float(DictationWire.sampleRate)

    private static func run(_ stream: AsyncStream<[Float]>, engine: WhisperEngine, language: String?, onUpdate: @escaping @Sendable (LiveTranscript) -> Void) async -> String {
        let heard = Heard()
        let feeder = Task {
            for await samples in stream { await heard.append(samples) }
            await heard.close()
        }
        defer { feeder.cancel() }
        var transcript = LiveTranscript()
        var lastTotal = 0
        while !Task.isCancelled {
            let now = await heard.snapshot()
            if now.closed { break }
            guard now.total - lastTotal >= DictationWire.sampleRate else {
                try? await Task.sleep(for: .milliseconds(150))
                continue
            }
            lastTotal = now.total
            let after = transcript.settledUntil - now.base
            if let segments = try? await engine.transcribe(now.samples, after: after, language: language) {
                let before = transcript
                transcript.update(with: segments.map { shifted($0, by: now.base) })
                if transcript != before { onUpdate(transcript) }
            }
            // Keep only what hasn't settled, plus a little before it.
            if transcript.settledUntil - now.base > 20 {
                await heard.drop(through: transcript.settledUntil - 1)
            }
        }
        guard !Task.isCancelled else { return "" }
        let last = await heard.snapshot()
        if last.samples.count > DictationWire.sampleRate / 10,
           let segments = try? await engine.transcribe(last.samples, after: transcript.settledUntil - last.base, language: language) {
            transcript.finish(with: segments.map { shifted($0, by: last.base) })
        } else {
            transcript.finish(with: [])
        }
        onUpdate(transcript)
        return transcript.settledText
    }

    private static func shifted(_ s: SpokenSegment, by base: Float) -> SpokenSegment {
        SpokenSegment(start: s.start + base, end: s.end + base, text: s.text)
    }

    /// The audio not yet dropped, and how much came before it.
    private actor Heard {
        private var samples: [Float] = []
        /// Seconds of audio already dropped from the front.
        private var base: Float = 0
        private var total = 0
        private var closed = false
        private let limit = DictationWire.maxSeconds * DictationWire.sampleRate

        func append(_ more: [Float]) {
            guard total < limit else { return }
            samples += more
            total += more.count
        }

        func close() { closed = true }

        func drop(through seconds: Float) {
            let n = min(samples.count, max(0, Int((seconds - base) * WhisperStream.rate)))
            guard n > 0 else { return }
            samples.removeFirst(n)
            base += Float(n) / WhisperStream.rate
        }

        func snapshot() -> (samples: [Float], base: Float, total: Int, closed: Bool) {
            (samples, base, total, closed)
        }
    }
}

// MARK: The door for phones

/// Answers phones' dictation on a loopback port, which Kip's private network door passes
/// `DictationWire.networkPort` to. Speaks `DictationWire`.
final class DictationServer: @unchecked Sendable {
    struct Hooks: Sendable {
        /// nil when ready; else why not (`off`, `preparing`).
        var availability: @Sendable () async -> String?
        /// Whether a token belongs to a device paired with this Mac's agent.
        var isPaired: @Sendable (String) async -> Bool
        /// A new dictation, or nil when the model isn't ready after all.
        var newStream: @Sendable (String?, @escaping @Sendable (LiveTranscript) -> Void) async -> WhisperStream?
    }

    static let maxSessions = 2

    private let queue = DispatchQueue(label: "com.toddw.Kip.dictation")
    private let lock = NSLock()
    private var listener: NWListener?
    private var sessions = 0

    /// Starts listening on 127.0.0.1. `onPort` hears the port once it's ready, and nil if it stops.
    func start(hooks: Hooks, onPort: @escaping @Sendable (UInt16?) -> Void) throws {
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 1 << 20
        let params = NWParameters(tls: nil, tcp: NWProtocolTCP.Options())
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        params.acceptLocalOnly = true
        let listener = try NWListener(using: params)
        listener.stateUpdateHandler = { [weak listener] state in
            switch state {
            case .ready: onPort(listener?.port?.rawValue)
            case .failed, .cancelled: onPort(nil)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            DictationConnection(connection, server: self, hooks: hooks).start(on: queue)
        }
        lock.withLock {
            self.listener?.cancel()
            self.listener = listener
        }
        listener.start(queue: queue)
    }

    func stop() {
        let l = lock.withLock { () -> NWListener? in
            defer { listener = nil }
            return listener
        }
        l?.cancel()
    }

    fileprivate func claim() -> Bool {
        lock.withLock {
            guard sessions < Self.maxSessions else { return false }
            sessions += 1
            return true
        }
    }

    fileprivate func release() {
        lock.withLock { sessions = max(0, sessions - 1) }
    }
}

/// One phone's dictation.
private final class DictationConnection: @unchecked Sendable {
    private let connection: NWConnection
    private weak var server: DictationServer?
    private let hooks: DictationServer.Hooks
    private let lock = NSLock()
    private var stream: WhisperStream?
    private var saidHello = false
    private var claimed = false
    private var stopping = false
    private var closed = false

    init(_ connection: NWConnection, server: DictationServer, hooks: DictationServer.Hooks) {
        self.connection = connection
        self.server = server
        self.hooks = hooks
    }

    func start(on queue: DispatchQueue) {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .failed, .cancelled: close()
            default: break
            }
        }
        connection.start(queue: queue)
        receive()
        // A phone that says nothing, or never stops, is let go.
        queue.asyncAfter(deadline: .now() + 5) { [self] in
            if !lock.withLock({ saidHello }) { close() }
        }
        queue.asyncAfter(deadline: .now() + .seconds(DictationWire.maxSeconds + 5)) { [self] in
            stop()
        }
    }

    private func receive() {
        connection.receiveMessage { [self] data, context, _, error in
            if error != nil {
                close()
                return
            }
            let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
            switch metadata?.opcode {
            case .text:
                if let data, let text = String(data: data, encoding: .utf8), let message = DictationMessage.decode(text) {
                    handle(message)
                }
            case .binary:
                if let data, let stream = lock.withLock({ stopping ? nil : self.stream }) {
                    stream.feed(PCM16.decode(data))
                }
            case .close:
                close()
                return
            default:
                break
            }
            if !lock.withLock({ closed }) { receive() }
        }
    }

    private func handle(_ message: DictationMessage) {
        switch message.type {
        case .hello:
            let first = lock.withLock { () -> Bool in
                defer { saidHello = true }
                return !saidHello
            }
            guard first else { return }
            Task { await welcome(token: message.token ?? "", language: message.language) }
        case .stop:
            stop()
        default:
            break
        }
    }

    private func welcome(token: String, language: String?) async {
        guard await hooks.isPaired(token) else {
            return refuse(.error("unpaired"))
        }
        if let reason = await hooks.availability() {
            return refuse(.unavailable(reason))
        }
        guard server?.claim() == true else {
            return refuse(.unavailable("busy"))
        }
        lock.withLock { claimed = true }
        let made = await hooks.newStream(language) { [weak self] transcript in
            self?.send(.text(transcript.settledText, pending: transcript.pendingText))
        }
        guard let made else {
            return refuse(.unavailable("preparing"))
        }
        let open = lock.withLock { () -> Bool in
            guard !closed else { return false }
            stream = made
            return true
        }
        guard open else {
            made.cancel()
            return
        }
        send(.ready)
    }

    /// Sends the last words and hangs up.
    private func stop() {
        let stream: WhisperStream? = lock.withLock {
            guard !stopping, !closed else { return nil }
            stopping = true
            return self.stream
        }
        guard let stream else { return }
        Task {
            let text = await stream.finish()
            send(.final(text)) { [self] in close() }
        }
    }

    private func refuse(_ message: DictationMessage) {
        send(message) { [self] in close() }
    }

    private func send(_ message: DictationMessage, then: (@Sendable () -> Void)? = nil) {
        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "text", metadata: [metadata])
        connection.send(content: Data(message.encoded().utf8), contentContext: context, isComplete: true,
                        completion: .contentProcessed { _ in then?() })
    }

    private func close() {
        let (stream, claimed) = lock.withLock { () -> (WhisperStream?, Bool) in
            guard !closed else { return (nil, false) }
            closed = true
            defer { self.stream = nil; self.claimed = false }
            return (self.stream, self.claimed)
        }
        stream?.cancel()
        if claimed { server?.release() }
        connection.stateUpdateHandler = nil
        connection.cancel()
    }
}

// MARK: What Settings and the app see

/// Dictation on this Mac: whether it's on, getting ready or ready, and the door phones use.
@Observable
@MainActor
final class MacDictationService {
    enum State: Equatable {
        case off
        /// Downloading the model the first time, from 0 to 1.
        case downloading(Double)
        case loading
        case ready
        case failed
    }

    private(set) var state: State = .off

    /// Settings: Use This Mac for Dictation.
    var isOn: Bool {
        didSet {
            guard isOn != oldValue else { return }
            UserDefaults.standard.set(isOn, forKey: Self.onKey)
            isOn ? prepare() : unload()
        }
    }

    var isReady: Bool { state == .ready }

    @ObservationIgnored private var engine: WhisperEngine?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private let server = DictationServer()
    @ObservationIgnored private weak var store: ChatStore?
    @ObservationIgnored private weak var network: PrivateNetworkController?
    /// Tokens the agent said were paired, and when it said so.
    @ObservationIgnored private var pairedTokens: [String: Date] = [:]

    private static let onKey = "dictation.useThisMac"

    init() {
        isOn = MacDictationModel.isAvailable && UserDefaults.standard.bool(forKey: Self.onKey)
    }

    /// Opens the door for phones and, when on, gets the model ready.
    func attach(store: ChatStore, network: PrivateNetworkController) {
        self.store = store
        self.network = network
        guard MacDictationModel.isAvailable, ProcessInfo.processInfo.environment["KIP_DEMO"] != "1" else { return }
        let hooks = DictationServer.Hooks(
            availability: { [weak self] in
                guard let self else { return "off" }
                return await self.availability()
            },
            isPaired: { [weak self] token in await self?.isPaired(token) ?? false },
            newStream: { [weak self] language, onUpdate in await self?.newStream(language: language, onUpdate: onUpdate) }
        )
        do {
            // Each closure keeps its own weak reference and hands the task a plain constant,
            // so nothing it captures can change under it (Swift 6 strict concurrency).
            try server.start(hooks: hooks) { [weak network] port in
                guard let network else { return }
                Task { @MainActor in network.dictationTarget = port }
            }
        } catch {
            network.dictationTarget = nil
        }
        if isOn { prepare() }
    }

    /// Tries again after a failed download.
    func retry() {
        guard isOn else { return }
        prepare()
    }

    /// A dictation for Kip on this Mac, when the model is ready.
    func newStream(language: String?, onUpdate: @escaping @Sendable (LiveTranscript) -> Void) -> WhisperStream? {
        guard isOn, let engine else { return nil }
        return WhisperStream(engine: engine, language: language, onUpdate: onUpdate)
    }

    // MARK: Getting ready

    private func prepare() {
        guard MacDictationModel.isAvailable, engine == nil, preparing == nil else { return }
        state = .downloading(0)
        preparing = Task { [weak self] in
            do {
                let engine = try await WhisperEngine.load { [weak self] fraction in
                    guard let self else { return }
                    Task { @MainActor in
                        guard case .downloading = self.state else { return }
                        self.state = fraction >= 1 ? .loading : .downloading(fraction)
                    }
                }
                guard let self else { return }
                self.preparing = nil
                guard self.isOn else { return }
                self.engine = engine
                self.state = .ready
            } catch {
                guard let self else { return }
                self.preparing = nil
                if self.isOn { self.state = .failed }
            }
        }
    }

    private func unload() {
        preparing?.cancel()
        preparing = nil
        engine = nil
        state = .off
    }

    // MARK: Hooks for phones

    private func availability() -> String? {
        guard isOn else { return "off" }
        return engine == nil ? "preparing" : nil
    }

    /// Asks this Mac's own agent whether the phone's token is paired, so removing a device
    /// in Settings also stops its dictation. A yes is trusted for a minute.
    private func isPaired(_ token: String) async -> Bool {
        guard !token.isEmpty, let url = store?.address?.url, PrivateNetworkAddress.isLoopback(url) else { return false }
        if let when = pairedTokens[token], Date().timeIntervalSince(when) < 60 { return true }
        do {
            _ = try await AgentClient(address: AgentAddress(url: url, token: token)).health()
            pairedTokens[token] = Date()
            return true
        } catch {
            pairedTokens[token] = nil
            return false
        }
    }
}
#endif

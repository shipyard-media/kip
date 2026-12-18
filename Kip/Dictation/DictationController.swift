import AVFoundation
import KipKit
import Observation
import SwiftUI

/// Dictation into the message field: the microphone button, what it hears, and which device
/// turns speech into text. One per app.
///
/// - iPhone and iPad use the system's own on-device recognition, unless Use Your Mac for
///   Dictation is on and the Mac answers: then the microphone goes to Kip on the Mac over
///   Kip's private network, and the Mac's words come back as you speak. If the Mac can't be
///   reached, or drops out midway, the phone carries on by itself with what was heard so far.
/// - The Mac uses its own model when Use This Mac for Dictation is on and ready, and the
///   system's on-device recognition otherwise.
/// - No audio is saved anywhere, and none leaves your own devices.
@Observable
@MainActor
final class DictationController {
    enum Phase: Equatable {
        case idle
        case starting
        case listening
        /// Waiting for the last words after you stopped.
        case finishing
    }

    private(set) var phase: Phase = .idle
    /// Which message field is dictating (its conversation), so only that one changes.
    private(set) var owner: String?
    /// What a field should read now: what you'd typed, then what you've said. It stays after
    /// dictation ends, so the field gets the last words too.
    private(set) var fieldUpdate: FieldUpdate?

    struct FieldUpdate: Equatable {
        var owner: String
        var text: String
        var serial: Int
    }
    /// Whether your Mac is turning this dictation into text.
    private(set) var isUsingMac = false
    /// Why it couldn't start, for an alert.
    var problem: DictationProblem?
    /// The field that was starting when it couldn't, so only that one says so.
    private(set) var problemOwner: String?

    /// iPhone and iPad Settings: Use Your Mac for Dictation.
    var useMac: Bool {
        didSet { UserDefaults.standard.set(useMac, forKey: Self.useMacKey) }
    }

    #if os(macOS)
    let mac = MacDictationService()
    #endif

    @ObservationIgnored private weak var store: ChatStore?
    @ObservationIgnored private var draft = DictationDraft(before: "")
    /// What earlier parts of this dictation heard, when the Mac dropped out and the phone
    /// carried on.
    @ObservationIgnored private var heardBefore = ""
    @ObservationIgnored private var heardNow = ""
    @ObservationIgnored private var microphone: Microphone?
    @ObservationIgnored private let sink = AudioSink()
    @ObservationIgnored private var remoteUpdates: Task<Void, Never>?
    @ObservationIgnored private var timeLimit: Task<Void, Never>?
    /// Bumped by each start and stop, so late answers from an earlier dictation are ignored.
    @ObservationIgnored private var generation = 0

    private static let useMacKey = "dictation.useMac"

    init() {
        useMac = UserDefaults.standard.bool(forKey: Self.useMacKey)
    }

    func attach(to store: ChatStore, network: PrivateNetworkController) {
        self.store = store
        #if os(macOS)
        mac.attach(store: store, network: network)
        #endif
    }

    func isActive(for owner: String) -> Bool {
        phase != .idle && self.owner == owner
    }

    /// The microphone button: starts dictating into `owner`'s field, or stops.
    func toggle(owner: String, text: String) {
        if isActive(for: owner) {
            if phase == .listening { Task { await stop() } }
        } else {
            if phase != .idle { cancel() }
            Task { await start(owner: owner, text: text) }
        }
    }

    // MARK: Starting

    private func start(owner: String, text: String) async {
        generation += 1
        let mine = generation
        phase = .starting
        self.owner = owner
        problem = nil
        draft = DictationDraft(before: text)
        heardBefore = ""
        heardNow = ""
        isUsingMac = false

        guard await DictationPermissions.microphone() else { return fail(.microphoneDenied, mine) }
        guard mine == generation else { return }

        let language = DictationWire.languageCode(for: .current)
        #if os(macOS)
        if let stream = mac.newStream(language: language, onUpdate: { [weak self] t in
            Task { @MainActor in self?.heard(t.text, generation: mine) }
        }) {
            sink.set(whisper: stream)
            isUsingMac = true
        }
        #else
        if useMac, let address = store?.address,
           let remote = try? await RemoteDictation.open(address: address, network: store?.network, language: language) {
            guard mine == generation else { return remote.cancel() }
            sink.set(remote: remote)
            isUsingMac = true
        }
        #endif
        guard mine == generation else { return }

        if !isUsingMac {
            if let problem = await startOnDevice(generation: mine) { return fail(problem, mine) }
        }
        guard mine == generation else { return }

        let sink = self.sink
        let microphone = Microphone(onBuffer: { sink.buffer($0) }, onSamples: { sink.samples($0) })
        do {
            try microphone.start()
        } catch {
            return fail(.noMicrophone, mine)
        }
        self.microphone = microphone
        phase = .listening
        if let remote = sink.remote { listen(to: remote, generation: mine) }
        timeLimit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(DictationWire.maxSeconds))
            guard !Task.isCancelled, let self, self.generation == mine else { return }
            await self.stop()
        }
    }

    /// Starts the system's recognizer, or says why it can't.
    private func startOnDevice(generation mine: Int) async -> DictationProblem? {
        guard await DictationPermissions.speech() else { return .speechDenied }
        guard let recognizer = OnDeviceRecognizer() else { return .languageUnavailable }
        recognizer.start { [weak self] text in
            guard let self else { return }
            Task { @MainActor in self.heard(text, generation: mine) }
        }
        sink.set(onDevice: recognizer)
        return nil
    }

    private func listen(to remote: RemoteDictation, generation mine: Int) {
        remoteUpdates = Task { [weak self] in
            for await update in remote.updates {
                guard let self, self.generation == mine else { return }
                switch update {
                case .text(let settled, let pending):
                    self.heard(LiveTranscript.join([settled, pending]), generation: mine)
                case .lost:
                    await self.carryOnWithoutMac(generation: mine)
                }
            }
        }
    }

    /// The Mac dropped out midway: keep what it heard and carry on on this device.
    private func carryOnWithoutMac(generation mine: Int) async {
        guard phase == .listening else { return }
        heardBefore = LiveTranscript.join([heardBefore, heardNow])
        heardNow = ""
        sink.set(remote: nil)
        isUsingMac = false
        if await startOnDevice(generation: mine) != nil, mine == generation {
            await stop()
        }
    }

    // MARK: Stopping

    /// Stops listening, waits briefly for the last words, and leaves them in the field.
    func stop() async {
        if phase == .starting { return cancel() }
        guard phase == .listening else { return }
        let mine = generation
        phase = .finishing
        microphone?.stop()
        microphone = nil
        timeLimit?.cancel()
        let engines = sink.take()
        var last: String?
        if let remote = engines.remote {
            last = (try? await withTimeout(.seconds(5)) { try await remote.finish() }) ?? nil
        }
        #if os(macOS)
        if last == nil, let whisper = engines.whisper {
            last = await whisper.finish()
        }
        #endif
        if last == nil, let onDevice = engines.onDevice {
            last = await onDevice.finish()
        }
        guard mine == generation else { return }
        if let last { heardNow = last }
        write()
        reset()
    }

    /// Stops at once and keeps what's in the field, for Send or when you start typing.
    func stopNow(owner: String) {
        guard isActive(for: owner) else { return }
        cancel()
    }

    private func cancel() {
        microphone?.stop()
        microphone = nil
        timeLimit?.cancel()
        let engines = sink.take()
        engines.remote?.cancel()
        #if os(macOS)
        engines.whisper?.cancel()
        #endif
        engines.onDevice?.cancel()
        reset()
    }

    private func reset() {
        generation += 1
        remoteUpdates?.cancel()
        remoteUpdates = nil
        phase = .idle
        owner = nil
        isUsingMac = false
    }

    private func fail(_ problem: DictationProblem, _ mine: Int) {
        guard mine == generation else { return }
        let owner = self.owner
        cancel()
        problemOwner = owner
        self.problem = problem
    }

    // MARK: Text

    private func heard(_ text: String, generation mine: Int) {
        guard mine == generation, phase == .listening || phase == .starting || phase == .finishing else { return }
        heardNow = text
        write()
    }

    private func write() {
        guard let owner else { return }
        let text = draft.text(with: LiveTranscript.join([heardBefore, heardNow]))
        guard text != fieldUpdate?.text || owner != fieldUpdate?.owner else { return }
        fieldUpdate = FieldUpdate(owner: owner, text: text, serial: (fieldUpdate?.serial ?? 0) + 1)
    }

    /// Whether `text` in `owner`'s field is what dictation last wrote there, so anything else
    /// means you typed.
    func wrote(_ text: String, for owner: String) -> Bool {
        guard let fieldUpdate, fieldUpdate.owner == owner else { return text == draft.before }
        return fieldUpdate.text == text
    }
}

/// Where the microphone's audio goes right now. The microphone calls it from its own thread.
final class AudioSink: @unchecked Sendable {
    struct Engines {
        var onDevice: OnDeviceRecognizer?
        var remote: RemoteDictation?
        #if os(macOS)
        var whisper: WhisperStream?
        #endif
    }

    private let lock = NSLock()
    private var engines = Engines()

    func set(onDevice: OnDeviceRecognizer?) { lock.withLock { engines.onDevice = onDevice } }
    func set(remote: RemoteDictation?) { lock.withLock { engines.remote = remote } }
    #if os(macOS)
    func set(whisper: WhisperStream?) { lock.withLock { engines.whisper = whisper } }
    #endif

    var remote: RemoteDictation? { lock.withLock { engines.remote } }

    /// Hands back the engines and stops sending them audio.
    func take() -> Engines {
        lock.withLock {
            defer { engines = Engines() }
            return engines
        }
    }

    func buffer(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { engines.onDevice }?.append(buffer)
    }

    func samples(_ samples: [Float]) {
        let engines = lock.withLock { self.engines }
        engines.remote?.send(samples)
        #if os(macOS)
        engines.whisper?.feed(samples)
        #endif
    }
}

/// `operation`, or nil once `limit` has passed.
private func withTimeout<T: Sendable>(_ limit: Duration, _ operation: @escaping @Sendable () async throws -> T) async throws -> T? {
    try await withThrowingTaskGroup(of: T?.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(for: limit)
            return nil
        }
        defer { group.cancelAll() }
        return try await group.next() ?? nil
    }
}

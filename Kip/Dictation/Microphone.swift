import AVFoundation
import Speech
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Why dictation couldn't start, in words for the person using Kip.
enum DictationProblem: LocalizedError, Equatable {
    case microphoneDenied
    case speechDenied
    case noMicrophone
    case languageUnavailable

    var errorDescription: String? {
        switch self {
        case .microphoneDenied:
            return String(localized: "Kip needs the microphone to hear you. You can allow it in Settings.")
        case .speechDenied:
            return String(localized: "Kip needs Speech Recognition to turn what you say into text. You can allow it in Settings.")
        case .noMicrophone:
            return String(localized: "Kip can't find a microphone.")
        case .languageUnavailable:
            return String(localized: "Dictation in your language isn't available on this device yet.")
        }
    }

    /// Whether Settings can fix it, so the alert offers to open them.
    var opensSettings: Bool { self == .microphoneDenied || self == .speechDenied }

    /// Where the person allows Kip the microphone or speech recognition.
    @MainActor
    static func openSettings(for problem: DictationProblem) {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        #elseif os(macOS)
        let pane = problem == .speechDenied ? "Privacy_SpeechRecognition" : "Privacy_Microphone"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
        #endif
    }
}

enum DictationPermissions {
    /// Asks for the microphone the first time; afterwards says what the person chose.
    static func microphone() async -> Bool {
        #if os(macOS)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .audio)
        default: return false
        }
        #else
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .undetermined: return await AVAudioApplication.requestRecordPermission()
        default: return false
        }
        #endif
    }

    /// Asks for on-device speech recognition the first time.
    static func speech() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return true
        case .notDetermined:
            return await withCheckedContinuation { c in
                SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
            }
        default: return false
        }
    }
}

/// The microphone while you dictate. Each piece of audio goes to `onBuffer` as the hardware
/// gives it (for the system's recognizer) and to `onSamples` as 16 kHz mono (for the Mac's
/// model). Nothing is kept.
final class Microphone: @unchecked Sendable {
    private let engine = AVAudioEngine()
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(16_000), channels: 1, interleaved: false)!
    private var converter: AVAudioConverter?
    private let onBuffer: @Sendable (AVAudioPCMBuffer) -> Void
    private let onSamples: @Sendable ([Float]) -> Void

    init(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void, onSamples: @escaping @Sendable ([Float]) -> Void) {
        self.onBuffer = onBuffer
        self.onSamples = onSamples
    }

    func start() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            // Setting the category can succeed and activating still fail; hand the session
            // back either way so it isn't left on .record, which would block mixing again.
            AudioSessionSetup.restoreAfterDictation()
            throw error
        }
        #endif
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            AudioSessionSetup.restoreAfterDictation()
            throw DictationProblem.noMicrophone
        }
        converter = AVAudioConverter(from: format, to: target)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.take(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            AudioSessionSetup.restoreAfterDictation()
            throw DictationProblem.noMicrophone
        }
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        // Lets other apps' audio resume, and leaves the session mixing with it, so the boat
        // playing afterwards doesn't pause it again.
        AudioSessionSetup.restoreAfterDictation()
    }

    private func take(_ buffer: AVAudioPCMBuffer) {
        onBuffer(buffer)
        guard let converter, buffer.frameLength > 0 else { return }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, out.frameLength > 0, let channel = out.floatChannelData else { return }
        onSamples(Array(UnsafeBufferPointer(start: channel[0], count: Int(out.frameLength))))
    }
}

/// The system's own speech recognition, on this device only: Kip never lets it send audio to
/// a server.
final class OnDeviceRecognizer: @unchecked Sendable {
    private let recognizer: SFSpeechRecognizer
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?
    private let lock = NSLock()
    private var latest = ""
    private var finished: CheckedContinuation<String, Never>?
    private var isDone = false

    /// nil when this device can't recognize `locale` (or any language) on the device itself.
    init?(locale: Locale = .current) {
        let candidates = [SFSpeechRecognizer(locale: locale), SFSpeechRecognizer()]
        guard let recognizer = candidates.compactMap({ $0 }).first(where: \.supportsOnDeviceRecognition) else {
            return nil
        }
        self.recognizer = recognizer
    }

    /// Starts listening. `onText` gets everything heard so far, each time it changes.
    func start(onText: @escaping @Sendable (String) -> Void) {
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                lock.withLock { self.latest = text }
                onText(text)
                if result.isFinal { done() }
            } else if error != nil {
                done()
            }
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        request.append(buffer)
    }

    /// No more audio: waits briefly for the last words, then returns everything heard.
    func finish() async -> String {
        request.endAudio()
        let waiter = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.done()
        }
        defer { waiter.cancel() }
        return await withCheckedContinuation { c in
            let ready: String? = lock.withLock {
                if isDone { return latest }
                finished = c
                return nil
            }
            if let ready { c.resume(returning: ready) }
        }
    }

    func cancel() {
        task?.cancel()
        done()
    }

    private func done() {
        let (waiting, text): (CheckedContinuation<String, Never>?, String) = lock.withLock {
            isDone = true
            defer { finished = nil }
            return (finished, latest)
        }
        waiting?.resume(returning: text)
    }
}

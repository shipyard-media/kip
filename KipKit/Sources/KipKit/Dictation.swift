import Foundation

/// Turning speech into text. By default each device does it itself, with the system's own
/// on-device recognition. An iPhone or iPad can instead send its microphone to Kip on the Mac,
/// which turns it into text with a larger model and sends the words back as you speak.
///
/// How a phone talks to the Mac (`DictationWire`):
/// - A WebSocket to the Mac's dictation door on Kip's private network:
///   `ws://<the Mac's name>:81/v1/dictation`. Only Kip's own door answers there, so this works
///   only when the phone reaches the Mac through Kip (not through another address).
/// - First message, text: `{"type":"hello","token":"…","language":"en"}`. The token is this
///   device's own pairing token; the Mac checks it with the agent before it takes any audio.
/// - The Mac answers `{"type":"ready"}`, or `{"type":"unavailable","reason":"off"|"preparing"|"busy"}`
///   or `{"type":"error","reason":"unpaired"}` and closes.
/// - Then binary messages: 16 kHz mono 16-bit little-endian PCM (`PCM16`), about 100 ms each.
/// - The Mac sends `{"type":"text","text":"…","pending":"…"}` as it goes: `text` is settled,
///   `pending` may still change. `{"type":"stop"}` from the phone asks for the rest, and the Mac
///   answers `{"type":"final","text":"…"}` and closes.
///
/// Nothing is written to disk on either side: audio lives in memory until the text is sent.
public enum DictationWire {
    /// The private network port Kip on the Mac answers dictation on. The agent is on 80.
    public static let networkPort = 81
    public static let path = "/v1/dictation"
    public static let sampleRate = 16_000
    /// The longest dictation the Mac keeps listening to: ten minutes.
    public static let maxSeconds = 600
    /// Audio goes in pieces of about this many samples (100 ms).
    public static let frameSamples = 1_600

    /// Where a phone paired with `address` reaches its Mac's dictation, or nil when it doesn't
    /// reach the Mac through Kip's own door (an `https` address, another port, a home network
    /// address), so only the phone's own dictation can be used.
    public static func url(for address: AgentAddress) -> URL? {
        let url = address.url
        guard url.scheme?.lowercased() == "http",
              PrivateNetworkAddress.contains(url),
              url.port == nil || url.port == 80,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        components.scheme = "ws"
        components.port = networkPort
        components.path = path
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.url
    }

    /// Whisper's language code (`en`, `pt`, `zh`) for a locale: its language, nothing more.
    public static func languageCode(for locale: Locale) -> String? {
        locale.language.languageCode?.identifier.lowercased()
    }
}

/// One message either way, as JSON in a text message.
public struct DictationMessage: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case hello, stop, ready, unavailable, text, final, error
    }

    public var type: Kind
    public var token: String?
    public var language: String?
    /// Settled text so far (`text`, `final`).
    public var text: String?
    /// Text that may still change (`text`).
    public var pending: String?
    /// Why not (`unavailable`, `error`): `off`, `preparing`, `busy`, `unpaired`, `too_long`.
    public var reason: String?

    public init(type: Kind, token: String? = nil, language: String? = nil, text: String? = nil, pending: String? = nil, reason: String? = nil) {
        self.type = type
        self.token = token
        self.language = language
        self.text = text
        self.pending = pending
        self.reason = reason
    }

    public static func hello(token: String, language: String?) -> Self { .init(type: .hello, token: token, language: language) }
    public static let stop = Self(type: .stop)
    public static let ready = Self(type: .ready)
    public static func unavailable(_ reason: String) -> Self { .init(type: .unavailable, reason: reason) }
    public static func error(_ reason: String) -> Self { .init(type: .error, reason: reason) }
    public static func text(_ text: String, pending: String) -> Self { .init(type: .text, text: text, pending: pending) }
    public static func final(_ text: String) -> Self { .init(type: .final, text: text) }

    public func encoded() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    public static func decode(_ text: String) -> DictationMessage? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(DictationMessage.self, from: data)
    }
}

/// 16-bit little-endian PCM, the audio a phone sends: half the size of the Float samples the
/// models want, and plenty for speech.
public enum PCM16 {
    public static func encode(_ samples: [Float]) -> Data {
        var data = Data(count: samples.count * 2)
        data.withUnsafeMutableBytes { raw in
            let out = raw.bindMemory(to: UInt8.self)
            for (i, sample) in samples.enumerated() {
                let clamped = max(-1, min(1, sample.isFinite ? sample : 0))
                let value = UInt16(bitPattern: Int16((clamped * 32767).rounded()))
                out[i * 2] = UInt8(value & 0xff)
                out[i * 2 + 1] = UInt8(value >> 8)
            }
        }
        return data
    }

    /// An odd last byte is dropped.
    public static func decode(_ data: Data) -> [Float] {
        let count = data.count / 2
        var samples = [Float](repeating: 0, count: count)
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for i in 0..<count {
                let value = Int16(bitPattern: UInt16(bytes[i * 2]) | UInt16(bytes[i * 2 + 1]) << 8)
                samples[i] = Float(value) / 32767
            }
        }
        return samples
    }
}

/// A stretch of speech the model heard, with its times in seconds from the start.
public struct SpokenSegment: Equatable, Sendable {
    public var start: Float
    public var end: Float
    public var text: String

    public init(start: Float, end: Float, text: String) {
        self.start = start
        self.end = end
        self.text = text
    }

    /// What the model writes for silence or sounds (`[BLANK_AUDIO]`, `(music)`, `*sigh*`),
    /// which isn't anything you said.
    public var isNoise: Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return true }
        let pairs: [(Character, Character)] = [("[", "]"), ("(", ")"), ("*", "*"), ("<", ">")]
        return pairs.contains { t.first == $0.0 && t.last == $0.1 && t.count >= 2 }
    }
}

/// Live dictation text, settling as the speaker moves on. The model hears the unsettled tail
/// again each time; a segment counts as settled once another one follows it, the same rule
/// WhisperKit's own live transcriber uses.
public struct LiveTranscript: Equatable, Sendable {
    public private(set) var settled: [String] = []
    public private(set) var pending: [String] = []
    /// Where settled speech ends, in seconds from the start: the model needn't hear before it.
    public private(set) var settledUntil: Float = 0
    /// Segments kept unsettled at the end.
    public var holdBack: Int

    public init(holdBack: Int = 1) {
        self.holdBack = max(0, holdBack)
    }

    /// Takes the model's segments for the audio after `settledUntil`.
    public mutating func update(with segments: [SpokenSegment]) {
        let heard = segments.filter { !$0.isNoise && $0.end > settledUntil }
        guard heard.count > holdBack else {
            pending = heard.map(\.text)
            return
        }
        let settle = heard.prefix(heard.count - holdBack)
        settled += settle.map(\.text)
        settledUntil = max(settledUntil, settle.last?.end ?? settledUntil)
        pending = heard.suffix(holdBack).map(\.text)
    }

    /// Takes the model's last word on the audio after `settledUntil`: everything settles.
    public mutating func finish(with segments: [SpokenSegment]) {
        let heard = segments.filter { !$0.isNoise && $0.end > settledUntil }
        settled += heard.map(\.text)
        settledUntil = max(settledUntil, heard.last?.end ?? settledUntil)
        pending = []
    }

    public var settledText: String { Self.join(settled) }
    public var pendingText: String { Self.join(pending) }
    /// Everything heard so far.
    public var text: String { Self.join(settled + pending) }

    /// Joins pieces of speech with single spaces, skipping empty ones.
    public static func join(_ parts: [String]) -> String {
        parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

/// What dictation writes into the message field: what you'd typed before you started, then
/// what you said.
public struct DictationDraft: Equatable, Sendable {
    /// The field when dictation started.
    public let before: String

    public init(before: String) {
        self.before = before
    }

    public func text(with spoken: String) -> String {
        let said = spoken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else { return before }
        guard let last = before.last else { return said }
        return before + (last.isWhitespace ? "" : " ") + said
    }
}

import Foundation

/// How Kip uses the iPhone's shared audio session. iOS starts every app in \`.soloAmbient\`,
/// which pauses whatever music or podcast is playing as soon as the app plays anything, even
/// a muted video. Kip's boat clips are silent, so they ask for \`.ambient\` mixed with others,
/// and dictation hands the session back the same way when it ends.
public enum AudioSessionPolicy: Sendable {
    /// The audio session categories Kip uses, by their \`AVAudioSession.Category\` raw values.
    public enum Category: String, Sendable {
        case ambient = "AVAudioSessionCategoryAmbient"
        case record = "AVAudioSessionCategoryRecord"
    }

    /// The category options Kip uses, by their \`AVAudioSession.CategoryOptions\` bits.
    public struct Options: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let mixWithOthers = Options(rawValue: 0x1)
        public static let duckOthers = Options(rawValue: 0x2)
    }

    /// Silent playback, like the looping boat: never interrupts other apps' audio.
    public static let silentPlayback: (category: Category, options: Options) = (.ambient, [.mixWithOthers])

    /// Dictation: records, and turns other audio down while you speak.
    public static let dictation: (category: Category, options: Options) = (.record, [.duckOthers])

    /// Whether Kip may switch the session to \`silentPlayback\` now. Not while dictation holds
    /// it for recording, so the boat can't take the microphone's session away mid-sentence.
    public static func mayMixWithOthers(currentCategory: String) -> Bool {
        currentCategory != Category.record.rawValue
            && currentCategory != "AVAudioSessionCategoryPlayAndRecord"
    }
}

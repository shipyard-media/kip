import AVFoundation
import KipKit

/// Applies \`AudioSessionPolicy\` to the iPhone's audio session, so Kip never stops music or
/// podcasts playing in other apps. The Mac has no shared audio session and needs none of this.
enum AudioSessionSetup {
    #if os(iOS)
    /// Lets other apps' audio keep playing alongside Kip's silent clips. Called at launch and
    /// before the boat starts playing. Leaves dictation's recording session alone.
    static func mixWithOthers() {
        let session = AVAudioSession.sharedInstance()
        guard AudioSessionPolicy.mayMixWithOthers(currentCategory: session.category.rawValue) else { return }
        let policy = AudioSessionPolicy.silentPlayback
        let category = AVAudioSession.Category(rawValue: policy.category.rawValue)
        if session.category == category, session.categoryOptions.contains(.mixWithOthers) { return }
        try? session.setCategory(category, mode: .default, options: options(policy.options))
    }

    /// After dictation lets go of the session, hands it back set to mix with other apps' audio.
    static func restoreAfterDictation() {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        let policy = AudioSessionPolicy.silentPlayback
        try? session.setCategory(AVAudioSession.Category(rawValue: policy.category.rawValue),
                                 mode: .default, options: options(policy.options))
    }

    private static func options(_ options: AudioSessionPolicy.Options) -> AVAudioSession.CategoryOptions {
        var result: AVAudioSession.CategoryOptions = []
        if options.contains(.mixWithOthers) { result.insert(.mixWithOthers) }
        if options.contains(.duckOthers) { result.insert(.duckOthers) }
        return result
    }
    #else
    static func mixWithOthers() {}
    static func restoreAfterDictation() {}
    #endif
}

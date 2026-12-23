import AVFoundation
import KipKit
import NaturalLanguage
import Observation
#if os(iOS)
import MediaPlayer
#endif

/// Reads a story aloud in the device's own voice, page by page, with no connection needed. On
/// iPhone it goes on with the screen locked, with play and pause on the Lock Screen.
@MainActor
@Observable
final class StoryVoice: NSObject {
    private(set) var isSpeaking = false
    /// Called with the page whose words are starting. 0 is the title.
    @ObservationIgnored var onPage: ((Int) -> Void)?

    @ObservationIgnored private let speaker = AVSpeechSynthesizer()
    /// The page each waiting piece of speech is for. Empty once stopped, so a late callback about
    /// the old ones changes nothing.
    @ObservationIgnored private var pages: [ObjectIdentifier: Int] = [:]
    @ObservationIgnored private var reading: Story?
    @ObservationIgnored private var currentPage = 0

    override init() {
        super.init()
        speaker.delegate = self
    }

    /// Starts at a page, or goes on where it was paused on that page.
    func read(_ story: Story, from page: Int) {
        if speaker.isPaused, reading == story, page == currentPage, !pages.isEmpty {
            speaker.continueSpeaking()
            isSpeaking = true
            return
        }
        pages = [:]
        speaker.stopSpeaking(at: .immediate)
        reading = story
        currentPage = page
        prepareSound(for: story)
        let voice = Self.voice(for: story)
        for (i, words) in ([story.title] + story.pages.map(Story.plain)).enumerated().dropFirst(page) {
            let piece = AVSpeechUtterance(string: words)
            piece.voice = voice
            // A little slower than speech usually is, with a breath between pages.
            piece.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
            piece.postUtteranceDelay = 0.6
            pages[ObjectIdentifier(piece)] = i
            speaker.speak(piece)
        }
        isSpeaking = true
    }

    func pause() {
        speaker.pauseSpeaking(at: .word)
        isSpeaking = false
    }

    func stop() {
        guard reading != nil else { return }
        pages = [:]
        reading = nil
        isSpeaking = false
        speaker.stopSpeaking(at: .immediate)
        releaseSound()
    }

    private func started(_ piece: ObjectIdentifier) {
        guard let page = pages[piece] else { return }
        currentPage = page
        onPage?(page)
    }

    private func finished(_ piece: ObjectIdentifier) {
        guard pages.removeValue(forKey: piece) != nil, pages.isEmpty else { return }
        stop()
    }

    /// The best voice on the device for the story's language.
    private static func voice(for story: Story) -> AVSpeechSynthesisVoice? {
        let language = NLLanguageRecognizer.dominantLanguage(for: story.pages.first ?? story.title)?.rawValue
        let mine = AVSpeechSynthesisVoice.currentLanguageCode()
        guard let language, !mine.hasPrefix(language) else { return best(for: mine) }
        return best(for: language) ?? best(for: mine)
    }

    private static func best(for language: String) -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix(language) && !$0.voiceTraits.contains(.isNoveltyVoice) && $0.quality != .default
        }
        return voices.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: language)
    }

    // MARK: The iPhone's sound

    private func prepareSound(for story: Story) {
        #if os(iOS)
        // Dictation keeps the microphone's session; the two are never on screen together.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: story.title,
            MPMediaItemPropertyArtist: "Kip",
        ]
        let remote = MPRemoteCommandCenter.shared()
        for command in [remote.playCommand, remote.pauseCommand, remote.togglePlayPauseCommand] { command.removeTarget(nil) }
        remote.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.resume() }
            return .success
        }
        remote.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.pause() }
            return .success
        }
        remote.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.isSpeaking { self.pause() } else { self.resume() }
            }
            return .success
        }
        #endif
    }

    private func resume() {
        guard let reading else { return }
        read(reading, from: currentPage)
    }

    private func releaseSound() {
        #if os(iOS)
        let remote = MPRemoteCommandCenter.shared()
        for command in [remote.playCommand, remote.pauseCommand, remote.togglePlayPauseCommand] { command.removeTarget(nil) }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        // Music that Kip's voice paused goes on.
        AudioSessionSetup.restoreAfterDictation()
        #endif
    }
}

extension StoryVoice: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let piece = ObjectIdentifier(utterance)
        Task { @MainActor in self.started(piece) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let piece = ObjectIdentifier(utterance)
        Task { @MainActor in self.finished(piece) }
    }
}

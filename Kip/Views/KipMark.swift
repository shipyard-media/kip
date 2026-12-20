import AVFoundation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Kip, the little toy boat, on its pale sky tile: larger on the welcome screen. Beside its
/// replies in the chat it shows without the tile (showsTile: false). While Kip works the boat rocks and puffs smoke; when it finishes, it gives a
/// little hop. The tile is light in dark mode too, like an app icon, because the boat is.
///
/// The still and the clips come from Todd's art (art/character/make_tiles.py): `KipMark` in the
/// asset catalog, and `kip-idle.mp4` (welcome screen) and `kip-working.mp4` (while Kip works) in
/// Resources/Tugboat. A clip that's missing, or Reduce Motion, leaves the still.
struct KipMark: View {
    enum Mood: Equatable {
        case resting
        case working
    }

    var size: CGFloat = 24
    var mood: Mood = .resting
    /// Plays the idle clip when there is one, for the welcome screen. Small tiles stay still.
    var animatedWhenResting = false
    /// Draws the boat on its pale sky tile. Off in the chat's work line, where the tile stood
    /// out awkwardly in dark mode: there the boat sits straight on the chat background.
    var showsTile = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Counts finished jobs, for the hop.
    @State private var finishes = 0

    var body: some View {
        Group {
            if showsTile {
                tile
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                    }
            } else {
                bareBoat
                    .frame(width: size, height: size)
            }
        }
        .keyframeAnimator(initialValue: Hop(), trigger: finishes) { content, hop in
            content
                .offset(y: hop.lift)
                .rotationEffect(.degrees(hop.tilt), anchor: .bottom)
        } keyframes: { _ in
            KeyframeTrack(\.lift) {
                SpringKeyframe(-size * 0.22, duration: 0.18, spring: .snappy)
                SpringKeyframe(0, duration: 0.45, spring: .bouncy)
            }
            KeyframeTrack(\.tilt) {
                LinearKeyframe(-6, duration: 0.12)
                LinearKeyframe(5, duration: 0.16)
                SpringKeyframe(0, duration: 0.35, spring: .bouncy)
            }
        }
        .onChange(of: mood) { old, new in
            if old == .working, new == .resting, !reduceMotion { finishes += 1 }
        }
        .accessibilityHidden(true)
    }

    private var tile: some View {
        // The still sits under the clip, so there's never an empty tile while it loads.
        Image("KipMark")
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fill)
            .overlay {
                if !reduceMotion, let url = clip {
                    LoopingVideo(url: url)
                        .id(url)
                }
            }
    }

    /// True once the transparent working clip has drawn a frame.
    @State private var workingClipReady = false

    /// The boat with no tile behind it: the transparent still, with the transparent working
    /// clip over it while Kip works (unless Reduce Motion is on). The clip is transparent, so
    /// the still is hidden once the clip has drawn its first frame; until then, and whenever
    /// the clip isn't playing, the still shows, so there's never a blank or doubled boat.
    private var bareBoat: some View {
        let showsWorkingClip = !reduceMotion && mood == .working && KipClip.url(.workingAlpha) != nil
        return Group {
            if let still = KipAlphaArt.still {
                Image(decorative: still, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Color.clear
            }
        }
        .opacity(showsWorkingClip && workingClipReady ? 0 : 1)
        .overlay {
            if showsWorkingClip, let url = KipClip.url(.workingAlpha) {
                LoopingVideo(url: url) { ready in workingClipReady = ready }
                    .id(url)
            }
        }
        .onChange(of: showsWorkingClip) { _, shows in
            if !shows { workingClipReady = false }
        }
    }

    private var clip: URL? {
        switch mood {
        case .working: return KipClip.url(.working)
        case .resting: return animatedWhenResting ? KipClip.url(.idle) : nil
        }
    }

    struct Hop {
        var lift: CGFloat = 0
        var tilt: Double = 0
    }
}

/// The boat clips that ship with Kip, if any.
enum KipClip: String {
    case idle = "kip-idle"
    case working = "kip-working"
    /// The working loop with no tile, on a transparent background (HEVC with alpha).
    case workingAlpha = "kip-working-alpha"
    /// The still with no tile, on a transparent background (a one-frame HEVC with alpha).
    case stillAlpha = "kip-still-alpha"

    static func url(_ clip: KipClip) -> URL? {
        for ext in ["mp4", "mov"] {
            if let url = Bundle.main.url(forResource: clip.rawValue, withExtension: ext) { return url }
        }
        return nil
    }
}

/// The transparent still, decoded once from its one-frame clip.
enum KipAlphaArt {
    static let still: CGImage? = {
        guard let url = KipClip.url(.stillAlpha) else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        return try? generator.copyCGImage(at: .zero, actualTime: nil)
    }()
}

/// A short clip playing on a loop, silently, with no controls: for the boat.
struct LoopingVideo: View {
    let url: URL
    /// Told when the clip's layer starts or stops showing frames, if anyone needs to know.
    var onReadyForDisplay: ((Bool) -> Void)? = nil

    var body: some View {
        PlayerLayerView(url: url, onReadyForDisplay: onReadyForDisplay)
    }
}

#if os(macOS)
private struct PlayerLayerView: NSViewRepresentable {
    let url: URL
    var onReadyForDisplay: ((Bool) -> Void)?

    func makeNSView(context: Context) -> PlayerHostView {
        let view = PlayerHostView(url: url)
        view.onReadyForDisplay = onReadyForDisplay
        view.watchReadyForDisplay()
        return view
    }

    func updateNSView(_ view: PlayerHostView, context: Context) {
        view.onReadyForDisplay = onReadyForDisplay
    }

    static func dismantleNSView(_ view: PlayerHostView, coordinator: ()) {
        view.stop()
    }
}

final class PlayerHostView: NSView {
    private let looper: Looper
    var onReadyForDisplay: ((Bool) -> Void)?
    private var readyObservation: NSKeyValueObservation?

    func watchReadyForDisplay() {
        guard onReadyForDisplay != nil, let layer = layer as? AVPlayerLayer else { return }
        readyObservation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            self?.reportReady(layer.isReadyForDisplay)
        }
    }

    /// Reports on the next main-queue turn, so it never changes SwiftUI state mid-update.
    func reportReady(_ ready: Bool) {
        guard let callback = onReadyForDisplay else { return }
        DispatchQueue.main.async { callback(ready) }
    }

    init(url: URL) {
        looper = Looper(url: url)
        super.init(frame: .zero)
        // A layer-hosting view: the layer first, then wantsLayer.
        layer = looper.layer
        wantsLayer = true
        // Clear, so a clip with a transparent background shows what's behind it.
        layer?.isOpaque = false
        layer?.backgroundColor = nil
    }

    required init?(coder: NSCoder) { nil }

    func stop() { looper.stop() }
}
#else
private struct PlayerLayerView: UIViewRepresentable {
    let url: URL
    var onReadyForDisplay: ((Bool) -> Void)?

    func makeUIView(context: Context) -> PlayerHostView {
        let view = PlayerHostView(url: url)
        view.onReadyForDisplay = onReadyForDisplay
        view.watchReadyForDisplay()
        return view
    }

    func updateUIView(_ view: PlayerHostView, context: Context) {
        view.onReadyForDisplay = onReadyForDisplay
    }

    static func dismantleUIView(_ view: PlayerHostView, coordinator: ()) {
        view.stop()
    }
}

final class PlayerHostView: UIView {
    private var looper: Looper?
    var onReadyForDisplay: ((Bool) -> Void)?
    private var readyObservation: NSKeyValueObservation?

    func watchReadyForDisplay() {
        guard onReadyForDisplay != nil, let layer = layer as? AVPlayerLayer else { return }
        readyObservation = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            self?.reportReady(layer.isReadyForDisplay)
        }
    }

    /// Reports on the next main-queue turn, so it never changes SwiftUI state mid-update.
    func reportReady(_ ready: Bool) {
        guard let callback = onReadyForDisplay else { return }
        DispatchQueue.main.async { callback(ready) }
    }

    override class var layerClass: AnyClass { AVPlayerLayer.self }

    init(url: URL) {
        super.init(frame: .zero)
        let layer = self.layer as! AVPlayerLayer
        looper = Looper(url: url, layer: layer)
        isUserInteractionEnabled = false
        // Clear, so a clip with a transparent background shows what's behind it.
        isOpaque = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { nil }

    func stop() { looper?.stop() }
}
#endif

/// Keeps one clip looping in a player layer. Muted, and it never keeps the screen awake.
private final class Looper {
    let layer: AVPlayerLayer
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper?

    init(url: URL, layer: AVPlayerLayer = AVPlayerLayer()) {
        self.layer = layer
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        layer.player = player
        layer.videoGravity = .resizeAspectFill
        looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
        // On iPhone, the default audio session pauses other apps' music when a video starts,
        // even a muted one. Mix with it instead.
        AudioSessionSetup.mixWithOthers()
        player.play()
    }

    func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
    }
}

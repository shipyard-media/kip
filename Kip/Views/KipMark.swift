import AVFoundation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Kip, the little toy boat, on its pale sky tile: small beside its replies and larger on the
/// welcome screen. While Kip works the boat rocks and puffs smoke; when it finishes, it gives a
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Counts finished jobs, for the hop.
    @State private var finishes = 0

    var body: some View {
        tile
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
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

    static func url(_ clip: KipClip) -> URL? {
        Bundle.main.url(forResource: clip.rawValue, withExtension: "mp4")
            ?? Bundle.main.url(forResource: clip.rawValue, withExtension: "mov")
    }
}

/// A short clip playing on a loop, silently, with no controls: for the boat.
struct LoopingVideo: View {
    let url: URL

    var body: some View {
        PlayerLayerView(url: url)
    }
}

#if os(macOS)
private struct PlayerLayerView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PlayerHostView {
        PlayerHostView(url: url)
    }

    func updateNSView(_ view: PlayerHostView, context: Context) {}

    static func dismantleNSView(_ view: PlayerHostView, coordinator: ()) {
        view.stop()
    }
}

final class PlayerHostView: NSView {
    private let looper: Looper

    init(url: URL) {
        looper = Looper(url: url)
        super.init(frame: .zero)
        // A layer-hosting view: the layer first, then wantsLayer.
        layer = looper.layer
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    func stop() { looper.stop() }
}
#else
private struct PlayerLayerView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PlayerHostView {
        PlayerHostView(url: url)
    }

    func updateUIView(_ view: PlayerHostView, context: Context) {}

    static func dismantleUIView(_ view: PlayerHostView, coordinator: ()) {
        view.stop()
    }
}

final class PlayerHostView: UIView {
    private var looper: Looper?

    override class var layerClass: AnyClass { AVPlayerLayer.self }

    init(url: URL) {
        super.init(frame: .zero)
        let layer = self.layer as! AVPlayerLayer
        looper = Looper(url: url, layer: layer)
        isUserInteractionEnabled = false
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

import AVFoundation
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Kip's tugboat, as a small rounded tile beside its replies and larger on the welcome screen.
/// While Kip works, smoke puffs from its funnel; when it finishes, it gives a little hop.
///
/// Animated clips can stand in for the drawn version: put `kip-idle.mp4` (the welcome screen),
/// `kip-working.mp4` (while Kip works) or `kip-toot.mp4` (once, when a reply is done) in
/// Resources/Tugboat and they're used where they fit. Without them, or with Reduce Motion on,
/// Kip draws the tile and its smoke itself.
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
            .overlay(alignment: .top) {
                if mood == .working, !reduceMotion, KipClip.url(.working) == nil {
                    SmokePuffs(size: size)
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

    @ViewBuilder
    private var tile: some View {
        if !reduceMotion, let url = clip {
            LoopingVideo(url: url)
        } else {
            Image("KipMark")
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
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

/// The tugboat clips that ship with Kip, if any.
enum KipClip: String {
    case idle = "kip-idle"
    case working = "kip-working"
    case toot = "kip-toot"

    static func url(_ clip: KipClip) -> URL? {
        Bundle.main.url(forResource: clip.rawValue, withExtension: "mp4")
            ?? Bundle.main.url(forResource: clip.rawValue, withExtension: "mov")
    }
}

/// Three soft puffs rising from the funnel, drawn so they show on light and dark backgrounds.
private struct SmokePuffs: View {
    let size: CGFloat

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            Canvas { canvas, canvasSize in
                let time = context.date.timeIntervalSinceReferenceDate
                let period = 1.8
                // The funnel's top, in the tile's own coordinates, then lifted into this canvas.
                let origin = CGPoint(x: canvasSize.width * 0.53, y: canvasSize.height - size * 0.72)
                for i in 0..<3 {
                    let phase = ((time / period) + Double(i) / 3).truncatingRemainder(dividingBy: 1)
                    let rise = size * 0.75 * phase
                    let drift = size * 0.12 * sin(phase * .pi)
                    let radius = size * (0.07 + 0.09 * phase)
                    let center = CGPoint(x: origin.x + drift, y: origin.y - rise)
                    let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    let opacity = phase < 0.15 ? phase / 0.15 : 1 - (phase - 0.15) / 0.85
                    canvas.fill(Path(ellipseIn: rect), with: .color(.gray.opacity(0.45 * opacity)))
                }
            }
        }
        .frame(width: size, height: size * 1.6)
        .offset(y: -size * 0.6)
        .allowsHitTesting(false)
    }
}

/// A short clip playing on a loop, silently, with no controls: for the tugboat.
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
        player.play()
    }

    func stop() {
        player.pause()
        looper?.disableLooping()
        looper = nil
    }
}

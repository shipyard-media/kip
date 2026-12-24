import AVFoundation
import SwiftUI

/// The boat sailing away or arriving, once, with nothing behind it (kip#212). Only while a device
/// pairs for the first time. The boat stays in the middle of the clip: whoever shows it slides it.
///
/// The clips are HEVC with a clear background, which only a Mac can write
/// (art/character/encode_alpha.swift). Without one, the still takes its place and slides the same.
struct KipClip: View {
    enum Name: String {
        /// Starts on the still, turns and sets off.
        case leave = "kip-leave-alpha"
        /// Comes in and stops on the still.
        case arrive = "kip-arrive-alpha"

        var url: URL? { Bundle.main.url(forResource: rawValue, withExtension: "mov") }
    }

    let name: Name
    let size: CGFloat
    /// It waits on its first frame until this is true.
    let plays: Bool

    var body: some View {
        Group {
            if let url = name.url {
                PlayerLayerView(url: url, plays: plays)
            } else {
                KipStill()
            }
        }
        .frame(width: size, height: size)
        .background { BoatShade(size: size) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A soft patch under the large boat, so it doesn't look pasted on.
struct BoatShade: View {
    let size: CGFloat

    var body: some View {
        Ellipse()
            .fill(Color(red: 0.04, green: 0.17, blue: 0.33).opacity(0.16))
            .frame(width: size * 0.58, height: size * 0.055)
            .blur(radius: size * 0.03)
            .offset(y: size * 0.4025)
    }
}

#if os(macOS)
private struct PlayerLayerView: NSViewRepresentable {
    let url: URL
    let plays: Bool

    func makeNSView(context: Context) -> PlayerHostView { PlayerHostView(url: url) }
    func updateNSView(_ view: PlayerHostView, context: Context) { if plays { view.clip.play() } }
    static func dismantleNSView(_ view: PlayerHostView, coordinator: ()) { view.clip.stop() }
}

private final class PlayerHostView: NSView {
    let clip: Clip

    init(url: URL) {
        clip = Clip(url: url, layer: AVPlayerLayer())
        super.init(frame: .zero)
        // A layer-hosting view: the layer first, then wantsLayer.
        layer = clip.layer
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = nil
    }

    required init?(coder: NSCoder) { nil }
}
#else
private struct PlayerLayerView: UIViewRepresentable {
    let url: URL
    let plays: Bool

    func makeUIView(context: Context) -> PlayerHostView { PlayerHostView(url: url) }
    func updateUIView(_ view: PlayerHostView, context: Context) { if plays { view.clip?.play() } }
    static func dismantleUIView(_ view: PlayerHostView, coordinator: ()) { view.clip?.stop() }
}

private final class PlayerHostView: UIView {
    private(set) var clip: Clip?

    override class var layerClass: AnyClass { AVPlayerLayer.self }

    init(url: URL) {
        super.init(frame: .zero)
        clip = (layer as? AVPlayerLayer).map { Clip(url: url, layer: $0) }
        isUserInteractionEnabled = false
        isOpaque = false
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) { nil }
}
#endif

/// Plays a clip once and stays on its last frame. Muted, and it never keeps the screen awake.
@MainActor
private final class Clip {
    let layer: AVPlayerLayer
    private let player = AVPlayer()
    private var started = false

    init(url: URL, layer: AVPlayerLayer) {
        self.layer = layer
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = false
        player.actionAtItemEnd = .pause
        layer.player = player
        layer.videoGravity = .resizeAspect
        // Keeps the clear background clear.
        layer.pixelBufferAttributes = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        // On iPhone, the default audio session pauses other apps' music when a video starts, even
        // a muted one. Mix with it instead.
        AudioSessionSetup.mixWithOthers()
        player.replaceCurrentItem(with: AVPlayerItem(url: url))
    }

    func play() {
        guard !started else { return }
        started = true
        player.play()
    }

    func stop() { player.pause() }
}

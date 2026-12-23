import AVFoundation
import SwiftUI

/// Kip, the little toy boat, still and with nothing behind it: at the end of the newest reply in a
/// conversation, and larger on the welcome screen. Nowhere else, so it stays a small hello
/// (kip#174).
struct KipMark: View {
    var size: CGFloat = 24

    var body: some View {
        Group {
            if let still = KipArt.still {
                Image(decorative: still, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Color.clear
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Todd's art (art/character/make_alpha_clips.py) on a transparent background: a one-frame clip,
/// decoded once.
private enum KipArt {
    static let still: CGImage? = {
        guard let url = Bundle.main.url(forResource: "kip-still-alpha", withExtension: "mov") else { return nil }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        return try? generator.copyCGImage(at: .zero, actualTime: nil)
    }()
}

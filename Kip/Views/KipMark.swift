import ImageIO
import SwiftUI

/// Kip, the little toy boat, still and with nothing behind it: at the end of the newest reply in a
/// conversation, and larger on the welcome screen (kip#174). It moves only where there's a
/// reason to: while Kip works, under your finger on the welcome screen, and the first time a
/// device pairs (kip#212). All of those start and end on this picture.
struct KipMark: View {
    var size: CGFloat = 24

    var body: some View {
        KipStill()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The still itself, as large as the space it gets.
struct KipStill: View {
    var body: some View {
        if let still = KipArt.still {
            BoatPicture(image: still)
        } else {
            Color.clear
        }
    }
}

/// One picture of the boat, drawn smoothly at any size.
struct BoatPicture: View {
    let image: CGImage

    var body: some View {
        Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
    }
}

/// Todd's boat, built in Blender. Every picture and clip frames it the same way, so one can take
/// another's place without a jump.
@MainActor
enum KipArt {
    static let still = picture("kip-still")
    /// The rock, the nod and a puff of smoke, 96 pixels each: about 3 MB with all 74 open.
    static let work = BoatPictures(keeping: 74)

    static func picture(_ name: String) -> CGImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "webp"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        // Opened now, not while it's being drawn.
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

/// Pictures opened as they're needed, keeping the last few.
@MainActor
final class BoatPictures {
    private let limit: Int
    private var open: [String: CGImage] = [:]
    /// Oldest first.
    private var order: [String] = []

    init(keeping limit: Int) { self.limit = limit }

    func picture(_ name: String) -> CGImage? {
        if let image = open[name] { return image }
        guard let image = KipArt.picture(name) else { return nil }
        open[name] = image
        order.append(name)
        if order.count > limit { open[order.removeFirst()] = nil }
        return image
    }
}

/// Redraws 60 times a second until a moment, then never again.
struct UntilThen: TimelineSchedule {
    let end: Date

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnyIterator<Date> {
        var next: Date? = min(startDate, end)
        return AnyIterator {
            guard let now = next else { return nil }
            next = now < end ? min(end, now.addingTimeInterval(1.0 / 60.0)) : nil
            return now
        }
    }
}

import Foundation

/// The band of light that sweeps across Kip's live work line ("Kip is on it", "Reading
/// README.md") while Kip works (#90). This is only the timing and position math; the app draws
/// it as a horizontal gradient over the text.
///
/// Positions are in unit space across the text: 0 is its leading edge, 1 its trailing edge.
/// Each sweep starts with the band wholly before the text and ends with it wholly past it, so
/// the text is plain at both ends of a sweep and during the rest between sweeps: wrapping from
/// one sweep to the next never makes the highlight jump.
public struct Shimmer: Equatable, Sendable {
    /// Seconds the band takes to cross the text.
    public var sweep: Double
    /// Seconds the text stays plain between sweeps.
    public var rest: Double
    /// Half the band's width, as a fraction of the text's width.
    public var halfWidth: Double

    public init(sweep: Double = 1.6, rest: Double = 0.7, halfWidth: Double = 0.3) {
        self.sweep = max(sweep, 0)
        self.rest = max(rest, 0)
        self.halfWidth = max(halfWidth, 0)
    }

    /// Seconds from the start of one sweep to the start of the next.
    public var period: Double { sweep + rest }

    /// Where the band's gradient runs at a moment: the highlight is brightest halfway between
    /// `start` and `end` and fades to the text's plain color at both.
    public struct Band: Equatable, Sendable {
        public var start: Double
        public var end: Double
        public var center: Double { (start + end) / 2 }
    }

    /// How far through the current sweep `time` is, from 0 to 1, eased in and out so the band
    /// glides rather than lurches. Holds at 1 while resting between sweeps.
    public func progress(at time: TimeInterval) -> Double {
        guard sweep > 0, period > 0, time.isFinite else { return 1 }
        var t = time.truncatingRemainder(dividingBy: period)
        if t < 0 { t += period }
        let linear = min(t / sweep, 1)
        return linear * linear * (3 - 2 * linear)  // smoothstep
    }

    /// The band at `time`: its center travels from `-halfWidth` (wholly before the text) to
    /// `1 + halfWidth` (wholly past it) over each sweep.
    public func band(at time: TimeInterval) -> Band {
        let center = -halfWidth + progress(at: time) * (1 + 2 * halfWidth)
        return Band(start: center - halfWidth, end: center + halfWidth)
    }
}

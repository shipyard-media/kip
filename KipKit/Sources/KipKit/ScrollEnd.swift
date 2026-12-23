import Foundation

/// Tells the two ways a conversation can leave its end without a finger on it apart (kip#173).
///
/// Its rows can change height under it, and then it goes back to the end. Or something you use
/// can move it: VoiceOver going to an older message, Page Up, the scroll bar. Then it stays
/// where that put it.
public enum ScrollEnd: Equatable, Sendable {
    /// Nothing to do.
    case stay
    /// The end slipped out of view by itself.
    case goBack
    /// You went to another part of the conversation.
    case left

    /// How close to the end still counts as reading the latest messages.
    public static let slack: CGFloat = 60
    /// How far the end may slip out of view, while you're at it, before it goes back there.
    public static let drift: CGFloat = 8

    /// Where the conversation rests.
    public struct Place: Equatable, Sendable {
        /// The top of what's in view, from the top of the conversation.
        public var top: CGFloat
        public var contentHeight: CGFloat
        /// How far above its true end it rests: the bar under it is part of the end.
        public var aboveEnd: CGFloat
        /// What the bars at the top and bottom cover.
        public var bars: CGFloat

        public init(top: CGFloat, contentHeight: CGFloat, aboveEnd: CGFloat, bars: CGFloat) {
            self.top = top
            self.contentHeight = contentHeight
            self.aboveEnd = aboveEnd
            self.bars = bars
        }
    }

    /// What a move away from the end means, in a pane that kept its size.
    /// - Parameter settled: the chat has opened and the app is in front. Before that, only the
    ///   system moves it.
    public static func of(_ old: Place, _ new: Place, settled: Bool) -> ScrollEnd {
        guard new.aboveEnd > drift else { return .stay }
        if settled, old.bars == new.bars {
            // Rows that got shorter pull the view up with them, by as much as they lost.
            let change = new.contentHeight - old.contentHeight
            let up = (old.top - new.top) - max(0, -change)
            // Rows further up get their real height as you reach them, so then only a real move
            // counts.
            if up > (abs(change) < 0.5 ? 1 : slack) { return .left }
        }
        return .goBack
    }
}

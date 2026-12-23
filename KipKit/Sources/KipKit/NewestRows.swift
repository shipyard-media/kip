/// Which rows of a conversation are laid out for real, and which are drawn only when you scroll
/// up to them (kip#173).
///
/// A lazy stack guesses the height of the rows it hasn't drawn. Rows here run from one line to a
/// page's card, so the guess can be far off, and a chat opened past its own end: blank. The
/// newest rows, always more than a screenful, are never guessed.
public struct NewestRows: Equatable, Sendable {
    /// How many are laid out for real when a chat opens. More arrive as you go on.
    public static let count = 30

    /// How many older ones there were once the chat had opened.
    private var settled = 0

    public init() {}

    /// How many rows, from the top, are drawn only when needed. While a chat opens that follows
    /// its history as it comes in; after that it stays, so nothing you're reading moves.
    public func older(of total: Int, isOpening: Bool) -> Int {
        isOpening ? max(0, total - Self.count) : min(settled, total)
    }

    /// The chat has opened with this many rows.
    public mutating func settle(total: Int) {
        settled = older(of: total, isOpening: true)
    }
}

import Foundation

/// Which of Kip's replies fit in a bubble (kip#223): short ones of words alone. It goes by what
/// was written and not by the space there is, so a reply looks the same on every device and
/// doesn't change when you turn the iPhone or pick larger text.
public enum ReplyBubble {
    /// About as many lines as still read as a message, on an iPhone at the standard text size.
    static let lines = 8.0
    static let lineLength = 36
    /// The space between two paragraphs, in lines.
    static let gap = 0.5

    /// Cards are left out: they have their own place under the bubble.
    public static func holds(_ parts: [ReplyPart]) -> Bool {
        holds(parts.flatMap { part -> [MarkdownBlock] in
            if case .words(let blocks) = part { return blocks }
            return []
        })
    }

    public static func holds(_ blocks: [MarkdownBlock]) -> Bool {
        var height = 0.0
        for block in blocks {
            switch block {
            case .heading, .list, .code, .table, .rule: return false
            case .paragraph(let text), .quote(let text):
                // Long whatever is in it, and not worth counting again with every new word.
                if text.utf8.count > 4_000 { return false }
                height += (height == 0 ? 0 : gap) + Double(lines(of: text))
            }
            if height > lines { return false }
        }
        return true
    }

    /// The lines a text takes on an iPhone, without its Markdown.
    static func lines(of text: String) -> Int {
        Markdown.plain(text).components(separatedBy: "\n").reduce(0) { sum, line in
            // Chinese, Japanese, Korean and emoji are about twice as wide.
            let width = line.unicodeScalars.reduce(0) { $0 + ($1.value >= 0x1100 && !isNarrow($1) ? 2 : 1) }
            return sum + max(1, (width + lineLength - 1) / lineLength)
        }
    }

    /// Dashes, quotes, bullets and other signs that stand among ordinary letters.
    private static func isNarrow(_ scalar: Unicode.Scalar) -> Bool {
        (0x1E00...0x2BFF).contains(scalar.value) || (0xFE00...0xFE0F).contains(scalar.value)
    }
}

import Foundation

/// A reply as it's drawn in the chat (kip#227): Kip's words in gray bubbles, and between them the
/// things that have a card of their own.
public enum ReplyBubble: Hashable, Sendable {
    /// One bubble. Paragraphs, lists, quotes and headings in a row share it.
    case words([MarkdownBlock])
    case table(header: [String], rows: [[String]], alignments: [MarkdownAlignment])
    case code(language: String?, text: String)
    /// A list to tick, a few picks or a story.
    case card(ReplyPart)

    /// A new bubble starts only after a table, code or a card.
    public static func bubbles(of parts: [ReplyPart]) -> [ReplyBubble] {
        var bubbles: [ReplyBubble] = []
        for part in parts {
            guard case .words(let blocks) = part else {
                bubbles.append(.card(part))
                continue
            }
            var words: [MarkdownBlock] = []
            func end() {
                if !words.isEmpty { bubbles.append(.words(words)) }
                words = []
            }
            for block in blocks {
                switch block {
                case .table(let header, let rows, let alignments):
                    end()
                    bubbles.append(.table(header: header, rows: rows, alignments: alignments))
                case .code(let language, let text):
                    end()
                    bubbles.append(.code(language: language, text: text))
                case .rule:
                    // The space between two paragraphs says it already.
                    continue
                default:
                    words.append(block)
                }
            }
            end()
        }
        return bubbles
    }
}

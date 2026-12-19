import Foundation

/// Text for one line of a list: the agent writes Markdown, and a preview shows the words without
/// the marks (`**64° and sunny**` reads "64° and sunny").
public enum PlainText {
    /// A conversation's name as a title bar and list show it: one short line. Until the agent
    /// names a conversation it's called by your first message, which can be long and hold a
    /// link, so a link becomes its last part ("Ultra-Water") and the rest is cut at a word,
    /// about 34 characters in, with an ellipsis.
    public static func title(_ text: String, limit: Int = 34) -> String {
        let words = text.split(whereSeparator: \.isWhitespace).map { word -> String in
            let w = String(word)
            guard w.hasPrefix("http://") || w.hasPrefix("https://") || w.hasPrefix("www.") else { return w }
            let trimmed = w.trimmingCharacters(in: CharacterSet(charactersIn: "/.,;:!?)"))
            let parts = trimmed.split(separator: "/")
            // "https://github.com/IanCadle/Ultra-Water" becomes "Ultra-Water"; a bare site, its host.
            if parts.count > 2, let last = parts.last { return String(last) }
            return parts.count >= 2 ? String(parts[1]) : trimmed
        }
        let flat = words.joined(separator: " ")
        guard flat.count > limit else { return flat }
        var out = ""
        for word in words {
            let next = out.isEmpty ? word : out + " " + word
            if next.count > limit { break }
            out = next
        }
        if out.isEmpty { out = String(flat.prefix(limit)) }
        return out.trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-")) + "\u{2026}"
    }

    public static func preview(_ markdown: String) -> String {
        var lines: [String] = []
        var inFence = false
        for raw in markdown.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                inFence.toggle()
                continue
            }
            if !inFence {
                line = strippingLineStart(line)
                if isRule(line) { continue }
            }
            if !line.isEmpty { lines.append(line) }
        }
        var text = lines.joined(separator: " ")
        // Images and links keep their words: ![alt](url) and [text](url).
        text = replacing(#"!\[([^\]]*)\]\([^)]*\)"#, in: text, with: "$1")
        text = replacing(#"\[([^\]]+)\]\([^)]*\)"#, in: text, with: "$1")
        // Bold, italic, strikethrough and code marks around words.
        text = replacing(#"(\*\*|__)(\S(?:.*?\S)?)\1"#, in: text, with: "$2")
        text = replacing(#"(?<![\w*])\*(\S(?:.*?\S)?)\*(?![\w*])"#, in: text, with: "$1")
        text = replacing(#"(?<!\w)_(\S(?:.*?\S)?)_(?!\w)"#, in: text, with: "$1")
        text = replacing(#"~~(\S(?:.*?\S)?)~~"#, in: text, with: "$1")
        text = replacing(#"`+([^`]+?)`+"#, in: text, with: "$1")
        text = replacing(#"\s+"#, in: text, with: " ")
        return text.trimmingCharacters(in: .whitespaces)
    }

    /// Headings, quotes and list markers at the start of a line.
    private static func strippingLineStart(_ line: String) -> String {
        var line = line
        line = replacing(#"^#{1,6}\s+"#, in: line, with: "")
        line = replacing(#"^(>\s?)+"#, in: line, with: "")
        line = replacing(#"^([-*+]|\d{1,3}[.)])\s+(\[[ xX]\]\s+)?"#, in: line, with: "")
        return line
    }

    private static func isRule(_ line: String) -> Bool {
        let marks = line.filter { !$0.isWhitespace }
        return marks.count >= 3 && Set(marks).count == 1 && "-*_".contains(marks.first!)
    }

    private static func replacing(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}

import Foundation

/// Text for one line of a list: the agent writes Markdown, and a preview shows the words without
/// the marks (`**64° and sunny**` reads "64° and sunny").
public enum PlainText {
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

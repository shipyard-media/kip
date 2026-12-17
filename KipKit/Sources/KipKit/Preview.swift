import Foundation

extension ChatMessage {
    /// The message as one plain line for a list row: Markdown markup removed and runs of
    /// whitespace, line breaks included, turned into single spaces.
    public var previewText: String {
        Self.plainLine(text)
    }

    static func plainLine(_ text: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        let plain = (try? AttributedString(markdown: text, options: options)).map { String($0.characters) } ?? text
        return plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

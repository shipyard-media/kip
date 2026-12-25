import Foundation

/// A really long answer (kip#230): the chat has a short answer in a bubble with a card under it,
/// and the card opens the whole of it to read, like a note.
///
/// Kip can write the two apart: the short answer, then a "# 📄 Title" line, then the document. Any
/// other app shows that as an ordinary reply. An ordinary reply that turns out longer than about
/// an iPhone's screen becomes one as well, once it's complete. Nothing is cut or rewritten.
public struct ReplyDocument: Hashable, Sendable {
    public var title: String
    /// Under the title, as it was written.
    public var text: String
    /// All of it, for Copy.
    public var whole: String

    static let mark = "\u{1F4C4}"
    /// About an iPhone's screen between its bars, in lines of a bubble.
    static let screen = 30.0

    /// The document in a reply and the words for the bubble above its card, or nil when the
    /// reply stays in the chat.
    public static func find(in text: String, isWriting: Bool = false) -> (lead: String, document: ReplyDocument)? {
        if let marked = marked(text) { return marked }
        // It can only be told once it's all there, and a short text never is one.
        guard !isWriting, text.utf8.count > 500, Story.find(in: text) == nil else { return nil }
        let blocks = Markdown.blocks(text)
        guard isLong(blocks), ReplyPart.isWords(ReplyPart.parts(of: text)) else { return nil }
        var body = text
        var title = blocks.compactMap { block -> String? in
            if case .heading(_, let words) = block { return Story.plain(words) }
            return nil
        }.first ?? ""
        if case .heading? = blocks.first, !title.isEmpty {
            // It's drawn as the title, so it isn't said twice.
            let lines = text.components(separatedBy: "\n")
            if let at = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                body = lines[(at + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if title.isEmpty { title = subject(of: blocks) }
        return (lead(of: blocks), ReplyDocument(title: title, text: body, whole: text.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    /// The one Kip wrote as a document.
    private static func marked(_ text: String) -> (lead: String, document: ReplyDocument)? {
        guard text.contains(mark) else { return nil }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var inCode = false
        guard let at = lines.firstIndex(where: { line in
            let bare = line.trimmingCharacters(in: .whitespaces)
            if bare.hasPrefix("```") { inCode.toggle() }
            return !inCode && markedTitle(bare) != nil
        }), let title = markedTitle(lines[at].trimmingCharacters(in: .whitespaces)) else { return nil }
        let before = lines[..<at].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let body = lines[(at + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (before, ReplyDocument(title: title, text: body, whole: "# \(title)\n\n\(body)"))
    }

    private static func markedTitle(_ line: String) -> String? {
        guard line.hasPrefix("#") else { return nil }
        let words = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
        guard words.hasPrefix(mark) else { return nil }
        let title = Story.plain(String(words.dropFirst())).trimmingCharacters(in: CharacterSet(charactersIn: " *_\u{FE0F}"))
        return title.isEmpty ? nil : title
    }

    // MARK: How long

    /// More than about a screen. One rule for every device, so a chat looks the same on each.
    /// Something mostly quoted or in a code block is what was asked for, such as a draft
    /// message, and stays in the chat.
    static func isLong(_ blocks: [MarkdownBlock]) -> Bool {
        var lines = 0.0
        var shown = 0.0
        for block in blocks {
            let tall = height(of: block) + 0.5
            lines += tall
            switch block {
            case .quote, .code: shown += tall
            default: break
            }
        }
        return lines > screen && shown * 2 <= lines
    }

    private static func height(of block: MarkdownBlock) -> Double {
        switch block {
        case .heading(_, let text): 1.5 * Double(ReplyLength.lines(of: text))
        case .paragraph(let text), .quote(let text): Double(ReplyLength.lines(of: text))
        case .list(let items): items.reduce(0) { $0 + Double(ReplyLength.lines(of: $1.text)) + 0.25 }
        case .code(_, let text): Double(text.components(separatedBy: "\n").count) + 1.5
        case .table(_, let rows, _): 1.75 * Double(rows.count + 1)
        case .rule: 0.5
        }
    }

    /// About how long it takes to read.
    public var minutes: Int {
        let plain = Markdown.plain(text)
        // Chinese and Japanese have no spaces to count words by.
        let wide = plain.unicodeScalars.filter { (0x3040...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }.count
        let words = plain.split(whereSeparator: \.isWhitespace).count
        return max(1, Int((Double(words) / 220 + Double(wide) / 450).rounded()))
    }

    // MARK: The words in the bubble, and a title when it has none

    /// Its first paragraph, up to three sentences of it.
    private static func lead(of blocks: [MarkdownBlock]) -> String {
        for block in blocks {
            guard case .paragraph(let text) = block, ReplyPart.title(of: block) == nil else { continue }
            let all = sentences(text)
            return all.count > 3 ? all.prefix(3).joined().trimmingCharacters(in: .whitespacesAndNewlines) : text
        }
        return ""
    }

    private static func sentences(_ text: String) -> [String] {
        var all: [String] = []
        text.enumerateSubstrings(in: text.startIndex..., options: .bySentences) { sentence, _, _, _ in
            if let sentence { all.append(sentence) }
        }
        return all
    }

    /// The start of what it says first, in a few words.
    private static func subject(of blocks: [MarkdownBlock]) -> String {
        let first = blocks.compactMap { block -> String? in
            switch block {
            case .paragraph(let text), .quote(let text): text
            case .list(let items): items.first?.text
            default: nil
            }
        }.first ?? ""
        let plain = Markdown.plain(sentences(first).first ?? first).split(whereSeparator: \.isWhitespace)
        var title = ""
        for word in plain {
            guard title.isEmpty || title.count + word.count < 40 else {
                return title.trimmingCharacters(in: CharacterSet(charactersIn: ",;:.-\u{2013}\u{2014} ")) + "\u{2026}"
            }
            title += (title.isEmpty ? "" : " ") + word
        }
        title = title.trimmingCharacters(in: CharacterSet(charactersIn: ",;:.-\u{2013}\u{2014} "))
        return title.isEmpty ? String(localized: "The Whole Answer") : title
    }
}

/// Which documents in a conversation have a newer version further down: one with the same title.
/// Only the newest has a card, as with pages. It remembers what it read, because a conversation
/// asks with every word that comes in.
@MainActor
public final class DocumentIndex {
    private var seen: [String: (text: String, title: String?)] = [:]

    public init() {}

    /// The newest version's message, by the message of each older one.
    public func newer(in messages: [ChatMessage]) -> [String: String] {
        var newest: [String: String] = [:]
        var older: [String: String] = [:]
        for message in messages.reversed() where ReplySegments.isReplyText(message) {
            guard let title = title(of: message)?.lowercased() else { continue }
            if let id = newest[title] { older[message.id] = id } else { newest[title] = message.id }
        }
        return older
    }

    private func title(of message: ChatMessage) -> String? {
        let isWriting = message.status == .streaming
        // A quick look first: most replies are short.
        guard message.text.utf8.count > 500 || message.text.contains(ReplyDocument.mark) else { return nil }
        if !isWriting, let known = seen[message.id], known.text == message.text { return known.title }
        let title = ReplyDocument.find(in: message.text, isWriting: isWriting)?.document.title
        if !isWriting { seen[message.id] = (message.text, title) }
        return title
    }
}

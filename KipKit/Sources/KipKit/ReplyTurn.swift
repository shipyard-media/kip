import Foundation

/// What of one request's words is the answer, and what Kip only said on the way (kip#227).
///
/// Whatever is followed by more work, or by more words, was said on the way: it never gets a
/// bubble. While Kip works, the line at the end of the chat says it. The words after the last
/// step are the answer. When there are none, the last thing Kip said stays as the reply, so
/// nothing disappears. It goes by where the words stand and not by a mark on them, so older
/// chats read the same.
public enum ReplyTurn {
    /// More lines than this aren't something said on the way.
    static let lines = 8
    /// Words this short wait beside the boat until it's clear what they are: the answer, or a
    /// line before the next step.
    static let shortLines = 4

    /// Something Kip said in words, as opposed to a file, a question or a card.
    static func isWords(_ message: ChatMessage) -> Bool {
        guard message.role == .assistant, message.attachments.isEmpty,
              message.kind == .message || message.kind == .note else { return false }
        return !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Whether a text can be something said on the way: a few sentences. A list, a table, code
    /// or a card is part of the answer wherever it stands, and so is anything longer.
    static func canBeProgress(_ text: String) -> Bool {
        guard text.utf8.count < 2_000 else { return false }
        var count = 0
        for part in ReplyPart.parts(of: text) {
            guard case .words(let blocks) = part else { return false }
            for block in blocks {
                guard case .paragraph(let words) = block else { return false }
                count += ReplyLength.lines(of: words)
            }
        }
        return count <= lines
    }

    /// The conversation without what Kip said on the way.
    /// - Parameter live: the request Kip is working on.
    public static func shown(_ messages: [ChatMessage], live: String?) -> [ChatMessage] {
        var last: [String: Int] = [:]
        for (i, message) in messages.enumerated() where isWords(message) {
            if let run = message.run { last[run] = i }
        }
        guard !last.isEmpty else { return messages }
        return messages.enumerated().filter { i, message in
            guard isWords(message), let run = message.run, let end = last[run] else { return true }
            if i == end { return run != live || !waits(message) }
            return !(message.isOpening || canBeProgress(message.text))
        }.map(\.element)
    }

    /// Whether the newest words of a request that's still going stay out of the chat for now.
    private static func waits(_ message: ChatMessage) -> Bool {
        if message.isOpening { return true }
        guard canBeProgress(message.text) else { return false }
        if message.stepsAfter > 0 || message.kind == .note { return true }
        // It may be the whole of a short answer: then it gets its bubble when Kip is done.
        return !message.text.contains("\n\n") && ReplyLength.lines(of: message.text) <= shortLines
    }

    /// What the line beside the boat says in Kip's own words: the last thing it said, during the
    /// step it said it about. The step after that has a line of its own.
    public static func line(_ messages: [ChatMessage], live: String) -> String? {
        guard let message = messages.last(where: { $0.run == live && isWords($0) }), waits(message),
              message.stepsAfter == 1 || message.stepsAfter == 0 && (message.isOpening || message.kind == .note) else { return nil }
        let words = Markdown.plain(message.text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let end = words.trimmingCharacters(in: CharacterSet(charactersIn: ".:\u{2026} "))
        return end.isEmpty ? nil : end
    }
}

/// How long a text is, in lines on an iPhone at the standard text size. It goes by what was
/// written and not by the space there is, so a chat looks the same on every device and doesn't
/// change when you turn the iPhone or pick larger text.
enum ReplyLength {
    static let line = 36

    /// The lines a text takes, without its Markdown.
    static func lines(of text: String) -> Int {
        Markdown.plain(text).components(separatedBy: "\n").reduce(0) { sum, line in
            // Chinese, Japanese, Korean and emoji are about twice as wide.
            let width = line.unicodeScalars.reduce(0) { $0 + ($1.value >= 0x1100 && !isNarrow($1) ? 2 : 1) }
            return sum + max(1, (width + Self.line - 1) / Self.line)
        }
    }

    /// Dashes, quotes, bullets and other signs that stand among ordinary letters.
    private static func isNarrow(_ scalar: Unicode.Scalar) -> Bool {
        (0x1E00...0x2BFF).contains(scalar.value) || (0xFE00...0xFE0F).contains(scalar.value)
    }
}

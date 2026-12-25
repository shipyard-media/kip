import Foundation

/// The gray line under a conversation's name in the list: the last thing Kip said there, as
/// plain text on one line. Until Kip has answered, it's what you said.
///
/// The list asks for every row each time a word comes in anywhere, so what a text comes to is kept.
@MainActor
public final class LastSaid {
    private var seen: [String: (text: String, line: String)] = [:]

    public init() {}

    public func line(for conv: String, in messages: [ChatMessage]) -> String? {
        guard let message = Self.message(in: messages) else { return nil }
        if let known = seen[conv], known.text == message.text { return known.line.isEmpty ? nil : known.line }
        let line = Self.plain(message.text)
        seen[conv] = (message.text, line)
        return line.isEmpty ? nil : line
    }

    nonisolated static func message(in messages: [ChatMessage]) -> ChatMessage? {
        messages.last { $0.role == .assistant && isSaid($0) } ?? messages.last { $0.role == .user && isSaid($0) }
    }

    nonisolated private static func isSaid(_ message: ChatMessage) -> Bool {
        switch message.kind {
        case .message, .note, .question, .answer, .reminder: break
        case .record, .schedule, .stopped: return false
        }
        return !message.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// A row shows about sixty letters, so only the start is read.
    nonisolated static func plain(_ text: String) -> String {
        var text = text
        if text.contains(ReplyDocument.mark), let found = ReplyDocument.find(in: text) {
            text = found.lead.isEmpty ? found.document.title : found.lead
        }
        let start = String(text.prefix(1_200))
        // A table says nothing on one line, unless it's all there is.
        let words = start.components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("|") }
            .joined(separator: "\n")
        let line = PlainText.preview(words)
        return String((line.isEmpty ? PlainText.preview(start) : line).prefix(160))
    }
}

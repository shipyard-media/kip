import Foundation

/// Helpers for working with a run's assistant reply segments.
public enum ReplySegments {
    /// For each run, the row its page cards follow: the run's last reply (not a "Stopped"
    /// line). The cards go right after it, below its words and actions, so a finished page is
    /// in view at the end of the chat instead of above the text that describes it.
    public static func previewAnchors(_ messages: [ChatMessage]) -> [Int: String] {
        var last: [String: Int] = [:]
        for (i, message) in messages.enumerated() where message.role == .assistant && message.kind != .stopped {
            if let run = message.run { last[run] = i }
        }
        return Dictionary(uniqueKeysWithValues: last.map { ($0.value, $0.key) })
    }

    /// Whether a row is an assistant reply text segment (excludes notify notes, file messages
    /// with attachments, questions, cards, and user messages).
    public static func isReplyText(_ message: ChatMessage) -> Bool {
        message.role == .assistant && message.kind == .message && message.attachments.isEmpty
    }

    /// Bottom padding after a message row. Consecutive assistant text segments of the same
    /// reply get a 12pt paragraph gap; other grouped bubbles (files, notify notes, questions,
    /// different runs, or user messages) keep the 2pt grouped gap.
    public static func bottomPadding(after message: ChatMessage, next: ChatMessage?, groupedWithNext: Bool) -> CGFloat {
        if groupedWithNext {
            if let next,
               let run = message.run, run == next.run,
               isReplyText(message), isReplyText(next) {
                return 12
            }
            return 2
        }
        return message.role == .assistant ? 16 : 10
    }

    /// A run's assistant reply text (text segments only, excluding notify notes and file
    /// captions), oldest first, joined with "\n\n". Works for live segments, older planloopd
    /// replies, and history rows (`segment == nil`).
    public static func replyText(run: String, in messages: [ChatMessage]) -> String {
        messages
            .filter {
                $0.run == run && isReplyText($0) && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            .map(\.text)
            .joined(separator: "\n\n")
    }
}

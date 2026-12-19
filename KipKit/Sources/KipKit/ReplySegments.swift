import Foundation

/// Helpers for working with a run's assistant reply segments.
public enum ReplySegments {
    /// Bottom padding after a message row. Consecutive assistant segments of one run get a paragraph gap.
    public static func bottomPadding(role: ChatMessage.Role, groupedWithNext: Bool) -> CGFloat {
        if role == .assistant {
            return groupedWithNext ? 12 : 16
        }
        // User messages and other rows are unchanged.
        return groupedWithNext ? 2 : 10
    }

    /// A run's assistant text (kind .message, non-empty), oldest first, joined with "\n\n".
    public static func replyText(run: String, in messages: [ChatMessage]) -> String {
        let assistants = messages.filter {
            $0.run == run && $0.role == .assistant && $0.kind == .message && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        // Keep only the latest segment per segment id (in case planloop emitted duplicates).
        var seen: Set<Int> = []
        var unique: [ChatMessage] = []
        for msg in assistants {
            if let seg = msg.segment, seen.contains(seg) { continue }
            if let seg = msg.segment { seen.insert(seg) }
            unique.append(msg)
        }
        // Order by appearance (oldest first) and join with double newline.
        return unique.map { $0.text }.joined(separator: "\n\n")
    }
}

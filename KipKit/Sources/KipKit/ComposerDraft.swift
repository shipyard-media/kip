import Foundation
import Observation

/// The text in a conversation's message field, kept for each conversation while the app is open,
/// so switching away and back keeps what you were writing.
///
/// Sending takes the text out at once: the field is emptied and that conversation's saved draft
/// is dropped before anything goes to your Mac. Send also counts up that conversation's send count, and the message
/// field uses that as its SwiftUI identity, so the text view you typed in is torn down and a
/// fresh, empty one replaces it. Anything the old text view still held (autocorrect, marked or
/// dictated text) goes away with it and can't be written back. Everything written into the field
/// afterwards is yours (typing, pasting, dictation) and is always kept, even the same words again.
@Observable
@MainActor
public final class ComposerDrafts {
    public static let shared = ComposerDrafts()

    private var drafts: [String: String] = [:]
    /// How many messages have been sent from each conversation's field.
    public private(set) var sendCounts: [String: Int] = [:]

    public func sendCount(for key: String) -> Int { sendCounts[key] ?? 0 }

    public init() {}

    /// The key for the new-message screen, which has no conversation yet.
    public static let newMessage = "new"

    public static func key(for conv: String?) -> String { conv ?? newMessage }

    public func text(for key: String) -> String {
        drafts[key] ?? ""
    }

    /// The field changed: you typed, pasted or dictated.
    public func setText(_ new: String, for key: String) {
        if new.isEmpty {
            drafts[key] = nil
        } else {
            drafts[key] = new
        }
    }

    /// Takes what's in the field to send it, and clears the field and its saved draft at once.
    /// Returns nil when there's nothing to send.
    public func take(for key: String, hasAttachments: Bool) -> String? {
        let current = drafts[key] ?? ""
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || hasAttachments else { return nil }
        drafts[key] = nil
        sendCounts[key, default: 0] += 1
        return trimmed
    }

    /// Puts a message back in the field when it couldn't be sent and isn't in the chat,
    /// unless you've started writing something else.
    public func restore(_ text: String, for key: String) {
        guard drafts[key] == nil else { return }
        if !text.isEmpty { drafts[key] = text }
    }

    /// Forgets a conversation's draft, for when it's deleted.
    public func forget(_ key: String) {
        drafts[key] = nil
    }

    /// Seeds the send count for a newly started local conversation from the new-message composer
    /// so its text view identity advances once on Send (and stays stable on promotion).
    public func inheritSendCount(for newKey: String, from oldKey: String? = nil) {
        let sourceKey = oldKey ?? Self.newMessage
        let inherited = max(sendCounts[sourceKey] ?? 0, 1)
        sendCounts[newKey] = max(sendCounts[newKey] ?? 0, inherited)
    }

    /// Moves any in-progress draft and send count when a local conversation ID is promoted to its server ID.
    public func migrate(from oldKey: String, to newKey: String) {
        guard oldKey != newKey else { return }
        if let oldDraft = drafts.removeValue(forKey: oldKey), drafts[newKey] == nil {
            drafts[newKey] = oldDraft
        }
        if let oldCount = sendCounts.removeValue(forKey: oldKey) {
            sendCounts[newKey] = max(sendCounts[newKey] ?? 0, oldCount)
        }
    }
}

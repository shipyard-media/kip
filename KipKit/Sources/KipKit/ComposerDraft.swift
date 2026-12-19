import Foundation
import Observation

/// The text in a conversation's message field, kept for each conversation while the app is open,
/// so switching away and back keeps what you were writing.
///
/// Sending takes the text out at once: the field is emptied and that conversation's saved draft
/// is dropped before anything goes to your Mac. For a short moment afterwards, the text field
/// itself can hand the sent words back (it commits autocorrect, marked or dictated text as it
/// finishes the tap). That echo is ignored, so a sent message never shows up in the field again
/// while it's already in the chat.
@Observable
@MainActor
public final class ComposerDrafts {
    public static let shared = ComposerDrafts()

    /// How long after a send a write-back of exactly the sent text counts as an echo.
    public static let echoWindow: TimeInterval = 2

    private var drafts: [String: String] = [:]
    private var sent: [String: (text: String, at: Date)] = [:]

    public init() {}

    /// The key for the new-message screen, which has no conversation yet.
    public static let newMessage = "new"

    public static func key(for conv: String?) -> String { conv ?? newMessage }

    public func text(for key: String) -> String {
        drafts[key] ?? ""
    }

    /// The field changed: you typed, pasted, dictated, or the text field wrote something back.
    public func setText(_ new: String, for key: String, now: Date = Date()) {
        if let echo = sent[key], drafts[key] == nil, !new.isEmpty,
           now.timeIntervalSince(echo.at) < Self.echoWindow,
           new.trimmingCharacters(in: .whitespacesAndNewlines) == echo.text {
            // The text field giving back the message that was just sent.
            return
        }
        if new.isEmpty {
            drafts[key] = nil
        } else {
            drafts[key] = new
        }
        // Anything else you write ends the echo window.
        if !new.isEmpty { sent[key] = nil }
    }

    /// Takes what's in the field to send it, and clears the field and its saved draft at once.
    /// Returns nil when there's nothing to send.
    public func take(for key: String, hasAttachments: Bool, now: Date = Date()) -> String? {
        let current = drafts[key] ?? ""
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || hasAttachments else { return nil }
        drafts[key] = nil
        sent[key] = trimmed.isEmpty ? nil : (trimmed, now)
        return trimmed
    }

    /// Puts a message back in the field when it couldn't be sent and isn't in the chat,
    /// unless you've started writing something else.
    public func restore(_ text: String, for key: String) {
        guard drafts[key] == nil else { return }
        sent[key] = nil
        if !text.isEmpty { drafts[key] = text }
    }

    /// Forgets a conversation's draft, for when it's deleted.
    public func forget(_ key: String) {
        drafts[key] = nil
        sent[key] = nil
    }
}

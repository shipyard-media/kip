import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The message field's native text view, so Send can read and settle it directly.
///
/// SwiftUI's TextField is backed by a UITextView on iPhone and iPad (an NSTextView on the Mac).
/// The keyboard can still be composing text there (marked text, a pending autocorrection) that
/// the binding hasn't received yet. So just before Send reads the draft, Kip settles that text
/// into the field, and whatever is showing is what gets sent and then cleared. Right after Send,
/// SwiftUI replaces the text view with a fresh one (its identity follows the send count), so
/// nothing the old one held can come back.
@MainActor
enum ComposerField {
    #if os(iOS)
    private static weak var active: UITextView?

    static func noteEditing(_ view: UITextView) { active = view }

    /// Settles composing text, then returns what the field shows, so the draft matches the screen.
    static func visibleText() -> String? {
        guard let tv = active, tv.window != nil else { return nil }
        if tv.markedTextRange != nil { tv.unmarkText() }
        return tv.text
    }
    #else
    private static weak var active: NSTextView?

    static func noteEditing(_ view: NSTextView) { active = view }

    /// Settles composing text, then returns what the field shows, so the draft matches the screen.
    static func visibleText() -> String? {
        guard let tv = active, tv.window != nil else { return nil }
        if tv.hasMarkedText() { tv.unmarkText() }
        return tv.string
    }
    #endif
}

#if os(iOS)
/// Notes which text view is the message field, by watching which one starts editing.
@MainActor
enum ComposerFieldWatcher {
    private static var started = false
    static func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UITextView.textDidBeginEditingNotification, object: nil, queue: .main) { note in
            guard let tv = note.object as? UITextView else { return }
            MainActor.assumeIsolated { ComposerField.noteEditing(tv) }
        }
    }
}
#else
@MainActor
enum ComposerFieldWatcher {
    private static var started = false
    static func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: NSText.didBeginEditingNotification, object: nil, queue: .main) { note in
            guard let tv = note.object as? NSTextView else { return }
            MainActor.assumeIsolated { ComposerField.noteEditing(tv) }
        }
    }
}
#endif

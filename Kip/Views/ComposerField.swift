import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The message field's native text view, so Send can empty it directly.
///
/// SwiftUI's TextField is backed by a UITextView on iPhone and iPad (an NSTextView on the Mac).
/// Setting the bound text to "" normally empties it, but when the keyboard still has autocorrect,
/// marked (composing) or dictated text, the text view can keep the sent words on screen and hand
/// them back to the binding right after Send. So on Send, Kip also empties the native text view
/// itself and drops any marked text, straight away and again shortly after, in case the text view
/// commits something after the tap.
@MainActor
enum ComposerField {
    #if os(iOS)
    private static weak var active: UITextView?

    static func noteEditing(_ view: UITextView) { active = view }
    #else
    private static weak var active: NSTextView?

    static func noteEditing(_ view: NSTextView) { active = view }
    #endif

    static func finishSending(sent: String) {
        clearNativeText(sent: sent)
        // Again once the tap is fully handled, and shortly after, in case the text view
        // commits text after it.
        DispatchQueue.main.async { clearNativeText(sent: sent) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { clearNativeText(sent: sent) }
    }

    private static func clearNativeText(sent: String) {
        // Only while the field's own text is still empty: if you already started typing the next
        // message, leave it alone.
        #if os(iOS)
        guard let tv = active, tv.window != nil else { return }
        if tv.markedTextRange != nil { tv.unmarkText() }
        let shown = tv.text ?? ""
        if !shown.isEmpty, !sent.isEmpty && shown.trimmingCharacters(in: .whitespacesAndNewlines) == sent {
            tv.text = ""
        }
        #else
        guard let tv = active, tv.window != nil else { return }
        if tv.hasMarkedText() { tv.unmarkText() }
        let shown = tv.string
        if !shown.isEmpty, !sent.isEmpty && shown.trimmingCharacters(in: .whitespacesAndNewlines) == sent {
            tv.string = ""
        }
        #endif
    }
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

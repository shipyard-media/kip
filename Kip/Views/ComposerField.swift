import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Finds one composer's own native text view, so Send can read and settle it directly.
///
/// SwiftUI's TextField is backed by a UITextView on iPhone and iPad (an NSTextView on the Mac).
/// The keyboard can still be composing text there (marked text, a pending autocorrection) that
/// the binding hasn't received yet. So just before Send reads the draft, Kip settles that text
/// into the field, and whatever is showing is what gets sent and then cleared. Right after Send,
/// SwiftUI replaces the text view with a fresh one (its identity follows the send count), so
/// nothing the old one held can come back.
///
/// Each composer puts a small anchor view right behind its text field. The field's text view is
/// looked up from that anchor, so it can never be the sidebar search field, a field in another
/// window, or an approval card's field.
@MainActor
final class ComposerFieldAnchor {
    #if os(iOS)
    weak var view: UIView?
    #else
    weak var view: NSView?
    #endif
}

@MainActor
enum ComposerField {
    private static var anchors: [String: ComposerFieldAnchor] = [:]

    static func anchor(for key: String) -> ComposerFieldAnchor {
        if let existing = anchors[key] { return existing }
        anchors = anchors.filter { $0.value.view != nil }
        let anchor = ComposerFieldAnchor()
        anchors[key] = anchor
        return anchor
    }

    /// Settles composing text in this composer's own field, then returns what it shows, so the
    /// draft matches the screen. Nil when this composer's field isn't being edited, in which
    /// case the draft already has everything.
    static func visibleText(for key: String) -> String? {
        guard let anchor = anchors[key]?.view, anchor.window != nil else { return nil }
        #if os(iOS)
        guard let tv = textView(near: anchor), tv.isFirstResponder else { return nil }
        if tv.markedTextRange != nil { tv.unmarkText() }
        return tv.text
        #else
        guard let editor = anchor.window?.firstResponder as? NSTextView else { return nil }
        // On the Mac the text being edited lives in the window's field editor. Use it only when
        // it's editing a control laid out over this composer's anchor.
        let edited: NSView? = editor.isFieldEditor ? editor.delegate as? NSView : editor
        guard let edited, overlaps(edited, anchor) else { return nil }
        if editor.hasMarkedText() { editor.unmarkText() }
        return editor.string
        #endif
    }

    #if os(iOS)
    private static func textView(near anchor: UIView) -> UITextView? {
        var container: UIView? = anchor.superview
        var depth = 0
        while let c = container, depth < 6 {
            let found = textViews(in: c).filter { overlaps($0, anchor) }
            if found.count == 1 { return found[0] }
            if found.count > 1 { return nil }
            container = c.superview
            depth += 1
        }
        return nil
    }

    private static func textViews(in view: UIView) -> [UITextView] {
        var out: [UITextView] = []
        if let tv = view as? UITextView { out.append(tv) }
        for sub in view.subviews { out += textViews(in: sub) }
        return out
    }

    private static func overlaps(_ view: UIView, _ anchor: UIView) -> Bool {
        let a = anchor.convert(anchor.bounds, to: nil)
        let b = view.convert(view.bounds, to: nil)
        return a.intersects(b) && a.contains(CGPoint(x: b.midX, y: b.midY))
    }
    #else
    private static func overlaps(_ view: NSView, _ anchor: NSView) -> Bool {
        guard view.window === anchor.window else { return false }
        let a = anchor.convert(anchor.bounds, to: nil)
        let b = view.convert(view.bounds, to: nil)
        return a.intersects(b) && a.contains(CGPoint(x: b.midX, y: b.midY))
    }
    #endif
}

/// A clear view placed behind the composer's text field, to locate that field's own text view.
struct ComposerFieldAnchorView: View {
    let anchor: ComposerFieldAnchor

    var body: some View {
        AnchorRepresentable(anchor: anchor)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    #if os(iOS)
    private struct AnchorRepresentable: UIViewRepresentable {
        let anchor: ComposerFieldAnchor
        func makeUIView(context: Context) -> UIView {
            let view = UIView()
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
            anchor.view = view
            return view
        }
        func updateUIView(_ view: UIView, context: Context) { anchor.view = view }
    }
    #else
    private struct AnchorRepresentable: NSViewRepresentable {
        let anchor: ComposerFieldAnchor
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            anchor.view = view
            return view
        }
        func updateNSView(_ view: NSView, context: Context) { anchor.view = view }
    }
    #endif
}

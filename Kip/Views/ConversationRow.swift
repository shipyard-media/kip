#if os(macOS)
import AppKit
#endif
import KipKit
import SwiftUI

/// One conversation in the sidebar, laid out like a row in Messages: the title and time, a gray
/// preview under them, and a dot in the leading margin when something in it waits for you.
struct ConversationRow: View {
    @Environment(ChatStore.self) private var store
    let conversation: ConversationSummary
    /// The row the sidebar has selected, which keeps its selection look and gets no hover fill.
    var selected = false
    /// Demo mode only: drawn as if the pointer were over it, for screenshots (`KIP_DEMO_HOVER_ROW`).
    var demoHovered = false
    #if os(macOS)
    @State private var hovering = false
    #endif

    /// The width the dot sits in, left of the text on every row, so titles line up.
    static let dotColumn: CGFloat = 10

    var body: some View {
        let waiting = store.approvals(in: conversation.id)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(waiting.isEmpty ? Color.clear : Color("Sunset"))
                .frame(width: Self.dotColumn, height: Self.dotColumn)
                .accessibilityHidden(waiting.isEmpty)
                .accessibilityLabel(Text("Needs your approval"))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(store.title(of: conversation.id))
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    if let date = conversation.updated {
                        Text(RelativeDay.string(for: date))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Text(preview(waiting: waiting))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            // The separator starts where the text does, as in Messages.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        // Room to breathe between rows, as in Mail and Messages.
        .padding(.vertical, 7)
        .padding(.horizontal, 2)
        #if os(macOS)
        // On the Mac, a light fill under the pointer and the pointing hand, like a link.
        .background {
            if SidebarHover.showsFill(hovered: hovering || demoHovered, selected: selected) {
                RoundedRectangle(cornerRadius: Self.hoverCornerRadius, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
        }
        .background(PointingHandCursor(hovering: $hovering))
        .animation(.easeOut(duration: 0.12), value: hovering)
        #endif
        .task(id: conversation.id) {
            // Loads the messages behind the preview once; opening the conversation reuses them.
            await store.open(conversation.id)
        }
    }

    #if os(macOS)
    /// Close to the rounding of the sidebar's own selection.
    static let hoverCornerRadius: CGFloat = 6
    #endif

    /// What waits for you, else what the agent is doing, else the last message.
    private func preview(waiting: [Approval]) -> String {
        if let first = waiting.first {
            let what = first.title
            return waiting.count == 1 ? what : String(localized: "\(what), and \(waiting.count - 1) more")
        }
        if store.isCancelling(in: conversation.id) {
            return String(localized: "Stopping\u{2026}")
        }
        if store.isWorking(in: conversation.id) {
            return store.currentStep(in: conversation.id).map { "\($0.present)\u{2026}" } ?? String(localized: "Kip is on it\u{2026}")
        }
        if let last = store.messages[conversation.id]?.last(where: { !$0.text.isEmpty }) {
            return PlainText.preview(last.text)
        }
        return ""
    }
}

#if os(macOS)
/// The pointing hand over a sidebar row, and the row's hover state. The view never takes part in
/// hit testing (hitTest returns nil), so clicks, right-clicks, drags and scrolls go to the
/// sidebar's list exactly as they would without it. Cursor rects only apply to the view a hit
/// lands on, so the hand comes from a tracking area with .cursorUpdate: AppKit sends
/// cursorUpdate(with:) to tracking-area owners under the pointer whichever view is hit, and
/// puts the window's own cursor back once the pointer leaves. Nothing is pushed or popped, so the
/// cursor can't get stuck. The same tracking area reports hover for the highlight.
private struct PointingHandCursor: NSViewRepresentable {
    @Binding var hovering: Bool

    func makeNSView(context: Context) -> CursorView {
        let view = CursorView()
        view.onHover = { hovering = $0 }
        return view
    }

    func updateNSView(_ view: CursorView, context: Context) {
        view.onHover = { hovering = $0 }
    }

    static func dismantleNSView(_ view: CursorView, coordinator: ()) {
        view.onHover = nil
        view.removeHoverArea()
    }

    final class CursorView: NSView {
        var onHover: ((Bool) -> Void)?
        private var hoverArea: NSTrackingArea?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            removeHoverArea()
            let area = NSTrackingArea(rect: .zero,
                                      options: [.mouseEnteredAndExited, .cursorUpdate, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            hoverArea = area
        }

        func removeHoverArea() {
            if let hoverArea { removeTrackingArea(hoverArea) }
            hoverArea = nil
        }

        override func cursorUpdate(with event: NSEvent) {
            NSCursor.pointingHand.set()
        }

        override func mouseEntered(with event: NSEvent) {
            NSCursor.pointingHand.set()
            report(true)
        }

        override func mouseExited(with event: NSEvent) {
            // Hand the cursor back to the window, which restores the arrow (or whatever is under
            // the pointer now).
            window?.invalidateCursorRects(for: self)
            NSCursor.arrow.set()
            report(false)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // A row that scrolls away or is deleted while hovered gets no mouseExited.
            if window == nil { report(false) }
        }

        private func report(_ inside: Bool) {
            // Don't change SwiftUI state in the middle of a view update.
            DispatchQueue.main.async { [weak self] in self?.onHover?(inside) }
        }
    }
}
#endif

/// Dates the way list rows show them: a time today, "Yesterday", a weekday this week, then a date.
enum RelativeDay {
    static func string(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return String(localized: "Yesterday")
        }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }
}

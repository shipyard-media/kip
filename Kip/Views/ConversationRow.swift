#if os(macOS)
import AppKit
#endif
import KipKit
import SwiftUI

/// One conversation in the sidebar, on one line: a picture of what it's about, its name, and
/// when it was last used. While Kip works in it the picture is a spinner, and a second line
/// says what Kip is doing; when it waits for you, the second line says for what.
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

    var body: some View {
        let waiting = store.approvals(in: conversation.id)
        let working = waiting.isEmpty && store.isWorking(in: conversation.id)
        HStack(spacing: RowMetrics.spacing) {
            if working {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: RowMetrics.tile, height: RowMetrics.tile)
                    .accessibilityHidden(true)
            } else {
                ConversationIcon(conversation: conversation.id, symbol: conversation.symbol,
                                 selected: selected)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(store.title(of: conversation.id))
                    .lineLimit(1)
                if let status = statusLine(waiting: waiting, working: working) {
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            // The separator starts where the text does, as in Messages.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
            Spacer(minLength: 6)
            if !waiting.isEmpty {
                Circle()
                    .fill(Color("Sunset"))
                    .frame(width: 9, height: 9)
                    .accessibilityLabel(Text("Needs your approval"))
            } else if !working, let date = conversation.updated {
                Text(RelativeDay.string(for: date))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.vertical, RowMetrics.inset)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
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
            // Loads what the picture is about once; opening the conversation reuses it.
            await store.open(conversation.id)
        }
    }

    #if os(macOS)
    /// Close to the rounding of the sidebar's own selection.
    static let hoverCornerRadius: CGFloat = 6
    #endif

    /// What waits for you, else what Kip is doing. Nothing otherwise: the name says enough.
    private func statusLine(waiting: [Approval], working: Bool) -> String? {
        if let first = waiting.first {
            let what = first.title
            return waiting.count == 1 ? what : String(localized: "\(what), and \(waiting.count - 1) more")
        }
        guard working else { return nil }
        if store.isCancelling(in: conversation.id) {
            return String(localized: "Stopping\u{2026}")
        }
        return store.currentStep(in: conversation.id).map { "\($0.live)\u{2026}" } ?? String(localized: "Kip is on it\u{2026}")
    }
}

/// A few conversations with the same name, folded into one row with how many there are.
struct StackRow: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: RowMetrics.spacing) {
            RowTile { Image(systemName: "square.stack") }
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(count, format: .number)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.vertical, RowMetrics.inset)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(title), \(count) conversations"))
    }
}

/// A small picture of what a conversation is about: the page or photo Kip made in it, or a
/// symbol for a reminder, work on files or the subject of a plain chat.
private struct ConversationIcon: View {
    @Environment(ChatStore.self) private var store
    let conversation: String
    let symbol: String?
    /// The selection has a color of its own, so the symbol leaves its color out there.
    let selected: Bool

    @State private var picture: Image?

    var body: some View {
        let kind = ConversationKind.of(messages: store.messages[conversation] ?? [],
                                       previews: store.previews[conversation] ?? [],
                                       work: store.work[conversation] ?? [],
                                       symbol: symbol)
        RowTile(tint: selected ? nil : kind.subject?.color) {
            if case .made = kind, let picture {
                picture
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: kind.symbol)
            }
        }
        .accessibilityHidden(true)
        // Tries again once the Mac is back, like the card in the conversation.
        .task(id: "\(preview(of: kind)?.id ?? "")|\(store.isConnected)") {
            guard let preview = preview(of: kind) else {
                picture = nil
                return
            }
            if let data = await store.picture(for: preview) {
                picture = PreviewCard.image(data)
            } else {
                picture = nil
            }
        }
    }

    private func preview(of kind: ConversationKind) -> AgentPreview? {
        guard case .made(let preview) = kind else { return nil }
        return preview
    }
}

private extension ConversationKind.Subject {
    /// Soft in light and dark, and dark or light enough on its own tint to read at a glance.
    var color: Color {
        switch self {
        case .food: return Color("SubjectFood")
        case .travel: return Color("SubjectTravel")
        case .health: return Color("SubjectHealth")
        case .work: return Color("SubjectWork")
        case .home: return Color("SubjectHome")
        }
    }
}

/// The rounded square a row's picture or symbol sits in.
private struct RowTile<Content: View>: View {
    /// Gray without one.
    var tint: Color?
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.system(size: RowMetrics.symbol))
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
            .frame(width: RowMetrics.tile, height: RowMetrics.tile)
            .background(tint?.opacity(0.14) ?? Color.primary.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: RowMetrics.tile * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Row sizes: compact for the pointer on the Mac, a full touch target on iPhone and iPad.
private enum RowMetrics {
    #if os(macOS)
    static let tile: CGFloat = 26
    static let symbol: CGFloat = 12
    static let inset: CGFloat = 4
    static let spacing: CGFloat = 9
    #else
    static let tile: CGFloat = 34
    static let symbol: CGFloat = 15
    static let inset: CGFloat = 5
    static let spacing: CGFloat = 11
    #endif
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

#if os(macOS)
import AppKit
#endif
import KipKit
import SwiftUI

/// One conversation in the list: a picture of what it's about, its name with when it was last
/// used, and one gray line with the last thing said. While Kip works in it the picture is a
/// spinner and the line says what Kip is doing; when it waits for you, the line says for what.
struct ConversationRow: View {
    @Environment(ChatStore.self) private var store
    let conversation: ConversationSummary
    /// The row the sidebar has selected, which keeps its selection look and gets no hover fill.
    var selected = false
    /// Off where the section's heading already says the day, which leaves the name more room.
    var showsDate = true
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
                ConversationIcon(conversation: conversation.id, symbol: conversation.symbol, selected: selected)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(store.title(of: conversation.id))
                        .fontWeight(.medium)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if !waiting.isEmpty {
                        Circle()
                            .fill(Color("Sunset"))
                            .frame(width: 9, height: 9)
                            .accessibilityLabel(Text("Waiting for you"))
                    } else if showsDate, !working, let date = conversation.updated {
                        Text(RelativeDay.string(for: date))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                            .layoutPriority(1)
                    }
                }
                // A space keeps the row's height until the conversation has loaded.
                Text(statusLine(waiting: waiting, working: working) ?? lastSaid ?? " ")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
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

    /// Kept for every row, so a word coming in anywhere doesn't work them all out again.
    private static let lastSaid = LastSaid()

    private var lastSaid: String? {
        Self.lastSaid.line(for: conversation.id, in: store.messages[conversation.id] ?? [])
    }

    /// What waits for you, else what Kip is doing. nil: the last thing said shows.
    private func statusLine(waiting: [Approval], working: Bool) -> String? {
        if let first = waiting.first {
            return waiting.count == 1
                ? String(localized: "Waiting for you: \(first.title)")
                : String(localized: "Waiting for you: \(first.title), and \(waiting.count - 1) more")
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
            RowTile(tint: .blue) { Image(systemName: "square.stack") }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text("\(count) chats")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, RowMetrics.inset)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("\(title), \(count) conversations"))
    }
}

/// A small picture of what a conversation is about: the page or photo Kip made in it, cropped
/// close, or a symbol for its subject in that subject's color.
private struct ConversationIcon: View {
    @Environment(ChatStore.self) private var store
    let conversation: String
    let symbol: String?
    let selected: Bool

    @State private var crop: Image?

    var body: some View {
        let picture = ConversationPicture.of(messages: store.messages[conversation] ?? [],
                                             previews: store.previews[conversation] ?? [],
                                             work: store.work[conversation] ?? [],
                                             symbol: symbol)
        RowTile(tint: picture.tint, selected: selected) {
            if picture.preview != nil, let crop {
                crop
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: picture.symbol)
            }
        }
        .accessibilityHidden(true)
        // Tries again once the Mac is back, like the card in the conversation.
        .task(id: "\(picture.preview?.id ?? "")|\(store.isConnected)") {
            guard let preview = picture.preview, let data = await store.picture(for: preview) else {
                crop = nil
                return
            }
            crop = await TileCrops.shared.picture(for: "\(conversation)|\(preview.id)", data: data,
                                                  isPage: preview.kind != .image)
        }
    }
}

/// The crops made so far, so a row that scrolls back in has its picture at once.
@MainActor
private final class TileCrops {
    static let shared = TileCrops()
    private var made: [String: Data] = [:]

    func picture(for key: String, data: Data, isPage: Bool) async -> Image? {
        if let known = made[key] { return PreviewCard.image(known) }
        let crop = await Task.detached(priority: .utility) { TileCrop.picture(from: data, isPage: isPage) }.value
        guard let crop else { return PreviewCard.image(data) }
        made[key] = crop
        return PreviewCard.image(crop)
    }
}

private extension ConversationPicture.Tint {
    /// Dark or light enough on its own tint to read at a glance, in light and dark.
    var color: Color {
        switch self {
        case .orange: return Color("SubjectOrange")
        case .green: return Color("SubjectGreen")
        case .blue: return Color("SubjectBlue")
        case .pink: return Color("SubjectPink")
        case .teal: return Color("SubjectTeal")
        case .purple: return Color("SubjectPurple")
        }
    }
}

/// The rounded square a row's picture or symbol sits in.
private struct RowTile<Content: View>: View {
    let tint: ConversationPicture.Tint
    var selected = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .font(.system(size: RowMetrics.symbol))
            .foregroundStyle(plain ? AnyShapeStyle(.primary) : AnyShapeStyle(tint.color))
            .frame(width: RowMetrics.tile, height: RowMetrics.tile)
            .background(plain ? Color.primary.opacity(0.12) : tint.color.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: RowMetrics.tile * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }

    /// On the Mac the selection has a color of its own, which a colored symbol would clash with.
    private var plain: Bool {
        #if os(macOS)
        selected
        #else
        false
        #endif
    }
}

/// Row sizes: compact for the pointer on the Mac; about 60 points a row on iPhone and iPad.
private enum RowMetrics {
    #if os(macOS)
    static let tile: CGFloat = 32
    static let symbol: CGFloat = 15
    static let inset: CGFloat = 5
    static let spacing: CGFloat = 9
    #else
    static let tile: CGFloat = 42
    static let symbol: CGFloat = 19
    static let inset: CGFloat = 9
    static let spacing: CGFloat = 12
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

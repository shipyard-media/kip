import KipKit
import SwiftUI
#if os(macOS)
import AppKit
#endif

/// A conversation with a page or a document beside it, and a divider to drag between them (kip#163). On the
/// Mac and iPad; a narrow window, and iPhone, open the page on its own.
struct SideBySide<Chat: View>: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let conv: String
    @ViewBuilder var chat: Chat

    /// How much of the width the page gets, kept for the next one.
    @AppStorage("pageShare") private var share = 0.55
    /// While you drag the divider.
    @State private var dragged: Double?

    private static var leastChat: CGFloat { 340 }
    private static var leastPage: CGFloat { 360 }

    /// How wide the two are together. Measured behind them, so nothing changes in how the
    /// conversation sits on an iPhone.
    @State private var width: CGFloat = 0

    var body: some View {
        let hasRoom = width >= Self.leastChat + Self.leastPage
        let item = navigator.beside.flatMap { $0.conv == conv ? $0.item : nil }
        HStack(spacing: 0) {
            chat
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.openBeside, hasRoom ? { open(.page($0)) } : nil)
                .environment(\.openDocumentBeside, hasRoom ? { open(.document($0)) } : nil)
            if let item, hasRoom {
                divider(width: width)
                beside(item)
                    .frame(width: pageWidth(in: width))
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            }
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onChange(of: geometry.size.width, initial: true) { _, now in width = now }
            }
        }
        .onChange(of: conv) { _, now in
            if let beside = navigator.beside, beside.conv != now { close() }
        }
    }

    @ViewBuilder
    private func beside(_ item: Navigator.Beside) -> some View {
        switch item {
        case .page(let page):
            PreviewViewer(preview: page, conv: conv) { close() }
                .id("\(page.conv ?? "")/\(page.path)")
        case .document(let place):
            DocumentViewer(place: place) { close() }
                .id(place)
        }
    }

    private func open(_ item: Navigator.Beside) {
        withAnimation(reduceMotion ? nil : .snappy) { navigator.openBeside(item, conv: conv) }
    }

    private func close() {
        withAnimation(reduceMotion ? nil : .snappy) { navigator.closeBeside() }
    }

    private func pageWidth(in width: CGFloat) -> CGFloat {
        let wanted = width * (dragged ?? share)
        return min(max(wanted, Self.leastPage), width - Self.leastChat)
    }

    private func divider(width: CGFloat) -> some View {
        Rectangle()
            .fill(.separator)
            .frame(width: 1)
            .overlay {
                // Easier to catch than the line itself.
                Color.clear
                    .frame(width: 14)
                    .contentShape(Rectangle())
                    #if os(macOS)
                    .onHover { inside in
                        (inside ? NSCursor.resizeLeftRight : NSCursor.arrow).set()
                    }
                    #else
                    .overlay {
                        Capsule()
                            .fill(.tertiary)
                            .frame(width: 5, height: 36)
                    }
                    #endif
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            dragged = share - drag.translation.width / width
                        }
                        .onEnded { _ in
                            share = pageWidth(in: width) / width
                            dragged = nil
                        })
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel(Text("Divider"))
            .accessibilityValue(Text(share, format: .percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 0.05 : -0.05
                share = min(max(share + step, 0.3), 0.7)
            }
    }
}

private struct OpenBesideKey: EnvironmentKey {
    static let defaultValue: ((AgentPreview) -> Void)? = nil
}

private struct OpenDocumentBesideKey: EnvironmentKey {
    static let defaultValue: ((DocumentPlace) -> Void)? = nil
}

extension EnvironmentValues {
    /// Opens a page beside the conversation. nil where there's no room.
    var openBeside: ((AgentPreview) -> Void)? {
        get { self[OpenBesideKey.self] }
        set { self[OpenBesideKey.self] = newValue }
    }

    /// The same for a long answer's document.
    var openDocumentBeside: ((DocumentPlace) -> Void)? {
        get { self[OpenDocumentBesideKey.self] }
        set { self[OpenDocumentBesideKey.self] = newValue }
    }
}

#if os(iOS)
/// The message field under an open page, with one line on what Kip is doing or said, so you can
/// ask for a change without leaving the page.
struct PageComposer: View {
    @Environment(ChatStore.self) private var store
    let conv: String
    /// Back to the conversation, for something only it can show.
    let showChat: () -> Void

    private var drafts: ComposerDrafts { .shared }
    private var draftKey: String { ComposerDrafts.key(for: conv) }
    @State private var fieldKey = UUID().uuidString
    @State private var attachments: [OutgoingAttachment] = []
    /// What you sent from here. Only its answer shows: the last one from before is no news.
    @State private var asked = false
    @FocusState private var composing: Bool

    var body: some View {
        VStack(spacing: 0) {
            // The message field's bar has a line of its own.
            if let line {
                Divider()
                status(line)
            }
            Composer(text: Binding(get: { drafts.text(for: draftKey) }, set: { drafts.setText($0, for: draftKey) }),
                     fieldKey: fieldKey, draftKey: draftKey, attachments: $attachments, canAttach: store.canAttach,
                     isWorking: store.isWorking(in: conv), isCancelling: store.isCancelling(in: conv), focus: $composing) {
                send()
            } onStop: {
                Task { await store.stopRun(in: conv) }
            } onAttach: { items in
                Task {
                    if let problem = await AttachmentIntake.add(items, to: $attachments) {
                        store.alert = problem.localizedDescription
                    }
                }
            }
            .environment(\.dictationOwner, conv)
        }
        .background(.background)
    }

    private struct Line {
        var text: String
        var leadsToChat = false
        var isLive = false
    }

    private var line: Line? {
        if let ask = store.approvals(in: conv).first {
            return Line(text: String(localized: "Waiting for you: \(ask.title)"), leadsToChat: true)
        }
        if store.isWorking(in: conv) {
            let step = store.currentStep(in: conv).map { "\($0.live)\u{2026}" }
            return Line(text: step ?? String(localized: "Kip is on it\u{2026}"), isLive: true)
        }
        guard asked else { return nil }
        if store.runErrors[conv] != nil {
            return Line(text: String(localized: "Kip couldn\u{2019}t finish. The page is as it was."), leadsToChat: true)
        }
        let reply = store.messages[conv]?.last { ReplySegments.isReplyText($0) && !$0.text.isEmpty }
        return reply.map { Line(text: Story.plain($0.text).replacingOccurrences(of: "\n", with: " "), leadsToChat: true) }
    }

    private func status(_ line: Line) -> some View {
        Button(action: showChat) {
            HStack(spacing: 8) {
                Text(line.text)
                    .font(.subheadline)
                    .foregroundStyle(line.isLive ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if line.leadsToChat {
                    Image(systemName: "chevron.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text("Goes back to the conversation."))
    }

    private func send() {
        let files = attachments
        if let shown = ComposerField.visibleText(for: fieldKey), shown != drafts.text(for: draftKey),
           !shown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            drafts.setText(shown, for: draftKey)
        }
        guard let text = drafts.take(for: draftKey, hasAttachments: !files.isEmpty) else { return }
        attachments = []
        asked = true
        // The keyboard goes, so you see the page change.
        composing = false
        let staged = store.stage(text, attachments: files, in: conv)
        Task { await store.send(text, attachments: files, in: conv, staged: staged) }
    }
}
#endif

import KipKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One message. Yours sit on the right in a bubble in the accent color, as in Messages. Kip's
/// words sit on the left in gray ones, with its tables, code and cards between them (kip#227).
/// A really long answer is a short one with a document to open under it (kip#230).
struct MessageBubble: View {
    let message: ChatMessage
    /// The conversation it's in, for fetching its photos and files.
    var conv: String?
    /// It comes with a page: its first lines show, and the rest waits behind More.
    var folds = false
    /// Its document has a newer version further down, and this goes there.
    var showNewerDocument: (() -> Void)?
    var reauthRequired = false
    var onRetry: () -> Void = {}
    var onReauth: (() -> Void)? = nil
    var isSlowSending: Bool = false
    var isInterrupting: Bool = false
    var onSendNow: (() -> Void)? = nil
    var onCancelQueued: (() -> Void)? = nil

    @Environment(ChatStore.self) private var store
    @State private var unfolded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isMine: Bool { message.role == .user }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if isMine { Spacer(minLength: 48) }
            if case .failed = message.status {
                Button(action: reauthRequired ? (onReauth ?? onRetry) : onRetry) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(reauthRequired ? Color("Sunset") : .red)
                }
                .buttonStyle(.plain)
                .help(reauthRequired ? "Sign-in required" : "Try Again")
                .accessibilityLabel(reauthRequired ? "Sign-in required." : "Not delivered. Try again.")
            }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
                if !message.attachments.isEmpty {
                    MessageAttachments(attachments: message.attachments, conv: conv, run: message.run, isMine: isMine,
                                       isSending: isSlowSending)
                }
                if isMine, message.scheduled != nil {
                    // Sent by a scheduled task, not typed just now.
                    Label("Scheduled", systemImage: "clock.arrow.circlepath")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if !message.text.isEmpty {
                    if isMine {
                        bubble
                    } else {
                        reply
                    }
                }
                statusFooter
            }
            // Long replies wrap at a readable width on the Mac and iPad.
            .frame(maxWidth: isMine ? 560 : 680, alignment: isMine ? .trailing : .leading)
        }
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
    }

    @ViewBuilder
    private var statusFooter: some View {
        if case .failed(let why) = message.status {
            Text(reauthRequired ? "Sign-in required" : "Not Delivered")
                .font(.caption2.weight(.medium))
                .foregroundStyle(reauthRequired ? Color("Sunset") : .red)
                .help(why)
        } else if message.status == .sending && isSlowSending {
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                Text("Sending\u{2026}")
            }
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
        } else if message.status == .queued {
            HStack(spacing: 8) {
                Label("Up next", systemImage: "clock")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                if let onSendNow {
                    Button("Send now", action: onSendNow)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
                if let onCancelQueued {
                    Button("Cancel", action: onCancelQueued)
                        .buttonStyle(.borderless)
                        .controlSize(.mini)
                        .foregroundStyle(.secondary)
                }
            }
        } else if isMine, let steerState = message.steerState {
            Label(steerState.caption, systemImage: steerSymbol(for: steerState))
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        } else if isMine, message.status == .sent, message.disposition == .interrupted, isInterrupting {
            Label("Stopping and starting over", systemImage: "arrow.uturn.backward.circle")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        } else if isMine, message.status == .sent, message.disposition == .stopped {
            Label("Stopped", systemImage: "stop.circle")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        } else if isMine, message.status == .sent, message.disposition == .allowed {
            Label("Allowed", systemImage: "checkmark.circle")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }

    private func steerSymbol(for steerState: SteerState) -> String {
        switch steerState {
        case .pending: return "arrow.turn.down.right"
        case .applied: return "checkmark.circle"
        case .rejected: return "exclamationmark.circle"
        }
    }

    /// Kip's side: its words in bubbles, and its tables, code, lists to tick, picks and stories
    /// on cards of their own between them.
    private var reply: some View {
        let found = conv == nil ? nil : ReplyDocument.find(in: message.text, isWriting: message.status == .streaming)
        let lead = found == nil ? self.lead : nil
        let bubbles = ReplyBubble.bubbles(of: parts(of: found?.lead ?? (unfolded ? message.text : lead ?? message.text)))
        return VStack(alignment: .leading, spacing: ReplyLook.gap) {
            ForEach(Array(bubbles.enumerated()), id: \.offset) { _, bubble in
                switch bubble {
                case .words(let blocks): words(blocks)
                case .table(let header, let rows, let alignments): TableCard(header: header, rows: rows, alignments: alignments).modifier(ReplyHold(message: message, conv: conv))
                case .code(let language, let text): CodeCard(language: language, code: text).modifier(ReplyHold(message: message, conv: conv))
                case .card(.ticks(let list)): tickCard(list)
                case .card(.picks(let list)): PicksCard(list: list)
                case .card(.story(let story)): StoryCard(story: story, isWriting: message.status == .streaming)
                case .card(.words): EmptyView()
                }
            }
            if lead != nil { moreButton }
            if let document = found?.document, let conv {
                if let showNewerDocument {
                    OlderDocumentLine(title: document.title, showNewest: showNewerDocument)
                } else {
                    DocumentCard(document: document, place: DocumentPlace(message: message, title: document.title, conv: conv),
                                 isWriting: message.status == .streaming)
                        .modifier(ReplyHold(message: message, conv: conv))
                }
            }
        }
    }

    /// The first lines of a reply that comes with a page, when there's more of it.
    private var lead: String? {
        guard folds, let lead = ReplyFold.shown(of: message.text), ReplyPart.isWords(parts(of: message.text)) else { return nil }
        return lead
    }

    /// An older Mac keeps no ticks: then its lists stay text.
    private func parts(of text: String) -> [ReplyPart] {
        let first = text.contains("[") ? conv.map { store.firstItem(of: message, in: $0) } ?? 0 : 0
        return ReplyPart.parts(of: text, firstItem: first, ticks: store.canTick, isStreaming: message.status == .streaming)
    }

    private func tickCard(_ list: TickList) -> some View {
        let run = message.run
        // Until it's all written, the Mac has nothing to tick.
        let isReady = message.status == .sent && !(conv.map { store.isWorking(in: $0) && store.activeRuns[$0] == run } ?? true)
        return TickCard(list: list, ticks: conv.flatMap { conv in run.map { store.ticks(run: $0, in: conv) } } ?? [:],
                        onTick: isReady ? { item, done in
                            guard let conv, let run else { return }
                            Task { await store.tick(item, run: run, done: done, in: conv) }
                        } : nil)
    }

    private var moreButton: some View {
        Button(unfolded ? "Less" : "More") {
            withAnimation(reduceMotion ? nil : .snappy) { unfolded.toggle() }
        }
        .buttonStyle(.plain)
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, ReplyLook.inset)
        #if os(iOS)
        .frame(minHeight: 44, alignment: .center)
        #else
        .padding(.vertical, 4)
        #endif
        .contentShape(Rectangle())
        .accessibilityHint(unfolded ? Text("Shows the first lines") : Text("Shows the whole reply"))
    }

    private func words(_ blocks: [MarkdownBlock]) -> some View {
        RichText(blocks: blocks, hugs: true)
            .font(.body)
            .tint(Color.accentColor)
            #if os(macOS)
            .textSelection(.enabled)
            #endif
            .modifier(BubbleShape(color: Color("IncomingBubble")))
            .modifier(ReplyHold(message: message, conv: conv))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Kip"))
            .modifier(BubbleWidth())
    }

    private var bubble: some View {
        Text(Self.markdown(message.text))
            .font(.body)
            .foregroundStyle(isMine ? Color.white : Color.primary)
            .tint(isMine ? Color.white : Color.accentColor)
            #if os(macOS)
            .textSelection(.enabled)
            #endif
            .modifier(BubbleShape(color: isMine ? Color.accentColor : Color("IncomingBubble")))
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") {
                    Clipboard.copy(message.text)
                }
                if message.status == .queued {
                    if let onSendNow {
                        Button("Send now", systemImage: "arrow.up.circle", action: onSendNow)
                    }
                    if let onCancelQueued {
                        Button("Cancel", systemImage: "xmark.circle", role: .destructive, action: onCancelQueued)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("You: \(message.text)"))
    }

    /// Bold, italics, code and links; line breaks kept as written.
    static func markdown(_ text: String) -> AttributedString { Markdown.inline(text) }
}

/// Where Kip's side of a conversation lines up.
enum ReplyLook {
    /// From the left edge to the words in a bubble, and to the line under a reply.
    static let inset: CGFloat = 14
    /// Between a bubble and what's under it.
    static let gap: CGFloat = 8
    /// How much of the chat's width a bubble takes at most.
    static let share: CGFloat = 0.88
}

/// A message's bubble, yours or Kip's: no border, no shadow and no tail.
private struct BubbleShape: ViewModifier {
    let color: Color

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, ReplyLook.inset)
            .padding(.vertical, 9)
            .background(color, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// As wide as its words, up to most of the chat's width.
private struct BubbleWidth: ViewModifier {
    func body(content: Content) -> some View {
        Fit { content }
    }

    private struct Fit: Layout {
        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            guard let bubble = subviews.first else { return .zero }
            return bubble.sizeThatFits(ProposedViewSize(width: proposal.width.map { $0 * ReplyLook.share }, height: proposal.height))
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

enum Clipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

import KipKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One message. Yours sit on the right in a bubble in the accent color, as in Messages. Kip's
/// short replies sit on the left in a gray one (kip#223). A long one reads as open text, laid
/// out with its headings, lists and code, the way a note reads rather than a chat log.
struct MessageBubble: View {
    let message: ChatMessage
    /// The conversation it's in, for fetching its photos and files.
    var conv: String?
    /// It comes with a page: its first lines show, and the rest waits behind More.
    var folds = false
    var reauthRequired = false
    var onRetry: () -> Void = {}
    var onReauth: (() -> Void)? = nil
    var isSlowSending: Bool = false
    var isInterrupting: Bool = false
    var onSendNow: (() -> Void)? = nil
    var onCancelQueued: (() -> Void)? = nil

    @Environment(ChatStore.self) private var store
    @State private var unfolded = false
    /// It got too long for its bubble while Kip was writing it: the gray went, and stays away.
    @State private var outgrown = false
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
            if !isMine { Spacer(minLength: 0) }
        }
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
        }
    }

    private func steerSymbol(for steerState: SteerState) -> String {
        switch steerState {
        case .pending: return "arrow.turn.down.right"
        case .applied: return "checkmark.circle"
        case .rejected: return "exclamationmark.circle"
        }
    }

    /// Kip's side: its words, in a bubble while they're short, and under them a list to tick, a
    /// few picks or a story as a card of its own.
    @ViewBuilder
    private var reply: some View {
        let lead = lead
        let pieces = parts(of: unfolded ? message.text : lead ?? message.text)
        let isOpen = outgrown || !ReplyBubble.holds(pieces)
        VStack(alignment: .leading, spacing: ReplyLook.cardGap) {
            ForEach(Array(pieces.enumerated()), id: \.offset) { _, part in
                switch part {
                case .words(let blocks): words(blocks, isOpen: isOpen)
                case .ticks(let list): tickCard(list)
                case .picks(let list): PicksCard(list: list)
                case .story(let story): StoryCard(story: story, isWriting: message.status == .streaming)
                }
            }
            if lead != nil { moreButton }
        }
        .onChange(of: isOpen, initial: true) {
            if isOpen, message.status == .streaming { outgrown = true }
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

    /// The same place, size and width with the gray and without it, so no word moves when a reply
    /// outgrows its bubble.
    private func words(_ blocks: [MarkdownBlock], isOpen: Bool) -> some View {
        RichText(blocks: blocks, reach: ReplyLook.margin)
            .font(.body)
            .tint(Color.accentColor)
            #if os(macOS)
            .textSelection(.enabled)
            #endif
            .opacity(message.status == .streaming ? 0.96 : 1)
            .padding(.horizontal, ReplyLook.inset)
            .padding(.vertical, 8)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color("IncomingBubble"))
                    .opacity(isOpen ? 0 : 1)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: isOpen)
            }
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") {
                    Clipboard.copy(message.text)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Kip"))
            .padding(.trailing, ReplyLook.margin)
    }

    private var bubble: some View {
        Text(Self.markdown(message.text))
            .font(.body)
            .foregroundStyle(isMine ? Color.white : Color.primary)
            .tint(isMine ? Color.white : Color.accentColor)
            #if os(macOS)
            .textSelection(.enabled)
            #endif
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(isMine ? Color.accentColor : Color("IncomingBubble"),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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

/// Where Kip's side of a conversation lines up. The numbers are those of your own bubble.
enum ReplyLook {
    /// From the left edge to the words, in a bubble or not, and to the line under a reply.
    static let inset: CGFloat = 12
    /// What stays free on the other side of the words.
    static let margin: CGFloat = 56
    /// Between the words and a card.
    static let cardGap: CGFloat = 8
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

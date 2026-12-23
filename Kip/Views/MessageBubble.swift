import KipKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One message. Yours sit on the right in a bubble in the accent color, as in Messages. Kip's
/// replies read as open text on the left, laid out with their headings, lists and code, the
/// way a note reads rather than a chat log.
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

    /// Kip's side: no bubble, full Markdown, with a list to tick or a story as a card of its own.
    @ViewBuilder
    private var reply: some View {
        let parts = parts
        if ReplyPart.isWords(parts) {
            plainReply
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    switch part {
                    case .words(let blocks): words(RichText(blocks: blocks))
                    case .ticks(let list): tickCard(list)
                    case .story(let story): StoryCard(story: story, isWriting: message.status == .streaming)
                    }
                }
            }
        }
    }

    /// An older Mac keeps no ticks: then its lists stay text.
    private var parts: [ReplyPart] {
        let first = message.text.contains("[") ? conv.map { store.firstItem(of: message, in: $0) } ?? 0 : 0
        return ReplyPart.parts(of: message.text, firstItem: first, ticks: store.canTick)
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

    @ViewBuilder
    private var plainReply: some View {
        let lead = folds ? ReplyFold.shown(of: message.text) : nil
        words(RichText(text: unfolded ? message.text : lead ?? message.text))
        if lead != nil {
            Button(unfolded ? "Less" : "More") {
                withAnimation(reduceMotion ? nil : .snappy) { unfolded.toggle() }
            }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 4)
            #if os(iOS)
            .frame(minHeight: 44, alignment: .center)
            #else
            .padding(.vertical, 4)
            #endif
            .contentShape(Rectangle())
            .accessibilityHint(unfolded ? Text("Shows the first lines") : Text("Shows the whole reply"))
        }
    }

    private func words(_ text: RichText) -> some View {
        text
            .font(.body)
            .tint(Color.accentColor)
            #if os(macOS)
            .textSelection(.enabled)
            #endif
            .padding(.horizontal, 4)
            .opacity(message.status == .streaming ? 0.96 : 1)
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") {
                    Clipboard.copy(message.text)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("Kip"))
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
    static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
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

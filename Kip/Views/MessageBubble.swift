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
    var reauthRequired = false
    var onRetry: () -> Void = {}
    var onReauth: (() -> Void)? = nil
    var onCancelQueued: (() -> Void)? = nil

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
                                       isSending: message.status == .sending)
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
                if message.status == .queued {
                    Label("Queued", systemImage: "clock")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if case .failed(let why) = message.status {
                    Text(reauthRequired ? "Sign-in required" : "Not Delivered")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(reauthRequired ? Color("Sunset") : .red)
                        .help(why)
                }
            }
            // Long replies wrap at a readable width on the Mac and iPad.
            .frame(maxWidth: isMine ? 560 : 680, alignment: isMine ? .trailing : .leading)
            if !isMine { Spacer(minLength: 0) }
        }
    }

    /// Kip's side: no bubble, full Markdown.
    private var reply: some View {
        RichText(text: message.text)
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
                if message.status == .queued, let onCancelQueued {
                    Button("Cancel", systemImage: "xmark.circle", role: .destructive, action: onCancelQueued)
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
            .opacity(message.status == .sending ? 0.7 : 1)
            .contextMenu {
                Button("Copy", systemImage: "doc.on.doc") {
                    Clipboard.copy(message.text)
                }
                if message.status == .queued, let onCancelQueued {
                    Button("Cancel", systemImage: "xmark.circle", role: .destructive, action: onCancelQueued)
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

import KipKit
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One message. Yours sit on the right in the accent color; the agent's on the left in gray.
struct MessageBubble: View {
    let message: ChatMessage
    /// The conversation it's in, for fetching its photos and files.
    var conv: String?
    var onRetry: () -> Void = {}

    private var isMine: Bool { message.role == .user }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if isMine { Spacer(minLength: 48) }
            if case .failed = message.status {
                Button(action: onRetry) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.red)
                }
                .buttonStyle(.plain)
                .help("Try Again")
                .accessibilityLabel("Not delivered. Try again.")
            }
            VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
                if !message.attachments.isEmpty {
                    MessageAttachments(attachments: message.attachments, conv: conv, isMine: isMine,
                                       isSending: message.status == .sending)
                }
                if !message.text.isEmpty {
                    bubble
                }
                if case .failed(let why) = message.status {
                    Text("Not Delivered")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.red)
                        .help(why)
                }
            }
            // Long replies wrap at a readable width on the Mac and iPad.
            .frame(maxWidth: 560, alignment: isMine ? .trailing : .leading)
            if !isMine { Spacer(minLength: 48) }
        }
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
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isMine ? Text("You: \(message.text)") : Text("Agent: \(message.text)"))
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

import KipKit
import SwiftUI

/// Under Kip's reply to a request: Copy, Try Again, and a thumbs up or down. On the newest
/// reply they're always there; on older ones they show when the pointer is over the reply
/// (on the Mac) and stay out of the way otherwise.
///
/// The thumbs are kept on this device, so you can mark what worked; nothing is sent.
struct ReplyActions: View {
    @Environment(ChatStore.self) private var store
    let message: ChatMessage
    let conv: String
    let run: String
    var alwaysShown = true

    @AppStorage private var rating: Int
    @State private var copied = false
    @State private var hovering = false

    init(message: ChatMessage, conv: String, run: String, alwaysShown: Bool = true) {
        self.message = message
        self.conv = conv
        self.run = run
        self.alwaysShown = alwaysShown
        _rating = AppStorage(wrappedValue: 0, "rating.\(message.id)")
    }

    var body: some View {
        HStack(spacing: 2) {
            button(copied ? "Copied" : "Copy", symbol: copied ? "checkmark" : "doc.on.doc") {
                let text = ReplySegments.replyText(run: run, in: store.messages[conv] ?? [])
                Clipboard.copy(text)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            }
            if store.request(for: run, in: conv) != nil, !store.isWorking(in: conv) {
                button("Try Again", symbol: "arrow.clockwise") {
                    Task { await store.tryAgain(run: run, in: conv) }
                }
            }
            button("Good Reply", symbol: rating == 1 ? "hand.thumbsup.fill" : "hand.thumbsup") {
                rating = rating == 1 ? 0 : 1
            }
            button("Bad Reply", symbol: rating == -1 ? "hand.thumbsdown.fill" : "hand.thumbsdown") {
                rating = rating == -1 ? 0 : -1
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.leading, 2)
        .opacity(visible ? 1 : 0)
        .animation(.easeInOut(duration: 0.15), value: visible)
        #if os(iOS)
        .sensoryFeedback(.selection, trigger: rating)
        #endif
        #if os(macOS)
        .onHover { hovering = $0 }
        #endif
    }

    private var visible: Bool {
        #if os(macOS)
        alwaysShown || hovering || rating != 0
        #else
        alwaysShown || rating != 0
        #endif
    }

    private func button(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
    }
}

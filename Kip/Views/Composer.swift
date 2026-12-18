import KipKit
import SwiftUI

/// The message field at the bottom of a conversation, with Send (or Stop while the agent works),
/// and + for photos and files, which show above the text until you send.
struct Composer: View {
    @Binding var text: String
    @Binding var attachments: [OutgoingAttachment]
    /// Whether your Mac takes photos and files; an older one doesn't, and + stays hidden.
    var canAttach: Bool
    var isWorking: Bool
    var focus: FocusState<Bool>.Binding
    var onSend: () -> Void
    var onStop: () -> Void
    var onAttach: ([IncomingItem]) -> Void = { _ in }

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if canAttach {
                AttachButton(remaining: AttachmentLimits.perMessage - attachments.count, onAdd: onAttach)
                    #if os(macOS)
                    .padding(.bottom, 2)
                    #endif
            }
            VStack(alignment: .leading, spacing: 0) {
                if !attachments.isEmpty {
                    AttachmentTray(attachments: $attachments)
                }
                field
            }
            .modifier(FieldBackground())
        }
        .animation(.snappy, value: attachments.map(\.id))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .modifier(BarBackground())
        #if os(macOS)
        .modifier(PasteAttachments(isActive: canAttach && focus.wrappedValue, onPaste: onAttach))
        #endif
    }

    private var field: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .focused(focus)
                .onSubmit(send)
                .padding(.leading, 14)
                .padding(.vertical, 8)

            button
                .padding(.trailing, 4)
                .padding(.bottom, 4)
        }
    }

    @ViewBuilder
    private var button: some View {
        if isWorking && !canSend {
            Button(action: onStop) {
                Image(systemName: "stop.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.hierarchical)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut(".", modifiers: .command)
            .help("Stop")
            .accessibilityLabel("Stop")
        } else {
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title2)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, canSend ? Color.accentColor : Color.secondary.opacity(0.4))
            }
            .buttonStyle(.plain)
            .disabled(!canSend)
            .help("Send")
            .accessibilityLabel("Send")
        }
    }

    private func send() {
        guard canSend else { return }
        onSend()
    }
}

/// The field's rounded shape: Liquid Glass where the OS has it, a hairline outline before that.
private struct FieldBackground: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) {
            content.glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
        } else {
            outlined(content)
        }
        #else
        outlined(content)
        #endif
    }

    private func outlined(_ content: Content) -> some View {
        content
            .background(.background, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.separator)
            }
    }
}

/// Before Liquid Glass, the composer sits on a bar like a toolbar's; with it, the scroll view's
/// edge effect does that job.
private struct BarBackground: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) {
            content
        } else {
            content.background(.bar)
        }
        #else
        content.background(.bar)
        #endif
    }
}

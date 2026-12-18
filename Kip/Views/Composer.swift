import SwiftUI

/// The message field at the bottom of a conversation, with Send (or Stop while the agent works).
struct Composer: View {
    @Binding var text: String
    var isWorking: Bool
    var focus: FocusState<Bool>.Binding
    var onSend: () -> Void
    var onStop: () -> Void

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("Message", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .focused(focus)
                .onSubmit(send)
                .padding(.leading, 14)
                .padding(.vertical, ComposerMetrics.fieldVerticalPadding)

            button
                .padding(.trailing, ComposerMetrics.buttonInset)
                .padding(.bottom, ComposerMetrics.buttonInset)
        }
        .modifier(FieldBackground())
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .modifier(BarBackground())
    }

    @ViewBuilder
    private var button: some View {
        if isWorking && !canSend {
            Button(action: onStop) {
                Image(systemName: "stop.circle.fill")
                    .symbolRenderingMode(.hierarchical)
                    .modifier(RoundButtonSize())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .keyboardShortcut(".", modifiers: .command)
            .help("Stop")
            .accessibilityLabel("Stop")
        } else {
            Button(action: send) {
                Image(systemName: "arrow.up.circle.fill")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, canSend ? Color.accentColor : Color.secondary.opacity(0.4))
                    .modifier(RoundButtonSize())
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

/// Sizes that differ by platform. On iPhone and iPad the Send and Stop buttons get a 44 pt
/// tap area (Apple's minimum for touch), and the field grows to match so a single line stays
/// centred, as in Messages. On the Mac, where a pointer is precise, the composer stays compact.
private enum ComposerMetrics {
    #if os(macOS)
    static let fieldVerticalPadding: CGFloat = 8
    static let buttonInset: CGFloat = 4
    #else
    static let fieldVerticalPadding: CGFloat = 11
    static let buttonInset: CGFloat = 0
    #endif
}

/// The round Send and Stop symbols. On touch screens the symbol is drawn about as large as
/// Messages' send button, scales with Dynamic Type, and the whole 44 pt square around it
/// takes the tap, not just the visible circle.
private struct RoundButtonSize: ViewModifier {
    #if os(macOS)
    func body(content: Content) -> some View {
        content.font(.title2)
    }
    #else
    @ScaledMetric(relativeTo: .body) private var symbolSize: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var target: CGFloat = 44

    func body(content: Content) -> some View {
        content
            .font(.system(size: symbolSize))
            .frame(minWidth: target, minHeight: target)
            .contentShape(Rectangle())
    }
    #endif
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

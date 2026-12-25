import KipKit
import SwiftUI

/// The message field at the bottom of a conversation, with Send (or Stop while the agent works),
/// and + for photos and files, which show above the text until you send.
struct Composer: View {
    @Environment(DictationController.self) private var dictation
    @Binding var text: String
    /// Unique to this composer view, to find its own text view.
    var fieldKey: String
    /// Which conversation's draft this field writes, for its send count.
    var draftKey: String
    @Binding var attachments: [OutgoingAttachment]
    /// Whether your Mac takes photos and files; an older one doesn't, and + stays hidden.
    var canAttach: Bool
    var isWorking: Bool
    var isCancelling: Bool = false
    var focus: FocusState<Bool>.Binding
    var onSend: () -> Void
    var onStop: () -> Void
    var onAttach: ([IncomingItem]) -> Void = { _ in }
    /// Which conversation this field belongs to, for dictation.
    @Environment(\.dictationOwner) private var dictationOwner

    /// Counts sends, so each one gives a light tap of haptic feedback on iPhone.
    @State private var sends = 0
    private var sendGeneration: Int { ComposerDrafts.shared.sendCount(for: draftKey) }

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty
    }

    /// The square each round button sits in, and how far it sits from the field's edge.
    @ScaledMetric(relativeTo: .body) private var control = ComposerMetrics.control
    @ScaledMetric(relativeTo: .body) private var symbol = ComposerMetrics.symbol

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            if canAttach {
                AttachButton(remaining: AttachmentLimits.perMessage - attachments.count, onAdd: onAttach)
                    // As tall as a one-line field, so + sits on the text's line like Send does,
                    // and stays by the last line when the message wraps or photos are above it.
                    .frame(height: control + 2 * ComposerMetrics.inset)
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
        // Under the conversation's column, on a bar as wide as the window.
        .chatColumn()
        .modifier(BarBackground())
        #if os(iOS)
        .sensoryFeedback(.impact(weight: .light), trigger: sends)
        #endif
        #if os(macOS)
        .modifier(PasteAttachments(canAttach: canAttach, isFocused: focus.wrappedValue, text: $text, onPaste: onAttach))
        #endif
    }

    private var field: some View {
        // Every control in the row lines up on the text's line: the middle of a single line, or
        // the last line once the message wraps, as in Messages. Anything without a guide of its
        // own (Send, Stop, the microphone) is centred on that line.
        HStack(alignment: .composerLine, spacing: 6) {
            TextField(isListening ? LocalizedStringKey("Listening…") : LocalizedStringKey("Message"), text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                // Grows with the message up to five lines, then scrolls inside, as in Messages.
                .lineLimit(1...5)
                .focused(focus)
                // Send replaces the text view with a fresh, empty one, so nothing the old one
                // still held (autocorrect, marked or dictated text) can come back into the field.
                .id(sendGeneration)
                .background { ComposerFieldAnchorView(anchor: ComposerField.anchor(for: fieldKey)) }
                #if os(macOS)
                // Return sends; Shift-Return (or Option-Return) starts a new line.
                .onSubmit(send)
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                    return .handled
                }
                #endif
                .padding(.leading, ComposerMetrics.textInset)
                // Enough above and below one line to make the field exactly as tall as a button
                // plus its inset, so a single line sits in the middle.
                .padding(.vertical, ComposerMetrics.inset + max(0, (control - Self.lineHeight) / 2))
                .alignmentGuide(.composerLine) { d in d[.bottom] - ComposerMetrics.inset - control / 2 }

            // Like Messages: the microphone while the field is empty, and while you dictate.
            if !canSend || dictation.isActive(for: dictationOwner) {
                DictationButton(owner: dictationOwner, text: text)
            }

            actionButtons
        }
        .dictationField(owner: dictationOwner, text: $text)
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 4) {
            if isWorking {
                stopButton
            }
            if !isWorking || canSend {
                sendButton
            }
        }
        .padding(.trailing, ComposerMetrics.inset)
        .animation(.snappy(duration: 0.18), value: isWorking)
        .animation(.snappy(duration: 0.18), value: canSend)
    }

    private var stopButton: some View {
        Button(action: onStop) {
            Image(systemName: "stop.circle.fill")
                .symbolRenderingMode(.hierarchical)
                .modifier(RoundButtonSize(symbol: symbol, control: control))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .opacity(isCancelling ? 0.45 : 1)
        .disabled(isCancelling)
        .keyboardShortcut(".", modifiers: .command)
        .help(isCancelling ? "Stopping\u{2026}" : "Stop")
        .accessibilityLabel(isCancelling ? "Stopping" : "Stop")
    }

    private var sendButton: some View {
        Button(action: send) {
            Image(systemName: "arrow.up.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color.white, canSend ? Color.accentColor : Color.secondary.opacity(0.4))
                .modifier(RoundButtonSize(symbol: symbol, control: control))
        }
        .buttonStyle(.plain)
        .disabled(!canSend)
        #if os(iOS)
        // On iPhone and iPad Return adds a line; with a keyboard attached, ⌘-Return sends.
        .keyboardShortcut(.return, modifiers: .command)
        #endif
        .help("Send")
        .accessibilityLabel("Send")
    }

    private var isListening: Bool {
        dictation.isActive(for: dictationOwner) && dictation.phase == .listening
    }

    private func send() {
        guard canSend else { return }
        sends += 1
        dictation.stopNow(owner: dictationOwner)
        onSend()
    }

    /// The height of one line of the field's text (the body style).
    private static var lineHeight: CGFloat {
        #if os(macOS)
        macLineHeight
        #else
        UIFont.preferredFont(forTextStyle: .body).lineHeight
        #endif
    }

    #if os(macOS)
    private static let macLineHeight = NSLayoutManager().defaultLineHeight(for: NSFont.preferredFont(forTextStyle: .body, options: [:]))
    #endif
}

/// Sizes that differ by platform. On iPhone and iPad the Send and Stop buttons get a 44 pt
/// tap area (Apple's minimum for touch) around a 30 pt circle, as in Messages. On the Mac the
/// circle is 24 pt in a 28 pt square: easy to hit with the pointer without looking oversized.
/// Either way the field is as tall as a button plus its inset above and below.
enum ComposerMetrics {
    #if os(macOS)
    static let control: CGFloat = 28
    static let symbol: CGFloat = 24
    static let inset: CGFloat = 4
    #else
    static let control: CGFloat = 44
    static let symbol: CGFloat = 30
    static let inset: CGFloat = 0
    #endif
    /// Space between the field's left edge and the text.
    static let textInset: CGFloat = 16
    /// Half the height of a one-line field, so its ends are fully round.
    static var cornerRadius: CGFloat { control / 2 + inset }
}

extension VerticalAlignment {
    private enum ComposerLine: AlignmentID {
        static func defaultValue(in d: ViewDimensions) -> CGFloat { d[VerticalAlignment.center] }
    }

    /// The line of text the composer's buttons sit on. Views without their own guide are centred
    /// on it, so a button added to the row lines up with Send by itself.
    static let composerLine = VerticalAlignment(ComposerLine.self)
}

/// A round Send or Stop symbol, with the whole square around it taking the click or tap,
/// not just the visible circle.
private struct RoundButtonSize: ViewModifier {
    var symbol: CGFloat
    var control: CGFloat

    func body(content: Content) -> some View {
        content
            .font(.system(size: symbol))
            .frame(width: control, height: control)
            .contentShape(Rectangle())
    }
}

/// The field's rounded shape: Liquid Glass where the OS has it, a hairline outline before that.
///
/// On iPhone and iPad the glass is not interactive. Interactive glass reacts to every touch on
/// the whole field (it swells and shimmers), and with the Send button inside it, a quick tap on
/// Send could go to the glass instead of the button, so it took two or three tries. Messages'
/// field doesn't react to touches either. On the Mac it keeps its pointer highlight.
private struct FieldBackground: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) {
            #if os(macOS)
            content.glassEffect(.regular.interactive(), in: .rect(cornerRadius: ComposerMetrics.cornerRadius))
            #else
            content.glassEffect(.regular, in: .rect(cornerRadius: ComposerMetrics.cornerRadius))
            #endif
        } else {
            outlined(content)
        }
        #else
        outlined(content)
        #endif
    }

    private func outlined(_ content: Content) -> some View {
        content
            .background(.background, in: RoundedRectangle(cornerRadius: ComposerMetrics.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: ComposerMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(.separator)
            }
    }
}

/// The bar the field and + sit on. It's solid, so nothing in the conversation can be read
/// through it or through the glass of the field (kip#229).
private struct BarBackground: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        // Before Liquid Glass the Mac has a bar like a toolbar's, which nothing shows through.
        if #available(macOS 26, *) {
            solid(content)
        } else {
            content.background(.bar)
        }
        #else
        solid(content)
        #endif
    }

    private func solid(_ content: Content) -> some View {
        content
            .background(.background)
            .overlay(alignment: .top) { Divider() }
    }
}

extension View {
    /// A solid bar behind an iPhone's title and buttons, which have none of their own on iOS 26:
    /// the conversation passes behind it. The Mac's title bar has one already.
    func solidTitleBar() -> some View { modifier(SolidTitleBar()) }
}

private struct SolidTitleBar: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        plain(content)
            // No height of its own: what's drawn is its background, up to the top of the screen.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear
                    .frame(height: 0)
                    .frame(maxWidth: .infinity)
                    .background(.background, ignoresSafeAreaEdges: .top)
                    .overlay(alignment: .bottom) { Divider() }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(.background, for: .navigationBar)
        #else
        content
        #endif
    }

    #if os(iOS)
    /// Without the system's own blur at the edges, which lets the words shine through.
    @ViewBuilder
    private func plain(_ content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            content.scrollEdgeEffectHidden(true, for: .all)
        } else {
            content
        }
        #else
        content
        #endif
    }
    #endif
}

import KipKit
import SwiftUI

/// The microphone in the message field. Tap to talk; what you say appears in the field as
/// you speak. Tap again (or Send) to stop.
struct DictationButton: View {
    @Environment(DictationController.self) private var dictation
    /// The conversation whose field this is.
    let owner: String
    let text: String

    private var isActive: Bool { dictation.isActive(for: owner) }
    private var isListening: Bool { isActive && dictation.phase == .listening }
    private var isBusy: Bool { isActive && (dictation.phase == .starting || dictation.phase == .finishing) }

    var body: some View {
        Button {
            dictation.toggle(owner: owner, text: text)
        } label: {
            ZStack {
                if isBusy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: isListening ? "waveform" : "mic")
                        .font(.title3)
                        .symbolEffect(.variableColor.iterative.reversing, isActive: isListening)
                        .foregroundStyle(isListening ? Color.accentColor : Color.secondary)
                }
            }
            .frame(width: 32, height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .help(isListening ? String(localized: "Stop Dictation") : String(localized: "Dictate"))
        .accessibilityLabel(isListening ? String(localized: "Stop Dictation") : String(localized: "Dictate"))
        .accessibilityHint(isListening ? "" : String(localized: "Say your message, and Kip types it."))
        .accessibilityAddTraits(isListening ? .isSelected : [])
    }
}

extension View {
    /// Keeps a message field in step with dictation: what you say appears in `text`, and
    /// typing yourself stops dictation and keeps what's there. Also plays the start and stop
    /// taps on iPhone, and says why when dictation can't start.
    func dictationField(owner: String, text: Binding<String>) -> some View {
        modifier(DictationField(owner: owner, text: text))
    }
}

private struct DictationField: ViewModifier {
    @Environment(DictationController.self) private var dictation
    let owner: String
    @Binding var text: String

    func body(content: Content) -> some View {
        content
            .onChange(of: dictation.fieldUpdate) { _, update in
                guard let update, update.owner == owner, update.text != text else { return }
                text = update.text
            }
            .onChange(of: text) { _, now in
                if dictation.isActive(for: owner), dictation.phase == .listening, !dictation.wrote(now, for: owner) {
                    dictation.stopNow(owner: owner)
                }
            }
            .onDisappear { dictation.stopNow(owner: owner) }
            .sensoryFeedback(trigger: dictation.isActive(for: owner) && dictation.phase == .listening) { _, listening in
                listening ? .start : .stop
            }
            .alert(
                "Kip Can't Hear You",
                isPresented: Binding(
                    get: { dictation.problem != nil && dictation.problemOwner == owner },
                    set: { if !$0 { dictation.problem = nil } }
                ),
                presenting: dictation.problem
            ) { problem in
                if problem.opensSettings {
                    Button("Open Settings") { DictationProblem.openSettings(for: problem) }
                    Button("Not Now", role: .cancel) {}
                } else {
                    Button("OK", role: .cancel) {}
                }
            } message: { problem in
                Text(problem.errorDescription ?? "")
            }
    }
}

extension EnvironmentValues {
    /// The conversation a message field belongs to, so dictation writes only into that one.
    @Entry var dictationOwner = "new"
}

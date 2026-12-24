#if os(macOS)
import KipKit
import SwiftUI

/// The first time Kip opens on a Mac with nothing to answer with: sign in to a plan or paste a
/// key, the same choices as Settings › Models. Coding tools aren't asked about here; Kip offers
/// one the first time you ask it to build something.
struct HowKipAnswersSheet: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var agents: CodingAgentList?

    /// Set once you've finished or chosen Not Now, so it doesn't come back by itself.
    private static let shownKey = "howKipAnswersShown"
    static var shouldShow: Bool { !UserDefaults.standard.bool(forKey: shownKey) }
    static func markShown() { UserDefaults.standard.set(true, forKey: shownKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("How Should Kip Answer?")
                    .font(.title2.bold())
                Text("Sign in to a plan you already have, or add a key. You can change this later in Settings.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding([.top, .horizontal], 24)
            Form {
                ModelPlansSection(agents: $agents)
                ModelKeysSection()
            }
            .formStyle(.grouped)
            HStack {
                if !store.hasPlanOrKey(agents: agents) {
                    Button("Not Now") { finish() }
                    Spacer()
                } else {
                    Spacer()
                    Button("Done") { finish() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding([.bottom, .horizontal], 24)
        }
        .frame(width: 520, height: 560)
        .interactiveDismissDisabled()
        .task { await store.loadModelKeys() }
    }

    private func finish() {
        Self.markShown()
        dismiss()
    }
}
#endif

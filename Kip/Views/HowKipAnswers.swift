#if os(macOS)
import KipKit
import SwiftUI

/// The first time Kip opens on a Mac with nothing to answer with: sign in to a plan, which is all
/// one person needs, or open the closed row and paste a key (kip#202). Coding tools aren't asked about here; Kip offers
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
                Text("When it\u{2019}s just you, a plan you already pay for is enough to chat. Sign in to yours. You can change this later in Settings.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding([.top, .horizontal], 24)
            Form {
                ModelPlansSection(agents: $agents, firstLaunch: true)
                ModelKeysSection(agents: agents, firstLaunch: true)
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

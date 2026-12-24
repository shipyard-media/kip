import KipKit
import SwiftUI

/// What a family member reads when only the person who set up Kip can help (kip#202). Neither
/// place says what's missing: it's nothing they did, and nothing they can change.
enum LetThemKnow {
    static var message: String {
        String(localized: "Kip can\u{2019}t answer me yet. Could you open Settings in Kip on your Mac and look under Family?")
    }
}

/// Opens the share sheet with a message to the person who set up Kip.
struct LetThemKnowButton: View {
    var body: some View {
        ShareLink(item: LetThemKnow.message) {
            Text("Let Them Know…")
        }
        .accessibilityIdentifier("letThemKnow")
    }
}

/// "I Don't Have a Plan", while the Mac has nothing for them to chat with. It goes away by itself
/// once it does.
struct KipAlmostReadyView: View {
    @Environment(ChatStore.self) private var store
    @ScaledMetric(relativeTo: .largeTitle) private var markSize: CGFloat = 76

    var body: some View {
        VStack(spacing: 16) {
            KipMark(size: markSize)
            VStack(spacing: 6) {
                Text("Kip Is Almost Ready")
                    .font(.title2.weight(.semibold))
                Text("The person who set up Kip has one more thing to do on their Mac. You don\u{2019}t need to do anything.")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            LetThemKnowButton()
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
        }
        .padding(24)
        .frame(maxWidth: 380)
        .task(id: store.isConnected) {
            await store.waitUntilSomethingCanAnswer()
        }
    }
}

/// What someone in the family sees first, before their first conversation (kip#137).
struct HelloView: View {
    let name: String
    @ScaledMetric(relativeTo: .largeTitle) private var markSize: CGFloat = 130

    var body: some View {
        VStack(spacing: 18) {
            KipMark(size: markSize)
            VStack(spacing: 6) {
                Text("Hello, \(name)")
                    .font(.title.weight(.bold))
                Text("This is your own Kip. Your conversations stay your own.")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(maxWidth: 340)
    }
}

extension ChatStore {
    /// The name to greet someone in the family with, until their first conversation.
    var helloName: String? {
        guard let me, !me.isOwner, conversations.isEmpty, let name = me.person.name, !name.isEmpty else { return nil }
        return name
    }
}

/// In a conversation, in place of an error only the Mac's owner can put right.
struct KipCantAnswerCard: View {
    @Environment(ChatStore.self) private var store
    let conv: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Kip Can\u{2019}t Answer Right Now")
                    .fontWeight(.semibold)
                Text("Something needs a look on the Mac that runs Kip. It isn\u{2019}t anything you did.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 14) {
                if let run = store.lastRequestRun(in: conv) {
                    Button("Try Again") {
                        Task { await store.tryAgain(run: run, in: conv) }
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                }
                LetThemKnowButton()
                    .buttonStyle(.borderless)
            }
            .font(.footnote)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

import KipKit
import SwiftUI

/// Kip has nothing to answer with yet: what it needs, and on the Mac the way there (kip#184).
/// It shows before the first message, and in place of the error if one was sent anyway, and goes
/// away by itself once a plan or a key is ready.
struct NeedsAModelCard: View {
    @Environment(ChatStore.self) private var store
    #if os(macOS)
    @Environment(Navigator.self) private var navigator
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Kip Needs Something to Answer With")
                    .fontWeight(.semibold)
                Text(explanation)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            #if os(macOS)
            Button("Choose…") {
                navigator.settingsTab = .models
                openSettings()
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .accessibilityIdentifier("chooseWhatAnswers")
            #endif
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        // Opening the app that runs a model on the Mac tells Kip nothing, so it looks.
        .task(id: store.isConnected) {
            while !Task.isCancelled, store.needsSomethingToAnswer {
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled else { return }
                await store.refreshModels()
            }
        }
    }

    private var explanation: String {
        #if os(macOS)
        String(localized: "Sign in to a plan you already pay for, such as Claude, or add an API key.")
        #else
        String(localized: "In Kip on your Mac, open Settings \u{203A} Models. Sign in to a plan you already pay for, such as Claude, or add an API key.")
        #endif
    }
}

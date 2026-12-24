import KipKit
import SwiftUI

/// The first time you ask Kip to build something and your Mac has no coding tool: the offer to
/// choose one. Kip works on with the model it has, so nothing waits for this.
struct CodingToolOfferCard: View {
    @Environment(ChatStore.self) private var store
    let conv: String

    #if os(macOS)
    @State private var picking: CodingAgentList?
    @State private var loading = false
    @State private var problem: String?
    #endif

    /// Answered on this device, with a choice or with Not Now.
    private static let answeredKey = "codingToolOfferAnswered"

    /// Whether to show it: never answered here, and these are your own Mac's tools to choose.
    static func shows(in conv: String, store: ChatStore) -> Bool {
        store.codingToolOffers.contains(conv) && store.isMacOwner && !UserDefaults.standard.bool(forKey: answeredKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Coding tools", systemImage: "hammer")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text("Want a coding tool for this kind of work?")
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)

            #if os(macOS)
            if let problem {
                Text(problem).font(.subheadline).foregroundStyle(.red)
            }
            HStack(spacing: 10) {
                Button { answer() } label: {
                    Text("Not Now").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button { choose() } label: {
                    Text("Choose…").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(loading)
            }
            .controlSize(.large)
            #else
            Button { answer() } label: {
                Text("OK").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            #endif
        }
        .padding(14)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.6))
        }
        #if os(macOS)
        .sheet(item: $picking, onDismiss: answer) { list in
            CodingAgentPicker(list: list)
                .environment(store)
        }
        #endif
    }

    private var subtitle: String {
        #if os(macOS)
        String(localized: "Kip can use one, such as Claude Code, from your next request on. It works on this one with the model you have.")
        #else
        String(localized: "Kip can use one, such as Claude Code. Add it in Kip on your Mac, under Settings \u{203A} Coding.")
        #endif
    }

    private func answer() {
        UserDefaults.standard.set(true, forKey: Self.answeredKey)
        store.dismissCodingToolOffers()
    }

    #if os(macOS)
    private func choose() {
        loading = true
        problem = nil
        Task {
            do {
                picking = try await store.codingAgents()
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            loading = false
        }
    }
    #endif
}

import KipKit
import SwiftUI

/// The websites you chose Always Allow for. Removing one means the agent asks again the next
/// time it wants that site.
struct AllowedSitesSection: View {
    @Environment(ChatStore.self) private var store

    /// nil until loaded or when your Mac can't be reached; Settings loads it with
    /// `load(from:)`.
    @Binding var sites: [String]?
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        if let sites {
            Section {
                if sites.isEmpty {
                    Text("None yet")
                        .foregroundStyle(.secondary)
                }
                ForEach(sites, id: \.self) { site in
                    HStack {
                        Label(site, systemImage: "globe")
                        Spacer()
                        Button("Remove", role: .destructive) { remove(site) }
                            .buttonStyle(.borderless)
                            .disabled(working)
                            .accessibilityLabel("Remove \(site)")
                    }
                }
            } header: {
                Text("Allowed Websites")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("When you tap Always Allow, the site is listed here. The agent asks again before opening a site you remove.")
                }
            }
        }
    }

    @MainActor
    static func load(from store: ChatStore) async -> [String]? {
        guard store.isConnected else { return nil }
        return try? await store.allowedSites()
    }

    private func remove(_ site: String) {
        working = true
        problem = nil
        Task {
            do {
                try await store.removeAllowedSite(site)
                sites = await Self.load(from: store)
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}

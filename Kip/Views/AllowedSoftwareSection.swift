import KipKit
import SwiftUI

/// The kinds of software you chose Always Allow for, like Node packages. Removing one means
/// Kip asks again the next time it wants to install that kind.
struct AllowedSoftwareSection: View {
    @Environment(ChatStore.self) private var store

    /// nil until loaded, when your Mac can't be reached, or when it's too old to install
    /// software; Settings loads it with `load(from:)`.
    @Binding var software: [AllowedSoftware]?
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        if let software {
            Section {
                if software.isEmpty {
                    Text("None yet")
                        .foregroundStyle(.secondary)
                }
                ForEach(software) { kind in
                    HStack {
                        Label(kind.what, systemImage: "shippingbox")
                        Spacer()
                        Button("Remove", role: .destructive) { remove(kind) }
                            .buttonStyle(.borderless)
                            .disabled(working)
                            .accessibilityLabel("Remove \(kind.what)")
                    }
                }
            } header: {
                Text("Allowed Software")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("Kip installs software in its own workspace, not on your Mac. When you tap Always Allow, that kind of software is listed here. Kip asks again before installing a kind you remove.")
                }
            }
        }
    }

    @MainActor
    static func load(from store: ChatStore) async -> [AllowedSoftware]? {
        guard store.isConnected else { return nil }
        return try? await store.allowedSoftware()
    }

    private func remove(_ kind: AllowedSoftware) {
        working = true
        problem = nil
        Task {
            do {
                try await store.removeAllowedSoftware(kind.kind)
                software = await Self.load(from: store)
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            working = false
        }
    }
}

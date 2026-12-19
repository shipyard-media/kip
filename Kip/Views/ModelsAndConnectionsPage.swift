#if os(iOS)
import KipKit
import SwiftUI

struct ModelsAndConnectionsPage: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var github: GitHubConnection?

    var body: some View {
        Form {
            DefaultModelSection()
            ConnectionsSection(github: $github)
        }
        .navigationTitle("Models & Connections")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .task(id: store.isConnected) { github = await ConnectionsSection.load(from: store) }
    }
}
#endif

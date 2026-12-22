#if os(iOS)
import KipKit
import SwiftUI

struct ModelsAndConnectionsPage: View {
    @Environment(ChatStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var github: GitHubConnection?
    /// The Connect GitHub code sheet, shown over the whole page.
    @State private var gitHubSignIn: GitHubConnection.SignIn?

    var body: some View {
        Form {
            DefaultModelSection()
            ConnectionsSection(github: $github, signIn: $gitHubSignIn)
            ConnectorsSection()
        }
        .gitHubCodeSheet(signIn: $gitHubSignIn, github: $github)
        .navigationTitle("Models & Connections")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .task(id: store.isConnected) {
            if store.isConnected {
                // A failed reload keeps the last status; being disconnected clears it.
                if let fresh = await ConnectionsSection.load(from: store) { github = fresh }
            } else {
                github = nil
                gitHubSignIn = nil
            }
        }
    }
}
#endif

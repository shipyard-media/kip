import KipKit
import SwiftUI

struct RootView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        @Bindable var navigator = navigator
        NavigationSplitView(preferredCompactColumn: $navigator.compactColumn) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 400)
        } detail: {
            detail
        }
        .onOpenURL { url in
            // A pairing link fills in Settings; it never connects by itself, so a link from a
            // web page can't point Kip at someone else's server.
            guard let address = AgentAddress(pairingLink: url.absoluteString) else { return }
            navigator.pairing = address
            showSettings()
        }
        #if os(iOS)
        .sheet(isPresented: $navigator.showingSettings) {
            NavigationStack {
                SettingsView()
            }
        }
        #endif
        .alert("Kip", isPresented: alertShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.alert ?? "")
        }
    }

    @ViewBuilder
    private var detail: some View {
        if !store.isSetUp {
            ContentUnavailableView {
                Label("Connect to Your Agent", systemImage: "point.3.connected.trianglepath.dotted")
            } description: {
                Text("Run `planloopd --pair` on the Mac that runs your agent, then open the link it prints or paste it in Settings.")
            } actions: {
                Button("Open Settings") { showSettings() }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            switch navigator.selection {
            case .approvals:
                ApprovalsView()
            case .conversation(let id):
                ConversationView(conv: id)
                    .id(id)
            case .newMessage:
                ConversationView(conv: nil)
            case nil:
                ContentUnavailableView("No Conversation Selected", systemImage: "bubble.left.and.bubble.right")
            }
        }
    }

    private var alertShown: Binding<Bool> {
        Binding(
            get: { store.alert != nil },
            set: { if !$0 { store.alert = nil } }
        )
    }

    private func showSettings() {
        #if os(macOS)
        openSettings()
        #else
        navigator.showingSettings = true
        #endif
    }
}

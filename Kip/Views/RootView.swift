import KipKit
import SwiftUI

struct RootView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    /// The first-launch list of coding agents, once your Mac has said this is the Mac itself.
    @State private var agentPicker: CodingAgentList?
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
            guard let link = PairingLink(url.absoluteString) else { return }
            navigator.pairing = link
            showSettings()
        }
        #if os(macOS)
        .task(id: store.isConnected) {
            guard store.isConnected, CodingAgentPicker.shouldShow, agentPicker == nil else { return }
            // Only the Mac that runs your agent may list them for adding; anywhere else this
            // fails and nothing shows.
            if let list = try? await store.codingAgents(), !list.agents.isEmpty {
                agentPicker = list
            }
        }
        .sheet(item: $agentPicker) { list in
            CodingAgentPicker(list: list)
                .environment(store)
        }
        #endif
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
            PairPrompt { showSettings() }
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

/// What Kip shows before it's paired with your Mac: in the detail column, and on iPhone, where
/// the list comes first, in place of the empty list.
struct PairPrompt: View {
    let openSettings: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label("Pair with Your Mac", systemImage: "laptopcomputer.and.iphone")
        } description: {
            #if os(macOS)
            Text("Open the pairing link for this Mac, or paste it in Settings.")
            #else
            Text("On your Mac, open Kip's Settings and choose Pair iPhone or iPad. Then point this device's camera at the code.")
            #endif
        } actions: {
            Button("Open Settings", action: openSettings)
                .buttonStyle(.borderedProminent)
        }
    }
}

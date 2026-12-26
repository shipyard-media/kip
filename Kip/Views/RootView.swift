import KipKit
import SwiftUI

struct RootView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    /// First launch asks how Kip should answer, once your Mac has said this is the Mac itself.
    /// Coding tools are offered later, the first time someone asks Kip to build something.
    @State private var howKipAnswers: CodingAgentList?
    @Environment(DoctorController.self) private var doctor
    @Environment(LocalServicesController.self) private var services
    @State private var showingWorkspaceSetup = false
    #endif
    @State private var newName = ""
    /// A plan the Mac got ready while its sheet was closed.
    @State private var signingInToPlan: ModelPlan?

    var body: some View {
        @Bindable var navigator = navigator
        NavigationSplitView(columnVisibility: $navigator.columnVisibility, preferredCompactColumn: $navigator.compactColumn) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 260, ideal: Self.sidebarWidth.ideal, max: Self.sidebarWidth.max)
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
        .onAppear { if navigator.showingSettings { openSettings() } }
        // First what the workspace needs, then what answers.
        .onChange(of: doctor.setupStep, initial: true) { _, step in
            // Not on a Mac that uses another Mac's agent.
            let local = store.address.map { PrivateNetworkAddress.isLocalAgent($0.url) } ?? true
            if step != nil, local, !services.joinedAnotherLogin, WorkspaceSetupSheet.shouldShow, howKipAnswers == nil { showingWorkspaceSetup = true }
        }
        .sheet(isPresented: $showingWorkspaceSetup) {
            WorkspaceSetupSheet()
        }
        .task(id: store.isConnected && !showingWorkspaceSetup) {
            guard store.isConnected, !showingWorkspaceSetup, HowKipAnswersSheet.shouldShow, howKipAnswers == nil else { return }
            // A family member's Kip answers with what the Mac's owner set up.
            guard !services.joinedAnotherLogin else { return }
            await store.refreshMe()
            guard store.isMacOwner else { return }
            // Let the first check say whether the workspace needs setting up, so the two
            // windows don't both open.
            while !doctor.hasChecked, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled, !showingWorkspaceSetup else { return }
            // Only the Mac that runs your agent may list them for adding; anywhere else this
            // fails and nothing shows.
            guard let list = try? await store.codingAgents(), !list.agents.isEmpty else { return }
            await store.loadModelKeys()
            await store.refreshModels()
            guard !Task.isCancelled else { return }
            // A Mac that already has a plan or a key isn't asked, now or later.
            if store.hasPlanOrKey(agents: list) {
                HowKipAnswersSheet.markShown()
            } else {
                howKipAnswers = list
            }
        }
        .sheet(item: $howKipAnswers) { list in
            HowKipAnswersSheet(agents: list)
                .environment(store)
        }
        #endif
        #if os(iOS)
        .sheet(isPresented: $navigator.showingSettings) {
            NavigationStack {
                if navigator.showingDemoReminders {
                    Form { RemindersSection() }
                        .navigationTitle("Reminders")
                } else if navigator.showingModelsAndConnections {
                    ModelsAndConnectionsPage()
                } else {
                    SettingsView()
                }
            }
        }
        .onChange(of: navigator.showingSettings) { _, showing in
            if !showing { navigator.showingModelsAndConnections = false }
        }
        .overlay {
            if let arrived = navigator.arrived {
                PairedHello(since: arrived) { navigator.arrived = nil }
            }
        }
        #endif
        .alert("Kip", isPresented: alertShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.alert ?? "")
        }
        .alert("\(store.planNowReady?.name ?? "") Is Ready", isPresented: planReadyShown, presenting: store.planNowReady) { plan in
            Button("Sign In…") { signingInToPlan = plan }
            Button("Not Now", role: .cancel) {}
        } message: { _ in
            Text("Sign in and Kip can use your plan.")
        }
        .planSignIn($signingInToPlan)
        .alert("Rename Conversation", isPresented: renameShown, presenting: navigator.renaming) { conversation in
            TextField("Name", text: $newName)
            Button("Rename") {
                let name = newName
                Task { await store.rename(conversation.id, to: name) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Leave it blank to let Kip name it.")
        }
        .onChange(of: navigator.renaming) { _, conversation in
            newName = conversation?.title ?? ""
        }
        .confirmationDialog("Delete this conversation?", isPresented: deleteShown,
                            titleVisibility: .visible, presenting: navigator.deleting) { conversation in
            Button("Delete", role: .destructive) {
                navigator.forget(conversation.id)
                Task { await store.delete(conversation.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { conversation in
            if store.isWorking(in: conversation.id) {
                Text("Kip will stop what it's doing, then delete it from all your devices. You can't undo this.")
            } else {
                Text("It will be deleted from all your devices. You can't undo this.")
            }
        }
        .onChange(of: store.conversations.map(\.id)) { before, now in
            // Deleted on another device: stop showing it.
            for id in before where !now.contains(id) && store.promotedConversations[id] == nil {
                navigator.forget(id)
            }
        }
        .onChange(of: store.promotedConversations) { _, promoted in
            if let current = navigator.selectedConversation, let realID = promoted[current] {
                navigator.selection = .conversation(realID)
            }
        }
    }

    /// How wide the list is beside a conversation. An iPhone with room for both (iPhone Duo) gets
    /// a wider one: at 300 points, names were cut short. Where only one column shows, the list
    /// fills the screen and this changes nothing.
    private static var sidebarWidth: (ideal: CGFloat, max: CGFloat) {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone { return (380, 440) }
        #endif
        return (300, 400)
    }

    private var renameShown: Binding<Bool> {
        Binding(
            get: { navigator.renaming != nil },
            set: { if !$0 { navigator.renaming = nil } }
        )
    }

    private var deleteShown: Binding<Bool> {
        Binding(
            get: { navigator.deleting != nil },
            set: { if !$0 { navigator.deleting = nil } }
        )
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
                SideBySide(conv: id) {
                    ConversationView(conv: id)
                        .id(store.viewIdentity(for: id))
                }
            case .newMessage:
                ConversationView(conv: nil)
            case nil:
                WelcomeView { suggestion in
                    navigator.newMessage(startingWith: suggestion)
                }
            }
        }
    }

    private var planReadyShown: Binding<Bool> {
        Binding(get: { store.planNowReady != nil }, set: { if !$0 { store.planNowReady = nil } })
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
    #if os(macOS)
    @Environment(LocalServicesController.self) private var services
    #endif
    #if os(iOS)
    @Environment(Navigator.self) private var navigator
    @State private var scanning = false
    #endif
    let openSettings: () -> Void

    private var title: LocalizedStringKey {
        #if os(macOS)
        if !services.canRunAgent { return "Link to Another Mac" }
        #endif
        return "Pair with Your Mac"
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "laptopcomputer.and.iphone")
        } description: {
            #if os(macOS)
            if !services.canRunAgent {
                Text(AgentMac.cannotRunAgent)
            } else if let problem = services.pairingProblem {
                Text(problem)
            } else {
                Text("Kip connects to this Mac by itself once its background services are running. If it hasn\u{2019}t, choose Connect to This Mac.")
            }
            #else
            Text("On your Mac, open Kip's Settings and choose Pair iPhone or iPad. Then tap Scan Code and point this device at the code.")
            #endif
        } actions: {
            #if os(iOS)
            Button {
                scanning = true
            } label: {
                Label("Scan Code", systemImage: "qrcode.viewfinder")
            }
            .buttonStyle(.borderedProminent)
            Button("Open Settings", action: openSettings)
            #else
            if services.canRunAgent {
                ConnectThisMacButton()
                    .buttonStyle(.borderedProminent)
                Button("Open Settings", action: openSettings)
            } else {
                Button("Open Settings", action: openSettings)
                    .buttonStyle(.borderedProminent)
            }
            #endif
        }
        #if os(iOS)
        // What the camera finds waits in Settings for you to tap Pair, as a link does.
        .codeScanner(isPresented: $scanning) { link in
            navigator.pairing = link
            openSettings()
        }
        #endif
    }
}

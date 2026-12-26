import KipKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif
#if os(macOS)
import AppKit
#endif

/// Pairing with your Mac: a QR code from Kip on your Mac (or a link pasted here) pairs this
/// device, and on the Mac itself, the devices paired with it and the coding agents it can use.
/// Then the accounts the agent can use, like GitHub.
struct SettingsView: View {
    @Environment(ChatStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismiss) private var dismiss
    #if os(macOS)
    @Environment(LocalServicesController.self) private var services
    #endif

    /// A link waiting for you to tap Pair. Kip never pairs from a link by itself, so a link
    /// on a web page can't point Kip at someone else's computer.
    @State private var pending: PairingLink?
    @State private var connecting = false
    @State private var problem: String?
    /// On the Mac itself, the devices paired with it.
    @State private var devices: [PairedDevice]?
    /// Scan Code's camera is open (iPhone and iPad).
    @State private var scanning = false
    #if os(iOS)
    /// Scan Code for allowing commands on a Mac, on the Devices page.
    @State private var scanningCommands = false
    #endif
    #if os(iOS)
    @State private var showingDemoGeneral = DemoScreen(environment: ProcessInfo.processInfo.environment) == .settings
    @State private var showingDemoSkills = DemoScreen(environment: ProcessInfo.processInfo.environment) == .skillsList
    #endif
    /// The websites you always allow.
    @State private var sites: [String]?
    @State private var software: [AllowedSoftware]?
    /// GitHub and other accounts the agent can use, when your Mac knows about them.
    @State private var github: GitHubConnection?
    /// The Connect GitHub code sheet, shown over the page that holds Connections.
    @State private var gitHubSignIn: GitHubConnection.SignIn?
    /// Contacts, Notes and Reminders on your Mac, when your Mac knows about them.
    @State private var apple: AppleConnections?
    /// The coding agents your Mac can use. Any device may look and choose the default; only
    /// the Mac adds them and signs in.
    @State private var agents: CodingAgentList?

    var body: some View {
        content
            .privateNetworkSignIn()
            #if os(iOS)
            .codeScanner(isPresented: $scanning) { link in
                pending = link
                problem = nil
            }
            #endif
            .navigationTitle("Settings")
            #if os(iOS)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            #endif
            .task(id: store.isConnected) {
                devices = await PairedDevicesSection.load(from: store)
                sites = await AllowedSitesSection.load(from: store)
                software = await AllowedSoftwareSection.load(from: store)
                if store.isConnected {
                    // A failed reload keeps the last status; being disconnected clears it.
                    if let fresh = await ConnectionsSection.load(from: store) { github = fresh }
                    if let fresh = await AppleConnectionsSection.load(from: store) { apple = fresh }
                    await store.loadWebSearch()
                    await store.loadSiteAccess()
                } else {
                    github = nil
                    gitHubSignIn = nil
                    apple = nil
                }
                if store.isConnected {
                    agents = try? await store.codingAgents()
                } else {
                    agents = nil
                }
                // What your Mac can do now (a daily limit, models), in case it was updated
                // while this device stayed open.
                await store.refreshHealth()
                await store.refreshProfile()
                await store.refreshMe()
            }
            .onChange(of: store.codingAgentsRevision) {
                // The default coding agent changed from a card in a conversation.
                Task { if let fresh = try? await store.codingAgents() { agents = fresh } }
            }
            .onAppear(perform: takePairing)
            .onChange(of: navigator.pairing) { takePairing() }
    }

    private static let webSearch = "webSearch"

    @ViewBuilder
    private var content: some View {
        #if os(macOS)
        if store.isSetUp, store.address != nil {
            // Tabs, the way a Mac's Settings window looks, so no pane grows taller than the
            // screen; each pane scrolls on its own.
            @Bindable var navigator = navigator
            TabView(selection: $navigator.settingsTab) {
                Form {
                    YourNameSection()
                    yourMac
                    // A family member's Kip uses the agent the owner's login runs: nothing to
                    // start or stop here.
                    if services.canRunAgent && store.isMacOwner && !services.joinedAnotherLogin {
                        LocalServicesSection()
                    }
                    PrivateNetworkSection()
                    MacCommandsSection()
                    DictationSection()
                    disconnect
                }
                .formStyle(.grouped)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
                ModelsPage(agents: $agents)
                    .tabItem { Label("Models", systemImage: "cpu") }
                    .tag(SettingsTab.models)
                Form {
                    DefaultAgentSection(list: $agents)
                    if store.isMacOwner {
                        CodingAgentsSection(list: $agents)
                    }
                }
                .formStyle(.grouped)
                .tabItem { Label("Coding", systemImage: "hammer") }
                .tag(SettingsTab.coding)
                if store.canManageUsage {
                    Form { UsageSection() }
                        .formStyle(.grouped)
                        .tabItem { Label("Usage", systemImage: "gauge.with.dots.needle.33percent") }
                        .tag(SettingsTab.usage)
                }
                if store.canSchedule {
                    Form { RemindersSection() }
                        .formStyle(.grouped)
                        .tabItem { Label("Reminders", systemImage: "bell") }
                        .tag(SettingsTab.reminders)
                }
                if store.canListSkills {
                    SkillsPage()
                        .tabItem { Label("Skills", systemImage: "book") }
                        .tag(SettingsTab.skills)
                }
                ScrollViewReader { proxy in
                    Form {
                        // GitHub, Google, Apple and online connectors on this Mac are the owner's.
                        if store.isMacOwner {
                            ConnectionsSection(github: $github, signIn: $gitHubSignIn)
                            AppleConnectionsSection(status: $apple)
                            ConnectorsSection()
                            WebSearchSection()
                                .id(Self.webSearch)
                            NewWebsitesSection()
                        }
                        AllowedSitesSection(sites: $sites)
                        AllowedSoftwareSection(software: $software)
                    }
                    .formStyle(.grouped)
                    .task(id: navigator.showsWebSearch) {
                        guard navigator.showsWebSearch else { return }
                        // The sections above it get their rows as your Mac answers.
                        for pause in [100, 400, 700] {
                            try? await Task.sleep(for: .milliseconds(pause))
                            withAnimation { proxy.scrollTo(Self.webSearch, anchor: .top) }
                        }
                        navigator.showsWebSearch = false
                    }
                }
                .gitHubCodeSheet(signIn: $gitHubSignIn, github: $github)
                .tabItem { Label("Connections", systemImage: "link") }
                .tag(SettingsTab.connections)
                Form {
                    PairedDevicesSection(devices: $devices)
                    if store.me?.managesPeople == true, !services.joinedAnotherLogin { OwnLoginSection() }
                }
                    .formStyle(.grouped)
                    .tabItem { Label("Devices", systemImage: "iphone") }
                    .tag(SettingsTab.devices)
                if store.me?.managesPeople == true {
                    FamilyPage()
                        .tabItem { Label("Family", systemImage: "person.2") }
                        .tag(SettingsTab.family)
                }
            }
            // Wide enough for all nine tabs, so none hides behind the toolbar's >> menu.
            // Tall enough that a fresh Models page (no plan, no key) shows its API Keys row whole.
            .frame(width: 660, height: min(560, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
        } else {
            Form {
                if services.canRunAgent {
                    ConnectThisMacSection()
                    pairing
                    JoinThisMacSection()
                    LocalServicesSection()
                } else {
                    pairing
                    JoinThisMacSection()
                }
                PrivateNetworkSection()
                DictationSection()
            }
            .formStyle(.grouped)
            .task { await services.lookForAnotherLoginsKip() }
            .frame(width: 460)
            // As tall as the settings need, but never taller than the screen: the rest scrolls.
            .frame(maxHeight: min(640, (NSScreen.main?.visibleFrame.height ?? 800) - 100))
            .fixedSize(horizontal: false, vertical: true)
        }
        #else
        // The same pages as the Mac's tabs, as rows that open a page each, the way
        // Settings on iPhone is laid out. This device changes them on your Mac; what only the
        // Mac can do is shown and labeled, not left out.
        Form {
            if store.isSetUp, store.address != nil {
                yourMac
                Section {
                    SettingsLink(title: "General", symbol: "gearshape.fill", color: .gray) {
                        generalPage
                    }
                    SettingsLink(title: "Models", symbol: "cpu", color: .teal) {
                        ModelsPage(agents: $agents)
                            .navigationTitle("Models")
                            .refreshable {
                                agents = try? await store.codingAgents()
                                await store.loadModelKeys()
                                await store.refreshModels()
                            }
                    }
                    SettingsLink(title: "Coding", symbol: "hammer.fill", color: .orange) {
                        Form {
                            DefaultAgentSection(list: $agents)
                            CodingAgentsStatusSection(list: agents)
                        }
                        .navigationTitle("Coding")
                        .refreshable { agents = try? await store.codingAgents() }
                    }
                    SettingsLink(title: "Usage", symbol: "gauge.with.dots.needle.33percent", color: .blue) {
                        Form {
                            if store.canManageUsage {
                                UsageSection()
                            } else {
                                Section {
                                    Text("Update Kip on your Mac to see today\u{2019}s use and set a daily limit.")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .navigationTitle("Usage")
                    }
                    SettingsLink(title: "Reminders", symbol: "bell.fill", color: .red) {
                        Form {
                            if store.canSchedule {
                                RemindersSection()
                            } else {
                                Section {
                                    Text("Update Kip on your Mac to set reminders and scheduled tasks.")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .navigationTitle("Reminders")
                    }
                    SettingsLink(title: "Skills", symbol: "book.fill", color: .purple) {
                        SkillsPage()
                    }
                    SettingsLink(title: "Connections", symbol: "link", color: .green) {
                        Form {
                            if store.isMacOwner {
                                ConnectionsSection(github: $github, signIn: $gitHubSignIn)
                                AppleConnectionsSection(status: $apple)
                                ConnectorsSection()
                                WebSearchSection()
                                NewWebsitesSection()
                            }
                            AllowedSitesSection(sites: $sites)
                            AllowedSoftwareSection(software: $software)
                        }
                        .gitHubCodeSheet(signIn: $gitHubSignIn, github: $github)
                        .navigationTitle("Connections")
                    }
                    SettingsLink(title: "Devices", symbol: "iphone", color: .indigo) {
                        Form {
                            ThisDeviceSection()
                            PairedDevicesSection(devices: $devices)
                            CommandLinksSection(scanning: $scanningCommands)
                        }
                        .commandCodeScanner(isPresented: $scanningCommands) { CommandKeys.shared.add($0) }
                        .navigationTitle("Devices")
                    }
                    SettingsLink(title: "Doctor", symbol: "stethoscope", color: .pink) {
                        RemoteDoctorPage()
                    }
                }
                disconnect
            } else {
                pairing
                PrivateNetworkSection()
                DictationSection()
            }
            AboutSection()
        }
        .formStyle(.grouped)
        .navigationDestination(isPresented: $showingDemoGeneral) { generalPage }
        .navigationDestination(isPresented: $showingDemoSkills) { SkillsPage() }
        #endif
    }

    #if os(iOS)
    private var generalPage: some View {
        Form {
            YourNameSection()
            PrivateNetworkSection()
            DictationSection()
        }
        .navigationTitle("General")
    }
    #endif

    @ViewBuilder
    private var yourMac: some View {
        if let current = store.address {
            Section {
                // The Mac that runs Kip is reached on its own port, which nobody can use for
                // anything: it is just "This Mac" (#144). A paired Mac's address helps.
                if PrivateNetworkAddress.isLoopback(current.url) {
                    LabeledContent("Address", value: String(localized: "This Mac"))
                } else {
                    LabeledContent("Address", value: current.displayHost)
                }
                LabeledContent("Status") {
                    StatusText(connection: store.connection)
                }
            } header: {
                Text("Your Mac")
            }
        }
    }

    private var disconnect: some View {
        Section {
            Button("Disconnect", role: .destructive) {
                #if os(macOS)
                services.leaveAnotherLogin()
                #endif
                store.disconnect()
                navigator.selection = nil
            }
        } footer: {
            Text("Kip on this device forgets your Mac. You can pair again anytime.")
        }
    }

    @ViewBuilder
    private var pairing: some View {
        if let pending {
            Section {
                LabeledContent("Mac", value: pending.displayHost)
                Button {
                    pair(pending)
                } label: {
                    HStack {
                        Text("Pair")
                        if connecting {
                            Spacer()
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(connecting)
                Button("Cancel", role: .cancel) {
                    self.pending = nil
                    problem = nil
                }
                .disabled(connecting)
            } header: {
                Text("Pair with Your Mac?")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("Pair only with your own Mac. It will do what you ask from this device.")
                }
            }
        } else {
            Section {
                #if os(iOS)
                Button {
                    scanning = true
                } label: {
                    Label("Scan Code", systemImage: "qrcode.viewfinder")
                }
                #endif
                PasteButton(payloadType: String.self) { strings in
                    guard let text = strings.first else { return }
                    Task { @MainActor in fill(from: text) }
                }
            } header: {
                #if os(macOS)
                Text("Pair with Another Mac")
                #else
                Text("Pair with Your Mac")
                #endif
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    #if os(macOS)
                    // This Mac connects with Connect to This Mac above; a link is only for another Mac.
                    Text("To use Kip with another Mac, copy the pairing link from Kip on that Mac and paste it here.")
                    #else
                    Text("On your Mac, open Kip's Settings and choose Pair iPhone or iPad. Then tap Scan Code and point this device at the code, or copy the link on your Mac and paste it here.")
                    #endif
                    if let problem {
                        Text(problem).foregroundStyle(.red)
                    }
                }
            }
        }
    }

    private func takePairing() {
        guard let link = navigator.pairing else { return }
        navigator.pairing = nil
        pending = link
        problem = nil
    }

    private func fill(from text: String) {
        if let link = PairingLink(text) {
            pending = link
            problem = nil
        } else {
            problem = String(localized: "That isn't a Kip pairing link. Copy it again from Kip on your Mac.")
        }
    }

    private func pair(_ link: PairingLink) {
        connecting = true
        problem = nil
        Task {
            do {
                switch link {
                case .invite(let invite):
                    try await store.pair(with: invite, deviceName: Self.deviceName)
                    #if os(iOS)
                    PairedHello.showOnce(in: navigator)
                    #endif
                case .address(let address):
                    try await store.connect(to: address)
                }
                pending = nil
                #if os(iOS)
                dismiss()
                #endif
            } catch {
                problem = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            connecting = false
        }
    }

    /// What your Mac lists this device as.
    @MainActor
    static var deviceName: String {
        #if os(macOS)
        Host.current().localizedName ?? "Mac"
        #else
        UIDevice.current.name
        #endif
    }
}

private struct StatusText: View {
    let connection: ChatStore.Connection

    var body: some View {
        switch connection {
        case .connected:
            Label("Connected", systemImage: "circle.fill")
                .labelStyle(StatusLabelStyle(dot: .green))
        case .connecting:
            Text("Connecting…").foregroundStyle(.secondary)
        case .offline(let why):
            Text(why).foregroundStyle(.secondary)
        case .notSetUp:
            Text("Not set up").foregroundStyle(.secondary)
        }
    }
}

/// A small colored dot before the text, the way Settings shows a status.
/// Only the dot is colored; the words stay in the secondary label color, which reads in light
/// and dark.
private struct StatusLabelStyle: LabelStyle {
    let dot: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
                .font(.system(size: 8))
                .foregroundStyle(dot)
            configuration.title
                .foregroundStyle(.secondary)
        }
    }
}

private struct YourNameSection: View {
    @Environment(ChatStore.self) private var store
    @State private var name = ""
    @State private var problem: String?
    @State private var saving = false

    var body: some View {
        if let profile = store.profile {
            Section {
                TextField("Name", text: $name)
                    .disabled(saving)
                    .onSubmit {
                        saving = true
                        problem = nil
                        Task {
                            defer { saving = false }
                            do {
                                try await store.setDisplayName(name)
                                name = store.profile?.displayName ?? ""
                            } catch {
                                problem = error.localizedDescription
                            }
                        }
                    }
            } header: {
                Text("Your Name")
            } footer: {
                if let problem {
                    Text(problem).foregroundStyle(.red)
                } else {
                    Text("Shown in the corner of Kip on all your devices.")
                }
            }
            .onChange(of: profile.displayName, initial: true) { _, value in
                name = value ?? ""
                problem = nil
            }
        }
    }
}

#if os(macOS)
/// On the Mac that runs Kip's agent, before Kip is connected to it: one click connects, and
/// when that can't work, the footer says why in plain words (kip#108). The person never needs
/// a pairing link for their own Mac.
struct ConnectThisMacSection: View {
    @Environment(ChatStore.self) private var store
    @Environment(LocalServicesController.self) private var services

    var body: some View {
        Section {
            ConnectThisMacButton()
        } header: {
            Text("This Mac")
        } footer: {
            if let problem = services.pairingProblem {
                Text(problem).foregroundStyle(.red)
            } else if store.localAgentDisconnectedByUser {
                Text("You disconnected Kip from this Mac. Choose Connect to This Mac to connect again.")
            } else {
                Text("Kip connects to this Mac by itself once its background services are running.")
            }
        }
    }
}

/// Connects Kip on this Mac to the agent it runs, with a spinner while it works.
struct ConnectThisMacButton: View {
    @Environment(ChatStore.self) private var store
    @Environment(LocalServicesController.self) private var services

    var body: some View {
        Button {
            Task { await services.connectToThisMac(store: store) }
        } label: {
            HStack {
                Text("Connect to This Mac")
                if services.connecting {
                    Spacer()
                    ProgressView().controlSize(.small)
                }
            }
        }
        .disabled(services.connecting)
    }
}
#endif

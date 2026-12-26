import KipKit
import SwiftUI

@main
struct KipApp: App {
    @State private var store = ChatStore.live()
    @State private var navigator = Navigator.initial()
    /// Kip's own private network (Tailscale), so phones reach the Mac from anywhere.
    @State private var network = PrivateNetworkController()
    /// The microphone in the message field.
    @State private var dictation = DictationController()
    /// Notifications for reminders and scheduled tasks on this device.
    @State private var notifications = Notifications()
    /// Tells your closed iPhone and iPad when Kip needs you or is done.
    @State private var notices = DeviceNotices()
    #if os(iOS)
    @UIApplicationDelegateAdaptor(PhoneDelegate.self) private var phoneDelegate
    #endif
    #if os(macOS)
    /// Opens pages the agent made, out of sight, so it knows they work before showing them.
    @State private var pageChecker = PageChecker()
    /// Runs the commands you allowed on this Mac.
    @State private var macCommands = MacCommands()
    /// Starts and supervises Kip's local helpers (exeat, musterbook, planloopd) on this Mac.
    @State private var localServices = LocalServicesController()
    /// Checks Kip's own services, repairs what it can, and offers fixes in plain words.
    @State private var doctor = DoctorController()
    #endif
    /// When you last looked, for "while you were away".
    @State private var away = AwayWatch.live()
    @Environment(\.scenePhase) private var scenePhase

    /// Kip's window and what it needs, apart from `lifecycle` so the compiler can type-check `body`.
    private var root: some View {
        RootView()
            .environment(store)
            .environment(navigator)
            .environment(network)
            .environment(dictation)
            .environment(notifications)
            .environment(notices)
            .environment(away)
            #if os(macOS)
            .environment(localServices)
            .environment(doctor)
            .environment(macCommands)
            #endif
            .task {
                // Before any clip plays, so Kip never pauses music playing in other apps.
                AudioSessionSetup.mixWithOthers()
                #if os(macOS)
                WindowSnapshot.runIfAsked()
                #endif
                // Before start(), so the first requests can go over it.
                network.attach(to: store)
                dictation.attach(to: store, network: network)
                notifications.attach(to: store, navigator: navigator)
                notices.attach(to: store, navigator: navigator)
                store.start()
                away.onLooked = { Task { await store.look() } }
                Task { await away.returned(open: navigator.selectedConversation) { await store.lastLookedAnywhere() } }
                #if os(macOS)
                pageChecker.start(with: store)
                macCommands.start(with: store)
                MessagesReaderAgent.refreshAfterUpdate()
                doctor.attach(services: localServices, network: network, store: store)
                Task {
                    await localServices.start()
                    await localServices.pairWithLocalAgentIfNeeded(store: store)
                    if localServices.status.isHealthy {
                        await store.refreshHealth()
                    }
                }
                #endif
            }
            #if os(macOS)
            .onChange(of: store.address?.url) { network.updateDoor() }
            // Pair as soon as the local agent runs, not only at launch: it may finish starting
            // later, or be restarted after a crash or from Settings (kip#108).
            .onChange(of: localServices.localAgentRunning) { _, _ in
                Task { await localServices.pairWithLocalAgentIfNeeded(store: store) }
            }
            // Each change of a background service, the private network or the agent's
            // abilities gets a fresh check, so the Doctor and other devices stay current.
            .onChange(of: localServices.status) { doctor.checkSoon() }
            .onChange(of: network.phase) { doctor.checkSoon() }
            .onChange(of: store.canDoctor) { doctor.checkSoon() }
            #endif
            // Each upcoming reminder on this device's own clock, kept in step with your Mac.
            .onChange(of: store.scheduled) { _, _ in
                notifications.sync(from: store)
            }
            .onChange(of: store.scheduleLoaded) { _, _ in
                notifications.sync(from: store)
            }
    }

    /// What happens as you come and go, apart from `root` for the same reason.
    private func lifecycle(_ content: some View) -> some View {
        content
            // Opening a conversation takes the card away: you're looking again.
            .onChange(of: navigator.selectedConversation) { _, conv in
                if conv != nil { away.seen() }
                notices.looked()
            }
            .onChange(of: [store.isSetUp, notifications.permission == .allowed]) { _, _ in
                Task { await notices.refresh(notificationsAllowed: notifications.permission == .allowed) }
            }
            #if os(macOS)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                if scenePhase == .active { away.left() }
            }
            #endif
            .onChange(of: scenePhase) { old, phase in
                // On its way to the back it's inactive first, and only then in the background.
                if old == .active { away.left() }
                if phase == .active {
                    notices.looked()
                    Task { await away.returned(open: navigator.selectedConversation) { await store.lastLookedAnywhere() } }
                    network.wake()
                    Task {
                        #if os(macOS)
                        await localServices.refresh()
                        // The local agent may have come up after launch.
                        await localServices.pairWithLocalAgentIfNeeded(store: store)
                        doctor.checkSoon()
                        #endif
                        await notifications.refresh()
                        await notices.refresh(notificationsAllowed: notifications.permission == .allowed)
                        await store.catchUp()
                        await store.refreshSchedule()
                        notifications.sync(from: store)
                    }
                }
                if phase == .background { Task { await dictation.stop() } }
            }
    }

    var body: some Scene {
        WindowGroup {
            lifecycle(root)
        }
        #if os(macOS)
        .defaultSize(width: 920, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Message") { navigator.newMessage() }
                    .keyboardShortcut("n")
                    .disabled(!store.isSetUp)
                Divider()
                Button("Rename Conversation…") {
                    if let id = navigator.selectedConversation { navigator.rename(id, in: store) }
                }
                .disabled(navigator.selectedConversation == nil)
                Button("Delete Conversation…") {
                    if let id = navigator.selectedConversation { navigator.delete(id, in: store) }
                }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(navigator.selectedConversation == nil)
            }
            CommandGroup(after: .sidebar) {
                Button(navigator.showingInspector ? "Hide Inspector" : "Show Inspector") {
                    navigator.showingInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(navigator.selectedConversation == nil)
            }
            CommandGroup(replacing: .appInfo) {
                Button("About Kip") { AboutPanel.show() }
            }
        }
        #endif

        #if os(macOS)
        // What the agent made, each in its own window.
        WindowGroup("Preview", for: AgentPreview.self) { $preview in
            if let preview {
                PreviewViewer(preview: preview)
                    .environment(store)
            }
        }
        .defaultSize(width: 1100, height: 760)

        Settings {
            SettingsView()
                .environment(store)
                .environment(navigator)
                .environment(network)
                .environment(dictation)
                .environment(notifications)
                .environment(notices)
                .environment(localServices)
                .environment(doctor)
                .environment(macCommands)
        }
        #endif
    }
}

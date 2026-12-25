import KipKit
import SwiftUI

/// What the sidebar can show.
enum SidebarItem: Hashable {
    case approvals
    case conversation(String)
    /// A message you're writing before its conversation exists.
    case newMessage
}

enum SettingsTab: Hashable { case general, models, coding, usage, reminders, skills, connections, devices, family }

/// Where you are in the app, shared by the window, its menu commands and Settings.
@Observable
@MainActor
final class Navigator {
    var selection: SidebarItem?
    var columnVisibility: NavigationSplitViewVisibility = .automatic
    var compactColumn: NavigationSplitViewColumn = .sidebar
    /// iPhone and iPad show Settings as a sheet; the Mac has its own Settings window.
    var settingsTab: SettingsTab = .general
    /// Settings › Connections goes to Web Search when it opens, from the line under a reply.
    var showsWebSearch = false
    var showingProfileMenu = false
    var showingModelsAndConnections = false
    var showingSettings = false
    /// iPhone and iPad: the Settings tab to open once the profile popover has finished closing.
    var settingsAfterProfileMenu: SettingsTab?
    /// Demo screenshots only: Settings opens on Reminders.
    var showingDemoReminders = false
    /// A pairing link from Scan Code, or opened from outside the app (the Camera app, a
    /// pasted link), waiting in Settings for you to tap Pair.
    var pairing: PairingLink?
    /// iPhone and iPad: this device just paired for the first time, and when. The boat arrives
    /// over the list until it's nil again.
    var arrived: Date?
    /// The conversation the Rename alert is open for.
    var renaming: ConversationSummary?
    /// The conversation waiting for you to confirm Delete.
    var deleting: ConversationSummary?
    /// The inspector beside a conversation (a sheet on iPhone): its media, files and links.
    /// Closed until you open it, so a conversation starts calm.
    var showingInspector = false {
        // One thing beside the conversation at a time (kip#163).
        didSet { if showingInspector { beside = nil } }
    }
    enum Beside: Hashable {
        /// It changes as you ask.
        case page(AgentPreview)
        /// A long answer, to read.
        case document(DocumentPlace)
    }

    /// What's open beside a conversation, and whose it is.
    private(set) var beside: (item: Beside, conv: String)?

    func openBeside(_ item: Beside, conv: String) {
        showingInspector = false
        beside = (item, conv)
    }

    func closeBeside() { beside = nil }
    /// Which of the inspector's lists is showing.
    var inspectorTab: InspectorTab = .media

    var selectedConversation: String? {
        if case .conversation(let id)? = selection { return id }
        return nil
    }

    func rename(_ conv: String, in store: ChatStore) {
        renaming = store.conversations.first { $0.id == conv }
    }

    func delete(_ conv: String, in store: ChatStore) {
        deleting = store.conversations.first { $0.id == conv }
    }

    /// Stops showing a conversation that was deleted, here or on another device.
    func forget(_ conv: String) {
        if selectedConversation == conv {
            selection = nil
            compactColumn = .sidebar
        }
        if renaming?.id == conv { renaming = nil }
        if deleting?.id == conv { deleting = nil }
    }
    /// Words to start a new message with, from a suggestion on the welcome screen.
    var seed: String?

    func newMessage(startingWith seed: String? = nil) {
        self.seed = seed
        selection = .newMessage
        compactColumn = .detail
    }

    func show(_ item: SidebarItem) {
        selection = item
        compactColumn = .detail
    }

    /// In demo mode (`KIP_DEMO=1`), `KIP_DEMO_SCREEN` picks what the window opens on, for
    /// screenshots: list, conversation, inspector, inspectorLinks, approvals, settings or
    /// reminders; or, with nothing paired, unpaired (the first window) or pairing (Settings, ready
    /// to pair).
    static func initial(environment: [String: String] = ProcessInfo.processInfo.environment) -> Navigator {
        let nav = Navigator()
        switch DemoScreen(environment: environment) {
        case .list:
            nav.columnVisibility = .all
        case .profile:
            nav.columnVisibility = .all
            nav.showingProfileMenu = true
        case .conversation, .queued, .steer, .skills, .modelPicker, .modelPickerSearch, .reauthPrompt, .settingsCard:
            nav.show(.conversation("conv_demo_weather"))
            if DemoScreen(environment: environment) == .steer {
                ComposerDrafts.shared.setText("Skip Sunday if it\u{2019}s blowing onshore", for: "conv_demo_weather")
            }
        case .page:
            nav.show(.conversation("conv_demo_page"))
        case .story:
            nav.show(.conversation("conv_demo_story"))
        case .inspector, .inspectorLinks:
            nav.show(.conversation("conv_demo_weather"))
            nav.showingInspector = true
            nav.inspectorTab = DemoScreen(environment: environment) == .inspectorLinks ? .links : .media
        case .approvals:
            nav.show(.approvals)
        case .pairedHello:
            nav.arrived = Date()
        case .settings, .pairing, .pairingProblem:
            nav.showingSettings = true
        case .subscriptionSignIn:
            nav.showingSettings = true
            nav.settingsTab = .coding
        case .skillsList:
            nav.showingSettings = true
            nav.settingsTab = .skills
        case .connectors, .addConnector:
            nav.showingSettings = true
            #if os(macOS)
            nav.settingsTab = .connections
            #else
            nav.showingModelsAndConnections = true
            #endif
        case .connections:
            // UI tests: Models & Connections, the page the profile menu opens on iPhone.
            nav.showingSettings = true
            nav.showingModelsAndConnections = true
        case .reminders:
            // Settings › Reminders, opened straight away for screenshots.
            nav.showingSettings = true
            nav.showingDemoReminders = true
        default:
            break
        }
        return nav
    }
}

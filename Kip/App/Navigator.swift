import KipKit
import SwiftUI

/// What the sidebar can show.
enum SidebarItem: Hashable {
    case approvals
    case conversation(String)
    /// A message you're writing before its conversation exists.
    case newMessage
}

/// Where you are in the app, shared by the window, its menu commands and Settings.
@Observable
@MainActor
final class Navigator {
    var selection: SidebarItem?
    var compactColumn: NavigationSplitViewColumn = .sidebar
    /// iPhone and iPad show Settings as a sheet; the Mac has its own Settings window.
    var showingSettings = false
    /// A pairing link from Scan Code, or opened from outside the app (the Camera app, a
    /// pasted link), waiting in Settings for you to tap Pair.
    var pairing: PairingLink?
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
    /// screenshots: list, conversation, approvals or settings; or, with nothing paired,
    /// unpaired (the first window) or pairing (Settings, ready to pair).
    static func initial(environment: [String: String] = ProcessInfo.processInfo.environment) -> Navigator {
        let nav = Navigator()
        guard environment["KIP_DEMO"] == "1" else { return nav }
        switch environment["KIP_DEMO_SCREEN"] {
        case "conversation":
            nav.show(.conversation("conv_demo_weather"))
        case "approvals":
            nav.show(.approvals)
        case "settings", "pairing":
            nav.showingSettings = true
        default:
            break
        }
        return nav
    }
}

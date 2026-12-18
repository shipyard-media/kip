import KipKit
import SwiftUI
import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Notifications for reminders and scheduled tasks, on this device.
///
/// Your Mac fires each reminder itself and writes it into the conversation. So a reminder
/// rings even when this device can't reach your Mac (asleep, offline, Kip closed), Kip also puts
/// every upcoming time on this device's own clock as a local notification, and keeps that list
/// in step with your Mac's whenever it hears of a change. No server or Apple push setup is
/// needed. A reminder cancelled on another device while this one was closed can still ring
/// here once; the next time Kip opens, it's taken off.
///
/// Kip never asks for notifications out of the blue: the first time you set a reminder, its
/// card explains why and offers Turn On Notifications, and only that tap shows the system's
/// own question.
@Observable
@MainActor
final class Notifications: NSObject {
    enum Permission: Equatable {
        /// Not read yet.
        case unknown
        /// The system hasn't asked yet: the card offers Turn On Notifications.
        case notAsked
        case allowed
        /// Turned off in Settings: the card offers Open Settings.
        case denied
    }

    private(set) var permission: Permission = .unknown
    /// Not Now on a card: Kip doesn't offer notifications on a card again. Settings ›
    /// Reminders still can.
    private(set) var declined: Bool

    /// The most notifications one device keeps waiting; iOS keeps at most 64 for an app.
    static let limit = 60
    private static let prefix = "kip.schedule."
    private static let declinedKey = "kip.notifications.notNow"

    @ObservationIgnored private var showing: (String) -> Bool = { _ in false }
    @ObservationIgnored private var open: (String) -> Void = { _ in }
    @ObservationIgnored private var lastSynced: [String: Date]?

    override init() {
        declined = UserDefaults.standard.bool(forKey: Self.declinedKey)
        super.init()
    }

    /// Takes over the notification center's delegate: a reminder for the conversation you're
    /// reading stays quiet, and tapping one opens its conversation.
    func attach(to store: ChatStore, navigator: Navigator) {
        UNUserNotificationCenter.current().delegate = self
        showing = { [weak navigator] conv in
            navigator?.selectedConversation == conv && Notifications.isActive
        }
        open = { [weak navigator] conv in
            navigator?.show(.conversation(conv))
        }
        Task { await refresh() }
    }

    private static var isActive: Bool {
        #if os(macOS)
        NSApplication.shared.isActive
        #else
        UIApplication.shared.applicationState == .active
        #endif
    }

    /// Reads what the system says now (you may have changed it in Settings).
    func refresh() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: permission = .notAsked
        case .denied: permission = .denied
        default: permission = .allowed
        }
    }

    /// Turn On Notifications: the system's own question, asked only now.
    func turnOn(then items: [ScheduledItem]) async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refresh()
        lastSynced = nil
        sync(items)
    }

    /// Not Now on a card.
    func decline() {
        declined = true
        UserDefaults.standard.set(true, forKey: Self.declinedKey)
    }

    /// Whether a reminder's card should offer notifications: never asked and not declined, or
    /// turned off in Settings.
    var cardOffer: Permission? {
        switch permission {
        case .notAsked where !declined: return .notAsked
        case .denied where !declined: return .denied
        default: return nil
        }
    }

    /// Where notifications for Kip are turned on and off.
    static var settingsURL: URL? {
        #if os(macOS)
        let id = Bundle.main.bundleIdentifier ?? "com.toddw.Kip"
        return URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")
        #else
        return URL(string: UIApplication.openNotificationSettingsURLString)
        #endif
    }

    /// Puts each upcoming time on this device's clock, and takes off what's no longer coming.
    /// Does nothing until notifications are allowed.
    func sync(_ items: [ScheduledItem]) {
        guard permission == .allowed else { return }
        let now = Date()
        var wanted: [(id: String, item: ScheduledItem, date: Date)] = []
        for item in items where item.isActive {
            for (i, date) in item.upcoming.enumerated() where date > now {
                wanted.append(("\(Self.prefix)\(item.id).\(i)", item, date))
            }
        }
        wanted.sort { $0.date < $1.date }
        wanted = Array(wanted.prefix(Self.limit))
        let plan = Dictionary(wanted.map { ($0.id, $0.date) }, uniquingKeysWith: { a, _ in a })
        guard plan != lastSynced else { return }
        lastSynced = plan
        let center = UNUserNotificationCenter.current()
        Task {
            let pending = await center.pendingNotificationRequests()
            let ours = pending.map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
            center.removePendingNotificationRequests(withIdentifiers: ours.filter { plan[$0] == nil })
            for want in wanted {
                let request = UNNotificationRequest(identifier: want.id, content: Self.content(for: want.item),
                                                    trigger: Self.trigger(at: want.date))
                try? await center.add(request)
            }
        }
    }

    private static func content(for item: ScheduledItem) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        switch item.kind {
        case .reminder:
            content.title = item.text
        case .task:
            content.title = item.text
            content.body = String(localized: "Kip is on it. Open Kip to see how it went.")
        }
        content.sound = .default
        content.threadIdentifier = item.conv
        content.userInfo = ["conv": item.conv, "id": item.id]
        return content
    }

    /// The moment itself, so a trip to another time zone doesn't move it.
    private static func trigger(at date: Date) -> UNNotificationTrigger {
        UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
    }
}

extension Notifications: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let conv = notification.request.content.userInfo["conv"] as? String
        Task { @MainActor in
            // Reading that conversation already: it shows there, so no banner.
            let reading = conv.map { self.showing($0) } ?? false
            completionHandler(reading ? [.list] : [.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let conv = response.notification.request.content.userInfo["conv"] as? String
        Task { @MainActor in
            if let conv { self.open(conv) }
            completionHandler()
        }
    }
}

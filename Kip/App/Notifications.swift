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
    private static let declinedKey = "kip.notifications.notNow"
    fileprivate static let reminderCategory = "reminder"
    fileprivate static let doneAction = "done"
    fileprivate static let laterAction = "later"

    @ObservationIgnored private var showing: (String) -> Bool = { _ in false }
    @ObservationIgnored private var open: (String) -> Void = { _ in }
    /// For a notice that can't say which conversation is asking.
    @ObservationIgnored private var openApprovals: () -> Void = {}
    /// Writes the pending notifications, one sync at a time.
    @ObservationIgnored private let syncer = NotificationSync(center: SystemNotificationCenter())
    /// The store, to read the schedule as it is when notifications are turned on.
    @ObservationIgnored private weak var store: ChatStore?

    override init() {
        declined = UserDefaults.standard.bool(forKey: Self.declinedKey)
        super.init()
        // Here, not in a view's task: a tap on a reminder that launches Kip from closed
        // arrives as soon as the app starts.
        UNUserNotificationCenter.current().delegate = self
        // The same two answers as on the card, without opening Kip.
        UNUserNotificationCenter.current().setNotificationCategories([
            UNNotificationCategory(identifier: Self.reminderCategory, actions: [
                UNNotificationAction(identifier: Self.doneAction, title: String(localized: "Done")),
                UNNotificationAction(identifier: Self.laterAction, title: String(localized: "In 10 Minutes")),
            ], intentIdentifiers: []),
        ])
    }

    /// Takes over the notification center's delegate: a reminder for the conversation you're
    /// reading stays quiet, and tapping one opens its conversation.
    func attach(to store: ChatStore, navigator: Navigator) {
        self.store = store
        showing = { [weak navigator] conv in
            navigator?.selectedConversation == conv && Notifications.isActive
        }
        open = { [weak navigator] conv in
            navigator?.show(.conversation(conv))
        }
        openApprovals = { [weak navigator] in
            navigator?.show(.approvals)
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
        // Screenshots in demo mode: KIP_DEMO_NOTIFICATIONS=notAsked or denied shows the card's
        // notification offer in that state, whatever this device's setting is.
        let environment = ProcessInfo.processInfo.environment
        if environment["KIP_DEMO"] == "1", let demo = environment["KIP_DEMO_NOTIFICATIONS"] {
            permission = demo == "denied" ? .denied : .notAsked
            declined = false
            return
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: permission = .notAsked
        case .denied: permission = .denied
        default: permission = .allowed
        }
    }

    /// Turn On Notifications: the system's own question, asked only now.
    func turnOn() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        await refresh()
        syncer.invalidate()
        // The list as it is now, not as it was before the system's question opened.
        if let store { sync(from: store) }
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
    /// Does nothing until notifications are allowed, or until the schedule has actually been
    /// read from your Mac: an empty list that was never loaded (offline at launch) isn't
    /// "nothing scheduled", and must not remove the reminders already set on this device.
    func sync(from store: ChatStore) {
        guard permission == .allowed, store.scheduleLoaded else { return }
        let items = store.scheduled
        Task { await syncer.sync(items) }
        // Done on another device: it leaves this one's list of notifications too.
        let done = Set(items.filter { $0.checked != nil }.map(\.id))
        guard !done.isEmpty else { return }
        Task {
            let center = UNUserNotificationCenter.current()
            let old = await center.deliveredNotifications().filter {
                ($0.request.content.userInfo["id"] as? String).map(done.contains) ?? false
            }
            center.removeDeliveredNotifications(withIdentifiers: old.map(\.request.identifier))
        }
    }

    /// Done or In 10 Minutes, pressed on the notification itself. With your Mac out of reach,
    /// ten more minutes still rings here, from this device's own clock.
    private func answer(_ action: String, id: String, conv: String?, text: String) async {
        guard let store else { return }
        // Kip may have been closed, and only just started to answer this.
        for _ in 0..<20 where store.connection != .connected {
            try? await Task.sleep(for: .milliseconds(250))
        }
        if action == Self.doneAction {
            await store.finish(reminder: id)
        } else if !(await store.remindAgain(id)) {
            let content = UNMutableNotificationContent()
            content.title = text
            content.sound = .default
            content.categoryIdentifier = Self.reminderCategory
            content.userInfo = ["conv": conv ?? "", "id": id]
            let again = UNNotificationRequest(identifier: "kip.later.\(id)", content: content,
                                              trigger: Self.trigger(at: .now.addingTimeInterval(10 * 60)))
            try? await UNUserNotificationCenter.current().add(again)
        }
    }

    fileprivate static func content(for item: ScheduledItem) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        switch item.kind {
        case .reminder:
            content.title = item.text
            content.categoryIdentifier = reminderCategory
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
    fileprivate static func trigger(at date: Date) -> UNNotificationTrigger {
        UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
    }
}

extension Notifications: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let notice = CloudNotices.notice(in: notification.request.content.userInfo)
        let conv = notice?.conv ?? notification.request.content.userInfo["conv"] as? String
        Task { @MainActor in
            // Reading that conversation already: it shows there, so no banner. Unless the Mac
            // can't be reached: then the reminder isn't written into the conversation, and
            // without a banner it would go unseen.
            let reading = conv.map { self.showing($0) } ?? false
            let reached = self.store?.connection == .connected
            // That Kip is done is no news in the conversation where you just watched it finish.
            if notice != nil, reading {
                completionHandler([])
                return
            }
            completionHandler(reading && reached ? [.list] : [.banner, .list, .sound])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let content = response.notification.request.content
        let notice = CloudNotices.notice(in: content.userInfo)
        let conv = notice?.conv ?? content.userInfo["conv"] as? String
        let id = content.userInfo["id"] as? String
        let action = response.actionIdentifier
        let text = content.title
        Task { @MainActor in
            if action == Self.doneAction || action == Self.laterAction {
                if let id { await self.answer(action, id: id, conv: conv, text: text) }
            } else if action == UNNotificationDefaultActionIdentifier, let conv {
                self.open(conv)
            } else if action == UNNotificationDefaultActionIdentifier, notice != nil {
                self.openApprovals()
            }
            completionHandler()
        }
    }
}

/// UNUserNotificationCenter, for NotificationSync.
@MainActor
struct SystemNotificationCenter: LocalNotificationCenter {
    func pendingIdentifiers() async -> [String] {
        await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier)
    }

    func removePending(identifiers: [String]) async {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func add(identifier: String, item: ScheduledItem, at date: Date) async throws {
        let request = UNNotificationRequest(identifier: identifier, content: Notifications.content(for: item),
                                            trigger: Notifications.trigger(at: date))
        try await UNUserNotificationCenter.current().add(request)
    }
}

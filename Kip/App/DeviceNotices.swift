import KipKit
import os
import SwiftUI
import UserNotifications
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// This device's part in telling you when Kip needs you or is done, with Kip closed (kip#134).
///
/// The Mac sends the notices (`NoticeDesk`). An iPhone or iPad shows them, without Kip running.
/// Every device says which conversation is on its screen, so a conversation you're reading rings
/// nowhere, and one you've opened leaves the other devices' lock screens.
@Observable
@MainActor
final class DeviceNotices {
    /// This device isn't signed in to iCloud, so notices can't go through it.
    private(set) var needsAccount = false

    @ObservationIgnored private weak var store: ChatStore?
    @ObservationIgnored private weak var navigator: Navigator?
    #if os(macOS)
    @ObservationIgnored private var desk: NoticeDesk?
    /// With nobody at the Mac for this long, a conversation left open isn't being read.
    private static let awayAfter: TimeInterval = 2 * 60
    #else
    @ObservationIgnored private var subscribed = false
    @ObservationIgnored private var subscribing = false
    #endif

    func attach(to store: ChatStore, navigator: Navigator) {
        guard CloudNotices.isOn else { return }
        self.store = store
        self.navigator = navigator
        #if os(macOS)
        if desk == nil, let container = CloudNotices.container {
            desk = NoticeDesk(carrier: CloudNoticeCarrier(container: container))
        }
        #endif
        store.onEvent = { [weak self] in self?.hear($0) }
        store.onRefreshed = { [weak self] in self?.reread() }
        // iCloud's own answer, before notifications are looked at.
        Task { await refresh(notificationsAllowed: false) }
    }

    private func hear(_ event: AgentEvent) {
        #if os(macOS)
        desk?.hear(event)
        #endif
        if let conv = Notice.conversation(withNewsIn: event), isLooking(at: conv) { tellSeen(conv) }
    }

    private func reread() {
        guard let store else { return }
        let approvals = store.approvals
        #if os(macOS)
        desk?.reread(approvals)
        #else
        // Answered while this iPhone couldn't hear that a notice was taken back.
        let waiting = Set(approvals.filter(\.isPending).map(\.id))
        Task { await Self.clear { $0.needsAnswer && !waiting.contains($0.about) } }
        #endif
        looked()
    }

    /// A conversation came on screen, or Kip came to the front with one open.
    func looked() {
        guard let conv = navigator?.selectedConversation, isLooking(at: conv) else { return }
        #if os(iOS)
        Task { await Self.clear { $0.conv == conv } }
        #endif
        tellSeen(conv)
    }

    private func tellSeen(_ conv: String) {
        guard let store else { return }
        Task { await store.seen(conv) }
    }

    private func isLooking(at conv: String) -> Bool {
        guard CloudNotices.isOn, navigator?.selectedConversation == conv else { return false }
        #if os(macOS)
        guard NSApplication.shared.isActive, NSApplication.shared.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return false }
        let idle = [CGEventType.mouseMoved, .leftMouseDown, .scrollWheel, .keyDown]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? 0
        return idle < Self.awayAfter
        #else
        return UIApplication.shared.applicationState == .active
        #endif
    }

    /// Checks iCloud, and on iPhone and iPad asks it for notices once notifications are allowed.
    /// A device no longer paired with a Mac stops hearing them.
    func refresh(notificationsAllowed: Bool) async {
        guard CloudNotices.isOn else { return }
        #if os(iOS)
        guard store?.isSetUp == true else {
            UIApplication.shared.unregisterForRemoteNotifications()
            await Self.clear { _ in true }
            return
        }
        #endif
        if let hasAccount = await CloudNotices.hasAccount() { needsAccount = !hasAccount }
        #if os(iOS)
        guard notificationsAllowed, !needsAccount else { return }
        UIApplication.shared.registerForRemoteNotifications()
        guard !subscribed, !subscribing else { return }
        subscribing = true
        defer { subscribing = false }
        do {
            try await CloudNotices.subscribe()
            subscribed = true
        } catch {
            // Tried again the next time Kip comes to the front.
            Self.log.error("Couldn't ask iCloud for notices: \(String(describing: error), privacy: .public)")
        }
        #endif
    }

    #if os(iOS)
    private static let log = Logger(subsystem: "com.toddw.Kip", category: "notices")

    /// Takes notices off this device's lock screen and Notification Center.
    static func clear(where isOver: (Notice) -> Bool) async {
        let center = UNUserNotificationCenter.current()
        let gone = await center.deliveredNotifications().filter {
            CloudNotices.notice(in: $0.request.content.userInfo).map(isOver) ?? false
        }
        guard !gone.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: gone.map(\.request.identifier))
    }
    #endif
}

#if os(iOS)
/// iCloud says a notice was taken back: answered or read on another device. iOS wakes Kip for a
/// moment to take it off this one, unless you closed Kip in the app switcher.
final class PhoneDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        guard let change = CloudNotices.change(in: userInfo), change.gone else { return .noData }
        await DeviceNotices.clear { $0 == change.notice }
        return .newData
    }
}
#endif

/// Settings › Reminders: why this device can't take part, when it can't.
struct NoticesProblem: View {
    @Environment(DeviceNotices.self) private var notices

    var body: some View {
        if notices.needsAccount {
            #if os(macOS)
            Label("Sign in to iCloud on this Mac so Kip can notify your iPhone or iPad when it needs you.", systemImage: "exclamationmark.icloud")
            #else
            Label("Sign in to iCloud on this device, with the same Apple Account as your Mac, to hear when Kip needs you.", systemImage: "exclamationmark.icloud")
            #endif
        }
    }
}

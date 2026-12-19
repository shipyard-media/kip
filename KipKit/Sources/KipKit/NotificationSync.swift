import Foundation
import os

/// This device's pending local notifications for reminders and scheduled tasks, as the sync
/// sees them. The app's is UNUserNotificationCenter; tests use a fake.
public protocol LocalNotificationCenter: Sendable {
    /// The identifiers of every pending notification request.
    func pendingIdentifiers() async -> [String]
    func removePending(identifiers: [String]) async
    /// Adds (or replaces) the notification for the item at that time, under the identifier.
    func add(identifier: String, item: ScheduledItem, at date: Date) async throws
}

/// Keeps this device's pending reminder notifications in step with your Mac's list.
///
/// Syncs run one at a time, and a sync asked for while another runs replaces whatever was
/// waiting, so the last one to run always writes the newest list: an older sync can never add
/// back a reminder that a newer one removed. A list counts as synced only once every write
/// succeeded; after a failure the next sync tries again, even for the same list.
@MainActor
public final class NotificationSync {
    /// The most notifications one device keeps waiting; iOS keeps at most 64 for an app.
    public static let limit = 60
    public static let prefix = "kip.schedule."

    private static let log = Logger(subsystem: "com.toddw.Kip", category: "notifications")

    private let center: any LocalNotificationCenter
    /// The list last written in full.
    private var lastSynced: [String: Date]?
    /// The newest list asked for and not yet written.
    private var waiting: [String: Planned]?
    private var running: Task<Void, Never>?

    struct Planned: Equatable {
        var item: ScheduledItem
        var date: Date
    }

    public init(center: any LocalNotificationCenter) {
        self.center = center
    }

    /// Forgets what was written, so the next sync writes its list again (after notifications
    /// are turned on, say).
    public func invalidate() {
        lastSynced = nil
    }

    /// The notifications a list needs: each upcoming time still ahead, soonest first, up to
    /// the limit.
    static func plan(_ items: [ScheduledItem], now: Date) -> [String: Planned] {
        var wanted: [(String, Planned)] = []
        for item in items where item.isActive {
            for (i, date) in item.upcoming.enumerated() where date > now {
                wanted.append(("\(prefix)\(item.id).\(i)", Planned(item: item, date: date)))
            }
        }
        wanted.sort { $0.1.date < $1.1.date }
        var plan: [String: Planned] = [:]
        for (id, planned) in wanted.prefix(limit) { plan[id] = planned }
        return plan
    }

    /// Asks for this list to be written. Returns once it, or a newer list asked for meanwhile,
    /// has been written.
    public func sync(_ items: [ScheduledItem], now: Date = Date()) async {
        let plan = Self.plan(items, now: now)
        if running == nil, plan.mapValues(\.date) == lastSynced { return }
        waiting = plan
        if running == nil {
            running = Task { await self.drain() }
        }
        await running?.value
    }

    private func drain() async {
        while let plan = waiting {
            waiting = nil
            guard plan.mapValues(\.date) != lastSynced else { continue }
            if await write(plan) {
                lastSynced = plan.mapValues(\.date)
            } else {
                // A failed write may still have changed what's pending (it removes first, and
                // some adds may have worked), so nothing counts as synced any more.
                lastSynced = nil
            }
        }
        running = nil
    }

    /// Writes one list. False when an add failed, so it isn't counted as synced.
    private func write(_ plan: [String: Planned]) async -> Bool {
        let ours = await center.pendingIdentifiers().filter { $0.hasPrefix(Self.prefix) }
        let gone = ours.filter { plan[$0] == nil }
        if !gone.isEmpty { await center.removePending(identifiers: gone) }
        var ok = true
        for (id, planned) in plan.sorted(by: { $0.value.date < $1.value.date }) {
            do {
                try await center.add(identifier: id, item: planned.item, at: planned.date)
            } catch {
                ok = false
                Self.log.error("Couldn't schedule a reminder notification: \(String(describing: error), privacy: .public)")
            }
        }
        return ok
    }
}

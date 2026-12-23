import Foundation

/// A reminder's card as a short voyage: Kip's boat sails toward a flag as the time gets close,
/// and the flag waves when it's time (kip#159).
public enum ReminderSail {
    /// How long before the time the card starts to count down.
    public static let lastStretch: TimeInterval = 60 * 60

    public enum Phase: Hashable, Sendable {
        /// More than an hour away: the day and time say it.
        case waiting
        /// In the last hour, counting down to this time.
        case sailing(until: Date)
        /// It went off, and waits for Done or ten more minutes.
        case rung
        /// Done, cancelled, or a task Kip has carried out.
        case over
    }

    public static func phase(of item: ScheduledItem, now: Date = .now) -> Phase {
        if item.rang != nil { return .rung }
        guard item.isActive, let next = item.next else { return .over }
        // Its time has come and the news of it hasn't yet, a moment at most.
        return next.timeIntervalSince(now) <= lastStretch ? .sailing(until: next) : .waiting
    }

    /// How far the boat has got, from 0 (just set, or an hour before) to 1 (at the flag).
    public static func progress(of item: ScheduledItem, now: Date = .now) -> Double {
        switch phase(of: item, now: now) {
        case .waiting: return 0
        case .rung, .over: return 1
        case .sailing(let end):
            // One set less than an hour ahead starts from when it was set.
            let hourBefore = end.addingTimeInterval(-lastStretch)
            let start = max(item.lastSet ?? hourBefore, hourBefore)
            let whole = end.timeIntervalSince(start)
            guard whole > 0 else { return 1 }
            return min(1, max(0, now.timeIntervalSince(start) / whole))
        }
    }
}

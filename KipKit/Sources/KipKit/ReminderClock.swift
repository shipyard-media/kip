import Foundation

/// What a reminder's card says about the time: nothing until the last hour, then a countdown
/// (kip#159).
public enum ReminderClock {
    /// How long before the time the card starts to count down.
    public static let lastStretch: TimeInterval = 60 * 60

    public enum Phase: Hashable, Sendable {
        /// More than an hour away: the day and time say it.
        case waiting
        /// In the last hour, counting down to this time.
        case counting(until: Date)
        /// It went off, and waits for Done or ten more minutes.
        case rung
        /// Done, cancelled, or a task Kip has carried out.
        case over
    }

    public static func phase(of item: ScheduledItem, now: Date = .now) -> Phase {
        if item.rang != nil { return .rung }
        guard item.isActive, let next = item.next else { return .over }
        // Its time has come and the news of it hasn't yet, a moment at most.
        return next.timeIntervalSince(now) <= lastStretch ? .counting(until: next) : .waiting
    }
}

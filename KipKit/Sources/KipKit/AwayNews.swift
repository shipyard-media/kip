import Foundation
import Observation

/// What came back while you were away, for one card at the top (kip#160): what needs you first,
/// then what couldn't finish, what's finished, and the reminders that went off.
public struct AwayNews: Equatable, Sendable {
    public struct Row: Identifiable, Hashable, Sendable {
        public enum Kind: Int, Hashable, Sendable {
            case needsYou, unfinished, finished, reminder
        }

        public var id: String
        public var kind: Kind
        /// Where a tap goes.
        public var conv: String
        /// The conversation's name, or what the reminder says.
        public var title: String
        /// What needs you, in Kip's words ("Send an email"). nil for the others: their kind says it.
        public var ask: String?
        public var date: Date?
    }

    /// Away for less than this, and there's no card.
    public static let longEnough: TimeInterval = 2 * 60 * 60
    /// Rows shown before "2 more".
    public static let shown = 5

    /// When you last looked.
    public var since: Date
    public var rows: [Row]

    /// nil when nothing came back. `open` is the conversation you're looking at, which is no news.
    public init?(since: Date, conversations: [ConversationSummary], approvals: [Approval] = [],
                 scheduled: [ScheduledItem] = [], working: Set<String> = [], open: String? = nil,
                 title: (String) -> String) {
        var rows: [Row] = []
        var told = Set<String>()
        for approval in approvals where approval.isPending {
            // One row for each conversation: opening it shows everything it asks.
            guard let conv = approval.conv, conv != open, told.insert(conv).inserted else { continue }
            rows.append(Row(id: conv, kind: .needsYou, conv: conv, title: title(conv),
                            ask: approval.title, date: approval.created))
        }
        for conversation in conversations {
            guard let updated = conversation.updated, updated > since, conversation.id != open,
                  conversation.activeRun == nil, !working.contains(conversation.id),
                  // One you stopped yourself, on another device, is no news.
                  conversation.lastState != "cancelled",
                  told.insert(conversation.id).inserted else { continue }
            rows.append(Row(id: conversation.id, kind: conversation.lastState == "error" ? .unfinished : .finished,
                            conv: conversation.id, title: title(conversation.id), date: updated))
        }
        for item in scheduled where item.kind == .reminder && item.checked == nil {
            guard let fired = item.lastFired, fired > since, item.conv != open else { continue }
            rows.append(Row(id: item.id, kind: .reminder, conv: item.conv, title: item.text, date: fired))
        }
        guard !rows.isEmpty else { return nil }
        self.since = since
        self.rows = rows.sorted { a, b in
            if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
            let (first, second) = (a.date ?? .distantPast, b.date ?? .distantPast)
            return first == second ? a.id < b.id : first > second
        }
    }

    /// The rows to show, and how many are left for "more". One left over is shown instead.
    public func page(all: Bool) -> (rows: [Row], more: Int) {
        guard !all, rows.count > Self.shown + 1 else { return (rows, 0) }
        return (Array(rows.prefix(Self.shown)), rows.count - Self.shown)
    }

    /// "3 things since 3:40 PM".
    public func heading(now: Date = .now, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let count = rows.count == 1 ? String(localized: "1 thing") : String(localized: "\(rows.count) things")
        return String(localized: "\(count) since \(Self.moment(since, now: now, calendar: calendar, locale: locale))")
    }

    static func moment(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        var time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale)
        time.timeZone = calendar.timeZone
        if calendar.isDate(date, inSameDayAs: now) { return date.formatted(time) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return String(localized: "yesterday at \(date.formatted(time))")
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        var day = Date.FormatStyle(locale: locale)
        day.timeZone = calendar.timeZone
        return date.formatted(days < 7 ? day.weekday(.wide) : day.month(.wide).day())
    }
}

/// Knows when you last looked at Kip, and so when a card with what came back is due. The card
/// goes once you've opened something or closed it, and the same things don't come back.
@MainActor
@Observable
public final class AwayWatch {
    /// The card is due, for everything since then. nil: no card.
    public private(set) var since: Date?

    /// The conversation that was open when you came back, which you saw at once.
    public private(set) var open: String?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var checking = false
    /// Tells the Mac you've looked, for your other devices.
    @ObservationIgnored public var onLooked: (() -> Void)?
    @ObservationIgnored private var told: Date?
    private static let tellEvery: TimeInterval = 10 * 60
    private static let key = "lastLooked"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The app's. In demo mode, `KIP_DEMO_AWAY=1` shows the card and keeps nothing.
    public static func live(environment: [String: String] = ProcessInfo.processInfo.environment) -> AwayWatch {
        guard environment["KIP_DEMO"] == "1" else { return AwayWatch() }
        let watch = AwayWatch(defaults: UserDefaults(suiteName: "com.toddw.Kip.demo") ?? .standard)
        watch.lastLooked = Date()
        if environment["KIP_DEMO_AWAY"] == "1" { watch.since = Date().addingTimeInterval(-6 * 60 * 60) }
        return watch
    }

    private var lastLooked: Date? {
        get { defaults.object(forKey: Self.key) as? Date }
        set { defaults.set(newValue, forKey: Self.key) }
    }

    /// Kip comes to the front. `elsewhere` asks the Mac when you last looked on another device,
    /// so what you read on your phone isn't news on your Mac.
    public func returned(at now: Date = .now, open: String? = nil, elsewhere: () async -> Date? = { nil }) async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        // The first time ever, everything would be news.
        guard let mine = lastLooked else {
            lastLooked = now
            return
        }
        let last = max(mine, min(await elsewhere() ?? .distantPast, now))
        // A card you haven't dealt with yet stays, unless you've looked on another device since.
        if let since, last <= since { return }
        self.open = open
        since = now.timeIntervalSince(last) >= AwayNews.longEnough ? last : nil
    }

    /// Kip goes to the back, or quits.
    public func left(at now: Date = .now) {
        // While the card waits, what it says is still news.
        if since == nil { looked(at: now) }
    }

    /// You opened something, or closed the card.
    public func seen(at now: Date = .now) {
        let waited = since != nil
        since = nil
        looked(at: now, tellNow: waited)
    }

    private func looked(at now: Date, tellNow: Bool = false) {
        lastLooked = now
        guard tellNow || told.map({ now.timeIntervalSince($0) >= Self.tellEvery }) ?? true else { return }
        told = now
        onLooked?()
    }
}

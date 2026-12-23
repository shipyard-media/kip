import Foundation

/// A reminder or a scheduled task, from `GET /v1/schedule` and `schedule` events: `{id, conv,
/// kind, text, state, when?, repeats?, next?, upcoming, time_zone}`. Your Mac keeps them and
/// fires them itself, so they go off whether or not Kip is open; `upcoming` lets each device
/// put a notification on its own clock too.
public struct ScheduledItem: Decodable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Decodable, Sendable {
        /// Kip reminds you with its words.
        case reminder
        /// Kip does something then: `text` is the request it works on.
        case task
    }

    public enum State: String, Sendable {
        case active, done, cancelled
    }

    public var id: String
    public var conv: String
    public var kind: Kind
    /// What to remind you of, or the request to carry out.
    public var text: String
    public var state: State
    /// When it goes off next, in plain words from your Mac: "Today at 1:40 PM".
    public var when: String?
    /// How it repeats, in plain words: "Every weekday at 8:30 AM". nil: once.
    public var repeats: String?
    public var next: Date?
    /// Its next few times, the next one first (one for a one-time one).
    public var upcoming: [Date]
    /// When it was set.
    public var created: Date?
    /// When it last went off.
    public var lastFired: Date?
    /// It went off then, and nobody has said Done or asked for ten more minutes yet.
    public var rang: Date?
    /// When you said Done.
    public var checked: Date?

    /// When its current wait began: when it was set, or when it last went off.
    var lastSet: Date? { [created, lastFired].compactMap { $0 }.max() }

    public var isActive: Bool { state == .active }
    public var isRepeating: Bool { repeats != nil }

    /// One line for when: how it repeats, else when it goes off.
    public var schedule: String {
        repeats ?? when ?? ""
    }

    public init(id: String, conv: String, kind: Kind, text: String, state: State = .active,
                when: String? = nil, repeats: String? = nil, next: Date? = nil, upcoming: [Date] = [],
                created: Date? = nil, lastFired: Date? = nil, rang: Date? = nil, checked: Date? = nil) {
        self.created = created
        self.lastFired = lastFired
        self.rang = rang
        self.checked = checked
        self.id = id
        self.conv = conv
        self.kind = kind
        self.text = text
        self.state = state
        self.when = when
        self.repeats = repeats
        self.next = next
        self.upcoming = upcoming
    }

    enum CodingKeys: String, CodingKey {
        case id, conv, kind, text, state, when, repeats, next, upcoming, created, rang, checked
        case lastFired = "last_fired"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        conv = try c.decode(String.self, forKey: .conv)
        kind = try c.decode(Kind.self, forKey: .kind)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        // A state this Kip doesn't know means it's no longer waiting.
        state = State(rawValue: try c.decodeIfPresent(String.self, forKey: .state) ?? "active") ?? .done
        when = try c.decodeIfPresent(String.self, forKey: .when)
        repeats = try c.decodeIfPresent(String.self, forKey: .repeats)
        next = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .next))
        created = Timestamp.date(try? c.decodeIfPresent(String.self, forKey: .created))
        lastFired = Timestamp.date(try? c.decodeIfPresent(String.self, forKey: .lastFired))
        rang = Timestamp.date(try? c.decodeIfPresent(String.self, forKey: .rang))
        checked = Timestamp.date(try? c.decodeIfPresent(String.self, forKey: .checked))
        upcoming = (try c.decodeIfPresent([String].self, forKey: .upcoming) ?? []).compactMap { Timestamp.date($0) }
    }
}

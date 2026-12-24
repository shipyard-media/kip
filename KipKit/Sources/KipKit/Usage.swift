import Foundation

/// Today's model use on your Mac and the daily limit (`GET /v1/usage`).
///
/// Every message to a model on the internet uses tokens, and tokens cost money. Kip on your
/// Mac stops for the day when it reaches the daily limit, so a long task can't run up a bill
/// you didn't expect. You can change the limit in Settings, or raise it for today when Kip
/// reaches it.
public struct UsageSummary: Decodable, Hashable, Sendable {
    /// False when your Mac doesn't count model use (only models on the Mac itself, say).
    public var available: Bool
    /// Tokens used today.
    public var used: Int
    /// Today's limit, raise included. nil: no limit.
    public var limit: Int?
    /// The limit for every day.
    public var dailyLimit: Int?
    /// The limit Kip came with, before anyone changed it.
    public var standardLimit: Int?
    /// Tokens added for today only.
    public var raisedToday: Int
    /// When today's count starts again.
    public var resetsAt: Date?
    public var minTokens: Int
    public var maxTokens: Int
    /// About what today's use cost, from the models' published prices. nil when no model
    /// used today has a known price.
    public var costUSD: Double?
    /// False when some of today's use was with a model whose price isn't known, so the cost is
    /// at least `costUSD`.
    public var costComplete: Bool
    /// About what a million tokens costs, for showing a limit in dollars.
    public var usdPerMillionTokens: Double?
    public var models: [UsageModel]
    /// How much one request may use before Kip asks. nil from a Mac too old to have it.
    public var requestLimit: RequestLimit?

    enum CodingKeys: String, CodingKey {
        case available, used, limit, models
        case requestLimit = "request_limit"
        case dailyLimit = "daily_limit"
        case standardLimit = "standard_limit"
        case raisedToday = "raised_today"
        case resetsAt = "resets_at"
        case minTokens = "min_tokens"
        case maxTokens = "max_tokens"
        case costUSD = "cost_usd"
        case costComplete = "cost_complete"
        case usdPerMillionTokens = "usd_per_million_tokens"
    }

    public init(available: Bool = true, used: Int = 0, limit: Int? = nil, dailyLimit: Int? = nil,
                standardLimit: Int? = nil, raisedToday: Int = 0, resetsAt: Date? = nil,
                minTokens: Int = 10_000, maxTokens: Int = 1_000_000_000, costUSD: Double? = nil,
                costComplete: Bool = true, usdPerMillionTokens: Double? = nil, models: [UsageModel] = [],
                requestLimit: RequestLimit? = nil) {
        self.available = available
        self.used = used
        self.limit = limit
        self.dailyLimit = dailyLimit
        self.standardLimit = standardLimit
        self.raisedToday = raisedToday
        self.resetsAt = resetsAt
        self.minTokens = minTokens
        self.maxTokens = maxTokens
        self.costUSD = costUSD
        self.costComplete = costComplete
        self.usdPerMillionTokens = usdPerMillionTokens
        self.models = models
        self.requestLimit = requestLimit
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? false
        used = try c.decodeIfPresent(Int.self, forKey: .used) ?? 0
        limit = try c.decodeIfPresent(Int.self, forKey: .limit)
        dailyLimit = try c.decodeIfPresent(Int.self, forKey: .dailyLimit)
        standardLimit = try c.decodeIfPresent(Int.self, forKey: .standardLimit)
        raisedToday = try c.decodeIfPresent(Int.self, forKey: .raisedToday) ?? 0
        resetsAt = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .resetsAt))
        minTokens = try c.decodeIfPresent(Int.self, forKey: .minTokens) ?? 10_000
        maxTokens = try c.decodeIfPresent(Int.self, forKey: .maxTokens) ?? 1_000_000_000
        costUSD = try c.decodeIfPresent(Double.self, forKey: .costUSD)
        costComplete = try c.decodeIfPresent(Bool.self, forKey: .costComplete) ?? true
        usdPerMillionTokens = try c.decodeIfPresent(Double.self, forKey: .usdPerMillionTokens)
        models = (try? c.decodeIfPresent([Lenient<UsageModel>].self, forKey: .models))?.compactMap(\.value) ?? []
        requestLimit = try? c.decodeIfPresent(RequestLimit.self, forKey: .requestLimit)
    }

    /// How much of today's limit is used, 0 to 1. Zero with no limit.
    public var fraction: Double {
        guard let limit, limit > 0 else { return 0 }
        return min(1, Double(used) / Double(limit))
    }

    public var isAtLimit: Bool {
        guard let limit else { return false }
        return used >= limit
    }

    /// About what `tokens` would cost, when a price is known.
    public func dollars(for tokens: Int) -> Double? {
        usdPerMillionTokens.map { Double(tokens) / 1_000_000 * $0 }
    }

    /// The limits Kip offers, smallest first: a few round amounts, the standard limit and
    /// whatever is set now.
    public var choices: [Int] {
        var all = Set(Self.presets)
        if let standardLimit { all.insert(standardLimit) }
        if let dailyLimit { all.insert(dailyLimit) }
        return all.filter { $0 >= minTokens && $0 <= maxTokens }.sorted()
    }

    /// What Raise for Today adds: one more day's limit, so you get as much again.
    public var raiseAmount: Int {
        let amount = dailyLimit ?? limit ?? 1_000_000
        return Swift.min(Swift.max(amount, minTokens), maxTokens)
    }

    public static let presets = [250_000, 500_000, 1_000_000, 2_000_000, 5_000_000, 10_000_000, 25_000_000, 50_000_000]
}

/// One model's share of today.
public struct UsageModel: Decodable, Hashable, Sendable, Identifiable {
    public var model: String
    /// As people know it: "Claude Haiku 5.5".
    public var name: String
    public var tokens: Int
    public var costUSD: Double?

    public var id: String { model }

    enum CodingKeys: String, CodingKey {
        case model, name, tokens
        case costUSD = "cost_usd"
    }

    public init(model: String, name: String, tokens: Int, costUSD: Double? = nil) {
        self.model = model
        self.name = name
        self.tokens = tokens
        self.costUSD = costUSD
    }
}

/// A request stopped because today's limit was reached (`limit` on a run).
public struct UsageLimitHit: Decodable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        /// The token limit, which you can change in Kip.
        case tokens
        /// A spending limit set on your Mac outside Kip.
        case dollars
    }

    public var kind: Kind
    public var limit: Double?
    public var used: Double?
    public var resetsAt: Date?

    enum CodingKeys: String, CodingKey {
        case kind, limit, used
        case resetsAt = "resets_at"
    }

    public init(kind: Kind = .tokens, limit: Double? = nil, used: Double? = nil, resetsAt: Date? = nil) {
        self.kind = kind
        self.limit = limit
        self.used = used
        self.resetsAt = resetsAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)).flatMap(Kind.init(rawValue:)) ?? .tokens
        limit = try? c.decodeIfPresent(Double.self, forKey: .limit)
        used = try? c.decodeIfPresent(Double.self, forKey: .used)
        resetsAt = Timestamp.date(try? c.decodeIfPresent(String.self, forKey: .resetsAt))
    }
}

/// Token counts and costs in words people read at a glance.
public enum UsageWords {
    /// "2M", "250K", "1.5M".
    public static func tokens(_ count: Int) -> String {
        count.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }

    /// "$0.28", "less than $0.01".
    public static func dollars(_ usd: Double) -> String {
        if usd > 0 && usd < 0.01 {
            return String(localized: "less than \(0.01.formatted(.currency(code: "USD")))")
        }
        return usd.formatted(.currency(code: "USD"))
    }

    /// When the count starts again, in your own time: "4:00 PM", or "tomorrow at 4:00 PM".
    public static func reset(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return String(localized: "tomorrow at \(time)")
        }
        return date.formatted(.dateTime.weekday(.wide).hour().minute())
    }
}

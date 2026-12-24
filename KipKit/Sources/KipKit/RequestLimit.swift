import Foundation

/// How much one request may use before Kip asks (`request_limit` in `GET /v1/usage`, kip#219).
/// It covers models that charge by use, never a plan.
public struct RequestLimit: Decodable, Hashable, Sendable {
    /// In dollars. nil: no limit.
    public var usd: Double?
    /// The amount Kip comes with.
    public var standard: Double
    public var min: Double
    public var max: Double

    enum CodingKeys: String, CodingKey {
        case usd
        case standard = "standard_usd"
        case min = "min_usd"
        case max = "max_usd"
    }

    public init(usd: Double? = 5, standard: Double = 5, min: Double = 0.5, max: Double = 1_000) {
        self.usd = usd
        self.standard = standard
        self.min = min
        self.max = max
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        usd = try c.decodeIfPresent(Double.self, forKey: .usd)
        standard = try c.decodeIfPresent(Double.self, forKey: .standard) ?? 5
        min = try c.decodeIfPresent(Double.self, forKey: .min) ?? 0.5
        max = try c.decodeIfPresent(Double.self, forKey: .max) ?? 1_000
    }

    /// The amounts Settings offers, smallest first, with whatever is set now.
    public var choices: [Double] {
        var all: Set<Double> = [1, 2, 5, 10, 20, 50, 100, standard]
        if let usd { all.insert(usd) }
        return all.filter { $0 >= min && $0 <= max }.sorted()
    }
}

/// A request held near its amount, waiting for you (`spend` on a question). The run stays where
/// it is, and goes on from there once you answer.
public struct SpendAsk: Decodable, Hashable, Sendable {
    /// Dollars used so far, and the amount this request may use.
    public var used: Double
    public var limit: Double
    /// What Add adds: the amount set in Settings.
    public var add: Double
    /// Some of it went to a model whose price isn't known, so the amount is rougher.
    public var guessed: Bool
    public var min: Double
    public var max: Double

    enum CodingKeys: String, CodingKey {
        case used = "used_usd"
        case limit = "limit_usd"
        case add = "add_usd"
        case guessed
        case min = "min_usd"
        case max = "max_usd"
    }

    public init(used: Double, limit: Double, add: Double, guessed: Bool = false, min: Double = 0.5, max: Double = 1_000) {
        self.used = used
        self.limit = limit
        self.add = add
        self.guessed = guessed
        self.min = min
        self.max = max
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        used = try c.decode(Double.self, forKey: .used)
        limit = try c.decode(Double.self, forKey: .limit)
        add = try c.decode(Double.self, forKey: .add)
        guessed = try c.decodeIfPresent(Bool.self, forKey: .guessed) ?? false
        min = try c.decodeIfPresent(Double.self, forKey: .min) ?? 0.5
        max = try c.decodeIfPresent(Double.self, forKey: .max) ?? 1_000
    }

    public enum Answer: Hashable, Sendable {
        case add, removeLimit, total(Double), finish
    }

    /// The answer as your Mac reads it, the same in every language. It stays in the chat.
    public func words(for answer: Answer) -> String {
        switch answer {
        case .add: "Add \(Self.plain(add))"
        case .removeLimit: "Remove Limit"
        case .total(let usd): Self.plain(usd)
        case .finish: "Finish Now"
        }
    }

    /// Whether a total you typed is more than what's used and one your Mac takes.
    public func allows(total: Double) -> Bool {
        total > used && total >= min && total <= max
    }

    /// "$5", "$12.50", whatever your region writes.
    private static func plain(_ usd: Double) -> String {
        let cents = Int((usd * 100).rounded())
        let rest = cents % 100
        return rest == 0 ? "$\(cents / 100)" : "$\(cents / 100)." + (rest < 10 ? "0\(rest)" : "\(rest)")
    }
}

extension UsageWords {
    /// "$5", or "$4.60" when there are cents.
    public static func amount(_ usd: Double) -> String {
        let whole = usd.rounded() == usd
        return usd.formatted(.currency(code: "USD").precision(.fractionLength(whole ? 0 : 2)))
    }
}

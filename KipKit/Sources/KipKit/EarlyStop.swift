import Foundation

/// A request that ended before its work was done, and why (`early_stop` on a run). Kip still
/// answered with what it found by then; a card under that answer says what happened and offers
/// the way on that helps (kip#219).
public struct EarlyStop: Decodable, Hashable, Sendable {
    public enum Why: String, Sendable {
        /// Today's usage limit was reached.
        case usage
        /// This one request reached its amount, and nobody said to go on.
        case spend
        /// No room was left in the model's memory.
        case memory
        /// The same steps kept bringing the same results.
        case repeating
        /// Anything else, a reason this Kip doesn't know yet included.
        case other
    }

    public var why: Why

    enum CodingKeys: String, CodingKey { case why }

    public init(why: Why) { self.why = why }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        why = (try? c.decodeIfPresent(String.self, forKey: .why)).flatMap(Why.init(rawValue:)) ?? .other
    }
}

/// The words on that card, and what its button sends or starts.
public enum EarlyStopWords {
    public static func title(_ why: EarlyStop.Why) -> String {
        switch why {
        case .usage: String(localized: "Kip reached today\u{2019}s limit")
        case .spend: String(localized: "This request reached its limit")
        case .memory: String(localized: "Kip ran out of room")
        case .repeating: String(localized: "Kip got stuck")
        case .other: String(localized: "Kip stopped early")
        }
    }

    /// `isOwner`: only the Mac's owner can set the daily limit.
    public static func detail(_ why: EarlyStop.Why, isOwner: Bool) -> String {
        switch why {
        case .usage:
            isOwner
                ? String(localized: "It stopped before finishing. Raise the limit to carry on today.")
                : String(localized: "It stopped before finishing. Whoever set Kip up on the Mac can raise the limit.")
        case .spend:
            isOwner
                ? String(localized: "It used the amount you set for one request, so Kip finished with what it had.")
                : String(localized: "It used the amount set for one request, so Kip finished with what it had.")
        case .memory:
            String(localized: "This got too long for the model to keep in mind. A new chat has room, and can start from what\u{2019}s here.")
        case .repeating:
            String(localized: "It kept trying the same thing and getting the same result, so it stopped.")
        case .other:
            String(localized: "It stopped before finishing. It can carry on from here.")
        }
    }

    /// What Keep Going sends.
    public static var carryOn: String { String(localized: "Carry on from where you stopped.") }

    /// What Try Another Way sends.
    public static var anotherWay: String {
        String(localized: "That got stuck. Try a different way.")
    }

    /// Words to start a new chat with, so it can go on from this one: what was asked, and the
    /// answer so far. You can change them before you send.
    public static func newChat(asked: String, answer: String?) -> String {
        var parts = [String(localized: "Carry on with this from another chat."),
                     String(localized: "What I asked:") + "\n" + clip(asked, to: 2_000)]
        if let answer, !answer.isEmpty {
            parts.append(String(localized: "What you found so far:") + "\n" + clip(answer, to: 6_000))
        }
        return parts.joined(separator: "\n\n")
    }

    private static func clip(_ text: String, to count: Int) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count <= count ? t : String(t.prefix(count)) + "\u{2026}"
    }
}

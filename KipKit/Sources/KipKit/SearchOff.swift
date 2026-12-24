import Foundation

/// The line under a reply that needed the web while search was off (kip#225), in place of
/// directions in the reply itself.
public struct SearchOff: Hashable, Sendable {
    public var words: String
    /// Settings on this Mac can put it right, so there's a button that opens the place.
    public var canTurnOn: Bool

    /// The line for a reply, or nil when there's nothing to say: Kip didn't try to search, some
    /// search worked, or search works by now. `state` is what your Mac says about search.
    public static func line(for reply: String, steps: [WorkStep], state: WebSearchChoice.State?, isOwner: Bool, isMac: Bool) -> SearchOff? {
        let searches = steps.filter { $0.tool == "web.search" && $0.finished }
        guard !searches.isEmpty, searches.allSatisfy({ $0.ok == false }) else { return nil }
        let hasPrices = reply.range(of: #"[$\x{20AC}\x{A3}\x{A5}]\s?\d|\d\s?\x{20AC}"#, options: .regularExpression) != nil
        let first = hasPrices ? String(localized: "These prices are estimates.")
            : String(localized: "Kip couldn\u{2019}t check this online.")
        switch state {
        case .noKey, .keyRefused:
            // A key is saved on the Mac only, by the person whose Mac it is.
            let words = isOwner && !isMac
                ? String(localized: "Web search is off. You can turn it on in Kip on your Mac.")
                : String(localized: "Web search is off.")
            return SearchOff(words: first + " " + words, canTurnOn: isOwner && isMac)
        case .blocked:
            return SearchOff(words: first + " " + String(localized: "Web search is off."), canTurnOn: false)
        case .unavailable:
            return SearchOff(words: first + " " + String(localized: "Web search isn\u{2019}t working right now."), canTurnOn: false)
        case .on, nil:
            // It works by now, or your Mac doesn't say.
            return nil
        }
    }
}

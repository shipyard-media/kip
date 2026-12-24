import Foundation

/// How a Mac's plans and keys stand together, and the sentences that say so (kip#202). One person
/// needs only a plan, and reads nothing about other people. In a family everyone signs in to a plan
/// of their own or uses the key (kip#137), because a plan's rules allow only the person who signed
/// in to it. No sentence here may say that a plan's maker allows using it inside Kip.
public struct PlansAndKeys: Equatable, Sendable {
    /// The plans signed in to, in the order Settings lists them.
    public var plans: [ModelPlan]
    /// The plan behind the Default Model, when a plan is.
    public var defaultPlan: ModelPlan?
    /// The model services with a key saved. Search services don't count.
    public var savedKeys: [ModelKey]
    /// Whether the chosen web search service has a working key.
    public var canSearch: Bool
    /// Whether anyone but the Mac's owner has a space here.
    public var hasFamily: Bool

    public init(
        plans: [ModelPlan] = [],
        defaultPlan: ModelPlan? = nil,
        savedKeys: [ModelKey] = [],
        canSearch: Bool = false,
        hasFamily: Bool = false
    ) {
        self.plans = plans
        self.defaultPlan = defaultPlan
        self.savedKeys = savedKeys
        self.canSearch = canSearch
        self.hasFamily = hasFamily
    }

    /// What the page says about: the plan Kip answers with, else the first one signed in to.
    private var plan: ModelPlan? {
        guard let defaultPlan, plans.contains(defaultPlan) else { return plans.first }
        return defaultPlan
    }

    // MARK: Settings › Models

    /// Before there is a plan, at first launch and in Settings.
    public static var beforeAPlan: String {
        String(localized: "Kip answers with your plan, up to the plan\u{2019}s own limits.")
    }

    /// Under Your Plans.
    public var plansNote: String {
        guard let plan else { return Self.beforeAPlan }
        let mine = aboutMyPlans(plan)
        return hasFamily ? mine + " " + whyFamilyHasTheirOwn(plan) : mine
    }

    private func aboutMyPlans(_ plan: ModelPlan) -> String {
        if plans.count > 1 {
            return String(localized: "Kip picks the plan that suits the job, and uses the other one when a plan reaches its limit.")
        }
        if plan.searchesTheWeb {
            return String(localized: "Your \(plan.name) plan is all you need.")
        }
        let enough = String(localized: "Your \(plan.name) plan is enough to chat.")
        switch (canSearch, plan.seesPhotos) {
        case (true, true):
            return enough
        case (true, false):
            return enough + " " + String(localized: "It doesn\u{2019}t cover photos you send.")
        case (false, true):
            return enough + " " + String(localized: "It doesn\u{2019}t cover web search. You can add a search key in Connections.")
        case (false, false):
            return enough + " " + String(localized: "It doesn\u{2019}t cover web search or photos you send. For web search, you can add a search key in Connections.")
        }
    }

    private func whyFamilyHasTheirOwn(_ plan: ModelPlan) -> String {
        let hasKey = !savedKeys.isEmpty
        if plans.count > 1 {
            return hasKey
                ? String(localized: "Their rules don\u{2019}t let anyone else use them, so your family signs in to plans of their own, or uses the key below.")
                : String(localized: "Their rules don\u{2019}t let anyone else use them, so your family signs in to plans of their own.")
        }
        if plan.isGoogle {
            return hasKey
                ? String(localized: "Google\u{2019}s rules don\u{2019}t let anyone else use your sign-in, so your family uses their own, or the key below.")
                : String(localized: "Google\u{2019}s rules don\u{2019}t let anyone else use your sign-in, so your family uses their own.")
        }
        return hasKey
            ? String(localized: "\(plan.name)\u{2019}s rules don\u{2019}t let anyone else use it, so your family signs in to plans of their own, or uses the key below.")
            : String(localized: "\(plan.name)\u{2019}s rules don\u{2019}t let anyone else use it, so your family signs in to plans of their own.")
    }

    /// At the right of the closed API Keys row, or nil for nothing.
    public var keysStatus: String? {
        if !savedKeys.isEmpty { return String(localized: "\(savedKeys.count) saved") }
        guard let plan else { return nil }
        return plan.searchesTheWeb && !hasFamily ? String(localized: "Not needed") : String(localized: "Optional")
    }

    /// Under the API Keys row. `onThisMac` is false on an iPhone or iPad.
    public func keysNote(onThisMac: Bool) -> String {
        guard let first = savedKeys.first else {
            return hasFamily
                ? String(localized: "A key is for models your plan doesn\u{2019}t have, or for family without a plan.")
                : String(localized: "You only need a key to use models your plan doesn\u{2019}t have.")
        }
        // With a plan, Kip also uses the key while the plan is at its limit.
        let service = savedKeys.count == 1 ? first.title : nil
        let pay: String
        switch (hasFamily, plan != nil) {
        case (true, true):
            pay = service.map { String(localized: "You pay \($0) for what your family uses, and for what you use when you pick one of its models or your plan is at its limit.") }
                ?? String(localized: "You pay each service for what your family uses, and for what you use when you pick one of its models or your plan is at its limit.")
        case (true, false):
            pay = service.map { String(localized: "You pay \($0) for what you and your family use.") }
                ?? String(localized: "You pay each service for what you and your family use.")
        case (false, true):
            pay = service.map { String(localized: "You pay \($0) for what you use when you pick one of its models or your plan is at its limit.") }
                ?? String(localized: "You pay each service for what you use when you pick one of its models or your plan is at its limit.")
        case (false, false):
            pay = service.map { String(localized: "You pay \($0) for what you use.") }
                ?? String(localized: "You pay each service for what you use.")
        }
        guard onThisMac else { return pay }
        return pay + " " + String(localized: "Keys stay on this Mac.")
    }

    // MARK: Settings › Family

    /// Under the list of people.
    public var familyNote: String {
        let apart = String(localized: "Everyone gets their own conversations, memory, files and reminders on this Mac. Nobody sees anyone else\u{2019}s conversations. Each person can sign in to a plan of their own.")
        let key = savedKeys.isEmpty
            ? String(localized: "Anyone without one needs an API key, which you pay for.")
            : String(localized: "Anyone without one uses your API key, which you pay for.")
        return apart + " " + key
    }

    /// Under "Sam's Kip Answers With".
    public static func paysFor(name: String, service: String) -> String {
        String(localized: "\(name) uses your \(service) key, which you pay for, unless they sign in to a plan of their own.")
    }
}

extension ModelPlan {
    /// Google's rules are about the sign-in, so Kip never says that plan is only for one person.
    var isGoogle: Bool { id == "agy" }

    /// Whether Kip can look things up on the web as part of the plan, with no search key.
    var searchesTheWeb: Bool { id == "claude" }

    /// Whether photos sent to Kip reach the plan's models.
    var seesPhotos: Bool { id == "claude" || id == "agy" }
}

import Foundation

/// How a Mac's plans and keys stand together, and the sentences that say so (kip#202). One person
/// needs only a plan. A family needs a key, because a plan's rules allow only the person who
/// signed in to it. No sentence here may say that a plan's maker allows using it inside Kip.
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
        if hasFamily, !savedKeys.isEmpty {
            if plans.count > 1 {
                return String(localized: "You keep using your plans. Their rules don\u{2019}t let anyone else use them, so your family uses the key below.")
            }
            if plan.isGoogle {
                return String(localized: "You keep using your Google AI sign-in. Google\u{2019}s rules don\u{2019}t let anyone else use it, so your family uses the key below.")
            }
            return String(localized: "You keep using your plan. Its rules don\u{2019}t let anyone else use it, so your family uses the key below.")
        }
        if plan.searchesTheWeb {
            return String(localized: "Your \(plan.name) plan is all you need when it\u{2019}s just you.")
        }
        let enough = String(localized: "Your \(plan.name) plan is enough to chat when it\u{2019}s just you.")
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

    /// At the right of the closed API Keys row, or nil for nothing.
    public var keysStatus: String? {
        if !savedKeys.isEmpty { return String(localized: "\(savedKeys.count) saved") }
        // Family with no key can't chat, so a key isn't optional then.
        guard let plan, !hasFamily else { return nil }
        return plan.searchesTheWeb ? String(localized: "Not needed") : String(localized: "Optional")
    }

    /// Under the API Keys row. `onThisMac` is false on an iPhone or iPad.
    public func keysNote(onThisMac: Bool) -> String {
        guard let first = savedKeys.first else {
            return String(localized: "You only need a key here to add family, or to use models your plan doesn\u{2019}t have.")
        }
        let pay: String
        switch (savedKeys.count == 1, hasFamily) {
        case (true, true):
            pay = String(localized: "You pay \(first.title) for what your family uses, and for what you use if you pick one of its models.")
        case (true, false):
            pay = String(localized: "You pay \(first.title) for what you use if you pick one of its models.")
        case (false, true):
            pay = String(localized: "You pay each service for what your family uses, and for what you use if you pick one of its models.")
        case (false, false):
            pay = String(localized: "You pay each service for what you use if you pick one of its models.")
        }
        guard onThisMac else { return pay }
        return pay + " " + String(localized: "Keys stay on this Mac.")
    }

    // MARK: Settings › Family

    /// The two paragraphs of "Your Family Needs an API Key".
    public var familyNeedsAKey: String {
        let pay = String(localized: "With a key, you pay the service for what your family uses.")
        guard let why = onlyForYou else { return pay }
        return why + "\n\n" + pay + " " + String(localized: "You keep using your plan.")
    }

    private var onlyForYou: String? {
        guard let plan = plans.first else { return nil }
        if plans.count > 1 {
            return String(localized: "Your plans are only for you. Their rules don\u{2019}t let anyone else use them.")
        }
        if plan.isGoogle {
            return String(localized: "Your Google AI sign-in is only for you. Google\u{2019}s rules don\u{2019}t let anyone else use it.")
        }
        return String(localized: "Your \(plan.name) plan is only for you. Its rules don\u{2019}t let anyone else use it.")
    }

    /// Under the name of someone being added, once their Kip has a model behind `service`'s key.
    public func whatTheyUse(name: String, service: String) -> String {
        let uses = String(localized: "\(name) uses your \(service) key, and you pay for what they use.")
        guard let plan = plans.first else { return uses }
        if plans.count > 1 {
            return uses + " " + String(localized: "They can\u{2019}t use your plans, because their rules allow only you.")
        }
        if plan.isGoogle {
            return uses + " " + String(localized: "They can\u{2019}t use your Google AI sign-in, because its rules allow only you.")
        }
        return uses + " " + String(localized: "They can\u{2019}t use your \(plan.name) plan, because its rules allow only you.")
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

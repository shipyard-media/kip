import Foundation

/// A service that takes an API key: one for models, such as OpenRouter, or one for web search,
/// such as Tavily. `GET /v1/keys`. A key is only ever sent, never received: no field here holds
/// one.
public struct ModelKey: Decodable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String
    /// Where to make a key, in plain words.
    public var help: String
    /// What a key starts with, shown greyed in the empty field.
    public var prefix: String?
    public var saved: Bool
    /// False when the service turned the saved key down.
    public var usable: Bool
    public var usedFor: Use

    public enum Use: Equatable, Hashable, Sendable {
        case models, search
        /// Something this Kip doesn't know yet, so no page lists it.
        case other
    }

    enum CodingKeys: String, CodingKey {
        case id, title, help, prefix, saved, usable
        case usedFor = "used_for"
    }

    public init(id: String, title: String, help: String = "", prefix: String? = nil, saved: Bool = false, usable: Bool? = nil, usedFor: Use = .models) {
        self.id = id
        self.title = title
        self.help = help
        self.prefix = prefix
        self.saved = saved
        self.usable = usable ?? saved
        self.usedFor = usedFor
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? id
        help = try c.decodeIfPresent(String.self, forKey: .help) ?? ""
        let p = try c.decodeIfPresent(String.self, forKey: .prefix)
        prefix = (p?.isEmpty ?? true) ? nil : p
        saved = try c.decodeIfPresent(Bool.self, forKey: .saved) ?? false
        usable = try c.decodeIfPresent(Bool.self, forKey: .usable) ?? saved
        switch try c.decodeIfPresent(String.self, forKey: .usedFor) {
        case nil, "model": usedFor = .models
        case "search": usedFor = .search
        default: usedFor = .other
        }
    }

    /// OpenRouter first: one key reaches models from many makers. The rest in a steady order,
    /// and a service Kip doesn't know yet at the end.
    public static func ordered(_ keys: [ModelKey]) -> [ModelKey] {
        let order = ["openrouter", "anthropic", "openai", "xai", "gemini", "groq"]
        return keys.enumerated().sorted { a, b in
            let left = order.firstIndex(of: a.element.id) ?? order.count
            let right = order.firstIndex(of: b.element.id) ?? order.count
            return (left, a.offset) < (right, b.offset)
        }.map(\.element)
    }
}

public struct ModelKeyList: Decodable, Sendable, Equatable {
    public var keys: [ModelKey]
    public init(keys: [ModelKey]) { self.keys = keys }
}

/// The reply to saving a key, or to removing one.
public struct ModelKeyChange: Decodable, Sendable, Equatable {
    /// Something worth saying about a key that was saved anyway, such as an unusual start.
    public var warning: String?
    /// After removing: the key keeps working until it's deleted where it was made.
    public var note: String?
    public var keys: [ModelKey]?

    public init(warning: String? = nil, note: String? = nil, keys: [ModelKey]? = nil) {
        self.warning = warning
        self.note = note
        self.keys = keys
    }
}

/// The service Kip looks things up with: `GET /v1/web-search` (kip#201).
public struct WebSearchChoice: Decodable, Sendable, Equatable {
    /// Whether a search would work now, and if not, why (kip#222).
    public enum State: String, Decodable, Sendable {
        case on
        /// No key is saved for the service.
        case noKey = "no_key"
        /// The service turned its key down.
        case keyRefused = "key_refused"
        /// A settings file on the Mac keeps the service off. A key doesn't change that.
        case blocked
        /// Kip's workspace isn't answering.
        case unavailable
    }

    /// The id of one of the keys used for search, such as "tavily".
    public var provider: String
    /// nil when your Mac doesn't say, or says something this Kip doesn't know.
    public var state: State?

    public init(provider: String, state: State? = nil) {
        self.provider = provider
        self.state = state
    }

    private enum CodingKeys: String, CodingKey { case provider, state }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        provider = try values.decode(String.self, forKey: .provider)
        state = try values.decodeIfPresent(String.self, forKey: .state).flatMap(State.init(rawValue:))
    }
}

/// A plan a person may already pay for, that Kip can answer with. Each one signs in through the
/// maker's own coding agent, which Kip gets first; the plan's name is what people know.
public struct ModelPlan: Identifiable, Hashable, Sendable {
    /// The agent the plan signs in through, such as "claude".
    public var id: String
    public var name: String
    public var summary: String

    public static let all: [ModelPlan] = [
        ModelPlan(id: "claude", name: "Claude", summary: String(localized: "Pro, Max or Ultra")),
        ModelPlan(id: "codex", name: "ChatGPT", summary: String(localized: "Plus, Pro or Business")),
        ModelPlan(id: "grok", name: "Grok", summary: String(localized: "SuperGrok or X Premium")),
        ModelPlan(id: "agy", name: "Google AI", summary: String(localized: "Pro or Ultra, 18 or older")),
    ]

    /// Google AI's sign-in doesn't work on the Mac yet (exeat#66): Kip lists it only for someone
    /// who already has it.
    public var canBeOffered: Bool { id != "agy" }

    public static func plan(_ agent: String?) -> ModelPlan? { all.first { $0.id == agent } }

    public enum State: Equatable, Sendable {
        case ready
        /// What it needs is being downloaded.
        case gettingReady
        case notSignedIn
        /// Signed in before, but what it runs on isn't on the Mac any more.
        case needsSetUp
        case failed
    }

    /// Where the plan stands. An API key for the same maker never counts as the plan.
    public func state(agents: CodingAgentList?, models: ModelList) -> State {
        guard let agent = agents?.agents.first(where: { $0.id == id }) else { return .notSignedIn }
        // Some agents don't say whether the account is signed in; their models then do.
        let signedIn = agent.subscriptionSignedIn ?? models.subscriptionAgents.contains {
            $0.id == id && $0.available
                && $0.auth?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "subscription"
        }
        switch agent.state {
        case .adding: return .gettingReady
        case .failed: return .failed
        case .added: return signedIn ? .ready : .notSignedIn
        case .notAdded: return signedIn ? .needsSetUp : .notSignedIn
        }
    }
}

public extension ModelList {
    /// The models a saved key brings.
    func models(fromKey id: String) -> [AgentModel] {
        models.filter { $0.kind == .api && ($0.providerSlug ?? $0.alias.split(separator: "/").first.map(String.init)) == id }
    }

    /// The models a family member can use: those behind a saved key. Never a plan's, which are
    /// only for the person who signed in to it.
    var forFamily: [AgentModel] {
        models.filter { $0.kind == .api && $0.effectiveAvailable }
    }

    /// The models a plan brings.
    func models(fromPlan id: String) -> [AgentModel] {
        models.filter { $0.subscriptionAgentID == id && $0.effectiveAvailable }
    }

    /// The model to name at the top of a conversation, or nil when there's nothing to say: it
    /// uses the default, and the default can answer (kip#195). `own` is the model picked for
    /// that conversation, if any.
    func modelWorthShowing(own: AgentModel?) -> AgentModel? {
        if let own, own.alias != defaultModel?.alias { return own }
        guard let current = own ?? defaultModel, !current.effectiveAvailable else { return nil }
        return current
    }
}

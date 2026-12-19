import Foundation

/// How a model is served, used to group models in the Default Model and per-thread pickers.
public enum ModelKind: String, Codable, CaseIterable, Hashable, Sendable {
    case subscription
    case api
    case local

    /// Display order in model pickers.
    public static let displayOrder: [ModelKind] = [.subscription, .api, .local]

    /// Plain-words section header shown in Kip's pickers.
    public var title: String {
        switch self {
        case .subscription: String(localized: "Subscriptions")
        case .api: String(localized: "API Models")
        case .local: String(localized: "On This Mac")
        }
    }
}

/// Where the Mac discovered a model entry from.
public enum ModelSource: String, Codable, Hashable, Sendable {
    case config
    case discovered
    case subscription
}

/// A named section of models sharing the same ModelKind.
public struct ModelGroup: Identifiable, Hashable, Sendable {
    public var kind: ModelKind
    public var models: [AgentModel]

    public var id: ModelKind { kind }
    public var title: String { kind.title }

    public init(kind: ModelKind, models: [AgentModel]) {
        self.kind = kind
        self.models = models
    }
}

/// Active API egress summary from GET /v1/models, decoded leniently so future
/// server shapes never break model loading.
public struct ModelEgress: Decodable, Hashable, Sendable {
    public var providers: [String]
    public var models: [String: [String]]

    enum CodingKeys: String, CodingKey {
        case providers
        case models
    }

    public init(providers: [String] = [], models: [String: [String]] = [:]) {
        self.providers = providers
        self.models = models
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let list = try? c.decode([String].self, forKey: .providers) {
            providers = list
        } else if let map = try? c.decode([String: JSONValue].self, forKey: .providers) {
            providers = map.keys.sorted()
        } else {
            providers = []
        }

        if let map = try? c.decode([String: [String]].self, forKey: .models) {
            models = map
        } else if let providerMap = try? c.decode([String: JSONValue].self, forKey: .providers) {
            var extracted: [String: [String]] = [:]
            for (provider, value) in providerMap {
                if case .object(let dict) = value,
                   case .array(let arr)? = dict["models"] {
                    let ids = arr.compactMap { item -> String? in
                        if case .string(let s) = item { return s }
                        return nil
                    }
                    if !ids.isEmpty { extracted[provider] = ids }
                }
            }
            models = extracted
        } else {
            models = [:]
        }
    }
}

/// Summary of a signed-in subscription coding agent from GET /v1/models.
public struct SubscriptionAgentSummary: Decodable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var providerName: String?
    public var available: Bool
    public var auth: String?
    public var alias: String?
    public var why: String?

    enum CodingKeys: String, CodingKey {
        case id, agent, name, available, auth, alias, why
        case providerName = "provider_name"
    }

    public init(
        id: String,
        name: String,
        providerName: String? = nil,
        available: Bool = true,
        auth: String? = nil,
        alias: String? = nil,
        why: String? = nil
    ) {
        self.id = id
        self.name = name
        self.providerName = providerName
        self.available = available
        self.auth = auth
        self.alias = alias
        self.why = why
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedAgent = try c.decodeIfPresent(String.self, forKey: .agent)
        let decodedName = try c.decodeIfPresent(String.self, forKey: .name)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? decodedAgent ?? decodedName ?? ""
        name = decodedName ?? decodedAgent ?? id
        providerName = try c.decodeIfPresent(String.self, forKey: .providerName)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? true
        auth = try c.decodeIfPresent(String.self, forKey: .auth)
        alias = try c.decodeIfPresent(String.self, forKey: .alias)
        why = try c.decodeIfPresent(String.self, forKey: .why)
    }
}

/// A model your Mac can answer with, from GET /v1/models. People see name ("Claude Opus 4.5")
/// and who serves it ("Anthropic", "Claude Subscription", "On this Mac"); alias is sent back
/// verbatim to the Mac.
public struct AgentModel: Decodable, Identifiable, Hashable, Sendable {
    public var alias: String
    public var id: String { alias }
    /// Underlying model identifier when supplied by the Mac.
    public var modelID: String?
    /// What people call it. An agent too old to name it gets the model's own id.
    public var name: String
    /// Who serves it, in plain words (provider_name).
    public var provider: String?
    /// Whether it can answer right now. One that can't stays in the list, dimmed, with why.
    public var available: Bool
    /// Raw reason from the Mac when available is false.
    public var why: String?
    /// Picker grouping: subscription, API, or local.
    public var kind: ModelKind
    /// Where the Mac got this entry (config, discovered, subscription).
    public var source: ModelSource?
    public var via: String?
    /// Provider slug (provider), e.g. "xai" or "anthropic".
    public var providerSlug: String?
    /// Subscription agent slug (agent), e.g. "claude" or "codex".
    public var agent: String?
    public var auth: String?
    public var baseURL: String?

    enum CodingKeys: String, CodingKey {
        case alias, available, why, kind, source, via, agent, auth
        case modelID = "model"
        case name
        case provider = "provider_name"
        case providerSlug = "provider"
        case baseURL = "base_url"
    }

    public init(
        alias: String,
        modelID: String? = nil,
        name: String,
        provider: String? = nil,
        available: Bool = true,
        why: String? = nil,
        kind: ModelKind? = nil,
        source: ModelSource? = nil,
        via: String? = nil,
        providerSlug: String? = nil,
        agent: String? = nil,
        auth: String? = nil,
        baseURL: String? = nil
    ) {
        self.alias = alias
        self.modelID = modelID
        self.name = name
        self.provider = provider
        self.available = available
        self.why = why
        self.source = source
        self.via = via
        self.providerSlug = providerSlug
        self.agent = agent
        self.auth = auth
        self.baseURL = baseURL
        self.kind = kind ?? Self.inferKind(
            alias: alias,
            provider: provider,
            via: via,
            providerSlug: providerSlug,
            agent: agent,
            auth: auth,
            baseURL: baseURL
        )
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alias = try c.decode(String.self, forKey: .alias)
        modelID = try c.decodeIfPresent(String.self, forKey: .modelID)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? modelID ?? alias
        provider = try c.decodeIfPresent(String.self, forKey: .provider)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? true
        why = try c.decodeIfPresent(String.self, forKey: .why)
        via = try c.decodeIfPresent(String.self, forKey: .via)
        providerSlug = try c.decodeIfPresent(String.self, forKey: .providerSlug)
        agent = try c.decodeIfPresent(String.self, forKey: .agent)
        auth = try c.decodeIfPresent(String.self, forKey: .auth)
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL)

        if let rawSource = try c.decodeIfPresent(String.self, forKey: .source) {
            source = ModelSource(rawValue: rawSource)
        } else {
            source = nil
        }

        if let rawKind = try c.decodeIfPresent(String.self, forKey: .kind),
           let parsedKind = ModelKind(rawValue: rawKind) {
            kind = parsedKind
        } else {
            kind = Self.inferKind(
                alias: alias,
                provider: provider,
                via: via,
                providerSlug: providerSlug,
                agent: agent,
                auth: auth,
                baseURL: baseURL
            )
        }
    }

    /// Plain-words explanation shown when this model is unavailable, with internal jargon removed.
    public var unavailableReason: String? {
        guard !available else { return nil }
        let trimmed = why?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            return String(localized: "Not available right now.")
        }
        return AgentWords.error(trimmed)
    }

    private static func inferKind(
        alias: String,
        provider: String?,
        via: String?,
        providerSlug: String?,
        agent: String?,
        auth: String?,
        baseURL: String?
    ) -> ModelKind {
        if via == "exeat-agent" || auth == "subscription" || agent != nil || alias.hasPrefix("agent/") {
            return .subscription
        }
        if provider?.caseInsensitiveCompare("On this Mac") == .orderedSame
            || (baseURL != nil && via == nil && providerSlug == nil)
            || alias.hasPrefix("local/")
            || alias == "local" {
            return .local
        }
        return .api
    }
}

/// GET /v1/models: the models, and the app-wide default new conversations start with.
public struct ModelList: Decodable, Hashable, Sendable {
    public var models: [AgentModel]
    /// The default in effect, set in Settings on any device (or on the Mac by hand).
    public var defaultAlias: String?
    /// The config-file default, when supplied by the Mac.
    public var configDefaultAlias: String?
    /// Optional egress provider and model discovery summary.
    public var egress: ModelEgress?
    /// Optional summary of subscription coding agents.
    public var subscriptionAgents: [SubscriptionAgentSummary]

    enum CodingKeys: String, CodingKey {
        case models = "aliases"
        case defaultAlias = "default"
        case configDefaultAlias = "config_default"
        case egress
        case subscriptionAgents = "subscription_agents"
    }

    struct Flag: Decodable {
        var alias: String
        var isDefault: Bool?
        enum CodingKeys: String, CodingKey { case alias; case isDefault = "default" }
    }

    public init(
        models: [AgentModel],
        defaultAlias: String?,
        configDefaultAlias: String? = nil,
        egress: ModelEgress? = nil,
        subscriptionAgents: [SubscriptionAgentSummary] = []
    ) {
        self.models = models
        self.defaultAlias = defaultAlias
        self.configDefaultAlias = configDefaultAlias
        self.egress = egress
        self.subscriptionAgents = subscriptionAgents
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        models = try c.decodeIfPresent([AgentModel].self, forKey: .models) ?? []
        // An older agent marks the default on its row instead of naming it.
        let flags = try c.decodeIfPresent([Flag].self, forKey: .models) ?? []
        defaultAlias = try c.decodeIfPresent(String.self, forKey: .defaultAlias)
            ?? flags.first { $0.isDefault == true }?.alias
        configDefaultAlias = try c.decodeIfPresent(String.self, forKey: .configDefaultAlias)
        egress = try? c.decodeIfPresent(ModelEgress.self, forKey: .egress)
        subscriptionAgents = (try? c.decodeIfPresent([SubscriptionAgentSummary].self, forKey: .subscriptionAgents)) ?? []
    }

    public func model(_ alias: String?) -> AgentModel? {
        guard let alias else { return nil }
        return models.first { $0.alias == alias }
    }

    /// The default model, when the agent named one it has.
    public var defaultModel: AgentModel? { model(defaultAlias) }

    /// Models grouped by ModelKind in display order (Subscriptions, API Models, On This Mac),
    /// omitting empty groups while preserving the Mac's order within each group.
    public var groups: [ModelGroup] {
        groups { _ in true }
    }

    public func groups(filtering predicate: (AgentModel) -> Bool) -> [ModelGroup] {
        ModelKind.displayOrder.compactMap { kind in
            let items = models.filter { $0.kind == kind && predicate($0) }
            return items.isEmpty ? nil : ModelGroup(kind: kind, models: items)
        }
    }
}

/// The agent offering to move a conversation to another model, when you ask it to
/// (model.offer). Kip shows it as a card with Switch; nothing changes until you tap it.
public struct ModelOffer: Identifiable, Hashable, Sendable {
    public var conv: String
    public var run: String?
    /// The tool call it came from, so the same offer isn't shown twice.
    public var id: String
    public var alias: String
    public var name: String

    public init(conv: String, run: String?, id: String, alias: String, name: String) {
        self.conv = conv
        self.run = run
        self.id = id
        self.alias = alias
        self.name = name
    }
}

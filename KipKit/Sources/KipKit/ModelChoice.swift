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

    /// Concise badge shown in model picker section headers to distinguish subscription vs API.
    public var badgeTitle: String {
        switch self {
        case .subscription: String(localized: "Subscription")
        case .api: String(localized: "API")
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

/// One named model offered by a subscription.
public struct SubscriptionAgentModel: Decodable, Identifiable, Hashable, Sendable {
    public var alias: String
    public var modelID: String
    public var name: String
    public var agentDefault: Bool
    public var id: String { alias }

    enum CodingKeys: String, CodingKey {
        case alias, name
        case modelID = "model"
        case agentDefault = "agent_default"
    }

    public init(alias: String, modelID: String, name: String, agentDefault: Bool = false) {
        self.alias = alias
        self.modelID = modelID
        self.name = name
        self.agentDefault = agentDefault
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Lenient: a row missing its alias falls back to its model id, and vice versa.
        let rawAlias = try? c.decodeIfPresent(String.self, forKey: .alias)
        let rawModel = try? c.decodeIfPresent(String.self, forKey: .modelID)
        guard let id = rawAlias ?? rawModel, !id.isEmpty else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath,
                                                    debugDescription: "subscription model without alias or model"))
        }
        alias = id
        modelID = rawModel ?? id
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? rawModel ?? id
        agentDefault = (try? c.decodeIfPresent(Bool.self, forKey: .agentDefault)) ?? false
    }
}

/// One element of a JSON array, decoded on its own so a bad entry can be skipped.
private struct LenientElement<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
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

    public var group: String?
    public var description: String?
    public var models: [SubscriptionAgentModel]

    enum CodingKeys: String, CodingKey {
        case id, agent, name, available, auth, alias, why, group, description, models
        case providerName = "provider_name"
    }

    public init(
        id: String,
        name: String,
        providerName: String? = nil,
        available: Bool = true,
        auth: String? = nil,
        alias: String? = nil,
        why: String? = nil,
        group: String? = nil,
        description: String? = nil,
        models: [SubscriptionAgentModel] = []
    ) {
        self.id = id
        self.name = name
        self.providerName = providerName
        self.available = available
        self.auth = auth
        self.alias = alias
        self.group = group
        self.description = description
        self.models = models
        self.why = why
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        group = try c.decodeIfPresent(String.self, forKey: .group)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        // Skip malformed nested entries instead of failing the whole subscription list.
        models = ((try? c.decodeIfPresent([LenientElement<SubscriptionAgentModel>].self, forKey: .models)) ?? nil)?
            .compactMap(\.value) ?? []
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
    /// The step that makes it available: "sign_in" or "add" (the agent isn't on the Mac yet).
    public var needs: String?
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
    public var group: String?
    public var agentDefault: Bool
    public var baseURL: String?
    /// Whether a newer model took this one's place, when the Mac says so either way. A Mac on
    /// an earlier version says it only of some, and then the name decides.
    public var isOlder: Bool?
    /// Found by searching only: the Mac's services offer hundreds, and the list stays short.
    public var searchOnly = false

    enum CodingKeys: String, CodingKey {
        case agentDefault = "agent_default"
        case isOlder = "legacy"
        case alias, available, why, needs, kind, source, via, agent, auth, group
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
        needs: String? = nil,
        kind: ModelKind? = nil,
        source: ModelSource? = nil,
        via: String? = nil,
        providerSlug: String? = nil,
        agent: String? = nil,
        auth: String? = nil,
        baseURL: String? = nil,
        group: String? = nil,
        agentDefault: Bool = false,
        isOlder: Bool? = nil,
        searchOnly: Bool = false
    ) {
        self.alias = alias
        self.isOlder = isOlder
        self.searchOnly = searchOnly
        self.modelID = modelID
        self.name = name
        self.provider = provider
        self.available = available
        self.why = why
        self.needs = needs
        self.source = source
        self.via = via
        self.providerSlug = providerSlug
        self.agent = agent
        self.auth = auth
        self.group = group
        self.agentDefault = agentDefault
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
        needs = try c.decodeIfPresent(String.self, forKey: .needs)
        via = try c.decodeIfPresent(String.self, forKey: .via)
        providerSlug = try c.decodeIfPresent(String.self, forKey: .providerSlug)
        agent = try c.decodeIfPresent(String.self, forKey: .agent)
        auth = try c.decodeIfPresent(String.self, forKey: .auth)
        group = try c.decodeIfPresent(String.self, forKey: .group)
        agentDefault = try c.decodeIfPresent(Bool.self, forKey: .agentDefault) ?? false
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL)
        isOlder = try? c.decodeIfPresent(Bool.self, forKey: .isOlder)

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

    public var groupLabel: String {
        if let group = group?.trimmingCharacters(in: .whitespacesAndNewlines), !group.isEmpty {
            return group.lowercased() == "on this mac" ? "On This Mac" : group
        }
        if kind == .local { return "On This Mac" }
        let provider = provider?.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == .subscription {
            let slug = alias.lowercased().split(separator: "/").dropFirst().first.map(String.init)
            for value in [agent, slug, providerSlug, provider].compactMap({ $0?.lowercased() }) {
                switch value {
                case "claude", "claude subscription", "claude code", "claude-code": return "Claude Code"
                case "codex", "codex subscription": return "Codex"
                case "grok", "grok build", "grok-build", "grok subscription": return "Grok Build"
                case "agy", "antigravity": return "Antigravity"
                default: continue
                }
            }
        } else {
            let prefix = alias.split(separator: "/").first.map(String.init)
            for value in [providerSlug, provider, prefix].compactMap({ $0?.lowercased() }) {
                switch value {
                case "anthropic": return "Anthropic"
                case "openrouter": return "OpenRouter"
                case "openai": return "OpenAI"
                case "xai": return "xAI"
                case "gemini", "google": return "Gemini"
                case "groq": return "Groq"
                default: continue
                }
            }
        }
        if let provider, !provider.isEmpty { return provider }
        return kind.title
    }

    /// A legacy row may supply only its wire alias.
    public var displayName: String {
        guard name == alias || name == modelID || name.isEmpty else { return name }
        if kind == .subscription && alias.split(separator: "/").count == 2 { return groupLabel }
        let identifier = (modelID ?? alias).components(separatedBy: "/").last ?? alias
        return identifier.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// Whether subscription auth is active for a subscription model (never satisfied by API key auth).
    public var isSubscriptionAuthActive: Bool {
        guard kind == .subscription else { return false }
        guard available else { return false }
        if let auth = auth?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           ["none", "api_key", "api-key", "key"].contains(auth) {
            return false
        }
        return true
    }

    /// Effective availability taking subscription auth rules into account.
    public var effectiveAvailable: Bool {
        kind == .subscription ? isSubscriptionAuthActive : available
    }

    /// The coding agent whose subscription this model runs on, such as "claude".
    public var subscriptionAgentID: String? {
        guard kind == .subscription else { return nil }
        if let agent, !agent.isEmpty { return agent }
        let parts = alias.split(separator: "/")
        guard parts.first == "agent", parts.count >= 2 else { return nil }
        return String(parts[1])
    }

    /// The agent to sign in to so this model can answer. Nil when it already can, or when
    /// something else is missing.
    public var signInAgentID: String? {
        guard !effectiveAvailable, needs != "add" else { return nil }
        return subscriptionAgentID
    }

    /// Plain-words explanation shown when this model is unavailable, with internal jargon removed.
    public var unavailableReason: String? {
        guard !effectiveAvailable else { return nil }
        let trimmed = why?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            return AgentWords.error(trimmed)
        }
        if kind == .subscription {
            return String(localized: "Sign in on your Mac to use this model.")
        }
        return String(localized: "Not available right now.")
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
        case more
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
        let listed = try c.decodeIfPresent([AgentModel].self, forKey: .models) ?? []
        // The rest of what the Mac's services offer, for the picker's search. A row that can't
        // be read is one model fewer, not an empty list.
        let known = Set(listed.map(\.alias))
        let more = ((try? c.decodeIfPresent([LenientElement<AgentModel>].self, forKey: .more)) ?? nil)?
            .compactMap(\.value).filter { !known.contains($0.alias) } ?? []
        models = listed + more.map {
            var model = $0
            model.searchOnly = true
            return model
        }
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

    /// Cross-checks subscription models against `subscriptionAgents` and `codingAgents` so a
    /// subscription model is never shown as signed in just because an API key is configured.
    public func reconciling(codingAgents: CodingAgentList?) -> ModelList {
        let agentStatusByID = Dictionary(
            (codingAgents?.agents ?? []).map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        let summaryByID = Dictionary(
            subscriptionAgents.map { ($0.id, $0) },
            uniquingKeysWith: { _, latest in latest }
        )
        var copy = self
        copy.models = models.map { model in
            guard model.kind == .subscription else { return model }
            var updated = model
            let agentID = model.agent ?? model.alias.split(separator: "/").dropFirst().first.map(String.init)
            if let agentID {
                if let summary = summaryByID[agentID] {
                    let authLower = summary.auth?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    let summaryUnauthed = !summary.available
                        || (authLower != nil && authLower != "subscription")
                    if summaryUnauthed {
                        updated.available = false
                        if updated.why?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                            updated.why = summary.why ?? "Sign in on your Mac to use this model."
                        }
                    }
                }
                if let codingAgent = agentStatusByID[agentID], codingAgent.subscriptionSignedIn == false {
                    updated.available = false
                    if updated.why?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                        updated.why = "Sign in on your Mac to use this model."
                    }
                }
            }
            if !updated.effectiveAvailable {
                updated.available = false
                if updated.why?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                    updated.why = "Sign in on your Mac to use this model."
                }
            }
            return updated
        }
        return copy
    }
}

/// The agent offering to move a conversation to another model, when you ask it to or when
/// Kip knows one that suits the request better (model.offer). Kip shows it as a card with
/// Switch; nothing changes until you tap it.
public struct ModelOffer: Identifiable, Hashable, Sendable {
    /// Why Kip suggests a model you didn't ask for, and what to know before switching.
    public struct Suggestion: Hashable, Sendable {
        public enum Need: String, Hashable, Sendable { case code, hard, pictures }
        /// Nil for a reason this Kip doesn't know.
        public var need: Need?
        /// It answers on a plan you already have.
        public var isOnPlan: Bool
        public var costsMore: Bool
        /// The conversation's model runs on your Mac, and this one doesn't.
        public var goesOnline: Bool

        public init(need: Need?, isOnPlan: Bool = false, costsMore: Bool = false, goesOnline: Bool = false) {
            self.need = need
            self.isOnPlan = isOnPlan
            self.costsMore = costsMore
            self.goesOnline = goesOnline
        }

        /// "It's better at hard questions like this one, and it's on your plan. …"
        public var words: String {
            var parts = [reason]
            if goesOnline { parts.append(String(localized: "It doesn\u{2019}t run on your Mac, so this conversation would go online.")) }
            parts.append(String(localized: "It would answer from your next message."))
            return parts.joined(separator: " ")
        }

        private var reason: String {
            switch (need, isOnPlan, costsMore) {
            case (.code?, true, _): return String(localized: "It\u{2019}s better at code, and it\u{2019}s on your plan.")
            case (.code?, _, true): return String(localized: "It\u{2019}s better at code. It costs more per message.")
            case (.code?, _, _): return String(localized: "It\u{2019}s better at code.")
            case (.pictures?, true, _): return String(localized: "It can see photos, which this conversation\u{2019}s model can\u{2019}t, and it\u{2019}s on your plan.")
            case (.pictures?, _, true): return String(localized: "It can see photos, which this conversation\u{2019}s model can\u{2019}t. It costs more per message.")
            case (.pictures?, _, _): return String(localized: "It can see photos, which this conversation\u{2019}s model can\u{2019}t.")
            case (.hard?, true, _): return String(localized: "It\u{2019}s better at hard questions like this one, and it\u{2019}s on your plan.")
            case (.hard?, _, true): return String(localized: "It\u{2019}s better at hard questions like this one. It costs more per message.")
            case (.hard?, _, _): return String(localized: "It\u{2019}s better at hard questions like this one.")
            case (nil, true, _): return String(localized: "It suits this better, and it\u{2019}s on your plan.")
            case (nil, _, true): return String(localized: "It suits this better. It costs more per message.")
            case (nil, _, _): return String(localized: "It suits this better.")
            }
        }
    }

    public var conv: String
    public var run: String?
    /// The tool call it came from, so the same offer isn't shown twice.
    public var id: String
    public var alias: String
    public var name: String
    /// Nil when you asked for the model yourself.
    public var suggestion: Suggestion?

    public init(conv: String, run: String?, id: String, alias: String, name: String, suggestion: Suggestion? = nil) {
        self.conv = conv
        self.run = run
        self.id = id
        self.alias = alias
        self.name = name
        self.suggestion = suggestion
    }
}

extension ModelOffer: Decodable {
    enum CodingKeys: String, CodingKey {
        case conv, run, alias, name, suggested, why
        case id = "tc"
        case isOnPlan = "on_plan"
        case costsMore = "costs_more"
        case goesOnline = "goes_online"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conv = try c.decode(String.self, forKey: .conv)
        alias = try c.decode(String.self, forKey: .alias)
        run = try? c.decodeIfPresent(String.self, forKey: .run)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? "\(conv)-\(alias)"
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? alias
        func flag(_ key: CodingKeys) -> Bool { (try? c.decodeIfPresent(Bool.self, forKey: key)) == true }
        guard flag(.suggested) else { return }
        let why = try? c.decodeIfPresent(String.self, forKey: .why)
        suggestion = Suggestion(need: why.flatMap(Suggestion.Need.init(rawValue:)), isOnPlan: flag(.isOnPlan),
                                costsMore: flag(.costsMore), goesOnline: flag(.goesOnline))
    }
}

public struct ModelPickerSection: Identifiable, Sendable {
    public let kind: ModelKind
    public let title: String
    public let models: [AgentModel]
    public var id: String { kind.rawValue + "/" + title }
}

/// A presentation of the selectable catalog. The original alias list remains available for lookup.
public struct ModelPickerCatalog: Sendable {
    public let primarySections: [ModelPickerSection]
    public let olderSections: [ModelPickerSection]
    /// Everything a search looks through, also what isn't listed without one.
    private let all: [ModelPickerSection]

    public init(models: [AgentModel], selectedAlias: String? = nil) {
        let chat = models.filter { model in
            ![model.alias, model.modelID ?? "", model.name].contains {
                $0.localizedCaseInsensitiveContains(":batch") || $0.localizedCaseInsensitiveContains(":tee")
            }
        }
        // Only a usable direct copy may hide the OpenRouter copy of the same model.
        let direct = chat.filter { $0.kind == .api && $0.groupLabel != "OpenRouter" && $0.effectiveAvailable }
        let directNames = Set(direct.map { Self.normalize($0.name) }).subtracting([""])
        let directIDs = Set(direct.compactMap { $0.modelID.map(Self.normalize) }).subtracting([""])
        let findable = chat.filter { model in
            guard model.kind == .api, model.groupLabel == "OpenRouter", model.alias != selectedAlias else { return true }
            return !directNames.contains(Self.normalize(model.name)) &&
                !directIDs.contains(Self.normalize(model.modelID ?? ""))
        }
        all = Self.group(findable)
        let visible = findable.filter { !$0.searchOnly || $0.alias == selectedAlias }
        let older = Set(visible.filter(Self.isOlder).map(\.alias))
        // Decide "all older" from the models people can actually pick, so a newer but
        // unavailable row doesn't push every usable model under "Older models".
        let usable = visible.filter(\.effectiveAvailable)
        let considered = usable.isEmpty ? visible : usable
        if considered.allSatisfy({ older.contains($0.alias) }) {
            primarySections = Self.group(visible)
            olderSections = []
        } else {
            primarySections = Self.group(visible.filter { !older.contains($0.alias) || $0.alias == selectedAlias })
            olderSections = Self.group(visible.filter { older.contains($0.alias) && $0.alias != selectedAlias })
        }
    }

    public func matching(_ query: String) -> [ModelPickerSection] {
        let tokens = query.lowercased().split(whereSeparator: \.isWhitespace)
        guard !tokens.isEmpty else { return primarySections }
        return all.compactMap { section in
            let matches = section.models.filter { model in
                let fields = [model.name, model.alias, model.modelID, model.groupLabel, model.provider, model.providerSlug]
                    .compactMap { $0?.lowercased() }
                return tokens.allSatisfy { token in fields.contains { $0.contains(token) } }
            }
            return matches.isEmpty ? nil : ModelPickerSection(kind: section.kind, title: section.title, models: matches)
        }
    }

    private static func normalize(_ value: String) -> String {
        (value.split(separator: "/").last ?? "").lowercased().filter { $0.isLetter || $0.isNumber }
    }

    // Only for a Mac that doesn't say which models are older. Version boundaries keep e.g. 4.50
    // from matching 4.5. A four-digit snapshot must look like MMDD.
    private static let olderVersion = #/(?:^|[^0-9])(?:4[.-][5-8]|3[.-][57]|2[.-][05])(?![0-9])/#
    private static let snapshot = #/[-\s](?:[0-9]{8}|[0-9]{4}-[0-9]{2}-[0-9]{2}|(?:0[1-9]|1[0-2])(?:0[1-9]|[12][0-9]|3[01]))\b/#

    private static func isOlder(_ model: AgentModel) -> Bool {
        if let isOlder = model.isOlder { return isOlder }
        return [model.modelID, model.alias, model.name].compactMap { $0 }.contains {
            $0.contains(olderVersion) || $0.contains(snapshot)
        }
    }

    private static func group(_ models: [AgentModel]) -> [ModelPickerSection] {
        ModelKind.displayOrder.flatMap { kind in
            let groups = Dictionary(grouping: models.filter { $0.kind == kind }, by: \.groupLabel)
            let preferred = kind == .subscription ? ["Claude Code", "Codex", "Grok Build", "Antigravity"] :
                ["Anthropic", "OpenAI", "xAI", "Gemini", "Groq"]
            func rank(_ title: String) -> Int {
                if kind == .api && title == "OpenRouter" { return preferred.count + 1 }
                return preferred.firstIndex(of: title) ?? preferred.count
            }
            return groups.map { ModelPickerSection(kind: kind, title: $0.key, models: $0.value) }
                .sorted { (rank($0.title), $0.title.lowercased(), $0.title) < (rank($1.title), $1.title.lowercased(), $1.title) }
        }
    }
}

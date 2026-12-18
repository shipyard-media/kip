import Foundation

/// A model your Mac can answer with, from `GET /v1/models`: `{alias, model, name,
/// provider_name, default, available}`. People see `name` ("Claude Opus 4.5") and who serves
/// it ("Anthropic", "On this Mac"); the alias is only what Kip sends back.
public struct AgentModel: Decodable, Identifiable, Hashable, Sendable {
    public var alias: String
    public var id: String { alias }
    /// What people call it. An agent too old to name it gets the model's own id.
    public var name: String
    /// Who serves it, in plain words.
    public var provider: String?
    /// Whether it can answer right now. One that can't stays in the list, dimmed.
    public var available: Bool

    enum CodingKeys: String, CodingKey {
        case alias, model, name, available
        case provider = "provider_name"
    }

    public init(alias: String, name: String, provider: String? = nil, available: Bool = true) {
        self.alias = alias
        self.name = name
        self.provider = provider
        self.available = available
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        alias = try c.decode(String.self, forKey: .alias)
        let model = try c.decodeIfPresent(String.self, forKey: .model)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? model ?? alias
        provider = try c.decodeIfPresent(String.self, forKey: .provider)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? true
    }
}

/// `GET /v1/models`: the models, and the app-wide default new conversations start with.
public struct ModelList: Decodable, Hashable, Sendable {
    public var models: [AgentModel]
    /// The default in effect, set in Settings on any device (or on the Mac by hand).
    public var defaultAlias: String?

    enum CodingKeys: String, CodingKey {
        case models = "aliases"
        case defaultAlias = "default"
    }

    struct Flag: Decodable {
        var alias: String
        var isDefault: Bool?
        enum CodingKeys: String, CodingKey { case alias; case isDefault = "default" }
    }

    public init(models: [AgentModel], defaultAlias: String?) {
        self.models = models
        self.defaultAlias = defaultAlias
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        models = try c.decodeIfPresent([AgentModel].self, forKey: .models) ?? []
        // An older agent marks the default on its row instead of naming it.
        let flags = try c.decodeIfPresent([Flag].self, forKey: .models) ?? []
        defaultAlias = try c.decodeIfPresent(String.self, forKey: .defaultAlias)
            ?? flags.first { $0.isDefault == true }?.alias
    }

    public func model(_ alias: String?) -> AgentModel? {
        guard let alias else { return nil }
        return models.first { $0.alias == alias }
    }

    /// The default model, when the agent named one it has.
    public var defaultModel: AgentModel? { model(defaultAlias) }
}

/// The agent offering to move a conversation to another model, when you ask it to
/// (`model.offer`). Kip shows it as a card with Switch; nothing changes until you tap it.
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

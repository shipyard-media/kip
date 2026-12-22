import Foundation

/// A coding agent your Mac can run, as Kip shows it: Grok Build, Claude Code, Codex,
/// Antigravity, and add-ons such as OpenCode. Never named after the pieces underneath.
public struct CodingAgent: Decodable, Identifiable, Hashable, Sendable {
    public enum Kind: String, Sendable {
        /// Ships with your Mac's agent.
        case builtIn = "built-in"
        /// Added from a recipe.
        case addOn = "add-on"
    }

    public enum State: String, Sendable {
        case added
        case adding
        case failed
        case notAdded = "not_added"
    }

    public var id: String
    public var name: String
    public var summary: String
    public var kind: Kind
    /// Checked by the people who make Kip. An add-on from someone else's recipe isn't.
    public var checked: Bool
    public var added: Bool
    public var signedIn: Bool
    public var subscriptionSignedIn: Bool?
    /// The agent that works on a task when nobody names one.
    public var isDefault: Bool
    public var state: State
    /// What went wrong the last time it was added, in the words of the build.
    public var problem: String?

    enum CodingKeys: String, CodingKey {
        case id, name, description, kind, checked, added
        case signedIn = "signed_in"
        case subscriptionSignedIn = "subscription_signed_in"
        case isDefault = "default"
        case state, error
    }

    public init(
        id: String, name: String, summary: String = "", kind: Kind = .builtIn, checked: Bool = true,
        added: Bool = false, signedIn: Bool = false, subscriptionSignedIn: Bool? = nil, isDefault: Bool = false,
        state: State = .notAdded, problem: String? = nil
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.kind = kind
        self.checked = checked
        self.added = added
        self.signedIn = signedIn
        self.subscriptionSignedIn = subscriptionSignedIn
        self.isDefault = isDefault
        self.state = state
        self.problem = problem
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id
        summary = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        kind = Kind(rawValue: try c.decodeIfPresent(String.self, forKey: .kind) ?? "") ?? .addOn
        checked = try c.decodeIfPresent(Bool.self, forKey: .checked) ?? false
        added = try c.decodeIfPresent(Bool.self, forKey: .added) ?? false
        signedIn = try c.decodeIfPresent(Bool.self, forKey: .signedIn) ?? false
        subscriptionSignedIn = try c.decodeIfPresent(Bool.self, forKey: .subscriptionSignedIn)
        isDefault = try c.decodeIfPresent(Bool.self, forKey: .isDefault) ?? false
        let raw = try c.decodeIfPresent(String.self, forKey: .state) ?? ""
        state = State(rawValue: raw) ?? (added ? .added : .notAdded)
        problem = try c.decodeIfPresent(String.self, forKey: .error)
    }

    /// Ticked in the first-launch list: the default agent, and any that's already here.
    public var startsPicked: Bool { isDefault || added || state == .adding }

    /// Whether the agent has any form of authentication (API key/access token or subscription).
    public var hasAnyAuth: Bool { signedIn || subscriptionSignedIn == true }

    /// Signed in with an API key only while subscription sign-in is explicitly off.
    public var hasAPIKeyOnly: Bool { signedIn && subscriptionSignedIn == false }

    /// The browser/subscription sign-in method id for this agent, when applicable.
    public var preferredSignInMethodID: String? {
        if id == "grok" { return "grok-account" }
        if subscriptionSignedIn != nil || ["claude", "agy", "codex"].contains(id) {
            return "\(id)-subscription"
        }
        return nil
    }
}

/// `GET /v1/coding-agents`: `{agents: [...], default: "grok"}`.
public struct CodingAgentList: Decodable, Sendable, Equatable, Identifiable {
    public var agents: [CodingAgent]
    /// One list per Mac, so a sheet can show it.
    public var id: String { "coding-agents" }
    public var defaultID: String?

    enum CodingKeys: String, CodingKey {
        case agents
        case defaultID = "default"
    }

    public init(agents: [CodingAgent], defaultID: String? = nil) {
        self.agents = agents
        self.defaultID = defaultID
    }

    /// Exeat's own agents first, the default one leading, then add-ons; the order the Mac sent
    /// is kept otherwise.
    public var sorted: [CodingAgent] {
        agents.enumerated().sorted { a, b in
            let rank = { (x: CodingAgent) in x.isDefault ? 0 : (x.kind == .builtIn ? 1 : 2) }
            let (ra, rb) = (rank(a.element), rank(b.element))
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    /// Whether any agent is still downloading, so the list should look again soon.
    public var isAdding: Bool { agents.contains { $0.state == .adding } }
}

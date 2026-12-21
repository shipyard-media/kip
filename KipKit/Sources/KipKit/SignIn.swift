import Foundation

/// How a coding agent on your Mac is signed in, and the ways it can be: `GET
/// /v1/coding-agents/{id}/sign-in`. Keys and tokens are only ever sent, never received: no
/// field here holds one.
public struct SignInStatus: Decodable, Sendable, Equatable {
    public var agent: String
    public var signedIn: Bool
    public var methods: [SignInMethod]
    /// An account sign-in that has been started, if any.
    public var account: AccountSignIn?

    enum CodingKeys: String, CodingKey {
        case agent, methods, account
        case signedIn = "signed_in"
    }

    public init(agent: String, signedIn: Bool = false, methods: [SignInMethod] = [], account: AccountSignIn? = nil) {
        self.agent = agent
        self.signedIn = signedIn
        self.methods = methods
        self.account = account
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agent = try c.decodeIfPresent(String.self, forKey: .agent) ?? ""
        signedIn = try c.decodeIfPresent(Bool.self, forKey: .signedIn) ?? false
        methods = try c.decodeIfPresent([SignInMethod].self, forKey: .methods) ?? []
        account = try c.decodeIfPresent(AccountSignIn.self, forKey: .account)
    }

    /// Whether the list should look again soon: an account sign-in is under way.
    public var isWaiting: Bool { account?.isUnderWay ?? false }
}

/// One way to sign an agent in.
public struct SignInMethod: Decodable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable {
        /// An API key, pasted.
        case key
        /// A token the person makes on their account and pastes, such as a Codex access token.
        case token
        /// A sign-in your Mac starts: open a web page, enter a code.
        case account
    }

    public var id: String
    public var kind: Kind
    public var title: String
    /// What to do, in plain words: where to make the key, or which command makes the token.
    public var help: String
    /// What a key starts with, shown greyed in the empty field.
    public var prefix: String?
    public var signedIn: Bool

    enum CodingKeys: String, CodingKey {
        case id, kind, title, help, prefix
        case signedIn = "signed_in"
    }

    public init(id: String, kind: Kind, title: String, help: String = "", prefix: String? = nil, signedIn: Bool = false) {
        self.id = id
        self.kind = kind
        self.title = title
        self.help = help
        self.prefix = prefix
        self.signedIn = signedIn
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = Kind(rawValue: try c.decodeIfPresent(String.self, forKey: .kind) ?? "") ?? .key
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? id
        help = try c.decodeIfPresent(String.self, forKey: .help) ?? ""
        let p = try c.decodeIfPresent(String.self, forKey: .prefix)
        prefix = (p?.isEmpty ?? true) ? nil : p
        signedIn = try c.decodeIfPresent(Bool.self, forKey: .signedIn) ?? false
    }

    /// Typed or pasted into a field, rather than started.
    public var takesValue: Bool { kind != .account }
}

/// Where an account sign-in stands.
public struct AccountSignIn: Decodable, Sendable, Equatable {
    public enum State: String, Sendable {
        case starting
        /// Show the page and the code.
        case waiting
        case signedIn = "signed-in"
        case failed
        case cancelled
    }

    public var state: State
    /// The page to open. Only an `https` address on xAI's own sites is kept; anything else
    /// is dropped, so Kip never opens a page your Mac didn't mean.
    public var url: URL?
    /// The code to enter there.
    public var code: String?
    public var problem: String?

    enum CodingKeys: String, CodingKey { case state, url, code, error }

    public init(state: State, url: URL? = nil, code: String? = nil, problem: String? = nil) {
        self.state = state
        self.url = url.flatMap(Self.safePage)
        self.code = code.flatMap(Self.safeCode)
        self.problem = problem
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let raw = try c.decodeIfPresent(String.self, forKey: .state) ?? ""
        state = State(rawValue: raw) ?? .failed
        url = (try c.decodeIfPresent(String.self, forKey: .url)).flatMap(URL.init(string:)).flatMap(Self.safePage)
        code = (try c.decodeIfPresent(String.self, forKey: .code)).flatMap(Self.safeCode)
        problem = try c.decodeIfPresent(String.self, forKey: .error)
    }

    public var isUnderWay: Bool { state == .starting || state == .waiting }

    static let pageHosts = ["x.ai", "grok.com", "x.com"]

    static func safePage(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased() else { return nil }
        let ok = pageHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        return ok ? url : nil
    }

    static func safeCode(_ code: String) -> String? {
        let ok = (4...24).contains(code.count) && code.unicodeScalars.allSatisfy {
            ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
        }
        return ok ? code : nil
    }
}

/// The reply to saving a key or token, or to removing one.
public struct SignInChange: Decodable, Sendable, Equatable {
    /// Something worth saying about a key that was saved anyway, such as an unusual start.
    public var warning: String?
    /// After removing: the key keeps working until it's deleted where it was made.
    public var note: String?
    public var status: SignInStatus?

    public init(warning: String? = nil, note: String? = nil, status: SignInStatus? = nil) {
        self.warning = warning
        self.note = note
        self.status = status
    }
}

/// `GET /v1/devices/this-mac`: where Kip on the Mac that runs the agent signs coding agents in.
struct ThisMac: Decodable {
    var signInURL: URL?
    enum CodingKeys: String, CodingKey { case signInURL = "sign_in_url" }

    /// Keys go only to this Mac itself: a plain `http` address on 127.0.0.1 or ::1 with a
    /// port and nothing else. Anything else is refused, whatever the agent says.
    static func loopback(_ url: URL?) -> URL? {
        guard let url, url.scheme == "http", url.user == nil, url.password == nil, url.port != nil,
              url.query == nil, url.fragment == nil,
              let host = url.host, host == "127.0.0.1" || host == "::1" || host == "[::1]",
              url.path.isEmpty || url.path == "/" else { return nil }
        return url
    }
}

import Foundation

/// How a coding agent on your Mac is signed in, and the ways it can be: `GET
/// /v1/coding-agents/{id}/sign-in`. Keys and tokens are only ever sent, never received: no
/// field here holds one.
public struct SignInStatus: Decodable, Sendable, Equatable {
    public var agent: String
    public var signedIn: Bool
    public var subscriptionSignedIn: Bool?
    public var methods: [SignInMethod]
    /// An account sign-in that has been started, if any.
    public var account: AccountSignIn?

    enum CodingKeys: String, CodingKey {
        case agent, methods, account
        case signedIn = "signed_in"
        case subscriptionSignedIn = "subscription_signed_in"
    }

    public init(agent: String, signedIn: Bool = false, subscriptionSignedIn: Bool? = nil, methods: [SignInMethod] = [], account: AccountSignIn? = nil) {
        self.agent = agent
        self.signedIn = signedIn
        self.subscriptionSignedIn = subscriptionSignedIn
        self.methods = methods
        self.account = account
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        agent = try c.decodeIfPresent(String.self, forKey: .agent) ?? ""
        signedIn = try c.decodeIfPresent(Bool.self, forKey: .signedIn) ?? false
        subscriptionSignedIn = try c.decodeIfPresent(Bool.self, forKey: .subscriptionSignedIn)
        methods = try c.decodeIfPresent([SignInMethod].self, forKey: .methods) ?? []
        account = try c.decodeIfPresent(AccountSignIn.self, forKey: .account)
    }

    /// Whether any auth is active (API-key/access-token or subscription).
    public var hasAnyAuth: Bool { signedIn || subscriptionSignedIn == true }

    /// Whether a subscription sign-in is active, either from `subscription_signed_in` or
    /// a signed-in `.subscription` method.
    public var isSubscriptionSignedIn: Bool {
        subscriptionSignedIn ?? methods.contains { $0.kind == .subscription && $0.signedIn }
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
        /// A browser-based subscription sign-in (Claude, Antigravity, Codex) started on your Mac.
        case subscription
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
    public var takesValue: Bool { kind == .key || kind == .token }

    /// Started on this Mac and completed in a browser.
    public var isBrowserFlow: Bool { kind == .account || kind == .subscription }
}

/// Where an account sign-in stands.
public struct AccountSignIn: Decodable, Sendable, Equatable {
    public enum State: String, Sendable {
        case starting
        case pending
        /// Show the page and the code.
        case waiting
        case needsCode = "needs_code"
        case signedIn = "signed-in"
        case failed
        case cancelled

        init?(wireValue: String) {
            switch wireValue.lowercased() {
            case "starting": self = .starting
            case "pending": self = .pending
            case "waiting": self = .waiting
            case "needs_code", "needs-code": self = .needsCode
            case "signed-in", "signed_in": self = .signedIn
            case "failed", "error": self = .failed
            case "cancelled", "canceled": self = .cancelled
            default: return nil
            }
        }
    }

    public var state: State
    /// The page to open. Only an `https` address on allowlisted provider domains is kept;
    /// anything else is dropped, so Kip never opens a page your Mac didn't mean.
    public var url: URL?
    /// The code to enter there.
    public var code: String?
    public var needsCode: Bool
    public var problem: String?

    enum CodingKeys: String, CodingKey {
        case state, status, url, page, code, error, problem
        case userCode = "user_code"
        case needsCode = "needs_code"
    }

    public init(state: State, url: URL? = nil, code: String? = nil, needsCode: Bool = false, problem: String? = nil) {
        self.state = state
        self.url = url.flatMap(Self.safePage)
        self.code = code.flatMap(Self.safeCode)
        self.needsCode = needsCode || state == .needsCode
        self.problem = problem
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func nonBlank(_ key: CodingKeys, trimmed: Bool = true) throws -> String? {
            guard let s = try c.decodeIfPresent(String.self, forKey: key) else { return nil }
            let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            return trimmed ? clean : s
        }
        let raw = try nonBlank(.state) ?? nonBlank(.status) ?? ""
        let parsedState = State(wireValue: raw) ?? .failed
        state = parsedState
        let rawURL = try nonBlank(.url) ?? nonBlank(.page)
        url = rawURL.flatMap(URL.init(string:)).flatMap(Self.safePage)
        let rawCode = try nonBlank(.code, trimmed: false) ?? nonBlank(.userCode, trimmed: false)
        code = rawCode.flatMap(Self.safeCode)
        let decodedNeedsCode = try c.decodeIfPresent(Bool.self, forKey: .needsCode) ?? false
        needsCode = decodedNeedsCode || parsedState == .needsCode
        problem = try nonBlank(.error, trimmed: false) ?? nonBlank(.problem, trimmed: false)
    }

    public var isUnderWay: Bool {
        state == .starting || state == .pending || state == .waiting || state == .needsCode
    }

    static let exactPageHosts = ["accounts.google.com"]
    static let pageHosts = ["x.ai", "grok.com", "x.com", "claude.ai", "claude.com", "anthropic.com", "chatgpt.com", "openai.com"]

    static func safePage(_ url: URL) -> URL? {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(),
              !host.isEmpty, !host.hasPrefix("."), !host.contains("..") else { return nil }
        if exactPageHosts.contains(host) { return url }
        let ok = pageHosts.contains { host == $0 || host.hasSuffix("." + $0) }
        return ok ? url : nil
    }

    static func safeCode(_ code: String) -> String? {
        let ok = (4...24).contains(code.count) && code.unicodeScalars.allSatisfy {
            ("A"..."Z").contains($0) || ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
        }
        return ok ? code : nil
    }
}

/// Describes a coding agent subscription that needs to be signed in before a conversation turn can run.
public struct SubscriptionSignInRequirement: Hashable, Sendable {
    public var agent: String
    public var message: String
    public var run: String?
    public var messageID: String?

    public init(agent: String, message: String, run: String? = nil, messageID: String? = nil) {
        self.agent = agent
        self.message = message
        self.run = run
        self.messageID = messageID
    }

    public var agentDisplayName: String { Self.agentDisplayName(for: agent) }
    public var preferredMethodID: String { Self.preferredMethodID(for: agent) }

    public static func agentDisplayName(for agent: String) -> String {
        switch agent.lowercased() {
        case "claude": return "Claude Code"
        case "agy": return "Antigravity"
        case "codex": return "Codex"
        case "grok": return "Grok Build"
        default: return agent.isEmpty ? "Coding Agent" : agent.capitalized
        }
    }

    public static func preferredMethodID(for agent: String) -> String {
        let lower = agent.lowercased()
        if lower == "grok" { return "grok-account" }
        return "\(lower)-subscription"
    }

    public static func extract(code: String?, agent: String?, error: String?, run: String? = nil, messageID: String? = nil) -> Self? {
        let trimmedError = error?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if code == "subscription_sign_in_required" {
            let resolvedAgent = safeAgent(agent) ?? extractAgent(from: trimmedError) ?? ""
            guard !resolvedAgent.isEmpty else { return nil }
            return Self(agent: resolvedAgent, message: trimmedError, run: run, messageID: messageID)
        }
        if let legacyAgent = extractAgent(from: trimmedError) {
            return Self(agent: legacyAgent, message: trimmedError, run: run, messageID: messageID)
        }
        return nil
    }

    private static func safeAgent(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty,
              trimmed.unicodeScalars.allSatisfy({
                  ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" || $0 == "-"
              }) else {
            return nil
        }
        return trimmed
    }

    private static func extractAgent(from text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let patterns = [
            #"exeat\s+login\s+([A-Za-z0-9_-]+)"#,
            #"subscription\s+agent\s+[`'\"]?agent/([A-Za-z0-9_-]+)(?:/[^\s`'\"]*)?[`'\"]?\s+is\s+not\s+signed\s+in"#
        ]
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: text, range: range),
                  match.numberOfRanges > 1,
                  let capture = Range(match.range(at: 1), in: text) else {
                continue
            }
            if let agent = safeAgent(String(text[capture])) {
                return agent
            }
        }
        return nil
    }
}

/// The reply to saving a key or token, or to removing one.
public struct SignInChange: Decodable, Sendable, Equatable {
    /// Something worth saying about a key that was saved anyway, such as an unusual start.
    public var warning: String?
    /// After removing: the key keeps working until it's deleted where it was made.
    public var note: String?
    public var status: SignInStatus?

    enum CodingKeys: String, CodingKey {
        case warning, note, status, agent, methods, account
        case signedIn = "signed_in"
        case subscriptionSignedIn = "subscription_signed_in"
    }

    public init(warning: String? = nil, note: String? = nil, status: SignInStatus? = nil) {
        self.warning = warning
        self.note = note
        self.status = status
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        warning = try c.decodeIfPresent(String.self, forKey: .warning)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        if let wrapped = try c.decodeIfPresent(SignInStatus.self, forKey: .status) {
            status = wrapped
        } else if c.contains(.methods) || (c.contains(.agent) && (c.contains(.signedIn) || c.contains(.subscriptionSignedIn) || c.contains(.account))) {
            status = try SignInStatus(from: decoder)
        } else {
            status = nil
        }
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

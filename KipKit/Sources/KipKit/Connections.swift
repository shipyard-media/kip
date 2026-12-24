import Foundation

/// GitHub as your Mac sees it (`GET /v1/connections/github`): whether Kip is signed in, as
/// whom, and which repositories you chose for Kip on GitHub.
public struct GitHubConnection: Decodable, Hashable, Sendable {
    public enum State: String, Hashable, Sendable {
        /// This copy of Kip can't connect to GitHub yet.
        case notSetUp = "not_set_up"
        case notConnected = "not_connected"
        /// Waiting for you to type the code on GitHub.
        case signingIn = "signing_in"
        case connected
        /// The sign-in ran out (GitHub keeps it for six months unused); sign in again.
        case needsSignIn = "needs_sign_in"
        case unknown
    }

    /// The code to type on GitHub, and where.
    public struct SignIn: Hashable, Sendable, Identifiable {
        public var code: String
        public var url: URL
        public var expires: Date?

        public init(code: String, url: URL, expires: Date? = nil) {
            self.code = code
            self.url = url
            self.expires = expires
        }

        public var id: String { code }
    }

    public var configured: Bool
    public var state: State
    /// Your GitHub user name.
    public var account: String?
    public var accountName: String?
    /// `owner/name`, the repositories you chose for Kip on GitHub.
    public var repositories: [String]
    public var repositoriesChecked: Date?
    /// Where you choose which repositories Kip may use.
    public var chooseRepositoriesURL: URL?
    public var signIn: SignIn?
    /// Why the last sign-in didn't finish, in plain words.
    public var problem: String?

    public init(configured: Bool = true, state: State, account: String? = nil, accountName: String? = nil, repositories: [String] = [], repositoriesChecked: Date? = nil, chooseRepositoriesURL: URL? = nil, signIn: SignIn? = nil, problem: String? = nil) {
        self.configured = configured
        self.state = state
        self.account = account
        self.accountName = accountName
        self.repositories = repositories
        self.repositoriesChecked = repositoriesChecked
        self.chooseRepositoriesURL = chooseRepositoriesURL
        self.signIn = signIn
        self.problem = problem
    }

    enum CodingKeys: String, CodingKey {
        case configured, state, account, repositories, error
        case accountName = "account_name"
        case repositoriesChecked = "repositories_checked"
        case installURL = "install_url"
        case signIn = "sign_in"
    }

    struct WireSignIn: Decodable {
        var code: String
        var url: String
        var expires: String?
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configured = try c.decodeIfPresent(Bool.self, forKey: .configured) ?? false
        state = State(rawValue: try c.decodeIfPresent(String.self, forKey: .state) ?? "") ?? .unknown
        account = try c.decodeIfPresent(String.self, forKey: .account)
        accountName = try c.decodeIfPresent(String.self, forKey: .accountName)
        repositories = try c.decodeIfPresent([String].self, forKey: .repositories) ?? []
        repositoriesChecked = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .repositoriesChecked))
        chooseRepositoriesURL = Self.githubURL(try c.decodeIfPresent(String.self, forKey: .installURL))
        problem = try c.decodeIfPresent(String.self, forKey: .error)
        if let wire = try c.decodeIfPresent(WireSignIn.self, forKey: .signIn), let url = Self.githubURL(wire.url) {
            signIn = SignIn(code: wire.code, url: url, expires: Timestamp.date(wire.expires))
        } else {
            signIn = nil
        }
    }

    /// Kip opens only GitHub's own pages from here, whatever the Mac sends.
    static func githubURL(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme == "https", url.host == "github.com" else { return nil }
        return url
    }

    public var isConnected: Bool { state == .connected }
}

/// Gmail and Google Calendar as your Mac sees them (`GET /v1/connections/google`). The sign-in
/// itself stays on the Mac: Kip opens Google's page, hands the address Google sends it back to
/// to the Mac, and the Mac keeps the tokens.
public struct GoogleConnection: Decodable, Hashable, Sendable {
    public enum State: String, Hashable, Sendable {
        /// This copy of Kip can't connect to Google yet.
        case notSetUp = "not_set_up"
        case notConnected = "not_connected"
        case signingIn = "signing_in"
        case connected
        /// Google signed Kip out; sign in again.
        case needsSignIn = "needs_sign_in"
        case unknown
    }

    /// Google's sign-in page, and the scheme it returns to.
    public struct SignIn: Hashable, Sendable {
        public var url: URL
        public var callbackScheme: String

        public init(url: URL, callbackScheme: String) {
            self.url = url
            self.callbackScheme = callbackScheme
        }
    }

    public var configured: Bool
    public var state: State
    /// The Google account's email.
    public var account: String?
    /// Whether you shared Gmail and Calendar on Google's page.
    public var mail: Bool
    public var calendar: Bool
    public var signIn: SignIn?
    /// Why the last sign-in didn't finish, in plain words.
    public var problem: String?

    public init(configured: Bool = true, state: State, account: String? = nil, mail: Bool = false, calendar: Bool = false, signIn: SignIn? = nil, problem: String? = nil) {
        self.configured = configured
        self.state = state
        self.account = account
        self.mail = mail
        self.calendar = calendar
        self.signIn = signIn
        self.problem = problem
    }

    enum CodingKeys: String, CodingKey {
        case configured, state, account, mail, calendar, error
        case signIn = "sign_in"
    }

    struct WireSignIn: Decodable {
        var authURL: String
        var callbackScheme: String
        enum CodingKeys: String, CodingKey {
            case authURL = "auth_url"
            case callbackScheme = "callback_scheme"
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        configured = try c.decodeIfPresent(Bool.self, forKey: .configured) ?? false
        state = State(rawValue: try c.decodeIfPresent(String.self, forKey: .state) ?? "") ?? .unknown
        account = try c.decodeIfPresent(String.self, forKey: .account)
        mail = try c.decodeIfPresent(Bool.self, forKey: .mail) ?? false
        calendar = try c.decodeIfPresent(Bool.self, forKey: .calendar) ?? false
        problem = try c.decodeIfPresent(String.self, forKey: .error)
        if let wire = try c.decodeIfPresent(WireSignIn.self, forKey: .signIn),
           let url = Self.signInURL(wire.authURL),
           Self.isCallbackScheme(wire.callbackScheme) {
            signIn = SignIn(url: url, callbackScheme: wire.callbackScheme)
        } else {
            signIn = nil
        }
    }

    /// Kip opens only Google's own sign-in page from here, whatever the Mac sends.
    static func signInURL(_ text: String) -> URL? {
        guard let url = URL(string: text), url.scheme == "https", url.host == "accounts.google.com",
              url.path.hasPrefix("/o/oauth2/") else { return nil }
        return url
    }

    /// Google's return scheme for an iOS client: `com.googleusercontent.apps.<id>`.
    static func isCallbackScheme(_ scheme: String) -> Bool {
        let prefix = "com.googleusercontent.apps."
        guard scheme.hasPrefix(prefix), scheme.count <= 140 else { return false }
        let id = scheme.dropFirst(prefix.count)
        return !id.isEmpty && id.unicodeScalars.allSatisfy {
            ($0.isASCII && CharacterSet.lowercaseLetters.contains($0)) || ($0.isASCII && CharacterSet.decimalDigits.contains($0)) || $0 == "-"
        }
    }

    public var isConnected: Bool { state == .connected }

    /// "Mail and Calendar", "Mail", or "Calendar": what Kip can use.
    public var sharedServices: String {
        switch (mail, calendar) {
        case (true, true): return String(localized: "Mail and Calendar")
        case (true, false): return String(localized: "Mail only")
        case (false, true): return String(localized: "Calendar only")
        case (false, false): return String(localized: "Nothing shared")
        }
    }
}

/// A pull request on GitHub, by repository and number.
public struct PullRequestRef: Hashable, Sendable, Identifiable {
    public var owner: String
    public var repo: String
    public var number: Int

    public init?(owner: String, repo: String, number: Int) {
        guard Self.isName(owner), Self.isName(repo), number > 0 else { return nil }
        self.owner = owner
        self.repo = repo
        self.number = number
    }

    public var id: String { "\(owner)/\(repo)#\(number)" }
    public var fullName: String { "\(owner)/\(repo)" }
    public var url: URL { URL(string: "https://github.com/\(owner)/\(repo)/pull/\(number)")! }

    /// Pull request links in a message, in order, each once.
    public static func find(in text: String) -> [PullRequestRef] {
        var found: [PullRequestRef] = []
        var rest = Substring(text)
        let marker = "https://github.com/"
        while let start = rest.range(of: marker) {
            rest = rest[start.upperBound...]
            let tail = rest.prefix { !$0.isWhitespace && !")]>\"'`".contains($0) }
            let parts = tail.split(separator: "/", omittingEmptySubsequences: false)
            if parts.count >= 4, parts[2] == "pull",
               let number = Int(parts[3].prefix { $0.isASCII && $0.isNumber }),
               let ref = PullRequestRef(owner: String(parts[0]), repo: String(parts[1]), number: number),
               !found.contains(ref) {
                found.append(ref)
            }
        }
        return found
    }

    /// GitHub's names: letters, digits, `-`, `_` and `.`, never `.` or `..` alone.
    static func isName(_ s: String) -> Bool {
        guard !s.isEmpty, s.count <= 100, s != ".", s != ".." else { return false }
        return s.unicodeScalars.allSatisfy {
            ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "-" || $0 == "_" || $0 == "."
        }
    }
}

/// Where a pull request stands, with its checks: `GET /v1/connections/github/pulls/{o}/{r}/{n}`.
public struct PullRequestStatus: Decodable, Hashable, Sendable {
    public struct Checks: Decodable, Hashable, Sendable {
        public var total: Int
        public var passed: Int
        public var failed: Int
        public var running: Int

        public init(total: Int = 0, passed: Int = 0, failed: Int = 0, running: Int = 0) {
            self.total = total
            self.passed = passed
            self.failed = failed
            self.running = running
        }
    }

    public var title: String
    public var state: String
    public var merged: Bool
    public var draft: Bool
    /// nil while GitHub is still working it out.
    public var mergeable: Bool?
    /// The commit checked by GitHub. Older agents return only the branch name in `head`.
    public private(set) var headSHA: String?
    public var head: String
    public var base: String
    public var checks: Checks

    public init(title: String, state: String = "open", merged: Bool = false, draft: Bool = false, mergeable: Bool? = true, head: String = "", headSHA: String? = nil, base: String = "", checks: Checks = Checks()) {
        self.title = title
        self.state = state
        self.merged = merged
        self.draft = draft
        self.mergeable = mergeable
        self.headSHA = headSHA.flatMap { Self.isCommitSHA($0) ? $0 : nil }
        self.head = head
        self.base = base
        self.checks = checks
    }

    enum CodingKeys: String, CodingKey { case title, state, merged, draft, mergeable, head, base, checks, headSHA = "head_sha" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        state = try c.decodeIfPresent(String.self, forKey: .state) ?? ""
        merged = try c.decodeIfPresent(Bool.self, forKey: .merged) ?? false
        draft = try c.decodeIfPresent(Bool.self, forKey: .draft) ?? false
        mergeable = try c.decodeIfPresent(Bool.self, forKey: .mergeable)
        let sha = try c.decodeIfPresent(String.self, forKey: .headSHA)
        headSHA = sha.flatMap { Self.isCommitSHA($0) ? $0 : nil }
        head = try c.decodeIfPresent(String.self, forKey: .head) ?? ""
        base = try c.decodeIfPresent(String.self, forKey: .base) ?? ""
        checks = try c.decodeIfPresent(Checks.self, forKey: .checks) ?? Checks()
    }

    static func isCommitSHA(_ value: String) -> Bool {
        value.utf8.count == 40 && value.allSatisfy { $0.isASCII && $0.isHexDigit }
    }

    public var isOpen: Bool { state == "open" && !merged }
    /// Whether Merge is worth offering. GitHub still has the last word.
    public var canMerge: Bool { headSHA != nil && isOpen && !draft && mergeable != false && checks.running == 0 && checks.failed == 0 }
}

/// A pull request the agent wants to open, shown on its approval card.
public struct PullRequestProposal: Decodable, Hashable, Sendable {
    public var repo: String
    public var title: String
    /// The start of the description.
    public var body: String
    public var head: String
    public var base: String
    public var draft: Bool

    public init(repo: String = "", title: String, body: String = "", head: String = "", base: String = "", draft: Bool = false) {
        self.repo = repo
        self.title = title
        self.body = body
        self.head = head
        self.base = base
        self.draft = draft
    }

    enum CodingKeys: String, CodingKey { case repo, title, body, head, base, draft }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        repo = try c.decodeIfPresent(String.self, forKey: .repo) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        body = try c.decodeIfPresent(String.self, forKey: .body) ?? ""
        head = try c.decodeIfPresent(String.self, forKey: .head) ?? ""
        base = try c.decodeIfPresent(String.self, forKey: .base) ?? ""
        draft = try c.decodeIfPresent(Bool.self, forKey: .draft) ?? false
    }
}

/// An online service the agent can use for you: a remote MCP server your Mac keeps, with its
/// web address and, if it needs one, an access token (`GET /v1/connections/mcp`). The token
/// stays on your Mac and is never sent back, so Kip only knows whether there is one. A paired
/// device gets the host alone, since an address can carry a secret.
public struct Connector: Decodable, Hashable, Sendable, Identifiable {
    /// The short name the agent knows it by, like `shop`.
    public var name: String
    /// The host, for showing: `mcp.shop.example`.
    public var host: String
    public var hasToken: Bool
    /// You signed in on the service's own page.
    public var signedIn: Bool
    /// The service wants you to sign in, or to sign in again.
    public var needsSignIn: Bool
    /// The service's own name, when it came from the list: "ClickUp".
    var serviceTitle: String?

    public var id: String { name }

    public init(name: String, host: String, hasToken: Bool, signedIn: Bool = false, needsSignIn: Bool = false, serviceTitle: String? = nil) {
        self.name = name
        self.host = host
        self.hasToken = hasToken
        self.signedIn = signedIn
        self.needsSignIn = needsSignIn
        self.serviceTitle = serviceTitle
    }

    enum CodingKeys: String, CodingKey {
        case name, url, host
        case hasToken = "has_token"
        case signedIn = "signed_in"
        case needsSignIn = "needs_sign_in"
        case serviceTitle = "title"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        let url = try c.decodeIfPresent(String.self, forKey: .url)
        host = try c.decodeIfPresent(String.self, forKey: .host)
            ?? url.flatMap { URL(string: $0)?.host } ?? ""
        hasToken = try c.decodeIfPresent(Bool.self, forKey: .hasToken) ?? false
        signedIn = try c.decodeIfPresent(Bool.self, forKey: .signedIn) ?? false
        needsSignIn = try c.decodeIfPresent(Bool.self, forKey: .needsSignIn) ?? false
        serviceTitle = try c.decodeIfPresent(String.self, forKey: .serviceTitle)
    }

    /// The name people see: "shop_pay" is "Shop Pay".
    public var title: String {
        serviceTitle ?? Self.listedTitles[name] ?? name.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// The services on the list, by the name the agent's tools for them start with, so a step
    /// or a card can say "Using Notion". Your Mac has the list itself, with the addresses.
    static let listedTitles: [String: String] = [
        "airtable": "Airtable", "clickup": "ClickUp", "cloudflare": "Cloudflare",
        "fireflies": "Fireflies", "granola": "Granola", "hugging_face": "Hugging Face",
        "intercom": "Intercom", "klaviyo": "Klaviyo", "linear": "Linear", "notion": "Notion",
        "sentry": "Sentry", "stripe": "Stripe", "supabase": "Supabase", "todoist": "Todoist",
        "webflow": "Webflow", "wix": "Wix",
    ]

    /// The listed service a tool belongs to: "Notion" for `notion.search` and `notion__search`.
    static func service(ofTool tool: String) -> String? {
        let name = tool.lowercased()
        guard let end = name.range(of: ".") ?? name.range(of: "__") else { return nil }
        return listedTitles[String(name[..<end.lowerBound])]
    }

    /// Names the agent keeps for its own tools; a connector can't use them.
    public static let reservedNames: Set<String> = [
        "exeat", "user", "transcript", "plan", "kip", "preview", "web", "schedule", "github",
        "google", "contacts", "notes", "reminders", "files", "shell", "memory", "coding_agent",
        "musterbook", "hashmark",
    ]

    /// A name your Mac takes, from what someone typed: lower-case letters, digits and `_`,
    /// starting with a letter, at most 32. "Shop Pay" becomes `shop_pay`. nil when nothing
    /// usable is left.
    public static func name(from typed: String) -> String? {
        var out = ""
        var lastWasGap = false
        for scalar in typed.lowercased().unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                if out.isEmpty, ("0"..."9").contains(scalar) { continue }
                out.unicodeScalars.append(scalar)
                lastWasGap = false
            } else if !out.isEmpty, !lastWasGap {
                out.append("_")
                lastWasGap = true
            }
        }
        out = String(out.prefix(32))
        while out.hasSuffix("_") { out.removeLast() }
        return out.isEmpty ? nil : out
    }

    /// A name fit to put in a path.
    static func isPlainName(_ name: String) -> Bool {
        Self.name(from: name) == name
    }

    /// Whether `typed` looks like a web address your Mac will take: `https://` and a host name
    /// on the internet (no IP address, `localhost` or `.local`).
    public static func looksLikeAddress(_ typed: String) -> Bool {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), host.contains("."), url.user == nil, url.password == nil
        else { return false }
        if host.hasSuffix(".local") || host.hasSuffix(".localhost") || host.contains(":") { return false }
        let isIPv4 = host.split(separator: ".").count == 4
            && host.split(separator: ".").allSatisfy { UInt8($0) != nil }
        return !isIPv4
    }
}

/// A service you can pick from the list and sign in to on its own page.
public struct ConnectorService: Decodable, Hashable, Sendable, Identifiable {
    /// The name its connector gets, like `notion`.
    public var id: String
    public var title: String
    /// What it's for, in a few words: "Pages and databases".
    public var about: String

    public init(id: String, title: String, about: String) {
        self.id = id
        self.title = title
        self.about = about
    }
}

/// Your Mac's connectors, and the services you can add (`GET /v1/connections/mcp`).
public struct ConnectorList: Decodable, Hashable, Sendable {
    public var servers: [Connector]
    /// nil on a Mac that can't sign in to services yet.
    public var services: [ConnectorService]?
    /// The service's page to open, when a sign-in was just started. nil when the service needs
    /// none, and it's ready to use.
    public var signInPage: URL?

    public init(servers: [Connector], services: [ConnectorService]? = nil, signInPage: URL? = nil) {
        self.servers = servers
        self.services = services
        self.signInPage = signInPage
    }

    enum CodingKeys: String, CodingKey {
        case servers, services
        case signIn = "sign_in"
    }

    private struct Page: Decodable {
        var authURL: String
        enum CodingKeys: String, CodingKey { case authURL = "auth_url" }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        servers = try c.decode([Connector].self, forKey: .servers)
        services = try c.decodeIfPresent([ConnectorService].self, forKey: .services)
        if let page = try c.decodeIfPresent(Page.self, forKey: .signIn) {
            // Only ever a web page, whatever the Mac sends.
            guard let url = URL(string: page.authURL), url.scheme?.lowercased() == "https",
                  url.host?.isEmpty == false else {
                throw DecodingError.dataCorruptedError(forKey: .signIn, in: c, debugDescription: "not a web page")
            }
            signInPage = url
        }
    }
}

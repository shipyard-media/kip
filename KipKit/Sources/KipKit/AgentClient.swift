import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a request to your Mac's agent failed, worded for the person reading it: it never
/// names the pieces the agent is built from. English for now; the app's String Catalog covers
/// the views.
public enum AgentError: LocalizedError, Equatable, Sendable {
    case notConnected
    /// The agent doesn't know this device's token (it was removed, or never paired).
    case unauthorized
    /// Only the Mac that runs the agent may do this (managing paired devices).
    case notAllowed
    /// The pairing code is wrong, used already, or out of date.
    case badCode
    case unreachable(String)
    /// The Mac's agent is too old to sign coding agents in from Kip.
    case signInUnavailable
    case server(Int, String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Kip isn't paired with your Mac yet."
        case .unauthorized:
            return "This device isn't paired with your Mac anymore. Pair it again from Kip on your Mac."
        case .notAllowed:
            return "Only Kip on your Mac can do that."
        case .badCode:
            return "That pairing code has expired or was already used. Show a new code on your Mac and try again."
        case .unreachable(let detail):
            return "Kip can't reach your Mac. " + detail
        case .signInUnavailable:
            return "Update Kip on this Mac to sign coding agents in from here."
        case .server(_, let message):
            return message
        case .badResponse:
            return "Your Mac sent something Kip doesn't understand. Updating Kip on both devices may help."
        }
    }
}

/// The calls Kip makes. `ChatStore` talks to this, so previews and tests can stand in a fake.
public protocol AgentService: Sendable {
    func health() async throws -> AgentHealth
    func conversations() async throws -> [ConversationSummary]
    func createConversation() async throws -> String
    func history(_ conv: String) async throws -> ConversationHistory
    /// Posts a message; returns the run it started.
    func send(_ text: String, to conv: String) async throws -> String
    func cancel(run: String) async throws
    func approvals() async throws -> [Approval]
    func approve(_ id: String) async throws
    func deny(_ id: String) async throws
    func answer(_ id: String, with text: String) async throws
    /// planloopd's live events, reconnecting as needed, until the task is cancelled.
    func events() -> AsyncStream<AgentStreamUpdate>
    /// The devices paired with your Mac. Only the Mac itself may ask (`AgentError.notAllowed`).
    func devices() async throws -> [PairedDevice]
    /// A new one-time code for pairing another device. Only the Mac itself may ask.
    func newPairingCode() async throws -> PairingOffer
    func removeDevice(_ id: String) async throws
    /// The coding agents your Mac can run, and which are on it.
    func codingAgents() async throws -> CodingAgentList
    /// Downloads one of them. Only the Mac itself may ask; it carries on in the background.
    func addCodingAgent(_ id: String) async throws
    /// Adds an agent from a recipe nobody has checked, once the person has agreed to that.
    func addUncheckedCodingAgent(recipe: String) async throws
    /// Downloads its newest release.
    func updateCodingAgent(_ id: String) async throws
    /// Removes it from your Mac. Its sign-in stays.
    func removeCodingAgent(_ id: String) async throws
    /// How an agent is signed in, and the ways it can be. Kip on the Mac only.
    func signInStatus(_ id: String) async throws -> SignInStatus
    /// Saves a key or token on your Mac. Kip on the Mac only; it goes to this Mac itself and
    /// never across the network.
    func signIn(_ id: String, method: String, value: String) async throws -> SignInChange
    /// Starts an account sign-in on your Mac; the status then shows a page and a code.
    func startAccountSignIn(_ id: String, method: String) async throws -> SignInStatus
    /// Forgets a saved key or token, or signs out of the account.
    func signOut(_ id: String, method: String) async throws -> SignInChange
}

public extension AgentService {
    func devices() async throws -> [PairedDevice] { throw AgentError.notAllowed }
    func newPairingCode() async throws -> PairingOffer { throw AgentError.notAllowed }
    func removeDevice(_ id: String) async throws { throw AgentError.notAllowed }
    func codingAgents() async throws -> CodingAgentList { throw AgentError.notAllowed }
    func addCodingAgent(_ id: String) async throws { throw AgentError.notAllowed }
    func addUncheckedCodingAgent(recipe: String) async throws { throw AgentError.notAllowed }
    func updateCodingAgent(_ id: String) async throws { throw AgentError.notAllowed }
    func removeCodingAgent(_ id: String) async throws { throw AgentError.notAllowed }
    func signInStatus(_ id: String) async throws -> SignInStatus { throw AgentError.notAllowed }
    func signIn(_ id: String, method: String, value: String) async throws -> SignInChange { throw AgentError.notAllowed }
    func startAccountSignIn(_ id: String, method: String) async throws -> SignInStatus { throw AgentError.notAllowed }
    func signOut(_ id: String, method: String) async throws -> SignInChange { throw AgentError.notAllowed }
}

/// A device paired with your Mac: `{id, name, admin, created, current}`.
public struct PairedDevice: Decodable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    /// The Mac that runs the agent; it can pair and remove the others.
    public var admin: Bool
    public var created: Date?
    /// Whether this is the device asking: the Mac you're using. nil from an agent too old to say.
    public var current: Bool?

    enum CodingKeys: String, CodingKey { case id, name, admin, created, current }

    /// The token everything shared before each device got its own.
    static let fromBeforeDevicesID = "dev_legacy"

    public init(id: String, name: String, admin: Bool = false, created: Date? = nil, current: Bool? = nil) {
        self.id = id
        self.name = name
        self.admin = admin
        self.created = created
        self.current = current
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        admin = try c.decodeIfPresent(Bool.self, forKey: .admin) ?? false
        created = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .created))
        current = try c.decodeIfPresent(Bool.self, forKey: .current)
    }

    /// A device paired with a link before each device had its own token.
    public var isFromBeforeDevices: Bool { id == Self.fromBeforeDevicesID }

    /// The name to show. The shared token from before is "Paired earlier", whatever the agent
    /// calls it.
    public var displayName: String {
        if isFromBeforeDevices { return String(localized: "Paired earlier") }
        return name.isEmpty ? String(localized: "Unnamed Device") : name
    }

    /// Every device but the one you're using can be removed. An agent that doesn't say which
    /// one that is gets the old rule: only devices that can't pair others.
    public var canBeRemoved: Bool {
        if let current { return !current }
        return !admin
    }
}

/// A one-time pairing code from `POST /v1/devices/pairing`: `{code, expires, url, link}`.
/// `link` is the `kip://pair?url=…&code=…` the QR code holds; it's missing when the agent
/// isn't listening for other devices.
public struct PairingOffer: Decodable, Hashable, Sendable, Identifiable {
    public var code: String
    public var id: String { code }
    public var expires: Date?
    public var link: String?

    enum CodingKeys: String, CodingKey { case code, expires, link }

    public init(code: String, expires: Date?, link: String?) {
        self.code = code
        self.expires = expires
        self.link = link
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        expires = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .expires))
        link = try c.decodeIfPresent(String.self, forKey: .link)
    }
}

/// What the event stream tells the app.
public enum AgentStreamUpdate: Sendable, Equatable {
    case connected
    case disconnected(String)
    case event(AgentEvent)
}

/// Talks to planloopd's HTTP API over the network listener (`PLANLOOP_LISTEN`).
public struct AgentClient: AgentService {
    public var address: AgentAddress
    private let session: URLSession

    public init(address: AgentAddress, session: URLSession? = nil) {
        self.address = address
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 20
            config.waitsForConnectivity = false
            config.httpAdditionalHeaders = ["Accept": "application/json"]
            self.session = URLSession(configuration: config)
        }
    }

    // MARK: Calls

    public func health() async throws -> AgentHealth {
        try await get("v1/health")
    }

    public func conversations() async throws -> [ConversationSummary] {
        struct List: Decodable { var conversations: [ConversationSummary] }
        return try await (get("v1/conversations") as List).conversations
    }

    public func createConversation() async throws -> String {
        struct Made: Decodable { var id: String }
        return try await (send("POST", "v1/conversations", body: [String: String]()) as Made).id
    }

    public func history(_ conv: String) async throws -> ConversationHistory {
        let safe = try Self.segment(conv)
        return try await get("v1/conversations/\(safe)/messages")
    }

    public func send(_ text: String, to conv: String) async throws -> String {
        struct Started: Decodable { var run: String }
        let safe = try Self.segment(conv)
        return try await (send("POST", "v1/conversations/\(safe)/messages", body: ["content": text]) as Started).run
    }

    public func cancel(run: String) async throws {
        let safe = try Self.segment(run)
        try await sendIgnoringReply("POST", "v1/runs/\(safe)/cancel")
    }

    public func approvals() async throws -> [Approval] {
        try await (get("v1/approvals") as ApprovalList).all
    }

    public func approve(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/approvals/\(safe)/approve")
    }

    public func deny(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/approvals/\(safe)/deny")
    }

    public func answer(_ id: String, with text: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/approvals/\(safe)/answer", body: ["text": text])
    }

    // MARK: Paired devices

    public func devices() async throws -> [PairedDevice] {
        struct List: Decodable { var devices: [PairedDevice] }
        return try await (get("v1/devices") as List).devices
    }

    public func newPairingCode() async throws -> PairingOffer {
        try await send("POST", "v1/devices/pairing", body: [String: String]())
    }

    public func removeDevice(_ id: String) async throws {
        let safe = try Self.segment(id)
        var request = makeRequest("DELETE", "v1/devices/\(safe)")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let response: URLResponse
        do {
            (_, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw AgentError.unreachable(error.localizedDescription)
        }
        try Self.check(response, body: nil)
    }

    // MARK: Coding agents

    public func codingAgents() async throws -> CodingAgentList {
        try await get("v1/coding-agents")
    }

    public func addCodingAgent(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/coding-agents", body: ["id": safe])
    }

    public func addUncheckedCodingAgent(recipe: String) async throws {
        struct Body: Encodable { var recipe: String; var unchecked = true }
        struct Anything: Decodable {}
        let _: Anything = try await send("POST", "v1/coding-agents", body: Body(recipe: recipe))
    }

    public func updateCodingAgent(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("POST", "v1/coding-agents/\(safe)/update")
    }

    public func removeCodingAgent(_ id: String) async throws {
        let safe = try Self.segment(id)
        try await sendIgnoringReply("DELETE", "v1/coding-agents/\(safe)")
    }

    // MARK: Signing coding agents in (Kip on the Mac only)

    /// Sign-ins go through a door planloopd opens on 127.0.0.1 alone, never through the
    /// address a phone uses, so a key never crosses the network. The door takes this Mac's
    /// own token; the agent refuses any other device.
    func signInDoor() async throws -> AgentClient {
        let mac: ThisMac = try await get("v1/devices/this-mac")
        guard let url = ThisMac.loopback(mac.signInURL) else { throw AgentError.signInUnavailable }
        return AgentClient(address: AgentAddress(url: url, token: address.token), session: session)
    }

    public func signInStatus(_ id: String) async throws -> SignInStatus {
        let safe = try Self.segment(id)
        return try await signInDoor().get("v1/coding-agents/\(safe)/sign-in")
    }

    public func signIn(_ id: String, method: String, value: String) async throws -> SignInChange {
        struct Body: Encodable { var method: String; var value: String }
        let safe = try Self.segment(id)
        let how = try Self.segment(method)
        return try await signInDoor().send("POST", "v1/coding-agents/\(safe)/sign-in", body: Body(method: how, value: value))
    }

    public func startAccountSignIn(_ id: String, method: String) async throws -> SignInStatus {
        struct Body: Encodable { var method: String }
        struct Started: Decodable { var account: AccountSignIn? }
        let safe = try Self.segment(id)
        let how = try Self.segment(method)
        let door = try await signInDoor()
        let _: Started = try await door.send("POST", "v1/coding-agents/\(safe)/sign-in", body: Body(method: how))
        return try await door.get("v1/coding-agents/\(safe)/sign-in")
    }

    public func signOut(_ id: String, method: String) async throws -> SignInChange {
        struct Nothing: Encodable {}
        let safe = try Self.segment(id)
        let how = try Self.segment(method)
        return try await signInDoor().send("DELETE", "v1/coding-agents/\(safe)/sign-in/\(how)", body: Nothing())
    }

    /// Trades a one-time code from your Mac's QR code for this device's own token, and returns
    /// the address to keep. Needs no token itself.
    public static func pair(_ invite: PairingInvite, name: String, session: URLSession? = nil) async throws -> AgentAddress {
        struct Body: Encodable { var code: String; var name: String }
        struct Paired: Decodable { var token: String }
        let client = AgentClient(address: AgentAddress(url: invite.url, token: ""), session: session)
        let paired: Paired = try await client.send("POST", "v1/pair", body: Body(code: invite.code, name: name))
        guard !paired.token.isEmpty else { throw AgentError.badResponse }
        return AgentAddress(url: invite.url, token: paired.token)
    }

    // MARK: Events

    public func events() -> AsyncStream<AgentStreamUpdate> {
        let request = makeRequest("GET", "v1/events", accept: "text/event-stream", timeout: 60 * 60 * 24)
        let session = self.session
        return AsyncStream { continuation in
            let task = Task {
                var backoff: UInt64 = 1
                while !Task.isCancelled {
                    do {
                        let (bytes, response) = try await session.bytes(for: request)
                        try Self.check(response, body: nil)
                        continuation.yield(.connected)
                        backoff = 1
                        var parser = ServerSentEventParser()
                        for try await byte in bytes {
                            if let sse = parser.feed(byte), let event = AgentEvent.decode(sse.data) {
                                continuation.yield(.event(event))
                            }
                        }
                        continuation.yield(.disconnected("The connection closed."))
                    } catch is CancellationError {
                        break
                    } catch let error as AgentError {
                        continuation.yield(.disconnected(error.localizedDescription))
                        if error == .unauthorized { break }
                    } catch {
                        if Task.isCancelled { break }
                        continuation.yield(.disconnected(error.localizedDescription))
                    }
                    try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
                    backoff = min(backoff * 2, 30)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: Plumbing

    /// Ids go into paths; planloop's are `c_…`, `r_…`, `tc_…`, exeat's similar. Refuse anything else.
    static func segment(_ id: String) throws -> String {
        let ok = !id.isEmpty && id.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
        }
        guard ok else { throw AgentError.badResponse }
        return id
    }

    func makeRequest(_ method: String, _ path: String, accept: String = "application/json", timeout: TimeInterval? = nil) -> URLRequest {
        var request = URLRequest(url: address.url.appending(path: path))
        request.httpMethod = method
        if !address.token.isEmpty {
            request.setValue("Bearer \(address.token)", forHTTPHeaderField: "Authorization")
        }
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let timeout { request.timeoutInterval = timeout }
        return request
    }

    private func get<T: Decodable>(_ path: String) async throws -> T {
        try await perform(makeRequest("GET", path))
    }

    private func send<T: Decodable, B: Encodable>(_ method: String, _ path: String, body: B) async throws -> T {
        var request = makeRequest(method, path)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return try await perform(request)
    }

    private func sendIgnoringReply(_ method: String, _ path: String, body: [String: String] = [:]) async throws {
        struct Anything: Decodable {}
        let _: Anything = try await send(method, path, body: body)
    }

    private func perform<T: Decodable>(_ request: URLRequest) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let error as URLError {
            throw AgentError.unreachable(error.localizedDescription)
        }
        try Self.check(response, body: data)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AgentError.badResponse
        }
    }

    /// The agent's errors are `{error, code?}`; the codes Kip knows become plain words, so a
    /// person never sees the agent's own wording for them.
    static func check(_ response: URLResponse, body: Data?) throws {
        guard let http = response as? HTTPURLResponse else { throw AgentError.badResponse }
        if (200..<300).contains(http.statusCode) { return }
        struct Problem: Decodable { var error: String?; var code: String? }
        let problem = body.flatMap { try? JSONDecoder().decode(Problem.self, from: $0) }
        switch problem?.code {
        case "bad_code": throw AgentError.badCode
        case "not_admin", "mac_only": throw AgentError.notAllowed
        case "unpaired": throw AgentError.unauthorized
        default: break
        }
        if http.statusCode == 401 { throw AgentError.unauthorized }
        let message = problem?.error ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
        throw AgentError.server(http.statusCode, message)
    }
}

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Why a request to planloopd failed, worded for the person reading it.
/// English for now; the app's String Catalog covers the views.
public enum AgentError: LocalizedError, Equatable, Sendable {
    case notConnected
    case unauthorized
    case unreachable(String)
    case server(Int, String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .notConnected:
            return "Kip isn't connected to your agent."
        case .unauthorized:
            return "Your agent didn't accept Kip's token. Pair again with planloopd --pair."
        case .unreachable(let detail):
            return "Kip can't reach your agent. " + detail
        case .server(_, let message):
            return message
        case .badResponse:
            return "Your agent sent something Kip doesn't understand."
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
        request.setValue("Bearer \(address.token)", forHTTPHeaderField: "Authorization")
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

    static func check(_ response: URLResponse, body: Data?) throws {
        guard let http = response as? HTTPURLResponse else { throw AgentError.badResponse }
        switch http.statusCode {
        case 200..<300:
            return
        case 401:
            throw AgentError.unauthorized
        default:
            struct Problem: Decodable { var error: String }
            let message = body.flatMap { try? JSONDecoder().decode(Problem.self, from: $0).error }
                ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            throw AgentError.server(http.statusCode, message)
        }
    }
}

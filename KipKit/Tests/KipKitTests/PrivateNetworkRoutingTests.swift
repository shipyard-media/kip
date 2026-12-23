import XCTest
@testable import KipKit

/// Every request to a Mac on the private network goes through the private network's session.
/// The system can't find a `ts.net` name, so one sent straight fails with "a server with the
/// specified hostname could not be found" while the rest of Kip works (deleting a conversation
/// did, on a phone away from home).
final class PrivateNetworkRoutingTests: XCTestCase {
    private let mac = AgentAddress(url: URL(string: "http://kip-studio.tail1234.ts.net")!, token: "t")

    override func setUp() {
        TailnetStub.reset()
    }

    private func client() -> AgentClient {
        AgentClient(address: mac, session: NoNameStub.session(), network: StubNetwork())
    }

    func testDeletingAConversationGoesOverThePrivateNetwork() async throws {
        try await client().deleteConversation("c_1")
        XCTAssertEqual(TailnetStub.seen(), ["DELETE /v1/conversations/c_1"])
    }

    func testRemovingAnAllowedSiteOrKindOfSoftwareGoesOverThePrivateNetwork() async throws {
        try await client().removeAllowedSite("example.com")
        try await client().removeAllowedSoftware("node")
        XCTAssertEqual(TailnetStub.seen(), ["DELETE /v1/sites/example.com", "DELETE /v1/installs/node"])
    }

    func testPhotosAndFilesGoOverThePrivateNetwork() async throws {
        let file = OutgoingAttachment(name: "n.txt", type: "text/plain", kind: .file, data: Data("hi".utf8))
        let sent = try await client().upload(file, to: "c_1")
        XCTAssertEqual(sent.id, "a_1")
        let back = try await client().attachmentData("a_1", in: "c_1")
        XCTAssertFalse(back.isEmpty)
        XCTAssertEqual(TailnetStub.seen(), ["POST /v1/conversations/c_1/attachments", "GET /v1/conversations/c_1/attachments/a_1"])
    }

    func testAnAddressOffThePrivateNetworkGoesStraight() async throws {
        let local = AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: "t"),
                                session: TailnetStub.session(), network: FailingNetwork())
        try await local.deleteConversation("c_2")
        XCTAssertEqual(TailnetStub.seen(), ["DELETE /v1/conversations/c_2"])
    }

    func testTheSystemsWordingNeverShows() async {
        do {
            let straight = AgentClient(address: mac, session: NoNameStub.session(), network: nil)
            try await straight.deleteConversation("c_1")
            XCTFail("expected an error")
        } catch {
            let text = (error as? LocalizedError)?.errorDescription ?? ""
            XCTAssertEqual(text, "Kip can't reach your Mac. Make sure your Mac is on, awake and connected to the internet, then try again.")
            XCTAssertFalse(text.contains("hostname"))
        }
    }

    func testReasonsInPlainWords() {
        // Another test's helpers may be starting; these are the words when nothing is.
        let was = LocalServicesActivity.comingUp
        LocalServicesActivity.comingUp = false
        defer { LocalServicesActivity.comingUp = was }
        XCTAssertEqual(AgentError.reason(for: .notConnectedToInternet, onThisMac: false),
                       "This device is offline. Check Wi-Fi or cellular data, then try again.")
        XCTAssertEqual(AgentError.reason(for: .timedOut, onThisMac: false),
                       "Make sure your Mac is on, awake and connected to the internet, then try again.")
        XCTAssertEqual(AgentError.reason(for: .cannotConnectToHost, onThisMac: true),
                       "Kip's agent on this Mac isn't answering. Quit Kip and open it again.")
        let loopback = AgentError.couldNotReach(URLError(.cannotConnectToHost), at: URL(string: "http://127.0.0.1:7878")!)
        XCTAssertEqual(loopback, .unreachable("Kip's agent on this Mac isn't answering. Quit Kip and open it again."))
        // While Kip starts or restarts its own services, it's reconnecting: no advice to quit (kip#150).
        LocalServicesActivity.comingUp = true
        XCTAssertEqual(AgentError.reason(for: .cannotConnectToHost, onThisMac: true),
                       "Kip is restarting its services on this Mac and reconnects by itself in a moment.")
        XCTAssertEqual(AgentError.reason(for: .timedOut, onThisMac: false),
                       "Make sure your Mac is on, awake and connected to the internet, then try again.")
    }
}

private struct StubNetwork: PrivateNetwork {
    func session() async throws -> URLSession { TailnetStub.session() }
}

private struct FailingNetwork: PrivateNetwork {
    func session() async throws -> URLSession { throw AgentError.privateNetworkOff }
}

/// The private network: answers like the agent and notes what it was asked.
private final class TailnetStub: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [String] = []

    static func reset() { lock.withLock { log = [] } }
    static func seen() -> [String] { lock.withLock { log } }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [TailnetStub.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let method = request.httpMethod ?? "GET"
        let path = request.url?.path() ?? ""
        Self.lock.withLock { Self.log.append("\(method) \(path)") }
        let body: Data
        if method == "POST", path.hasSuffix("/attachments") {
            body = Data(#"{"id":"a_1","name":"n.txt","type":"text/plain","size":2,"kind":"file"}"#.utf8)
        } else if method == "GET" {
            body = Data("hi".utf8)
        } else {
            body = Data("{}".utf8)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// The system's own network, which can't find a name under `ts.net`.
private final class NoNameStub: URLProtocol {
    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NoNameStub.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
    }

    override func stopLoading() {}
}

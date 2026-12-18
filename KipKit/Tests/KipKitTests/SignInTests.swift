import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import KipKit

final class SignInTests: XCTestCase {
    /// What the Mac sends for `GET /v1/coding-agents/grok/sign-in` while an account sign-in waits.
    let waiting = #"""
    {"agent":"grok","signed_in":false,
     "methods":[
       {"id":"grok-account","kind":"account","title":"xAI account","help":"For a SuperGrok plan.","signed_in":false},
       {"id":"xai","kind":"key","title":"xAI API key","help":"Create one at console.x.ai.","prefix":"xai-","signed_in":false},
       {"id":"later","kind":"something-new","title":"Later","signed_in":true}],
     "account":{"state":"waiting","url":"https://accounts.x.ai/device?x=1","code":"ABCD-1234"}}
    """#

    func testReadsTheWaysToSignIn() throws {
        let status = try JSONDecoder().decode(SignInStatus.self, from: Data(waiting.utf8))
        XCTAssertEqual(status.agent, "grok")
        XCTAssertFalse(status.signedIn)
        XCTAssertEqual(status.methods.map(\.id), ["grok-account", "xai", "later"])
        XCTAssertEqual(status.methods[0].kind, .account)
        XCTAssertFalse(status.methods[0].takesValue)
        XCTAssertEqual(status.methods[1].prefix, "xai-")
        XCTAssertTrue(status.methods[1].takesValue)
        XCTAssertNil(status.methods[0].prefix)
        // A kind Kip doesn't know yet is treated as a key to paste.
        XCTAssertEqual(status.methods[2].kind, .key)
        XCTAssertTrue(status.isWaiting)
        XCTAssertEqual(status.account?.url?.host, "accounts.x.ai")
        XCTAssertEqual(status.account?.code, "ABCD-1234")
    }

    func testOnlyOpensXAIPagesAndShowsPlainCodes() throws {
        func account(_ json: String) throws -> AccountSignIn {
            try JSONDecoder().decode(AccountSignIn.self, from: Data(json.utf8))
        }
        let bad = [
            #"{"state":"waiting","url":"http://accounts.x.ai/device"}"#,
            #"{"state":"waiting","url":"https://x.ai.example.com/device"}"#,
            #"{"state":"waiting","url":"https://evilx.ai/device"}"#,
            #"{"state":"waiting","url":"https://me@accounts.x.ai/device"}"#,
            #"{"state":"waiting","url":"https://accounts.x.ai:8443/device"}"#,
        ]
        for json in bad { XCTAssertNil(try account(json).url, json) }
        XCTAssertNotNil(try account(#"{"state":"waiting","url":"https://grok.com/login"}"#).url)
        XCTAssertNil(try account(#"{"state":"waiting","code":"abc<script>"}"#).code)
        XCTAssertNil(try account(#"{"state":"waiting","code":"AB"}"#).code)
        let failed = try account(#"{"state":"failed","error":"It took too long."}"#)
        XCTAssertEqual(failed.state, .failed)
        XCTAssertEqual(failed.problem, "It took too long.")
        XCTAssertFalse(failed.isUnderWay)
        XCTAssertEqual(try account(#"{"state":"signed-in"}"#).state, .signedIn)
    }

    func testSavingAndRemovingRepliesDecode() throws {
        let saved = try JSONDecoder().decode(SignInChange.self, from: Data(#"""
        {"agent":"claude","saved":"anthropic","warning":null,
         "status":{"agent":"claude","signed_in":true,"methods":[{"id":"anthropic","kind":"key","title":"Anthropic API key","signed_in":true}],"account":null}}
        """#.utf8))
        XCTAssertNil(saved.warning)
        XCTAssertEqual(saved.status?.signedIn, true)
        let removed = try JSONDecoder().decode(SignInChange.self, from: Data(#"{"removed":true,"note":"Removed. The key keeps working until you delete it where you made it."}"#.utf8))
        XCTAssertTrue(removed.note?.hasPrefix("Removed.") ?? false)
    }

    func testKeysGoOnlyToThisMacsOwnDoor() {
        let good = ["http://127.0.0.1:51234", "http://127.0.0.1:51234/", "http://[::1]:9000"]
        for s in good { XCTAssertNotNil(ThisMac.loopback(URL(string: s)), s) }
        let bad = [
            "https://127.0.0.1:51234", "http://127.0.0.1", "http://localhost:51234",
            "http://192.168.1.4:51234", "http://my-mac.tail1234.ts.net:7878", "http://127.0.0.1.example.com:80",
            "http://u:p@127.0.0.1:51234", "http://127.0.0.1:51234/v1", "http://127.0.0.1:51234/?x=1",
        ]
        for s in bad { XCTAssertNil(ThisMac.loopback(URL(string: s)), s) }
        XCTAssertNil(ThisMac.loopback(nil))
    }

    func testAKeyIsSentToTheDoorNotTheAddressPhonesUse() async throws {
        StubProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: config)
        let client = AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: "mac-token"), session: session)

        let change = try await client.signIn("claude", method: "anthropic", value: "sk-ant-api-test")
        XCTAssertEqual(change.status?.signedIn, true)

        let seen = StubProtocol.seen()
        XCTAssertEqual(seen.map(\.url), ["http://127.0.0.1:7878/v1/devices/this-mac", "http://127.0.0.1:51234/v1/coding-agents/claude/sign-in"])
        XCTAssertEqual(seen.map(\.token), ["Bearer mac-token", "Bearer mac-token"])
        XCTAssertFalse(seen[0].body.contains("sk-ant"), "the key never goes to the address phones use")
        XCTAssertTrue(seen[1].body.contains("sk-ant-api-test"))
    }

    func testAnAgentWithoutTheDoorSaysToUpdate() async {
        StubProtocol.reset(door: nil)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let client = AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: "t"), session: URLSession(configuration: config))
        do {
            _ = try await client.signIn("claude", method: "anthropic", value: "sk-ant-api-test")
            XCTFail("should refuse")
        } catch {
            XCTAssertEqual(error as? AgentError, .signInUnavailable)
        }
        XCTAssertEqual(StubProtocol.seen().count, 1, "nothing is sent once the door is missing")
    }

    @MainActor
    func testOtherDevicesCantSignIn() async {
        let store = ChatStore(service: DemoAgent())
        do {
            _ = try await store.signIn("claude", method: "anthropic", value: "x")
            XCTFail("the demo agent has no Mac")
        } catch {
            XCTAssertEqual(error as? AgentError, .notAllowed)
        }
    }
}

/// Answers like planloopd on the Mac: `this-mac` points at a loopback door, which saves the key.
final class StubProtocol: URLProtocol {
    struct Seen { var url: String; var token: String; var body: String }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [Seen] = []
    nonisolated(unsafe) private static var door: String? = "http://127.0.0.1:51234"

    static func reset(door: String? = "http://127.0.0.1:51234") {
        lock.lock(); defer { lock.unlock() }
        log = []
        self.door = door
    }

    static func seen() -> [Seen] {
        lock.lock(); defer { lock.unlock() }
        return log
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(buffer, count: n)
            }
            stream.close()
        }
        let url = request.url?.absoluteString ?? ""
        Self.lock.lock()
        Self.log.append(Seen(url: url, token: request.value(forHTTPHeaderField: "Authorization") ?? "", body: String(decoding: body, as: UTF8.self)))
        let door = Self.door
        Self.lock.unlock()

        let reply: String
        if url.hasSuffix("/v1/devices/this-mac") {
            reply = door.map { #"{"sign_in_url":"\#($0)"}"# } ?? #"{"sign_in_url":null}"#
        } else {
            reply = #"{"agent":"claude","saved":"anthropic","warning":null,"status":{"agent":"claude","signed_in":true,"methods":[],"account":null}}"#
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

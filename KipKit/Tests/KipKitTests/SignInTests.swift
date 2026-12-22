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
        XCTAssertNil(removed.status)

        // DELETE /v1/coding-agents/{id}/sign-in/{method} returning top-level SignInStatus JSON.
        let topLevelStatus = try JSONDecoder().decode(SignInChange.self, from: Data(#"""
        {"agent":"claude","signed_in":false,"subscription_signed_in":false,"methods":[{"id":"claude-subscription","kind":"subscription","title":"Claude subscription","signed_in":false}],"account":null}
        """#.utf8))
        XCTAssertNil(topLevelStatus.warning)
        XCTAssertNil(topLevelStatus.note)
        XCTAssertEqual(topLevelStatus.status?.agent, "claude")
        XCTAssertEqual(topLevelStatus.status?.subscriptionSignedIn, false)
        XCTAssertEqual(topLevelStatus.status?.methods.map(\.id), ["claude-subscription"])

        // Removed with agent id but no methods/status must still leave status nil so caller reloads.
        let removedWithAgentOnly = try JSONDecoder().decode(SignInChange.self, from: Data(#"{"agent":"claude","removed":true,"note":"Removed."}"#.utf8))
        XCTAssertEqual(removedWithAgentOnly.note, "Removed.")
        XCTAssertNil(removedWithAgentOnly.status)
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

    func testRemoteAgentsCannotDiscoverASignInDoor() async {
        for host in ["192.168.1.4", "127.0.0.1.example.com", "0.0.0.0"] {
            StubProtocol.reset()
            let client = StubProtocol.agent(host: host)
            do {
                _ = try await client.signIn("claude", method: "anthropic", value: "test")
                XCTFail("accepted remote agent")
            } catch {
                XCTAssertEqual(error as? AgentError, .notAllowed)
            }
            XCTAssertTrue(StubProtocol.seen().isEmpty)
        }
    }

    func testSignInRequestsRefuseRedirects() async throws {
        // The same stub redirects an ordinary session when no credential policy is applied.
        StubProtocol.reset(redirectPath: "/control")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let session = URLSession(configuration: config)
        _ = try await session.data(from: URL(string: "http://127.0.0.1/control")!)
        XCTAssertEqual(StubProtocol.seen().last?.url, "http://redirect.invalid/")

        for action in ["discover", "save", "start", "remove", "status"] {
            let path = action == "discover" ? "/v1/devices/this-mac" : "/v1/coding-agents/"
            StubProtocol.reset(redirectPath: path)
            let client = StubProtocol.agent()
            do {
                switch action {
                case "start": _ = try await client.startAccountSignIn("claude", method: "account")
                case "remove": _ = try await client.signOut("claude", method: "key")
                case "status": _ = try await client.signInStatus("claude")
                default: _ = try await client.signIn("claude", method: "key", value: "test")
                }
                XCTFail("accepted redirect for \(action)")
            } catch {
                guard case .server(307, _) = error as? AgentError else {
                    return XCTFail("unexpected error for \(action): \(error)")
                }
            }
            XCTAssertEqual(StubProtocol.seen().count, action == "discover" ? 1 : 2)
            XCTAssertFalse(StubProtocol.seen().contains { $0.url.contains("redirect.invalid") })
        }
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

    func testDecodesSubscriptionSignInFieldsAndLegacyCompatibility() throws {
        let json = #"""
        {
          "agent": "claude",
          "signed_in": false,
          "subscription_signed_in": true,
          "methods": [
            {"id": "claude-subscription", "kind": "subscription", "title": "Claude subscription", "help": "Sign in with Claude.", "signed_in": true},
            {"id": "anthropic", "kind": "key", "title": "Anthropic API key", "prefix": "sk-ant-", "signed_in": false}
          ],
          "account": {
            "status": "needs_code",
            "url": "https://claude.ai/oauth/authorize?client_id=123",
            "user_code": "abcd-1234",
            "needs_code": true
          }
        }
        """#
        let status = try JSONDecoder().decode(SignInStatus.self, from: Data(json.utf8))
        XCTAssertFalse(status.signedIn)
        XCTAssertEqual(status.subscriptionSignedIn, true)
        XCTAssertTrue(status.isSubscriptionSignedIn)
        XCTAssertTrue(status.hasAnyAuth)
        XCTAssertEqual(status.methods[0].kind, .subscription)
        XCTAssertFalse(status.methods[0].takesValue)
        XCTAssertTrue(status.methods[0].isBrowserFlow)
        XCTAssertEqual(status.account?.state, .needsCode)
        XCTAssertEqual(status.account?.needsCode, true)
        XCTAssertEqual(status.account?.code, "abcd-1234")
        XCTAssertEqual(status.account?.url?.host, "claude.ai")
        XCTAssertTrue(status.isWaiting)

        // Alternative spellings: page, problem, needs-code, pending, signed_in, canceled.
        let pending = try JSONDecoder().decode(AccountSignIn.self, from: Data(#"""
        {"status":"pending","page":"https://accounts.google.com/o/oauth2/v2/auth","problem":"temporary"}
        """#.utf8))
        XCTAssertEqual(pending.state, .pending)
        XCTAssertTrue(pending.isUnderWay)
        XCTAssertEqual(pending.url?.host, "accounts.google.com")
        XCTAssertEqual(pending.problem, "temporary")

        let needsDash = try JSONDecoder().decode(AccountSignIn.self, from: Data(#"{"status":"needs-code"}"#.utf8))
        XCTAssertEqual(needsDash.state, .needsCode)
        XCTAssertTrue(needsDash.needsCode)

        let signedUnderscore = try JSONDecoder().decode(AccountSignIn.self, from: Data(#"{"status":"signed_in"}"#.utf8))
        XCTAssertEqual(signedUnderscore.state, .signedIn)
        XCTAssertFalse(signedUnderscore.isUnderWay)

        let canceled = try JSONDecoder().decode(AccountSignIn.self, from: Data(#"{"status":"canceled"}"#.utf8))
        XCTAssertEqual(canceled.state, .cancelled)

        // Empty/whitespace primary keys fall back to alternate keys.
        let emptyFallback = try JSONDecoder().decode(AccountSignIn.self, from: Data(#"""
        {"state":"","status":"pending","url":"   ","page":"https://claude.com/oauth","code":" ","user_code":"EFGH-5678","error":"","problem":"try again"}
        """#.utf8))
        XCTAssertEqual(emptyFallback.state, .pending)
        XCTAssertEqual(emptyFallback.url?.absoluteString, "https://claude.com/oauth")
        XCTAssertEqual(emptyFallback.code, "EFGH-5678")
        XCTAssertEqual(emptyFallback.problem, "try again")
    }

    func testSafePageAllowsProviderHostsAndRejectsUnsafeURLs() throws {
        func decodedURL(_ raw: String) throws -> URL? {
            let json = #"{"state":"waiting","url":"\#(raw)"}"#
            return try JSONDecoder().decode(AccountSignIn.self, from: Data(json.utf8)).url
        }

        let allowed = [
            "https://accounts.google.com/o/oauth2/v2/auth",
            "https://claude.ai/oauth/authorize",
            "https://claude.com/oauth",
            "https://console.anthropic.com/login",
            "https://anthropic.com/oauth",
            "https://chatgpt.com/auth/login",
            "https://auth.openai.com/authorize",
            "https://openai.com/login",
            "https://accounts.x.ai/device",
            "https://grok.com/login",
            "https://x.com/i/oauth2/authorize",
        ]
        for url in allowed {
            XCTAssertNotNil(try decodedURL(url), "expected allowed URL: \(url)")
        }

        let rejected = [
            "http://claude.ai/oauth/authorize",
            "javascript:alert(1)",
            "https://localhost/oauth",
            "https://127.0.0.1/oauth",
            "https://user@claude.ai/oauth",
            "https://u:p@auth.openai.com/oauth",
            "https://claude.ai:8443/oauth",
            "https://evil.google.com/oauth",
            "https://claude.ai.evil.com/oauth",
            "https://evil-claude.ai/oauth",
            "https://.claude.ai/oauth",
            "https://claude..ai/oauth",
            "https://not-openai.com/oauth",
        ]
        for url in rejected {
            XCTAssertNil(try decodedURL(url), "expected rejected URL: \(url)")
        }
    }

    func testSubscriptionHTTPSubmitCodeAndCancelOnly() async throws {
        // Direct SignInStatus reply on startAccountSignIn + submitSignInCode.
        let statusReply = #"""
        {"agent":"claude","signed_in":false,"subscription_signed_in":false,
         "methods":[{"id":"claude-subscription","kind":"subscription","title":"Claude","signed_in":false}],
         "account":{"status":"needs_code","url":"https://claude.ai/oauth","needs_code":true}}
        """#
        StubProtocol.reset(reply: statusReply)
        let client = StubProtocol.agent()

        let started = try await client.startAccountSignIn("claude", method: "claude-subscription")
        XCTAssertEqual(started.account?.state, .needsCode)
        // Did not need a fallback GET because methods were present.
        XCTAssertEqual(StubProtocol.seen().map(\.url), [
            "http://127.0.0.1:7878/v1/devices/this-mac",
            "http://127.0.0.1:51234/v1/coding-agents/claude/sign-in",
        ])

        StubProtocol.reset(reply: statusReply)
        let submitted = try await client.submitSignInCode("claude", method: "claude-subscription", code: "  code-123  ")
        XCTAssertEqual(submitted.account?.state, .needsCode)
        let submitSeen = StubProtocol.seen()
        XCTAssertEqual(submitSeen.last?.method, "POST")
        XCTAssertTrue(submitSeen.last?.body.contains("\"code\":\"code-123\"") ?? false)

        // Empty code fails locally without hitting the network, with code-entry guidance (not pairing badCode).
        StubProtocol.reset()
        do {
            _ = try await client.submitSignInCode("claude", method: "claude-subscription", code: "   ")
            XCTFail("expected error")
        } catch {
            XCTAssertNotEqual(error as? AgentError, .badCode)
            XCTAssertEqual(error as? AgentError, .server(400, "Enter the code shown in your browser."))
        }
        XCTAssertTrue(StubProtocol.seen().isEmpty)

        // cancelOnly=true encodes ?cancel_only=true as an actual query parameter.
        StubProtocol.reset(reply: #"{"removed":false,"note":"Cancelled"}"#)
        let change = try await client.signOut("claude", method: "claude-subscription", cancelOnly: true)
        XCTAssertEqual(change.note, "Cancelled")
        let cancelSeen = StubProtocol.seen()
        XCTAssertEqual(cancelSeen.last?.method, "DELETE")
        XCTAssertEqual(cancelSeen.last?.url, "http://127.0.0.1:51234/v1/coding-agents/claude/sign-in/claude-subscription?cancel_only=true")
    }

    func testAgentClientCheckParsesSubscriptionSignInRequiredAndPolicy409() throws {
        let url = URL(string: "http://127.0.0.1:7878/v1/conversations/c/messages")!
        func makeResp(_ status: Int) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        }

        // Structured 409.
        XCTAssertThrowsError(try AgentClient.check(
            makeResp(409),
            body: Data(#"{"code":"subscription_sign_in_required","agent":"agy","error":"Not signed in"}"#.utf8)
        )) { error in
            XCTAssertEqual(error as? AgentError, .subscriptionSignInRequired(agent: "agy", message: "Not signed in"))
        }

        // Legacy 409 wording.
        XCTAssertThrowsError(try AgentClient.check(
            makeResp(409),
            body: Data(#"{"error":"subscription agent `agent/codex/gpt-6` is not signed in"}"#.utf8)
        )) { error in
            XCTAssertEqual(error as? AgentError, .subscriptionSignInRequired(agent: "codex", message: "subscription agent `agent/codex/gpt-6` is not signed in"))
        }

        // Non-subscription 409 (e.g. POST /sign-in policy not loaded) remains AgentError.server(409, ...).
        XCTAssertThrowsError(try AgentClient.check(
            makeResp(409),
            body: Data(#"{"error":"agent agy is not in the loaded exeat policy"}"#.utf8)
        )) { error in
            guard case .server(409, let msg) = error as? AgentError else {
                return XCTFail("expected server(409), got \(error)")
            }
            XCTAssertTrue(msg.contains("loaded exeat policy"))
        }
    }
}

/// Answers like planloopd on the Mac: `this-mac` points at a loopback door, which saves the key.
final class StubProtocol: URLProtocol {
    struct Seen { var url: String; var method: String?; var token: String; var body: String }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [Seen] = []
    nonisolated(unsafe) private static var door: String? = "http://127.0.0.1:51234"

    nonisolated(unsafe) private static var reply: String?
    nonisolated(unsafe) private static var redirectPath: String?

    static func reset(door: String? = "http://127.0.0.1:51234", reply: String? = nil, redirectPath: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        log = []
        self.door = door
        self.reply = reply
        self.redirectPath = redirectPath
    }

    static func agent(host: String = "127.0.0.1") -> AgentClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        config.timeoutIntervalForRequest = 3
        config.timeoutIntervalForResource = 5
        return AgentClient(address: AgentAddress(url: URL(string: "http://\(host):7878")!, token: "test"),
                           session: URLSession(configuration: config))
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
        Self.log.append(Seen(url: url, method: request.httpMethod, token: request.value(forHTTPHeaderField: "Authorization") ?? "", body: String(decoding: body, as: UTF8.self)))
        let door = Self.door
        let stubReply = Self.reply
        let redirect = Self.redirectPath.map { url.contains($0) } ?? false
        Self.lock.unlock()

        if redirect {
            var target = request
            target.url = URL(string: "http://redirect.invalid/")
            let response = HTTPURLResponse(url: request.url!, statusCode: 307, httpVersion: "HTTP/1.1",
                                           headerFields: ["Location": target.url!.absoluteString])!
            client?.urlProtocol(self, wasRedirectedTo: target, redirectResponse: response)
            // If the delegate declines, finish the original request with the 307.
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        let reply: String
        if url.hasSuffix("/v1/devices/this-mac") {
            reply = door.map { #"{"sign_in_url":"\#($0)"}"# } ?? #"{"sign_in_url":null}"#
        } else if let stubReply {
            reply = stubReply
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

import XCTest
@testable import KipKit

final class AgentWordsTests: XCTestCase {
    /// Words a Kip user should never see from their Mac.
    private let leaks = ["planloop", "exeat", "musterbook", "sandbox", "proxy", "policy", "config", "alias", "403", "502"]

    private func assertPlain(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let l = text.lowercased()
        for leak in leaks {
            XCTAssertFalse(l.contains(leak), "\(leak) in \(text)", file: file, line: line)
        }
    }

    func testErrorsThatNameTheBuildingBlocksBecomePlainWords() {
        let cases: [(String, String)] = [
            ("planloopd is shutting down", "restarting"),
            ("conversation conv_01JF8Q2K7Z already has a running run run_01JF8Q2K7Z", "still working"),
            ("unknown model alias `f/claude`; config.yaml has: local/coder", "isn't set up"),
            ("model alias `f/claude` needs exeat egress (E1) for anthropic, and exeat does not offer it right now", "account or key"),
            ("cannot reach local/coder (connection refused); trying f/claude", "couldn't reach the model"),
            ("no config.yaml at /Users/me/Planloop/config.yaml; run `planloop init` to write one", "settings"),
            ("The run ended with 2 plan step(s) still open or unproven (a; b), so its step is not ticked.", "finish every step"),
            ("exeat could not reach the provider (HTTP 502 Bad Gateway)", "couldn't reach the model"),
            ("fetch failed: proxy said 403 Forbidden", "isn't allowed"),
        ]
        for (raw, want) in cases {
            let got = AgentWords.error(raw)
            assertPlain(got)
            XCTAssertTrue(got.contains(want), "\(raw) became \(got)")
        }
    }

    func testOnlyARefusedSiteReadsAsOne() {
        let site = "isn't allowed"
        XCTAssertTrue(AgentWords.error("exeat's policy denied example.com").contains(site))
        for raw in ["container run --env http_proxy=http://192.0.2.1:3128 failed: image not found",
                    "container run failed: Error: image not found",
                    "apple container refused: pf is disabled. Run `sudo exeat setup-firewall`.",
                    "this daemon's policy has no 'claude' agent"] {
            let got = AgentWords.error(raw)
            assertPlain(got)
            XCTAssertFalse(got.contains(site), "\(raw) became \(got)")
        }
    }

    func testASignInThatFailsNeverBlamesASite() {
        let cases: [(String, String)] = [
            ("container run --env http_proxy=http://192.0.2.1:3128 failed: image not found", "workspace isn't ready"),
            ("apple container refused: pf is disabled. Run `sudo exeat setup-firewall`.", "workspace isn't ready"),
            ("Coding agents aren't available right now: the sandbox on this Mac isn't running", "workspace isn't ready"),
            ("fetch failed: proxy said 403 Forbidden", "couldn't start"),
            ("the sign-in CLI couldn't start: No such file or directory", "couldn't start"),
            ("the sign-in couldn't start", "couldn't start"),
            ("the sign-in didn't finish", "didn't finish"),
            ("", "couldn't start"),
        ]
        for (raw, want) in cases {
            let got = AgentWords.signInError(raw)
            assertPlain(got)
            XCTAssertTrue(got.contains(want), "\(raw) became \(got)")
        }
        XCTAssertEqual(AgentWords.signInError("paste the authorization code"), "paste the authorization code")
    }

    func testPlainErrorsAreShownAsTheyAre() {
        XCTAssertEqual(AgentWords.error("content is empty"), "content is empty")
        XCTAssertEqual(AgentWords.error("cancelled by you"), "cancelled by you")
        XCTAssertEqual(AgentWords.error("  "), "Something went wrong.")
    }

    func testServerErrorsUseThePlainWords() {
        let e = AgentError.server(503, "planloopd is shutting down")
        XCTAssertEqual(e.errorDescription, AgentWords.error("planloopd is shutting down"))
    }

    // kip#146: a model service's raw reply never reaches the card, and the card only suggests
    // sending again when that could work.
    func testAServicesRawReplyIsNeverShown() {
        let services: [(String, String, String)] = [
            ("Anthropic", "anthropic", #"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#),
            ("OpenAI", "openai", #"{"error":{"message":"Incorrect API key provided: sk-...","type":"invalid_request_error","code":"invalid_api_key"}}"#),
            ("xAI", "xai", #"{"code":"invalid-argument","error":"Incorrect API key provided. You can obtain an API key from https://console.x.ai."}"#),
            ("Google Gemini", "gemini", #"{"error":{"code":400,"message":"API key not valid.","status":"INVALID_ARGUMENT"}}"#),
            ("OpenRouter", "openrouter", #"{"error":{"message":"No auth credentials found","code":401}}"#),
        ]
        for (name, hint, body) in services {
            for code in [400, 401, 403, 429, 500] {
                let raw = "model server answered \(code) from \(hint): \(body)"
                let shown = AgentWords.error(raw)
                XCTAssertFalse(shown.contains("{"), "\(name) \(code): \(shown)")
                XCTAssertFalse(shown.contains("http"), "\(name) \(code): \(shown)")
                XCTAssertFalse(shown.contains("\(code)"), "\(name) \(code): \(shown)")
                XCTAssertTrue(shown.contains(name), "\(name) \(code): \(shown)")
                XCTAssertEqual(AgentWords.canRetry(shown), code == 500, "\(name) \(code): \(shown)")
            }
        }
    }

    // kip#237: when the Mac didn't start the reply, no service saw the message, so none is named.
    func testAMessageStoppedOnTheMacBlamesNoService() {
        let cases: [(String, String, Bool)] = [
            ("Claude Code couldn't start on this Mac (the task is 8237 bytes; the limit is 8192).", "too long", true),
            ("Claude Code couldn't start on this Mac (this daemon's policy has no 'claude' agent).", "couldn't start this reply", true),
            ("Antigravity couldn't start on this Mac.", "couldn't start this reply", true),
            ("Claude Code couldn't start because the sandbox on this Mac isn't running. Opening Kip on the Mac starts it again.", "workspace", false),
            ("Claude Code couldn't start because Kip's workspace isn't fully set up on this Mac. Open Doctor in Kip on the Mac to finish.", "orkspace", false),
            ("Codex isn't added on this Mac yet. It can be added under Coding in Kip's settings.", "isn't added on", false),
        ]
        for (raw, want, neverLeft) in cases {
            // With the words in front that an older Mac adds, and without.
            for text in [raw, "model server answered 400: \(raw)", "model server answered 500: \(raw)"] {
                let shown = AgentWords.error(text)
                assertPlain(shown)
                XCTAssertTrue(shown.contains(want), "\(text) became \(shown)")
                XCTAssertEqual(AgentWords.neverLeftTheMac(shown), neverLeft, shown)
                for name in ["Anthropic", "Google", "OpenAI", "xAI", "turned this request down", "bytes", "8192"] {
                    XCTAssertFalse(shown.contains(name), "\(name) in \(shown)")
                }
            }
        }
        XCTAssertTrue(AgentWords.canRetry(AgentWords.error("Claude Code couldn't start on this Mac (the task is 8237 bytes; the limit is 8192).")))
    }

    func testARealRefusalKeepsItsWords() {
        let shown = AgentWords.error(#"model server answered 400: {"type":"error","error":{"type":"invalid_request_error","message":"claude: messages are malformed"}}"#)
        XCTAssertEqual(shown, "Anthropic turned this request down. Pick another model, or say it a different way.")
        XCTAssertFalse(AgentWords.neverLeftTheMac(shown))
    }

    func testARefusedKeySaysWhichServiceAndWhatToDo() {
        let shown = AgentWords.error(#"model server answered 400: {"code":"invalid-argument","error":"Incorrect API key provided. You can obtain an API key from https://console.x.ai."}"#)
        XCTAssertTrue(shown.contains("xAI"), shown)
        XCTAssertTrue(shown.contains("key"), shown)
        XCTAssertFalse(AgentWords.canRetry(shown))
    }

    func testADroppedConnectionStillSuggestsSendingAgain() {
        XCTAssertTrue(AgentWords.canRetry(AgentWords.error("connection refused")))
        XCTAssertTrue(AgentWords.canRetry(AgentWords.error("The answer was cut off.")))
    }
}

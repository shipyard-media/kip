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

    func testPlainErrorsAreShownAsTheyAre() {
        XCTAssertEqual(AgentWords.error("content is empty"), "content is empty")
        XCTAssertEqual(AgentWords.error("cancelled by you"), "cancelled by you")
        XCTAssertEqual(AgentWords.error("  "), "Something went wrong.")
    }

    func testServerErrorsUseThePlainWords() {
        let e = AgentError.server(503, "planloopd is shutting down")
        XCTAssertEqual(e.errorDescription, AgentWords.error("planloopd is shutting down"))
    }
}

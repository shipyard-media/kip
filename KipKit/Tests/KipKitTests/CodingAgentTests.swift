import XCTest
@testable import KipKit

final class CodingAgentTests: XCTestCase {
    /// What your Mac sends for `GET /v1/coding-agents`.
    let sample = #"""
    {"agents":[
      {"id":"claude","name":"Claude Code","description":"Anthropic's coding agent.","kind":"built-in","checked":true,"added":false,"signed_in":false,"default":false,"state":"adding"},
      {"id":"grok","name":"Grok Build","description":"xAI's coding agent.","kind":"built-in","checked":true,"added":true,"signed_in":true,"default":true,"state":"added"},
      {"id":"opencode","name":"OpenCode","kind":"add-on","checked":true,"added":false,"signed_in":true,"default":false,"state":"failed","error":"no network","local_models":true},
      {"id":"mine","name":"Mine","kind":"add-on","checked":false,"added":true,"state":"something-new"}
    ],"default":"grok"}
    """#

    func testReadsTheListInPlainNames() throws {
        let list = try JSONDecoder().decode(CodingAgentList.self, from: Data(sample.utf8))
        XCTAssertEqual(list.defaultID, "grok")
        XCTAssertEqual(list.sorted.map(\.id), ["grok", "claude", "opencode", "mine"])
        let grok = list.sorted[0]
        XCTAssertEqual(grok.name, "Grok Build")
        XCTAssertTrue(grok.isDefault && grok.added && grok.signedIn && grok.startsPicked)
        XCTAssertEqual(list.agents[0].state, .adding)
        XCTAssertTrue(list.isAdding)
        let open = list.agents[2]
        XCTAssertEqual(open.kind, .addOn)
        XCTAssertEqual(open.state, .failed)
        XCTAssertEqual(open.problem, "no network")
        XCTAssertFalse(open.startsPicked)
        // A state Kip doesn't know yet falls back to what `added` says.
        XCTAssertEqual(list.agents[3].state, .added)
        XCTAssertFalse(list.agents[3].checked)
    }

    func testAgentsThatCantSayStillDecode() throws {
        let agent = try JSONDecoder().decode(CodingAgent.self, from: Data(#"{"id":"x"}"#.utf8))
        XCTAssertEqual(agent.name, "x")
        XCTAssertEqual(agent.kind, .addOn)
        XCTAssertEqual(agent.state, .notAdded)
        XCTAssertFalse(agent.checked)
    }
}

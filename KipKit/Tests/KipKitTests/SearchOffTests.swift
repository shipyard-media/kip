import XCTest
@testable import KipKit

/// The line under a reply that needed the web while search was off (kip#225).
final class SearchOffTests: XCTestCase {
    private let failed = WorkStep(id: "1", run: "r", tool: "web.search", ok: false, finished: true)

    private func line(_ state: String?, reply: String = "It opens at 9.", steps: [WorkStep]? = nil, isOwner: Bool = true, isMac: Bool = true) -> SearchOff? {
        SearchOff.line(for: reply, steps: steps ?? [failed], state: state, isOwner: isOwner, isMac: isMac)
    }

    func testAKeyCanBeAddedOnTheMacByItsOwner() {
        for state in ["no_key", "key_refused"] {
            XCTAssertEqual(line(state, reply: "The class is about $90."), SearchOff(words: "These prices are estimates. Web search is off.", canTurnOn: true))
        }
        XCTAssertEqual(line("no_key")?.words, "Kip couldn\u{2019}t check this online. Web search is off.")
        XCTAssertEqual(line("no_key", isMac: false)?.canTurnOn, false)
        XCTAssertEqual(line("no_key", isMac: false)?.words.hasSuffix("in Kip on your Mac."), true)
        // Someone who doesn't own the Mac just sees that it's off.
        XCTAssertEqual(line("no_key", isOwner: false), SearchOff(words: "Kip couldn\u{2019}t check this online. Web search is off.", canTurnOn: false))
    }

    func testNoButtonWhereSettingsCantHelp() {
        XCTAssertEqual(line("blocked")?.canTurnOn, false)
        XCTAssertEqual(line("unavailable")?.canTurnOn, false)
    }

    func testNothingToSay() {
        XCTAssertNil(line("on"))
        XCTAssertNil(line(nil), "an older Mac doesn't say")
        XCTAssertNil(line("no_key", steps: []))
        XCTAssertNil(line("no_key", steps: [WorkStep(id: "2", run: "r", tool: "files.read", ok: false, finished: true)]))
        XCTAssertNil(line("no_key", steps: [failed, WorkStep(id: "2", run: "r", tool: "web.search", ok: true, finished: true)]))
    }
}

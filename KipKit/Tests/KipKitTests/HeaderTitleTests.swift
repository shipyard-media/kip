import XCTest
@testable import KipKit

final class HeaderTitleTests: XCTestCase {
    func testNotSetUpHasNoTitle() {
        for name in [nil, "Juno"] {
            XCTAssertEqual(HeaderTitle.list(isSetUp: false, agentName: name), .none)
        }
    }

    func testSetUpWithoutAgentShowsConversations() {
        for name in [nil, "", "  \n", "\n"] {
            XCTAssertEqual(HeaderTitle.list(isSetUp: true, agentName: name), .conversations)
        }
    }

    func testAgentNameIsTrimmed() {
        XCTAssertEqual(HeaderTitle.list(isSetUp: true, agentName: "  Juno "), .agent("Juno"))
    }

    func testLongAgentNameIsCapped() {
        let limit = String(repeating: "a", count: 32)
        XCTAssertEqual(HeaderTitle.list(isSetUp: true, agentName: limit), .agent(limit))
        XCTAssertEqual(HeaderTitle.list(isSetUp: true, agentName: limit + "12345678"), .agent(limit + "…"))
    }

    func testEmojiNameCountsGraphemes() {
        let limit = String(repeating: "👩🏽‍🚀", count: 32)
        XCTAssertEqual(HeaderTitle.list(isSetUp: true, agentName: limit), .agent(limit))
        XCTAssertEqual(HeaderTitle.list(isSetUp: true, agentName: limit + "!"), .agent(limit + "…"))
    }

    func testNeverReturnsStaticAppName() {
        for name in [nil, "", " ", "Juno", "kip", "Kip"] {
            let title = HeaderTitle.list(isSetUp: true, agentName: name)
            XCTAssertEqual(title == .agent("Kip"), name == "Kip")
        }
    }
}

import XCTest
@testable import KipKit

@MainActor
final class LastSaidTests: XCTestCase {
    private func said(_ role: ChatMessage.Role, _ text: String, _ kind: ChatMessage.Kind = .message) -> ChatMessage {
        ChatMessage(id: UUID().uuidString, role: role, text: text, kind: kind)
    }

    func testKipsLastWordsWithoutMarkdown() {
        let messages = [
            said(.user, "How full is the backup disk?"),
            said(.assistant, "Let me look."),
            said(.assistant, "It has **50 GB** left.\n\n- Photos: 80 GB"),
            said(.user, "Thanks"),
        ]
        XCTAssertEqual(LastSaid().line(for: "c", in: messages), "It has 50 GB left. Photos: 80 GB")
    }

    func testYourWordsUntilKipAnswers() {
        XCTAssertEqual(LastSaid().line(for: "c", in: [said(.user, "Plan a trip")]), "Plan a trip")
        XCTAssertNil(LastSaid().line(for: "c", in: []))
        XCTAssertNil(LastSaid().line(for: "c", in: [said(.assistant, " \n")]))
    }

    func testWhatBecameOfAReplyIsNotSaid() {
        XCTAssertEqual(LastSaid().line(for: "c", in: [said(.assistant, "Half an answer"), said(.assistant, "Stopped", .stopped)]),
                       "Half an answer")
    }

    func testATableIsLeftOutUnlessItIsAllThereIs() {
        XCTAssertEqual(LastSaid.plain("Here they are:\n\n| Name | Price |\n|---|---|\n| A | $1 |"), "Here they are:")
        XCTAssertFalse(LastSaid.plain("| Name | Price |\n|---|---|\n| A | $1 |").isEmpty)
    }

    func testADocumentShowsTheWordsBeforeItElseItsName() {
        XCTAssertEqual(LastSaid.plain("Seven days, two cities.\n\n# \u{1F4C4} A Week in Japan\n\nDay one."), "Seven days, two cities.")
        XCTAssertEqual(LastSaid.plain("# \u{1F4C4} A Week in Japan\n\nDay one."), "A Week in Japan")
    }

    func testANewAnswerReplacesTheOneKept() {
        let last = LastSaid()
        XCTAssertEqual(last.line(for: "c", in: [said(.assistant, "One")]), "One")
        XCTAssertEqual(last.line(for: "c", in: [said(.assistant, "Two")]), "Two")
        XCTAssertLessThanOrEqual(LastSaid.plain(String(repeating: "word ", count: 900)).count, 160)
    }
}

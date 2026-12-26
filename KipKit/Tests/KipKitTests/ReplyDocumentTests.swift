import XCTest
@testable import KipKit

/// Really long answers as a document (kip#230).
@MainActor
final class ReplyDocumentTests: XCTestCase {
    private let sentence = "The zoo takes most of Saturday, so Sunday stays slow and easy for everyone. "

    private func paragraphs(_ count: Int) -> String {
        (0..<count).map { "Part \($0). \(sentence)\(sentence)".trimmingCharacters(in: .whitespaces) }.joined(separator: "\n\n")
    }

    func testAnOrdinaryAnswerStaysInTheChat() {
        XCTAssertNil(ReplyDocument.find(in: "Paris."))
        XCTAssertNil(ReplyDocument.find(in: paragraphs(4)))
        XCTAssertNil(ReplyDocument.find(in: "## Plan\n\n- one\n- two\n\n```\nls\n```"), "a heading or code alone doesn't make it long")
    }

    func testALongAnswerBecomesOneOnceItIsComplete() throws {
        let text = "I'd do the zoo on Saturday. Keep Sunday for the beach.\n\n## Saturday\n\n" + paragraphs(8)
        XCTAssertNil(ReplyDocument.find(in: text, isWriting: true))
        let found = try XCTUnwrap(ReplyDocument.find(in: text))
        XCTAssertEqual(found.lead, "I'd do the zoo on Saturday. Keep Sunday for the beach.")
        XCTAssertEqual(found.document.title, "Saturday")
        XCTAssertEqual(found.document.text, text, "no words are lost")
        XCTAssertEqual(found.document.whole, text)
    }

    func testItsFirstHeadingIsTheTitleAndIsNotSaidTwice() throws {
        let found = try XCTUnwrap(ReplyDocument.find(in: "# San Diego **weekend**\n\n" + paragraphs(8)))
        XCTAssertEqual(found.document.title, "San Diego weekend")
        XCTAssertTrue(found.document.text.hasPrefix("Part 0"))
        XCTAssertTrue(found.document.whole.hasPrefix("# San Diego"))
        XCTAssertTrue(found.lead.hasPrefix("Part 0"))
    }

    func testWithoutAHeadingTheTitleIsAFewWords() throws {
        let found = try XCTUnwrap(ReplyDocument.find(in: paragraphs(9)))
        XCTAssertLessThanOrEqual(found.document.title.count, 42)
        XCTAssertFalse(found.document.title.isEmpty)
    }

    func testALongFirstParagraphGivesThreeSentences() throws {
        let found = try XCTUnwrap(ReplyDocument.find(in: "One is first. Two is next. Three is last. Four is extra.\n\n" + paragraphs(8)))
        XCTAssertEqual(found.lead, "One is first. Two is next. Three is last.")
    }

    func testWhatWasAskedForInTheChatStaysThere() {
        let draft = (0..<12).map { _ in "> \(sentence)\(sentence)" }.joined(separator: "\n>\n")
        XCTAssertNil(ReplyDocument.find(in: "Here's the message:\n\n\(draft)\n\nWant it shorter?"))
        XCTAssertNil(ReplyDocument.find(in: "Run this:\n\n```\n" + (0..<40).map { "echo step \($0) of this long script" }.joined(separator: "\n") + "\n```"))
        XCTAssertNil(ReplyDocument.find(in: paragraphs(8) + "\n\n- [ ] Tent\n- [ ] Headlamp"), "a list to tick needs its card")
    }

    // MARK: Written apart

    private let apart = "I'd do the zoo on Saturday.\n\n# \u{1F4C4} San Diego weekend\n\nEverything is a short drive apart.\n\n## Saturday\n\n- Start at the zoo"

    func testKipCanWriteTheTwoApart() throws {
        let found = try XCTUnwrap(ReplyDocument.find(in: apart))
        XCTAssertEqual(found.lead, "I'd do the zoo on Saturday.")
        XCTAssertEqual(found.document.title, "San Diego weekend")
        XCTAssertEqual(found.document.text, "Everything is a short drive apart.\n\n## Saturday\n\n- Start at the zoo")
        XCTAssertEqual(found.document.whole, "# San Diego weekend\n\n\(found.document.text)")
        XCTAssertEqual(found.document.minutes, 1)
        XCTAssertNil(ReplyDocument.find(in: "```\n# \u{1F4C4} Not this\n```"))
    }

    func testItOpensWhileItIsWritten() throws {
        let start = "I'd do the zoo on Saturday.\n\n# \u{1F4C4} San Diego weekend"
        let found = try XCTUnwrap(ReplyDocument.find(in: start, isWriting: true))
        XCTAssertEqual(found.document.title, "San Diego weekend")
        XCTAssertEqual(found.document.text, "")
        // And it's part of the answer, whatever comes after it.
        XCTAssertFalse(ReplyTurn.canBeProgress(apart))
    }

    func testCopyTakesTheWholeDocument() {
        let reply = ChatMessage(id: "1", role: .assistant, text: apart, run: "r")
        XCTAssertTrue(ReplySegments.replyText(run: "r", in: [reply]).hasPrefix("# San Diego weekend\n\nEverything"))
    }

    func testOnlyTheNewestHasACard() {
        func says(_ id: String, _ text: String) -> ChatMessage { ChatMessage(id: id, role: .assistant, text: text, run: id) }
        let index = DocumentIndex()
        let other = "Here.\n\n# \u{1F4C4} Packing\n\nTwo bags."
        let messages = [says("1", apart), says("2", "Sure."), says("3", other), says("4", apart + "\n- See the pandas"), says("5", apart)]
        XCTAssertEqual(index.newer(in: messages), ["1": "5", "4": "5"])
        XCTAssertEqual(index.newer(in: Array(messages.prefix(4))), ["1": "4"])
    }
}

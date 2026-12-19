import XCTest
@testable import KipKit

@MainActor
final class ReplySegmentsTests: XCTestCase {
    func testBottomPaddingAssistant() {
        // Assistant: grouped gets paragraph gap, ungrouped gets full gap.
        XCTAssertEqual(ReplySegments.bottomPadding(role: .assistant, groupedWithNext: true), 12)
        XCTAssertEqual(ReplySegments.bottomPadding(role: .assistant, groupedWithNext: false), 16)
    }

    func testBottomPaddingUser() {
        // User and other roles unchanged.
        XCTAssertEqual(ReplySegments.bottomPadding(role: .user, groupedWithNext: true), 2)
        XCTAssertEqual(ReplySegments.bottomPadding(role: .user, groupedWithNext: false), 10)
    }

    func testReplyTextJoinsSegments() {
        let msgs: [ChatMessage] = [
            ChatMessage(id: "1", role: .assistant, text: "First", run: "r", segment: 1),
            ChatMessage(id: "2", role: .assistant, text: "Second", run: "r", segment: 2),
            ChatMessage(id: "3", role: .user, text: "User", run: "r"), // ignored
            ChatMessage(id: "4", role: .assistant, text: "", run: "r", segment: 3), // empty ignored
            ChatMessage(id: "5", role: .assistant, text: "Third", run: "other", segment: 1), // other run ignored
        ]
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: msgs), "First\n\nSecond")
    }

    func testReplyTextSkipsDuplicatesPerSegment() {
        let msgs: [ChatMessage] = [
            ChatMessage(id: "1", role: .assistant, text: "Dup", run: "r", segment: 1),
            ChatMessage(id: "2", role: .assistant, text: "Dup", run: "r", segment: 1), // duplicate segment, ignored
            ChatMessage(id: "3", role: .assistant, text: "Diff", run: "r", segment: 2),
        ]
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: msgs), "Dup\n\nDiff")
    }

    func testReplyTextIgnoresEmptySegments() {
        let msgs: [ChatMessage] = [
            ChatMessage(id: "1", role: .assistant, text: "  \n  ", run: "r", segment: 1), // whitespace only
            ChatMessage(id: "2", role: .assistant, text: "Real", run: "r", segment: 2),
        ]
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: msgs), "Real")
    }

    func testReplyTextKeepsOrder() {
        let msgs: [ChatMessage] = [
            ChatMessage(id: "1", role: .assistant, text: "B", run: "r", segment: 2),
            ChatMessage(id: "2", role: .assistant, text: "A", run: "r", segment: 1),
        ]
        // Should be ordered by appearance, not segment id.
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: msgs), "B\n\nA")
    }

    func testReplyTextNoSegments() {
        let msgs: [ChatMessage] = [
            ChatMessage(id: "1", role: .assistant, text: "One", run: "r"),
            ChatMessage(id: "2", role: .assistant, text: "Two", run: "r"),
        ]
        // Without segments, it still joins all non-empty assistant messages.
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: msgs), "One\n\nTwo")
    }
}

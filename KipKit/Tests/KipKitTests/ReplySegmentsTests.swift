import XCTest
@testable import KipKit

final class ReplySegmentsTests: XCTestCase {
    private let sampleAttachment = Attachment(id: "att_1", name: "shot.png", type: "image/png", size: 1200, kind: .image)

    func testBottomPaddingSameRunReplySegmentsGetsParagraphGap() {
        let seg1 = ChatMessage(id: "1", role: .assistant, text: "Checking.", run: "r1")
        let seg2 = ChatMessage(id: "2", role: .assistant, text: "Done.", run: "r1")
        XCTAssertEqual(ReplySegments.bottomPadding(after: seg1, next: seg2, groupedWithNext: true), 8)
        XCTAssertEqual(ReplySegments.bottomPadding(after: seg2, next: nil, groupedWithNext: false), 16)
    }

    func testBottomPaddingNonSegmentAssistantPairsStayTightlyGrouped() {
        let reply = ChatMessage(id: "r", role: .assistant, text: "Here is the answer.", run: "r1")
        let file = ChatMessage(id: "f", role: .assistant, text: "Screenshot", run: "r1", attachments: [sampleAttachment])
        let note = ChatMessage(id: "n", role: .assistant, text: "Working on it", run: "r1", kind: .note)
        let question = ChatMessage(id: "q", role: .assistant, text: "Which branch?", run: "r1", kind: .question)
        let otherRun = ChatMessage(id: "o", role: .assistant, text: "Next run.", run: "r2")

        XCTAssertEqual(ReplySegments.bottomPadding(after: file, next: reply, groupedWithNext: true), 2)
        XCTAssertEqual(ReplySegments.bottomPadding(after: note, next: reply, groupedWithNext: true), 2)
        XCTAssertEqual(ReplySegments.bottomPadding(after: question, next: reply, groupedWithNext: true), 2)
        XCTAssertEqual(ReplySegments.bottomPadding(after: reply, next: otherRun, groupedWithNext: true), 2)
    }

    func testBottomPaddingUserRowsUnchanged() {
        let u1 = ChatMessage(id: "u1", role: .user, text: "Hi", run: "r1")
        let u2 = ChatMessage(id: "u2", role: .user, text: "Again", run: "r2")
        XCTAssertEqual(ReplySegments.bottomPadding(after: u1, next: u2, groupedWithNext: true), 2)
        XCTAssertEqual(ReplySegments.bottomPadding(after: u2, next: nil, groupedWithNext: false), 10)
    }

    func testReplyTextJoinsMultipleSegments() {
        let msgs: [ChatMessage] = [
            ChatMessage(id: "1", role: .user, text: "Prompt", run: "r"),
            ChatMessage(id: "2", role: .assistant, text: "Part one", run: "r", segment: 1),
            ChatMessage(id: "3", role: .assistant, text: "Part two", run: "r", segment: 2),
        ]
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: msgs), "Part one\n\nPart two")
    }

    func testReplyTextIgnoresOtherRunsAndNonReplyRows() {
        let msgs: [ChatMessage] = [
            ChatMessage(id: "1", role: .assistant, text: "Other run", run: "r_other", segment: 1),
            ChatMessage(id: "2", role: .assistant, text: "Mid-run note", run: "r", kind: .note),
            ChatMessage(id: "3", role: .assistant, text: "Here's the screenshot", run: "r", attachments: [sampleAttachment]),
            ChatMessage(id: "4", role: .assistant, text: "Question?", run: "r", kind: .question),
            ChatMessage(id: "5", role: .assistant, text: "Part one", run: "r", segment: 1),
            ChatMessage(id: "6", role: .assistant, text: "Part two", run: "r", segment: 2),
        ]
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: msgs), "Part one\n\nPart two")
    }

    func testReplyTextIgnoresEmptySegments() {
        let msgs: [ChatMessage] = [
            ChatMessage(id: "1", role: .assistant, text: "  \n  ", run: "r", segment: 1),
            ChatMessage(id: "2", role: .assistant, text: "Real", run: "r", segment: 2),
        ]
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: msgs), "Real")
    }

    func testReplyTextKeepsOrder() {
        let msgs: [ChatMessage] = [
            ChatMessage(id: "1", role: .assistant, text: "B", run: "r", segment: 2),
            ChatMessage(id: "2", role: .assistant, text: "A", run: "r", segment: 1),
        ]
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: msgs), "B\n\nA")
    }

    func testReplyTextWorksForHistoryAndOlderPlanloopdWithoutSegments() {
        let msgs: [ChatMessage] = [
            ChatMessage(id: "c#1", role: .assistant, text: "One", run: "r"),
            ChatMessage(id: "c#2", role: .assistant, text: "Two", run: "r"),
        ]
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: msgs), "One\n\nTwo")
    }

    // A page Kip made shows right after the run's last reply, below the words about it, not
    // above them where you'd have to scroll up to find it (receipt test, Dec 22).
    func testPageCardsFollowTheRunsLastReply() {
        let messages = [
            ChatMessage(id: "u1", role: .user, text: "Make a page", run: "r1"),
            ChatMessage(id: "a1", role: .assistant, text: "Working on it.", run: "r1"),
            ChatMessage(id: "a2", role: .assistant, text: "I made split-bill.html.", run: "r1"),
            ChatMessage(id: "u2", role: .user, text: "Make the title green", run: "r2"),
            ChatMessage(id: "a3", role: .assistant, text: "Done.", run: "r2"),
            ChatMessage(id: "s3", role: .assistant, text: "", run: "r2", kind: .stopped),
        ]
        let anchors = ReplySegments.previewAnchors(messages)
        XCTAssertEqual(anchors[2], "r1", "after the last reply, not the first")
        XCTAssertNil(anchors[1])
        XCTAssertEqual(anchors[4], "r2", "the changed page under the newest reply, not a Stopped line")
        XCTAssertEqual(anchors.count, 2)
    }

    /// kip#225: "I'll look into that" goes once the answer is there, and stays without one.
    func testTheLineBeforeTheWorkGoesOnceThereIsAnAnswer() {
        func message(_ id: String, _ text: String, run: String = "r", kind: ChatMessage.Kind = .message, opening: Bool = false) -> ChatMessage {
            var m = ChatMessage(id: id, role: .assistant, text: text, run: run, kind: kind)
            m.isOpening = opening
            return m
        }
        let you = ChatMessage(id: "you", role: .user, text: "Which one?", run: "r")
        let line = message("line", "I'll look into that online.", opening: true)
        let left = { (messages: [ChatMessage]) in ReplySegments.withoutAnsweredOpenings(messages).map(\.id) }

        XCTAssertEqual(left([you, line]), ["you", "line"])
        XCTAssertEqual(left([you, line, message("a", " ")]), ["you", "line", "a"])
        XCTAssertEqual(left([you, line, message("a", "The red one.")]), ["you", "a"])
        // Another request's answer, or a note on the way, isn't the answer.
        XCTAssertEqual(left([you, line, message("n", "Still looking", kind: .note), message("b", "Hi", run: "r2")]), ["you", "line", "n", "b"])
        // An agent can send the line as a note.
        XCTAssertEqual(left([message("n", "I'll look into that.", kind: .note, opening: true), message("a", "The red one.")]), ["a"])
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: [you, line, message("a", "The red one.")]), "The red one.")
        XCTAssertEqual(ReplySegments.replyText(run: "r", in: [you, line]), "I'll look into that online.")
    }
}

import XCTest
@testable import KipKit

/// What's the answer, and what Kip only said on the way to it (kip#227).
@MainActor
final class ReplyTurnTests: XCTestCase {
    private func says(_ id: String, _ text: String, run: String = "r", kind: ChatMessage.Kind = .message, opening: Bool = false,
                      status: ChatMessage.Status = .sent, steps: Int = 0) -> ChatMessage {
        var message = ChatMessage(id: id, role: .assistant, text: text, run: run, status: status, kind: kind)
        message.isOpening = opening
        message.stepsAfter = steps
        return message
    }

    private let you = ChatMessage(id: "you", role: .user, text: "How many are there?", run: "r")
    private let line = "I'll check how the numbers were stored, so I can change the labels."

    private func left(_ messages: [ChatMessage], live: String? = nil) -> [String] {
        ReplyTurn.shown(messages, live: live).map(\.id)
    }

    // MARK: Once Kip is done

    func testOnlyTheLastWordsAreTheAnswer() {
        // As older chats have it, with no mark on any of them.
        XCTAssertEqual(left([you, says("1", line), says("2", "The positions are saved too."), says("3", "There are 42.")]), ["you", "3"])
        XCTAssertEqual(left([you, says("1", "I'll look into that.", opening: true), says("2", "The red one.")]), ["you", "2"])
        XCTAssertEqual(left([you, says("1", "Still looking.", kind: .note), says("2", "The red one.")]), ["you", "2"])
    }

    func testWithoutAnAnswerTheLastLineStays() {
        XCTAssertEqual(left([you, says("1", line)]), ["you", "1"])
        XCTAssertEqual(left([you, says("1", line), says("2", "The positions are saved too.", steps: 4)]), ["you", "2"])
        XCTAssertEqual(left([you, says("1", line), says("2", " \n")]), ["you", "1", "2"])
        let stopped = ChatMessage(id: "s", role: .assistant, text: "", run: "r", kind: .stopped)
        XCTAssertEqual(left([you, says("1", line), stopped]), ["you", "1", "s"])
    }

    func testPartsOfTheAnswerStayWhereverTheyStand() {
        for part in ["- [ ] Tent\n- [ ] Headlamp", "| a | b |\n|---|---|\n| 1 | 2 |", "```\nls\n```", "1. Go\n2. Rest", "## Plan\n\nGo.",
                     String(repeating: "word ", count: 80)] {
            XCTAssertEqual(left([you, says("1", part), says("2", "And I set the reminder.")]), ["you", "1", "2"], part)
        }
    }

    func testEachRequestHasItsOwnAnswer() {
        XCTAssertEqual(left([says("1", "One."), says("2", "Two.", run: "r2"), says("3", "Three.", run: "r3")]), ["1", "2", "3"])
        let file = ChatMessage(id: "f", role: .assistant, text: "The chart", run: "r",
                               attachments: [Attachment(id: "a", name: "c.png", type: "image/png", size: 1, kind: .image)])
        let question = ChatMessage(id: "q", role: .assistant, text: "Which one?", run: "r", kind: .question)
        XCTAssertEqual(left([says("1", line), file, question, says("2", "Done.")]), ["f", "q", "2"])
    }

    // MARK: While Kip works

    func testWhatKipSaysOnTheWayNeverGetsABubble() {
        XCTAssertEqual(left([you, says("1", line, status: .streaming)], live: "r"), ["you"], "it could still be either")
        XCTAssertEqual(left([you, says("1", line, steps: 1)], live: "r"), ["you"])
        XCTAssertEqual(left([you, says("1", line, steps: 9)], live: "r"), ["you"])
        XCTAssertEqual(left([you, says("1", line, steps: 9)], live: nil), ["you", "1"], "stopped there")
    }

    func testAnAnswerComesInAsItIsWritten() {
        let long = "There are 42 of them now. I changed the tally and the photo, and left the marks on the ones you can see. The other twelve are behind those, so they have none."
        XCTAssertEqual(left([you, says("1", line, steps: 2), says("2", long, status: .streaming)], live: "r"), ["you", "2"])
        XCTAssertEqual(left([you, says("1", "There are 42.\n\nThe photo", status: .streaming)], live: "r"), ["you", "1"])
        XCTAssertEqual(left([you, says("1", "Here they are:\n\n- one", status: .streaming)], live: "r"), ["you", "1"])
        XCTAssertEqual(left([you, says("1", long, steps: 1)], live: "r"), ["you"], "work followed after all")
    }

    func testTheLineSaysItUntilTheNextStep() {
        XCTAssertNil(ReplyTurn.line([you, says("1", line, status: .streaming)], live: "r"))
        XCTAssertEqual(ReplyTurn.line([you, says("1", line, steps: 1)], live: "r"), "I'll check how the numbers were stored, so I can change the labels")
        XCTAssertNil(ReplyTurn.line([you, says("1", line, steps: 2)], live: "r"))
        XCTAssertEqual(ReplyTurn.line([you, says("1", "Renumbering\nthe **cookies**\u{2026}", kind: .note)], live: "r"), "Renumbering the cookies")
        XCTAssertNil(ReplyTurn.line([you, says("1", "- one\n- two", steps: 1)], live: "r"), "that's in the chat")
    }

    func testTheStoreFollowsAWholeRequest() {
        let store = ChatStore()
        let shown = { ReplyTurn.shown(store.messages["c"] ?? [], live: store.activeRuns["c"]).map(\.text) }
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: line, content: nil))
        XCTAssertEqual(shown(), [])
        store.apply(.tool(conv: "c", run: "r", tc: "t1", tool: "exeat.read", state: "started", ok: nil, summary: nil))
        XCTAssertEqual(store.liveLine(in: "c")?.words, "I'll check how the numbers were stored, so I can change the labels\u{2026}")
        XCTAssertEqual(store.liveLine(in: "c")?.isKipsWords, true)
        store.apply(.tool(conv: "c", run: "r", tc: "t1", tool: "exeat.read", state: "finished", ok: true, summary: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "t2", tool: "exeat.read", state: "started", ok: nil, summary: nil))
        XCTAssertEqual(store.liveLine(in: "c")?.isKipsWords, false, "the next step has the line")
        XCTAssertEqual(shown(), [])
        store.apply(.tool(conv: "c", run: "r", tc: "t2", tool: "exeat.read", state: "finished", ok: true, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: "There are 42.", content: nil))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))
        XCTAssertEqual(shown(), ["There are 42."])
        XCTAssertNil(store.liveLine(in: "c"))
    }
}

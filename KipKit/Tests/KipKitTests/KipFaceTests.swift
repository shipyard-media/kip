import XCTest
@testable import KipKit

final class KipFaceTests: XCTestCase {
    func testPlainAnswerGetsTheBoat() {
        XCTAssertEqual(KipFace.places(for: [.time, .you, .kip]), [.none, .none, .shown])
    }

    func testOneBoatForEachRequest() {
        XCTAssertEqual(KipFace.places(for: [.you, .kip, .kip, .kip, .you, .kip]),
                       [.none, .shown, .indented, .indented, .none, .shown])
    }

    func testTheWorkLineIsTheBoat() {
        XCTAssertEqual(KipFace.places(for: [.you, .work, .kip, .kip]), [.none, .none, .indented, .indented])
    }

    func testANoteDoesntStartOver() {
        XCTAssertEqual(KipFace.places(for: [.you, .kip, .note, .kip]), [.none, .shown, .none, .indented])
    }

    /// A reminder going off hours later, with nothing from you in between.
    func testATimeStartsOver() {
        XCTAssertEqual(KipFace.places(for: [.you, .kip, .time, .kip]), [.none, .shown, .none, .shown])
    }
}

final class ConversationKindTests: XCTestCase {
    private func message(_ kind: ChatMessage.Kind = .message) -> ChatMessage {
        ChatMessage(id: UUID().uuidString, role: .assistant, text: "Hi", kind: kind)
    }

    func testJustTalk() {
        XCTAssertEqual(ConversationKind.of(messages: [message()], previews: [], work: []), .chat)
        let looked = WorkStep(id: "1", run: "r", tool: "web.get", ok: true, finished: true)
        XCTAssertEqual(ConversationKind.of(messages: [], previews: [], work: [looked]), .chat)
    }

    func testReminder() {
        XCTAssertEqual(ConversationKind.of(messages: [message(.reminder(late: false))], previews: [], work: []), .reminder)
    }

    func testWorkOnFiles() {
        let edit = WorkStep(id: "1", run: "r", tool: "fs.write", ok: true, finished: true)
        XCTAssertEqual(ConversationKind.of(messages: [message()], previews: [], work: [edit]), .code)
    }

    func testTheNewestThingMadeWins() {
        let first = AgentPreview(id: "1", path: "a.html", title: "A", kind: .page)
        let second = AgentPreview(id: "2", path: "b.png", title: "B", kind: .image)
        let kind = ConversationKind.of(messages: [message(.reminder(late: false))], previews: [first, second], work: [])
        XCTAssertEqual(kind, .made(second))
        XCTAssertEqual(kind.symbol, "photo")
    }
}

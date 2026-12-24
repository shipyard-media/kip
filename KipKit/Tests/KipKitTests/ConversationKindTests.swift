#if canImport(AppKit)
import AppKit
#endif
import XCTest
@testable import KipKit

final class ConversationKindTests: XCTestCase {
    private func message(_ kind: ChatMessage.Kind = .message) -> ChatMessage {
        ChatMessage(id: UUID().uuidString, role: .assistant, text: "Hi", kind: kind)
    }

    func testJustTalk() {
        XCTAssertEqual(ConversationKind.of(messages: [message()], previews: [], work: []), .chat(nil))
        let looked = WorkStep(id: "1", run: "r", tool: "web.get", ok: true, finished: true)
        XCTAssertEqual(ConversationKind.of(messages: [], previews: [], work: [looked]), .chat(nil))
    }

    func testThePickedSubjectShowsOnlyForPlainTalk() {
        XCTAssertEqual(ConversationKind.of(messages: [message()], previews: [], work: [], symbol: "fork.knife").symbol, "fork.knife")
        XCTAssertEqual(ConversationKind.of(messages: [message()], previews: [], work: [], symbol: "not.a.symbol").symbol, "bubble.left")
        XCTAssertEqual(ConversationKind.of(messages: [message()], previews: [], work: []).symbol, "bubble.left")
        let page = AgentPreview(id: "1", path: "a.html", title: "A", kind: .page)
        XCTAssertEqual(ConversationKind.of(messages: [], previews: [page], work: [], symbol: "fork.knife"), .made(page))
    }

    #if canImport(AppKit)
    func testEverySubjectHasARealSymbol() {
        XCTAssertEqual(ConversationKind.topics.count, 42)
        for name in ConversationKind.topics {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }
    #endif

    func testTheSymbolComesWithTheListAndByItself() throws {
        let row = try JSONDecoder().decode(ConversationSummary.self, from: Data(#"{"id":"c1","symbol":"pawprint"}"#.utf8))
        XCTAssertEqual(row.symbol, "pawprint")
        XCTAssertNil(try JSONDecoder().decode(ConversationSummary.self, from: Data(#"{"id":"c1"}"#.utf8)).symbol)
        let event = try XCTUnwrap(AgentEvent.decode(#"{"type":"conversation","change":"symbol","conv":"c1","symbol":"pawprint"}"#))
        XCTAssertEqual(event, .conversationSymbol(conv: "c1", symbol: "pawprint"))
    }

    func testTheColorFollowsTheSymbol() {
        XCTAssertEqual(ConversationKind.chat("fork.knife").subject, .food)
        XCTAssertEqual(ConversationKind.chat("airplane").subject, .travel)
        XCTAssertNil(ConversationKind.chat("music.note").subject)
        XCTAssertNil(ConversationKind.chat(nil).subject)
        XCTAssertNil(ConversationKind.reminder.subject)
        XCTAssertNil(ConversationKind.code.subject)
        // Each symbol is one a chat can have, with one meaning.
        let all = ConversationKind.Subject.allCases.flatMap(\.symbols)
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertTrue(Set(all).isSubset(of: ConversationKind.topics))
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

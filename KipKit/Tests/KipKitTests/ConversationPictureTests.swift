#if canImport(AppKit)
import AppKit
#endif
import XCTest
@testable import KipKit

final class ConversationPictureTests: XCTestCase {
    private func message(_ kind: ChatMessage.Kind = .message) -> ChatMessage {
        ChatMessage(id: UUID().uuidString, role: .assistant, text: "Hi", kind: kind)
    }

    private let edit = WorkStep(id: "1", run: "r", tool: "fs.write", ok: true, finished: true)

    private func symbol(_ picked: String?, messages: [ChatMessage] = [], previews: [AgentPreview] = [],
                        work: [WorkStep] = []) -> String {
        ConversationPicture.of(messages: messages, previews: previews, work: work, symbol: picked).symbol
    }

    func testTheSubjectWinsOverEverythingElse() {
        let bell = [message(.reminder(late: false))]
        XCTAssertEqual(symbol("internaldrive", work: [edit]), "internaldrive")
        XCTAssertEqual(symbol("frying.pan", messages: bell), "frying.pan")
        let page = AgentPreview(id: "1", path: "a.html", title: "A", kind: .page)
        XCTAssertEqual(symbol("chart.bar", previews: [page]), "chart.bar")
    }

    func testWithoutAClearSubject() {
        let bell = [message(.reminder(late: false))]
        XCTAssertEqual(symbol(nil, messages: bell, work: [edit]), "bell")
        XCTAssertEqual(symbol("bell", messages: bell), "bell")
        XCTAssertEqual(symbol(nil, messages: [message()], work: [edit]), "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(symbol("not.a.symbol", messages: [message()]), "bubble.left")
        XCTAssertEqual(ConversationPicture.of(messages: [message()], previews: [], work: []),
                       ConversationPicture(symbol: "bubble.left", tint: .blue))
    }

    func testAPictureOfWhatWasMadeShowsOverTheSubject() {
        let page = AgentPreview(id: "1", path: "a.html", title: "A", kind: .page)
        let photo = AgentPreview(id: "2", path: "b.png", title: "B", kind: .image)
        let picture = ConversationPicture.of(messages: [], previews: [page, photo], work: [], symbol: "birthday.cake")
        XCTAssertEqual(picture, ConversationPicture(preview: photo, symbol: "birthday.cake", tint: .orange))
        XCTAssertNil(ConversationPicture.of(messages: [], previews: [photo, page], work: []).preview, "a page nobody took a picture of")
    }

    func testEverySymbolHasOneColor() {
        let names = ConversationPicture.groups.flatMap { $0.1 }
        XCTAssertEqual(names.count, 132)
        XCTAssertEqual(Set(names).count, 132)
        XCTAssertEqual(ConversationPicture.tints["airplane"], .teal)
        XCTAssertEqual(ConversationPicture.tints["desktopcomputer"], .blue, "from an earlier version")
        XCTAssertFalse(names.contains("iphone"), "Apple keeps it for its own")
    }

    #if canImport(AppKit)
    func testEverySubjectHasARealSymbol() {
        for name in ConversationPicture.tints.keys {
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
        // Picked again, and nothing fits now.
        XCTAssertEqual(AgentEvent.decode(#"{"type":"conversation","change":"symbol","conv":"c1","symbol":null}"#),
                       .conversationSymbol(conv: "c1", symbol: nil))
    }
}

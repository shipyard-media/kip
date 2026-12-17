import XCTest
@testable import KipKit

final class ServerSentEventsTests: XCTestCase {
    private func parse(_ text: String) -> [ServerSentEvent] {
        var parser = ServerSentEventParser()
        return parser.feed(Array(text.utf8))
    }

    func testCommentsAreSkippedAndBlankLinesEndEvents() {
        let events = parse(": connected\n\ndata: {\"a\":1}\n\n: keepalive\n\ndata: two\n\n")
        XCTAssertEqual(events.map(\.data), ["{\"a\":1}", "two"])
    }

    func testMultilineDataAndCRLF() {
        let events = parse("event: x\r\ndata: one\r\ndata:two\r\n\r\n")
        XCTAssertEqual(events, [ServerSentEvent(event: "x", data: "one\ntwo")])
    }

    func testAnEventSplitAcrossChunksStillArrivesOnce() {
        var parser = ServerSentEventParser()
        XCTAssertEqual(parser.feed(Array("data: hel".utf8)), [])
        XCTAssertEqual(parser.feed(Array("lo\n".utf8)), [])
        XCTAssertEqual(parser.feed(Array("\n".utf8)).map(\.data), ["hello"])
    }

    func testUTF8SplitAcrossChunks() {
        var parser = ServerSentEventParser()
        let bytes = Array("data: café ☕️\n\n".utf8)
        let mid = bytes.count - 5
        let first = parser.feed(bytes[..<mid])
        let second = parser.feed(bytes[mid...])
        XCTAssertEqual((first + second).map(\.data), ["café ☕️"])
    }
}

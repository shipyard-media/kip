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

    @MainActor
    func testMultiSegmentTextToolTextSSEEndToEnd() {
        let rawSSE = """
        data: {"type":"run","run":{"id":"run_1","conv":"conv_1","state":"running"}}

        data: {"type":"message","conv":"conv_1","run":"run_1","role":"assistant","delta":"Checking ","segment":1}

        data: {"type":"message","conv":"conv_1","run":"run_1","role":"assistant","delta":"that now.","segment":1}

        data: {"type":"tool","conv":"conv_1","run":"run_1","tc":"tc_1","tool":"shell.exec","state":"started"}

        data: {"type":"message","conv":"conv_1","run":"run_1","role":"assistant","content":"Checking that now.","segment":1}

        data: {"type":"tool","conv":"conv_1","run":"run_1","tc":"tc_1","tool":"shell.exec","state":"finished","ok":true}

        data: {"type":"message","conv":"conv_1","run":"run_1","role":"assistant","delta":"Here's ","segment":2}

        data: {"type":"message","conv":"conv_1","run":"run_1","role":"assistant","delta":"what I found.","segment":2}

        data: {"type":"message","conv":"conv_1","run":"run_1","role":"assistant","content":"Here's what I found.","segment":2}

        data: {"type":"run","run":{"id":"run_1","conv":"conv_1","state":"completed"}}

        """
        let store = ChatStore()
        for sse in parse(rawSSE) {
            if let event = AgentEvent.decode(sse.data) {
                store.apply(event)
            }
        }
        let msgs = store.messages["conv_1"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["Checking that now.", "Here's what I found."])
        XCTAssertEqual(msgs.map(\.status), [.sent, .sent])
        XCTAssertEqual(msgs.map(\.segment), [1, 2])
    }
}

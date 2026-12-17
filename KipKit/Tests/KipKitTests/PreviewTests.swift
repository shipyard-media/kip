import XCTest
@testable import KipKit

final class PreviewTests: XCTestCase {
    func testMarkupAndLineBreaksBecomeOnePlainLine() {
        let message = ChatMessage(id: "m1", role: .assistant, text: "Saturday looks dry: **64° and sunny**.\n\nSunday has a `40%` chance\tof showers.")
        XCTAssertEqual(message.previewText, "Saturday looks dry: 64° and sunny. Sunday has a 40% chance of showers.")
    }

    func testPlainTextIsUnchanged() {
        XCTAssertEqual(ChatMessage.plainLine("Pack list for the camping trip"), "Pack list for the camping trip")
    }
}

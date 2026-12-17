import XCTest
@testable import KipKit

final class PlainTextTests: XCTestCase {
    func testPreviewsDropMarkdownMarks() {
        XCTAssertEqual(
            PlainText.preview("Saturday looks dry: **64° and sunny**, with a breeze."),
            "Saturday looks dry: 64° and sunny, with a breeze."
        )
        XCTAssertEqual(PlainText.preview("I can run `brew upgrade` for you."), "I can run brew upgrade for you.")
        XCTAssertEqual(PlainText.preview("# Plan\n\n- tent\n- *headlamps*\n1. stove"), "Plan tent headlamps stove")
        XCTAssertEqual(PlainText.preview("See [the forecast](https://example.com) and ~~not~~ this."), "See the forecast and not this.")
        XCTAssertEqual(PlainText.preview("> quoted\n---\n```\nlet x = 1\n```\nafter"), "quoted let x = 1 after")
        XCTAssertEqual(PlainText.preview("- [x] packed\n- [ ] filter"), "packed filter")
    }

    func testOrdinaryTextIsLeftAlone() {
        XCTAssertEqual(PlainText.preview("2 * 3 = 6, and snake_case_names stay."), "2 * 3 = 6, and snake_case_names stay.")
        XCTAssertEqual(PlainText.preview("Dinner at 7?"), "Dinner at 7?")
        XCTAssertEqual(PlainText.preview(""), "")
    }
}

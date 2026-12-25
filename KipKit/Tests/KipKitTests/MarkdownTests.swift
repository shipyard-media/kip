import XCTest
@testable import KipKit

final class MarkdownTests: XCTestCase {
    func testPlainTextIsOneParagraphWithItsLineBreaks() {
        XCTAssertEqual(Markdown.blocks("Hi there.\nSecond line."), [.paragraph("Hi there.\nSecond line.")])
        XCTAssertTrue(Markdown.isPlain("Just **words** and `code`."))
        XCTAssertEqual(Markdown.blocks(""), [])
    }

    func testHeadingsAndRules() {
        XCTAssertEqual(Markdown.blocks("## Plan ##\nText\n\n---\n#NoSpace"), [
            .heading(level: 2, text: "Plan"),
            .paragraph("Text"),
            .rule,
            .paragraph("#NoSpace"),
        ])
    }

    func testListsKeepTheirNumbersDepthAndTicks() {
        let text = """
        Steps:
        1. Read the file
        2. Fix it
           - the test too
        - [x] Done
        - [ ] Not yet
        """
        XCTAssertEqual(Markdown.blocks(text), [
            .paragraph("Steps:"),
            .list([
                MarkdownListItem(text: "Read the file", depth: 0, number: 1),
                MarkdownListItem(text: "Fix it", depth: 0, number: 2),
                MarkdownListItem(text: "the test too", depth: 1),
            ]),
            .list([
                MarkdownListItem(text: "Done", depth: 0, checked: true),
                MarkdownListItem(text: "Not yet", depth: 0, checked: false),
            ]),
        ])
    }

    func testBulletsAndNumbersAreTwoLists() {
        let bullets = MarkdownBlock.list([MarkdownListItem(text: "one"), MarkdownListItem(text: "two")])
        let numbers = MarkdownBlock.list([MarkdownListItem(text: "Go", number: 1), MarkdownListItem(text: "Stop", number: 2)])
        XCTAssertEqual(Markdown.blocks("- one\n- two\n\n1. Go\n2. Stop"), [bullets, numbers])
        XCTAssertEqual(Markdown.blocks("1. Go\n2. Stop\n- one\n- two"), [numbers, bullets])
        // Further in, they belong to the item above.
        XCTAssertEqual(Markdown.blocks("- one\n  1. Go\n- two"), [
            .list([MarkdownListItem(text: "one"), MarkdownListItem(text: "Go", depth: 1, number: 1), MarkdownListItem(text: "two")]),
        ])
    }

    func testABlankLineBetweenItemsKeepsOneList() {
        XCTAssertEqual(Markdown.blocks("- a\n\n- b\n\nAfter"), [
            .list([MarkdownListItem(text: "a"), MarkdownListItem(text: "b")]),
            .paragraph("After"),
        ])
    }

    func testBulletsAndThenNumbersAreTwoLists() {
        XCTAssertEqual(Markdown.blocks("- a\n- b\n\n1. Go"), [
            .list([MarkdownListItem(text: "a"), MarkdownListItem(text: "b")]),
            .list([MarkdownListItem(text: "Go", number: 1)]),
        ])
        // Bullets inside a numbered item stay with it.
        XCTAssertEqual(Markdown.blocks("1. Go\n\n   - a\n\n2. Stop"), [
            .list([MarkdownListItem(text: "Go", number: 1), MarkdownListItem(text: "a", depth: 1),
                   MarkdownListItem(text: "Stop", number: 2)]),
        ])
    }

    func testCodeBlocksKeepTheirTextAndLanguage() {
        XCTAssertEqual(Markdown.blocks("Run:\n```sh\nnpm test\n  # indented\n```\nDone."), [
            .paragraph("Run:"),
            .code(language: "sh", text: "npm test\n  # indented"),
            .paragraph("Done."),
        ])
    }

    func testAnUnfinishedCodeBlockStillShowsWhileTheReplyStreams() {
        XCTAssertEqual(Markdown.blocks("```\nlet a = 1"), [.code(language: nil, text: "let a = 1")])
    }

    func testTables() {
        let text = """
        | Name | Price |
        | :--- | ---: |
        | Tea | $3 |
        | Coffee \\| large |
        """
        XCTAssertEqual(Markdown.blocks(text), [
            .table(header: ["Name", "Price"],
                   rows: [["Tea", "$3"], ["Coffee | large", ""]],
                   alignments: [.leading, .trailing]),
        ])
    }

    func testAPipeWithoutADelimiterRowIsJustText() {
        XCTAssertEqual(Markdown.blocks("a | b\nc"), [.paragraph("a | b\nc")])
    }

    func testQuotes() {
        XCTAssertEqual(Markdown.blocks("> one\n> two\nthree"), [.quote("one\ntwo"), .paragraph("three")])
    }
}

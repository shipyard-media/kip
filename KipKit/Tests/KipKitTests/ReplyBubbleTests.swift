import XCTest
@testable import KipKit

/// Short replies in a bubble (kip#223), and what a tilde does in one (kip#225).
final class ReplyBubbleTests: XCTestCase {
    private func holds(_ text: String) -> Bool { ReplyBubble.holds(ReplyPart.parts(of: text)) }

    func testAShortReplyHasABubble() {
        XCTAssertTrue(holds("Paris."))
        XCTAssertTrue(holds("It's at 7.\n\nLeave by **6:30**, since the bridge is closed."))
        XCTAssertTrue(holds("They wrote:\n\n> See you at 3"))
    }

    func testALongReplyOrOneWithPartsHasNone() {
        XCTAssertTrue(holds(String(repeating: "word ", count: 55)))
        XCTAssertFalse(holds(String(repeating: "word ", count: 65)))
        XCTAssertFalse(holds((1...9).map { "Line \($0)" }.joined(separator: "\n")))
        for text in ["## Plan\n\nGo.", "- one", "1. one", "| a | b |\n|---|---|\n| 1 | 2 |", "```\nx\n```", "One\n\n---\n\nTwo"] {
            XCTAssertFalse(holds(text), text)
        }
    }

    func testALinksAddressDoesNotCount() {
        XCTAssertTrue(holds("[The menu](https://example.com/\(String(repeating: "a", count: 600)))"))
    }

    func testOnlyTheWordsCount() {
        XCTAssertTrue(holds("Here's your list:\n\n" + (0..<20).map { "- [ ] thing \($0)" }.joined(separator: "\n")))
    }

    /// Once the gray is gone while a reply grows, more words never bring it back.
    func testAReplyThatOutgrewItsBubbleStaysOutgrown() {
        let text = "First a few words about it.\n\n- one\n- two\n\nAnd a last line."
        var wentOpen = false
        for count in 0...text.count {
            let holds = ReplyBubble.holds(ReplyPart.parts(of: String(text.prefix(count)), isStreaming: true))
            XCTAssertFalse(wentOpen && holds, String(text.prefix(count)))
            wentOpen = wentOpen || !holds
        }
        XCTAssertTrue(wentOpen)
    }

    // MARK: Tildes

    private func crossedOut(_ text: String) -> [String] {
        let words = Markdown.inline(text)
        return words.runs.filter { $0.inlinePresentationIntent?.contains(.strikethrough) == true }
            .map { String(words[$0.range].characters) }
    }

    func testAboutPricesAreNotCrossedOut() {
        let text = "The class is ~$149 and dinner is ~$200."
        XCTAssertEqual(Markdown.plain(text), text)
        XCTAssertEqual(crossedOut(text), [])
        XCTAssertEqual(crossedOut("Now ~~$200~~ ~$149"), ["$200"])
        XCTAssertEqual(Markdown.plain("Now ~~$200~~ ~$149"), "Now $200 ~$149")
    }

    func testCodeAndAddressesKeepTheirTildes() {
        XCTAssertEqual(Markdown.plain("Look in `~/a` and `~/b`"), "Look in ~/a and ~/b")
        XCTAssertEqual(Markdown.escapingSingleTildes("``a ` ~`` ~1"), "``a ` ~`` \\~1")
        XCTAssertEqual(Markdown.escapingSingleTildes("`open ~1"), "`open \\~1")
        XCTAssertEqual(Markdown.escapingSingleTildes("\\~1 ~2"), "\\~1 \\~2")
        let link = Markdown.inline("[me](https://example.com/~me)")
        XCTAssertEqual(link.runs.first?.link, URL(string: "https://example.com/~me"))
    }
}

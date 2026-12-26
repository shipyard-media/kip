import XCTest
@testable import KipKit

/// Kip's words in bubbles (kip#227), and what a tilde does in one (kip#225).
final class ReplyBubbleTests: XCTestCase {
    /// Each bubble's blocks as a count, and what stands between them by name.
    private func bubbles(_ text: String) -> [String] {
        ReplyBubble.bubbles(of: ReplyPart.parts(of: text)).map { bubble in
            switch bubble {
            case .words(let blocks): "words \(blocks.count)"
            case .table: "table"
            case .code: "code"
            case .card: "card"
            }
        }
    }

    func testParagraphsAndListsShareABubble() {
        XCTAssertEqual(bubbles("Paris."), ["words 1"])
        XCTAssertEqual(bubbles("I updated the photo.\n\nBring:\n\n- one\n- two\n\n1. Go\n\n> See you at 3"), ["words 5"])
        XCTAssertEqual(bubbles("## Plan\n\nGo.\n\n---\n\nRest."), ["words 3"], "a line between two parts is only space")
        XCTAssertEqual(bubbles(""), [])
    }

    func testANewBubbleStartsOnlyAfterACard() {
        let table = "| Cookie | Total |\n|---|---|\n| Sugar | 79 |"
        XCTAssertEqual(bubbles("One.\n\nTwo:\n\n\(table)\n\nThree."), ["words 2", "table", "words 1"])
        XCTAssertEqual(bubbles("Run this:\n\n```\nls\n```\n\nThen:\n\n```\npwd\n```"), ["words 1", "code", "words 1", "code"])
        XCTAssertEqual(bubbles("Pack:\n\n- [ ] Tent\n- [ ] Lamp\n\nHave fun."), ["words 1", "card", "words 1"])
        XCTAssertEqual(bubbles(table), ["table"])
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

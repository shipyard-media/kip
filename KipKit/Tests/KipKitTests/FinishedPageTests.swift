import XCTest
@testable import KipKit

/// A finished page under Kip's words: what folds, and which card is live (kip#168).
final class FinishedPageTests: XCTestCase {
    private let long = """
    I made the page. It lists every item on the receipt as its own line, so the two colas are separate and you can pick just one of them.

    Each line has a checkbox and a slider. The checkbox adds the item to your share, and the slider sets how much of it is yours.

    - Your total is on the right and changes as you go.
    - Tax and tip aren\u{2019}t included.
    """

    // MARK: Two lines, then More

    func testTheFirstParagraphShowsAndTheRestFolds() {
        XCTAssertEqual(ReplyFold.shown(of: long), "I made the page. It lists every item on the receipt as its own line, so the two colas are separate and you can pick just one of them.")
    }

    func testAShortReplyDoesNotFold() {
        XCTAssertNil(ReplyFold.shown(of: "Here\u{2019}s your page."))
        XCTAssertNil(ReplyFold.shown(of: "Here\u{2019}s your page.\n\nThe title is blue."), "hiding a few words isn't worth a tap")
        XCTAssertNil(ReplyFold.shown(of: ""))
    }

    func testAProblemStaysInView() {
        let shown = ReplyFold.shown(of: long + "\n\nI haven\u{2019}t tried the page on a phone, so the layout there may need a change.")
        XCTAssertEqual(shown?.hasSuffix("I haven\u{2019}t tried the page on a phone, so the layout there may need a change."), true)
        XCTAssertEqual(shown?.contains("checkbox"), false)
    }

    func testAQuestionStaysInViewWithItsChoices() {
        let shown = ReplyFold.shown(of: long + "\n\nWhich tip should it start at?\n\n- 18%\n- 20%")
        XCTAssertEqual(shown?.hasSuffix("Which tip should it start at?\n\n- 18%\n- 20%"), true)
    }

    func testALinkWithAQuestionMarkIsNotAQuestion() {
        XCTAssertFalse(ReplyFold.matters("It reads https://example.com/list?page=2 for the prices."))
        XCTAssertTrue(ReplyFold.matters("Do you want a tip added?"))
    }

    func testALongFirstParagraphEndsAtASentence() throws {
        let one = "Here is your page, with every item from the receipt on a line of its own so that you can pick what you had."
        let more = String(repeating: " The slider beside each item sets how much of it is yours.", count: 6)
        let shown = try XCTUnwrap(ReplyFold.shown(of: one + more))
        XCTAssertTrue(shown.hasPrefix(one))
        XCTAssertTrue(shown.hasSuffix("."))
        XCTAssertLessThanOrEqual(shown.count, ReplyFold.lead)
    }

    func testAFirstParagraphWithAProblemIsKeptWhole() {
        let text = "I made the page." + String(repeating: " It lists every item from the receipt on its own line.", count: 5) + " I couldn\u{2019}t read the last item."
        XCTAssertNil(ReplyFold.shown(of: text))
    }

    func testAHeadingComesWithItsParagraph() {
        XCTAssertEqual(ReplyFold.shown(of: "# Split the bill\n\n" + long)?.hasPrefix("# Split the bill\n\nI made the page."), true)
    }

    func testCodeWithBlankLinesIsOneBlock() {
        XCTAssertEqual(ReplyFold.blocks(of: "a\n\n```\nb\n\nc\n```\n\nd"), ["a", "```\nb\n\nc\n```", "d"])
    }

    // MARK: One live card per page

    private func page(_ id: String, run: String?, path: String = "index.html", conv: String? = "c", kind: AgentPreview.Kind = .page, errors: [String] = []) -> AgentPreview {
        AgentPreview(id: id, run: run, path: path, conv: conv, title: "Page", kind: kind, checked: true, loaded: true, errors: errors)
    }

    func testAChangedPageLeadsToTheNewestCard() {
        let all = [page("1", run: "a"), page("2", run: "b"), page("3", run: "c")]
        XCTAssertEqual(PageCards.cards(for: "a", in: all).map(\.newest?.id), ["3"])
        XCTAssertEqual(PageCards.cards(for: "b", in: all).map(\.newest?.id), ["3"])
        XCTAssertEqual(PageCards.cards(for: "c", in: all), [PageCards.Card(preview: all[2], newest: nil, isUpdate: true)])
        XCTAssertFalse(PageCards.cards(for: "a", in: all)[0].isUpdate)
    }

    func testAPageShownTwiceInOneRequestIsOneCard() {
        let all = [page("1", run: "a"), page("2", run: "a"), page("3", run: "a", path: "other.html")]
        let cards = PageCards.cards(for: "a", in: all)
        XCTAssertEqual(cards.map(\.preview.id), ["2", "3"])
        XCTAssertEqual(cards.map(\.isUpdate), [false, false])
    }

    func testOtherFilesKeepTheirCards() {
        let all = [page("1", run: "a", path: "a.png", kind: .image), page("2", run: "b", path: "a.png", kind: .image),
                   page("3", run: "b", conv: "other"), page("4", run: "a")]
        XCTAssertTrue(PageCards.cards(for: "a", in: all).allSatisfy { $0.newest == nil })
    }

    func testAReplyFoldsOnlyWithAPageThatIsFine() {
        XCTAssertTrue(PageCards.foldsReply(PageCards.cards(for: "a", in: [page("1", run: "a")])))
        XCTAssertFalse(PageCards.foldsReply(PageCards.cards(for: "a", in: [page("1", run: "a", errors: ["x is not defined"])])))
        XCTAssertFalse(PageCards.foldsReply(PageCards.cards(for: "a", in: [page("1", run: "a", kind: .image)])))
        XCTAssertFalse(PageCards.foldsReply([]))
    }
}

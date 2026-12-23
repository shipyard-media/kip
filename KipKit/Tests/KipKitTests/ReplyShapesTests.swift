import XCTest
@testable import KipKit

/// Lists to tick (kip#161) and stories (kip#164) in a reply.
final class ReplyShapesTests: XCTestCase {
    private func lists(_ text: String, firstItem: Int = 0) -> [TickList] {
        ReplyPart.parts(of: text, firstItem: firstItem).compactMap { if case .ticks(let list) = $0 { return list } else { return nil } }
    }

    func testAnOrdinaryListStaysText() {
        XCTAssertTrue(ReplyPart.isWords(ReplyPart.parts(of: "Bring:\n\n- Tent\n- Stove")))
        XCTAssertTrue(ReplyPart.isWords(ReplyPart.parts(of: "```\n- [ ] in code\n```")))
        XCTAssertTrue(ReplyPart.isWords(ReplyPart.parts(of: "- [ ]\n- [link](https://x.com)")))
        XCTAssertEqual(ReplyPart.itemCount(in: "- [ ]\n- [link](https://x.com)"), 0)
    }

    func testTheHeadingAboveIsTheListsNameAndWordsStayAround() {
        let parts = ReplyPart.parts(of: "Here you go.\n\n## Packing\n- [ ] Tent\n- [x] Stove\n\nAnything else?")
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0], .words([.paragraph("Here you go.")]))
        guard case .ticks(let list) = parts[1] else { return XCTFail("no list") }
        XCTAssertEqual(list.name, "Packing")
        XCTAssertEqual(list.items.map(\.text), ["Tent", "Stove"])
        XCTAssertEqual(list.items.map(\.id), [0, 1])
        XCTAssertEqual(parts[2], .words([.paragraph("Anything else?")]))
    }

    func testListsUnderHeadingsOfTheirOwnAreOneCard() {
        let found = lists("# Trip\n\n**Clothes**\n- [ ] Hat\n\n**Kitchen:**\n- [ ] Stove\n- [ ] Pot", firstItem: 4)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].name, "Trip")
        XCTAssertEqual(found[0].groups.map(\.title), ["Clothes", "Kitchen"])
        XCTAssertEqual(found[0].items.map(\.id), [4, 5, 6])
    }

    func testWordsBetweenListsKeepThemApartButTheNumbersGoOn() {
        let found = lists("- [ ] A\n\nAnd for the car:\n\n- [ ] B")
        XCTAssertEqual(found.map { $0.items.map(\.id) }, [[0], [1]])
        XCTAssertNil(found[1].name)
    }

    func testItemsWithNoBoxNameTheOnesUnderThem() {
        let found = lists("- Clothes\n  - [ ] Hat\n- Kitchen\n  - [ ] Pot")
        XCTAssertEqual(found.first?.groups.map(\.title), ["Clothes", "Kitchen"])
    }

    func testWhatYouTickedIsLaidOverWhatWasWritten() {
        let list = lists("- [x] A\n- [ ] B\n- [ ] C")[0]
        XCTAssertEqual(list.done(with: [:]), [0])
        XCTAssertEqual(list.done(with: [0: false, 2: true]), [2])
        XCTAssertEqual(list.text(with: [0: false, 2: true]), "\u{25CB} A\n\u{25CB} B\n\u{2713} C")
    }

    func testALongListShowsItsFirstThings() {
        let text = "**One**\n" + (0..<10).map { "- [ ] a\($0)" }.joined(separator: "\n") + "\n\n**Two**\n" + (0..<10).map { "- [ ] b\($0)" }.joined(separator: "\n")
        let first = lists(text)[0].first(12)
        XCTAssertEqual(first.map(\.items.count), [10, 2])
    }

    func testTheMacCountsTheSameBoxes() {
        // The same texts as in planloop's ticks.rs.
        let list = "Here's your list:\n\n- [ ] Warm layers\n- [x] Rain shell\n  1. [ ] Headlamp\n\n```\n- [ ] not this\n```\n- plain\n- [ ]\n- [link](x) no\n* [X] Water filter"
        XCTAssertEqual(ReplyPart.itemCount(in: list), 4)
        XCTAssertEqual(ReplyPart.itemCount(in: "- [ ] \u{E9}\n- [x] \u{FC}"), 2)
        XCTAssertEqual(ReplyPart.itemCount(in: "```one line```\n- [ ] a\n~~~\n```\n- [ ] b\n~~~~\n-  [ ] c"), 2)
    }

    func testAStoryIsItsTitleAndPages() {
        let parts = ReplyPart.parts(of: "Here's one.\n\n# \u{1F4D6} The *red* boat\n\nOnce there was a boat.\n\n---\n\nIt went home.\n\n---\n")
        XCTAssertEqual(parts.first, .words([.paragraph("Here's one.")]))
        guard case .story(let story) = parts.last else { return XCTFail("no story") }
        XCTAssertEqual(story.pages, ["Once there was a boat.", "It went home."])
        XCTAssertEqual(story.title, "The red boat")
    }

    func testAnEssayWithRulesIsNoStory() {
        XCTAssertTrue(ReplyPart.isWords(ReplyPart.parts(of: "# On boats\n\nOne.\n\n---\n\nTwo.")))
    }

    func testAStoryKeepsItsCover() {
        let story = Story(title: "The red boat", pages: [])
        XCTAssertEqual(story.cover(of: 5), Story(title: "The red boat", pages: ["x"]).cover(of: 5))
        XCTAssertTrue((0..<5).contains(story.cover(of: 5)))
    }
}

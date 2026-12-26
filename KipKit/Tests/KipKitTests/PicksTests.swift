import XCTest
@testable import KipKit
#if canImport(AppKit)
import AppKit
#endif

/// A few things to choose from in a reply (kip#224).
final class PicksTests: XCTestCase {
    private func picks(_ text: String, isStreaming: Bool = false) -> PickList? {
        ReplyPart.parts(of: text, isStreaming: isStreaming).compactMap { part -> PickList? in
            if case .picks(let list) = part { return list }
            return nil
        }.first
    }

    func testThePicksKipIsAskedForAreACard() {
        // The line is the one in planloop's voice.rs.
        let text = """
        I'd take the class: they'd do it together.

        - \u{1F381} **[Name](https://example.com/a_(b))** \u{00B7} about $40 \u{00B7} who or what it's for
        - \u{1F37D}\u{FE0F} **Dinner at the pier** \u{00B7} ~$120 \u{00B7} an evening out \u{00B7} by the water

        Want me to look for dates?
        """
        let parts = ReplyPart.parts(of: text)
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(parts[0], .words([.paragraph("I'd take the class: they'd do it together.")]))
        XCTAssertEqual(parts[2], .words([.paragraph("Want me to look for dates?")]))
        guard case .picks(let list) = parts[1] else { return XCTFail("no card") }
        XCTAssertEqual(list.groups.map(\.title), [nil])
        XCTAssertEqual(list.picks.map(\.symbol), ["gift", "fork.knife"])
        XCTAssertEqual(list.picks.map(\.name), ["Name", "Dinner at the pier"])
        XCTAssertEqual(list.picks.map(\.fact), ["about $40", "~$120"])
        XCTAssertEqual(list.picks.map(\.detail), ["who or what it's for", "an evening out \u{00B7} by the water"])
        XCTAssertEqual(list.picks.map(\.url), [URL(string: "https://example.com/a_(b)"), nil])
        XCTAssertFalse(ReplyPart.isWords(parts))
    }

    func testOtherWaysToWriteOne() {
        let list = picks("""
        1. \u{1F3A7} [**Headphones**](http://example.com) | $90 | for the train
        2. \u{1F9FF} **A charm** \u{2022} for luck on a very long journey \u{2022} $5
        3. \u{1F4CD} **The pier** \u{00B7} best at sunset
        """)
        XCTAssertEqual(list?.picks.map(\.symbol), ["headphones", PickList.Pick.anySymbol, "mappin.and.ellipse"])
        XCTAssertEqual(list?.picks.map(\.fact), ["$90", "$5", nil])
        XCTAssertEqual(list?.picks.map(\.detail), ["for the train", "for luck on a very long journey", "best at sunset"])
        XCTAssertEqual(list?.picks.first?.url, URL(string: "http://example.com"))
        // Only a web page opens.
        XCTAssertNil(PickList.Pick("\u{1F381} **[A](javascript:alert(1))** \u{00B7} $1 \u{00B7} b")?.url)
    }

    func testHeadingsAboveTheListsAreItsGroups() {
        let text = "For you two.\n\n### Together\n- \u{1F381} **A** \u{00B7} $1 \u{00B7} a\n\n### One each\n- \u{1F381} **B** \u{00B7} $2 \u{00B7} b\n- \u{1F381} **C** \u{00B7} $3 \u{00B7} c"
        let parts = ReplyPart.parts(of: text)
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(picks(text)?.groups.map(\.title), ["Together", "One each"])
        XCTAssertEqual(picks(text)?.groups.map(\.picks.count), [1, 2])
        XCTAssertTrue(noListAsText(parts), "the headings are the card's")
    }

    func testAnyOtherListStaysAList() {
        for text in [
            "- \u{1F381} **Only one** \u{00B7} $1 \u{00B7} a",
            "- \u{1F381} **A** \u{00B7} $1 \u{00B7} a\n- Something else",
            "- \u{1F381} **A**: $1\n- \u{1F381} **B**: $2",
            "- **A** \u{00B7} $1 \u{00B7} a\n- **B** \u{00B7} $2 \u{00B7} b",
            "- \u{1F558} **9 AM** \u{00B7} coffee\n- \u{1F559} **10 AM** \u{00B7} dentist",
            "- [ ] \u{1F381} **A** \u{00B7} $1 \u{00B7} a\n- [ ] \u{1F381} **B** \u{00B7} $2 \u{00B7} b",
            (0..<9).map { "- \u{1F381} **A\($0)** \u{00B7} $1 \u{00B7} a" }.joined(separator: "\n"),
        ] {
            XCTAssertNil(picks(text), text)
        }
    }

    /// Letter by letter, the picks never show as text first, and the words above keep their bubble.
    func testNothingShowsAsTextWhileItIsWritten() {
        let intro = "I'd take the class."
        let text = intro + "\n\n### Together\n- \u{1F381} **[Class](https://example.com)** \u{00B7} $90 \u{00B7} for both\n- \u{1F37D}\u{FE0F} **Dinner** \u{00B7} $120 \u{00B7} an evening out\n\n### One each\n- \u{1F3A7} **Headphones** \u{00B7} $80 \u{00B7} for the train"
        for end in text.indices where end >= text.index(text.startIndex, offsetBy: intro.count) {
            let parts = ReplyPart.parts(of: String(text[..<end]), isStreaming: true)
            XCTAssertEqual(parts.first, .words([.paragraph(intro)]), String(text[..<end]))
            XCTAssertTrue(parts.dropFirst().allSatisfy { if case .picks = $0 { return true } else { return false } }, String(text[..<end]))
            XCTAssertTrue(noListAsText(parts))
        }
        XCTAssertEqual(picks(text)?.picks.count, 3)
        // The next one's bullet isn't part of the one above it.
        XCTAssertEqual(picks("- \u{1F381} **A** \u{00B7} $1 \u{00B7} a\n-", isStreaming: true)?.picks.map(\.detail), ["a"])
    }

    func testAListToTickNeverShowsAsTextFirst() {
        let text = "Pack this.\n\n- [ ] Tent"
        for count in 0...text.count {
            let parts = ReplyPart.parts(of: String(text.prefix(count)), isStreaming: true)
            XCTAssertTrue(noListAsText(parts), String(text.prefix(count)))
        }
        // An ordinary one shows as soon as it's one.
        XCTAssertFalse(noListAsText(ReplyPart.parts(of: "Pack this.\n\n- T", isStreaming: true)))
    }

    func testCopyIsAPlainList() {
        XCTAssertEqual(picks("### A\n- \u{1F381} **B** \u{00B7} ~$1 \u{00B7} *c*\n- \u{1F381} **[D](https://e.com)** \u{00B7} $2 \u{00B7} f")?.text,
                       "A\nB \u{00B7} ~$1 \u{00B7} c\nD \u{00B7} $2 \u{00B7} f \u{00B7} https://e.com")
    }

    #if canImport(AppKit)
    func testEverySymbolExists() {
        for name in Set(PickList.Pick.symbols.values).union([PickList.Pick.anySymbol]) {
            XCTAssertNotNil(NSImage(systemSymbolName: name, accessibilityDescription: nil), name)
        }
    }
    #endif

    /// What `ReplyBubble.holds` checked before every answer went into bubbles (kip#227): no list or
    /// heading of the reply shows as plain words; a card has them.
    private func noListAsText(_ parts: [ReplyPart]) -> Bool {
        parts.allSatisfy { part in
            guard case .words(let blocks) = part else { return true }
            return !blocks.contains { block in
                switch block {
                case .heading, .list: return true
                default: return false
                }
            }
        }
    }

}

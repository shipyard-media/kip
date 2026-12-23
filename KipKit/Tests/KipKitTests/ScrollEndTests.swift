import XCTest
@testable import KipKit

final class ScrollEndTests: XCTestCase {
    /// At the end of a long chat, in a pane 800 points tall.
    private let end = ScrollEnd.Place(top: 9_200, contentHeight: 10_000, aboveEnd: 0, bars: 100)

    private func place(top: CGFloat, height: CGFloat = 10_000, bars: CGFloat = 100) -> ScrollEnd.Place {
        ScrollEnd.Place(top: top, contentHeight: height, aboveEnd: height - 800 - top, bars: bars)
    }

    func testRowsThatChangeHeightDontMoveYouFromTheEnd() {
        // Taller rows, with the view where it was.
        XCTAssertEqual(ScrollEnd.of(end, place(top: 9_200, height: 10_120), settled: true), .goBack)
        // Shorter rows, and the view went up a little more than they lost.
        XCTAssertEqual(ScrollEnd.of(end, place(top: 8_850, height: 9_700), settled: true), .goBack)
        // A step too small to matter.
        XCTAssertEqual(ScrollEnd.of(end, place(top: 9_200, height: 10_005), settled: true), .stay)
    }

    func testVoiceOverCanGoToAnOlderMessage() {
        // In steps, the first of them small.
        XCTAssertEqual(ScrollEnd.of(end, place(top: 9_179), settled: true), .left)
        XCTAssertEqual(ScrollEnd.of(place(top: 9_179), place(top: 8_700), settled: true), .left)
        // Far up, where the rows get their real height as they come into view.
        XCTAssertEqual(ScrollEnd.of(end, place(top: 3_000, height: 10_400), settled: true), .left)
        XCTAssertEqual(ScrollEnd.of(end, place(top: 3_000, height: 9_600), settled: true), .left)
    }

    func testOnlyTheSystemMovesItWhileItOpensOrIsAway() {
        XCTAssertEqual(ScrollEnd.of(end, place(top: 7_970), settled: false), .goBack)
    }

    func testABarThatChangesIsNotYou() {
        XCTAssertEqual(ScrollEnd.of(end, place(top: 9_150, bars: 150), settled: true), .goBack)
    }
}

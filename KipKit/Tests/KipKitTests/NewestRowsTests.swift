import XCTest
@testable import KipKit

final class NewestRowsTests: XCTestCase {
    func testAnOrdinaryChatIsLaidOutWhole() {
        var rows = NewestRows()
        XCTAssertEqual(rows.older(of: 0, isOpening: true), 0)
        XCTAssertEqual(rows.older(of: NewestRows.count, isOpening: true), 0)
        rows.settle(total: 12)
        // It grows while it's open: still nothing is guessed.
        XCTAssertEqual(rows.older(of: 80, isOpening: false), 0)
    }

    func testOnlyTheOldPartOfALongChatIsDrawnWhenNeeded() {
        var rows = NewestRows()
        XCTAssertEqual(rows.older(of: 500, isOpening: true), 500 - NewestRows.count)
        rows.settle(total: 500)
        // New messages don't move the ones you're reading from one part to the other.
        XCTAssertEqual(rows.older(of: 520, isOpening: false), 500 - NewestRows.count)
        XCTAssertEqual(rows.older(of: 3, isOpening: false), 3)
    }

    @MainActor
    func testAHistoryCountsEachTimeItComesIn() async {
        let store = ChatStore(service: DemoAgent(), address: DemoAgent.address)
        XCTAssertNil(store.historyLoads["conv_demo_story"])
        await store.open("conv_demo_story")
        XCTAssertEqual(store.historyLoads["conv_demo_story"], 1)
        await store.open("conv_demo_story")
        XCTAssertEqual(store.historyLoads["conv_demo_story"], 1)
    }

    func testTheLongDemoChatHasEveryHeightOfRow() {
        let history = DemoAgent.longHistory(requests: 40)
        XCTAssertEqual(history.messages.count, 80)
        XCTAssertEqual(Set(history.messages.map(\.id)).count, 80)
        XCTAssertEqual(history.previews.count, 8)
        XCTAssertEqual(history.messages.last?.text, DemoAgent.lastLine)
        XCTAssertTrue(history.messages.contains { Story.find(in: $0.text) != nil })
    }
}

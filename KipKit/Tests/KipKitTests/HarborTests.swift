import XCTest
@testable import KipKit

/// Busy conversations as boats (kip#165).
final class HarborTests: XCTestCase {
    private func harbor(_ ids: [String], needsYou: Set<String> = [], working: Set<String> = [], finished: Set<String> = []) -> Harbor? {
        Harbor(conversations: ids.map { ConversationSummary(id: $0, title: nil) }, needsYou: needsYou, working: working,
               finished: finished) { "Chat \($0)" }
    }

    func testNothingBusyIsNoHarbor() {
        XCTAssertNil(harbor(["a", "b"]))
    }

    func testWhatNeedsYouIsFirstAndThePierIsLast() {
        let found = harbor(["a", "b", "c", "d"], needsYou: ["c"], working: ["b", "c"], finished: ["a", "b"])
        XCTAssertEqual(found?.boats.map(\.id), ["c", "b", "a"])
        XCTAssertEqual(found?.boats.map(\.state), [.needsYou, .working, .done])
        XCTAssertEqual(found?.boats.first?.name, "Chat c")
    }

    func testFourBoatsThenHowManyMore() {
        let ids = (0..<7).map(String.init)
        let found = harbor(ids, working: Set(ids))
        XCTAssertEqual(found?.boats.map(\.id), ["0", "1", "2", "3"])
        XCTAssertEqual(found?.more, 3)
    }
}

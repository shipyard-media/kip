import XCTest
@testable import KipKit

/// A reminder's voyage to its flag, and what you say when it goes off (kip#159).
@MainActor
final class ReminderSailTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(in minutes: Double?, setMinutesAgo: Double = 5, rang: Bool = false, state: ScheduledItem.State = .active) -> ScheduledItem {
        ScheduledItem(id: "sch_1", conv: "c", kind: .reminder, text: "Stretch", state: state,
                      next: minutes.map { now.addingTimeInterval($0 * 60) },
                      created: now.addingTimeInterval(-setMinutesAgo * 60), rang: rang ? now : nil)
    }

    func testItCountsDownOnlyInTheLastHour() {
        XCTAssertEqual(ReminderSail.phase(of: item(in: 90), now: now), .waiting)
        XCTAssertEqual(ReminderSail.progress(of: item(in: 90), now: now), 0)
        XCTAssertEqual(ReminderSail.phase(of: item(in: 10), now: now), .sailing(until: now.addingTimeInterval(600)))
    }

    func testTheBoatStartsWhereItWasSetOrAnHourBefore() {
        XCTAssertEqual(ReminderSail.progress(of: item(in: 5, setMinutesAgo: 5), now: now), 0.5, accuracy: 0.001)
        XCTAssertEqual(ReminderSail.progress(of: item(in: 30, setMinutesAgo: 600), now: now), 0.5, accuracy: 0.001)
        XCTAssertEqual(ReminderSail.progress(of: item(in: -1), now: now), 1, "never past the flag")
    }

    func testMovedTenMinutesItStartsAgain() {
        var moved = item(in: 10, setMinutesAgo: 600)
        moved.lastFired = now
        XCTAssertEqual(ReminderSail.progress(of: moved, now: now), 0, accuracy: 0.001)
    }

    func testItWaitsForYouOnceItRang() {
        XCTAssertEqual(ReminderSail.phase(of: item(in: nil, rang: true, state: .done), now: now), .rung)
        XCTAssertEqual(ReminderSail.phase(of: item(in: 600, rang: true), now: now), .rung, "a repeating one too")
        XCTAssertEqual(ReminderSail.phase(of: item(in: nil, state: .cancelled), now: now), .over)
    }

    func testTheMacSaysWhenItRangAndWhenItWasDone() throws {
        let json = #"{"id":"sch_1","conv":"c","kind":"reminder","text":"Stretch","state":"done","created":"2026-12-22T10:00:00Z","last_fired":"2026-12-22T10:10:00Z","rang":"2026-12-22T10:10:00Z"}"#
        let item = try JSONDecoder().decode(ScheduledItem.self, from: Data(json.utf8))
        XCTAssertNotNil(item.rang)
        XCTAssertNil(item.checked)
        XCTAssertEqual(item.lastSet, item.lastFired)
        XCTAssertNoThrow(try JSONDecoder().decode(ScheduledItem.self, from: Data(#"{"id":"s","conv":"c","kind":"task"}"#.utf8)), "an older Mac")
    }

    func testAnOlderMacTakesNoAnswers() {
        XCTAssertFalse(ChatStore().canAnswerReminders)
    }
}

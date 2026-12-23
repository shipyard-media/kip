import XCTest
@testable import KipKit

/// When a reminder's card counts down, and what you say when it goes off (kip#159).
@MainActor
final class ReminderClockTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(in minutes: Double?, setMinutesAgo: Double = 5, rang: Bool = false, state: ScheduledItem.State = .active) -> ScheduledItem {
        ScheduledItem(id: "sch_1", conv: "c", kind: .reminder, text: "Stretch", state: state,
                      next: minutes.map { now.addingTimeInterval($0 * 60) },
                      created: now.addingTimeInterval(-setMinutesAgo * 60), rang: rang ? now : nil)
    }

    func testItCountsDownOnlyInTheLastHour() {
        XCTAssertEqual(ReminderClock.phase(of: item(in: 90), now: now), .waiting)
        XCTAssertEqual(ReminderClock.phase(of: item(in: 10), now: now), .counting(until: now.addingTimeInterval(600)))
    }

    func testItWaitsForYouOnceItRang() {
        XCTAssertEqual(ReminderClock.phase(of: item(in: nil, rang: true, state: .done), now: now), .rung)
        XCTAssertEqual(ReminderClock.phase(of: item(in: 600, rang: true), now: now), .rung, "a repeating one too")
        XCTAssertEqual(ReminderClock.phase(of: item(in: nil, state: .cancelled), now: now), .over)
    }

    func testTheMacSaysWhenItRangAndWhenItWasDone() throws {
        let json = #"{"id":"sch_1","conv":"c","kind":"reminder","text":"Stretch","state":"done","created":"2026-12-22T10:00:00Z","last_fired":"2026-12-22T10:10:00Z","rang":"2026-12-22T10:10:00Z"}"#
        let item = try JSONDecoder().decode(ScheduledItem.self, from: Data(json.utf8))
        XCTAssertNotNil(item.rang)
        XCTAssertNil(item.checked)
        XCTAssertNoThrow(try JSONDecoder().decode(ScheduledItem.self, from: Data(#"{"id":"s","conv":"c","kind":"task"}"#.utf8)), "an older Mac")
    }

    func testAnOlderMacTakesNoAnswers() {
        XCTAssertFalse(ChatStore().canAnswerReminders)
    }
}

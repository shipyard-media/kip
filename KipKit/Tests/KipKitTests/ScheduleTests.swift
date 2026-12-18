import XCTest
@testable import KipKit

@MainActor
final class ScheduleTests: XCTestCase {
    private let itemJSON = #"{"id":"sch_1","conv":"c","kind":"reminder","text":"Take the laundry out","state":"active","time_zone":"America/Los_Angeles","when":"Today at 1:40 PM","next":"2026-12-18T13:40:15-08:00","upcoming":["2026-12-18T13:40:15-08:00"],"created":"2026-12-18T13:30:15.000-08:00"}"#

    func testAnItemReadsItsTimes() throws {
        let item = try JSONDecoder().decode(ScheduledItem.self, from: Data(itemJSON.utf8))
        XCTAssertEqual(item.kind, .reminder)
        XCTAssertTrue(item.isActive)
        XCTAssertFalse(item.isRepeating)
        XCTAssertEqual(item.schedule, "Today at 1:40 PM")
        XCTAssertEqual(item.upcoming.count, 1)
        XCTAssertEqual(item.next, item.upcoming.first)
        let weird = try JSONDecoder().decode(ScheduledItem.self, from: Data(#"{"id":"sch_2","conv":"c","kind":"task","text":"x","state":"someday"}"#.utf8))
        XCTAssertFalse(weird.isActive, "a state this Kip doesn't know isn't waiting")
    }

    func testEventsForSettingAndRemindersDecode() {
        guard case .schedule(let change, let item, let run)? = AgentEvent.decode(#"{"type":"schedule","change":"added","conv":"c","run":"run_1","item":\#(itemJSON)}"#) else {
            return XCTFail("not a schedule event")
        }
        XCTAssertEqual(change, "added")
        XCTAssertEqual(item.id, "sch_1")
        XCTAssertEqual(run, "run_1")
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"reminder","conv":"c","run":"run_2","id":"sch_1","text":"Take the laundry out","ts":"x"}"#),
            .reminder(conv: "c", run: "run_2", id: "sch_1", text: "Take the laundry out", late: false)
        )
    }

    func testTheHistoryKeepsCardsRemindersAndScheduledRequests() throws {
        let json = #"""
        {"id":"c","messages":[
          {"seq":1,"ts":"2026-12-18T13:30:15.000-08:00","run":"run_1","role":"user","content":"Remind me"},
          {"seq":2,"ts":"2026-12-18T13:30:16.000-08:00","run":"run_1","role":"assistant","content":"Take the laundry out","kind":"schedule","id":"sch_1","schedule":\#(itemJSON)},
          {"seq":3,"ts":"2026-12-18T13:40:15.000-08:00","run":"run_2","role":"assistant","content":"Take the laundry out","kind":"reminder","id":"sch_1","late":true},
          {"seq":4,"ts":"2026-12-18T13:41:00.000-08:00","run":"run_3","role":"user","content":"Say good morning","scheduled":"sch_2"}
        ]}
        """#
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.messages.count, 4)
        XCTAssertTrue(history.messages[1].isScheduleCard)
        XCTAssertEqual(history.messages[1].about, "sch_1")
        XCTAssertEqual(history.messages[2].kind, .reminder(late: true))
        XCTAssertTrue(history.messages[2].isBubble, "a reminder isn't folded into the work line")
        XCTAssertEqual(history.messages[3].scheduled, "sch_2")
        XCTAssertNil(history.messages[0].scheduled)
    }

    func testTheStoreShowsTheCardAndTheReminderAndKeepsTheList() async throws {
        let store = ChatStore()
        await store.open("c")
        let item = try JSONDecoder().decode(ScheduledItem.self, from: Data(itemJSON.utf8))
        store.apply(.schedule(change: "added", item: item, run: "run_1"))
        store.apply(.schedule(change: "added", item: item, run: "run_1"))
        XCTAssertEqual(store.messages["c"]?.filter(\.isScheduleCard).count, 1, "once")
        XCTAssertEqual(store.upcoming.map(\.id), ["sch_1"])
        XCTAssertEqual(store.scheduledItem("sch_1")?.text, "Take the laundry out")

        store.apply(.reminder(conv: "c", run: "run_2", id: "sch_1", text: "Take the laundry out", late: false))
        XCTAssertEqual(store.messages["c"]?.last?.kind, .reminder(late: false))

        var done = item
        done.state = .done
        store.apply(.schedule(change: "done", item: done, run: nil))
        XCTAssertTrue(store.upcoming.isEmpty)
        XCTAssertEqual(store.scheduled.count, 1, "kept, so its card can say Done")
    }

    func testWaitingOnesComeFirstSoonestFirst() {
        let soon = ScheduledItem(id: "a", conv: "c", kind: .reminder, text: "a", next: Date(timeIntervalSinceNow: 60))
        let later = ScheduledItem(id: "b", conv: "c", kind: .task, text: "b", next: Date(timeIntervalSinceNow: 600))
        let over = ScheduledItem(id: "z", conv: "c", kind: .reminder, text: "z", state: .cancelled)
        XCTAssertEqual(ChatStore.ordered([over, later, soon]).map(\.id), ["a", "b", "z"])
    }

    func testRemindersHavePlainWordsWhileKipSetsThem() {
        XCTAssertEqual(ToolLabel.describe("schedule.add"), "Setting a reminder")
        XCTAssertEqual(ToolLabel.describe("schedule__list"), "Checking your reminders")
        XCTAssertEqual(ToolLabel.describe("schedule.cancel"), "Cancelling a reminder")
        XCTAssertTrue(ChatStore.isQuiet("schedule.add"), "the card shows it instead")
    }
}

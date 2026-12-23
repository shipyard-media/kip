import XCTest
@testable import KipKit

/// The card Kip brings you: the real thing you're saying yes to, and the line it becomes (kip#158).
final class AskedThingTests: XCTestCase {
    private let pacific = TimeZone(identifier: "America/Los_Angeles")!

    private func approval(_ tool: String, _ args: String, label: String? = nil) throws -> Approval {
        let label = label.map { #""label":"\#($0)","# } ?? ""
        let json = #"{"id":"tc_1","kind":"tool","tool":"\#(tool)",\#(label)"args":\#(args),"conv":"c","run":"r","state":"pending"}"#
        return try JSONDecoder().decode(PlanloopApproval.self, from: Data(json.utf8)).approval
    }

    private func thing(_ tool: String, _ args: String) throws -> AskedThing? {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(args.utf8))
        return AskedThing.make(tool: tool, args: value, timeZone: pacific, locale: Locale(identifier: "en_US"))
    }

    func testAReminderIsDrawnAsOne() throws {
        let ask = try approval("reminders__create", #"{"title":"Book the campsite","list":"Camping","notes":"Site 14 if it's free"}"#)
        XCTAssertEqual(ask.deed?.question, "Add this to Reminders?")
        XCTAssertEqual(ask.thing, AskedThing(shape: .reminder, title: "Book the campsite", facts: ["Camping"], text: "Site 14 if it's free"))
    }

    func testAnythingItDoesNotKnowIsShownInWordsInstead() throws {
        let ask = try approval("reminders.create", #"{"title":"Stretch","repeat":"daily"}"#)
        XCTAssertNil(ask.thing, "what you say yes to is never left out")
        XCTAssertNotNil(ask.detail)
        XCTAssertNil(try thing("reminders.delete", #"{"id":"x"}"#))
        XCTAssertNil(try thing("exeat.exec", #"{"command":"ls"}"#))
    }

    func testAnEmailShowsAllOfItsWords() throws {
        let body = String(repeating: "See you on Friday. ", count: 40) + "Bye"
        let ask = try approval("google.mail_send", #"{"to":["ann@example.com"],"cc":["bo@example.com"],"subject":"Friday","body":"\#(body)"}"#,
                               label: "Send email to ann@example.com (cc bo@example.com): Friday")
        XCTAssertEqual(ask.thing?.facts, ["To: ann@example.com", "Cc: bo@example.com"])
        XCTAssertEqual(ask.thing?.text, body)
        XCTAssertEqual(ask.deed?.name, "Friday")
        XCTAssertNil(try thing("google.mail_send", #"{"subject":"Friday"}"#), "nobody to send it to")
    }

    func testAnEventSaysWhenAndWhoIsInvited() throws {
        let event = try thing("google__calendar_create", #"{"summary":"Lunch","start":"2099-12-23T12:00","end":"2099-12-23T13:00","attendees":["ann@example.com"],"calendar":"primary"}"#)
        XCTAssertEqual(event?.title, "Lunch")
        XCTAssertEqual(event?.facts.count, 2)
        XCTAssertEqual(event?.facts.last, "Invites ann@example.com")
    }

    func testOneDayIsSaidOnce() {
        XCTAssertEqual(AskedThing.span(from: "Tue, Dec 23 at 12:00 PM", to: "Tue, Dec 23 at 1:00 PM"), "Tue, Dec 23 at 12:00 PM to 1:00 PM")
        XCTAssertEqual(AskedThing.span(from: "Tue, Dec 23", to: "Tue, Dec 23"), "Tue, Dec 23")
        XCTAssertEqual(AskedThing.span(from: "Tue, Dec 23", to: "Wed, Dec 24"), "Tue, Dec 23 to Wed, Dec 24")
    }

    func testAContactWithOnlyACompany() throws {
        XCTAssertEqual(try thing("contacts.create", #"{"organization":"Harbor Cafe","phones":["555-0100"]}"#),
                       AskedThing(shape: .contact, title: "Harbor Cafe", facts: ["555-0100"]))
    }

    func testAddingToANoteShowsAllThatIsAdded() throws {
        let text = String(repeating: "Milk and eggs. ", count: 30) + "Tea"
        XCTAssertEqual(try thing("notes.append", #"{"id":"n1","current_title":"Groceries","text":"\#(text)"}"#)?.text, text)
    }

    // MARK: The line it becomes

    func testItSaysAddedOnlyOnceItIs() {
        let deed = Deed(kind: .addReminder, name: "Stretch")
        XCTAssertEqual(deed.line(.allowed, worked: true), "Added \u{201C}Stretch\u{201D} to Reminders")
        XCTAssertEqual(deed.line(.allowed, worked: false), "Couldn\u{2019}t add \u{201C}Stretch\u{201D} to Reminders")
        XCTAssertFalse(deed.line(.allowed, worked: nil).hasPrefix("Added"))
        XCTAssertEqual(deed.line(.denied, worked: nil), "Didn\u{2019}t add \u{201C}Stretch\u{201D} to Reminders")
        XCTAssertEqual(Deed(kind: .sendEmail).line(.allowed, worked: true), "Sent it")
    }

    func testNamesInTheAgentsOwnLabels() {
        XCTAssertEqual(Deed.name(in: "Send email to ann@example.com: Friday"), "Friday")
        XCTAssertEqual(Deed.name(in: "Add to calendar: Lunch, 2026-12-23T12:00:00-08:00, invites ann@example.com"), "Lunch")
        XCTAssertNil(Deed.name(in: "Delete a calendar event"))
        XCTAssertNil(Deed.name(in: nil))
    }

    func testTheLineStandsInForItsStep() {
        let step = WorkStep(id: "tc_1", run: "r", tool: "reminders.create", target: "Stretch", ok: true, finished: true)
        let record = Record(outcome: .allowed, title: "Adding to Apple Reminders", target: "Stretch", deed: Deed(kind: .addReminder, name: "Stretch"))
        let rows = WorkOutline.rows([step], records: [DatedRecord(record, step: "tc_1")])
        XCTAssertEqual(rows.map(\.id), ["tc_1"])
        guard case .record(let shown)? = rows.first?.content else { return XCTFail("expected the line") }
        XCTAssertEqual(shown.worked, true)
        XCTAssertEqual(FinishedWork.text(rows: rows, steps: [step], time: RunTime(run: "r", state: "success", seconds: 9)), "Worked for 9 seconds \u{00B7} 1 step")
    }

    func testTheWordsForMailAndTheCalendar() {
        XCTAssertEqual(ToolLabel.describe("google.mail_search"), "Checking your mail")
        XCTAssertEqual(ToolLabel.describe("google__calendar_events"), "Checking your calendar")
    }
}

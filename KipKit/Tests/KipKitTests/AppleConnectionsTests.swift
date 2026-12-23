import XCTest
@testable import KipKit

// MARK: - Fakes

private final class FakeContacts: ContactsStore {
    var cards: [ContactCard] = [
        ContactCard(id: "c1", name: "Dana Reyes", emails: [LabeledValue(label: "work", value: "dana@example.com")], phones: [LabeledValue(value: "+1 555 0100")]),
        ContactCard(id: "c2", name: "Danny Ocean"),
    ]
    var created: [NewContact] = []

    func search(_ query: String, limit: Int) throws -> [ContactCard] {
        Array(cards.filter { $0.name.localizedCaseInsensitiveContains(query) }.prefix(limit))
    }
    func contact(id: String) throws -> ContactCard? { cards.first { $0.id == id } }
    func create(_ contact: NewContact) throws -> ContactCard {
        created.append(contact)
        let card = ContactCard(id: "c\(cards.count + 1)", name: [contact.givenName, contact.familyName].compactMap { $0 }.joined(separator: " "))
        cards.append(card)
        return card
    }
}

private final class FakeReminders: RemindersStore {
    var allLists = [
        ReminderList(id: "L1", title: "Reminders", isDefault: true),
        ReminderList(id: "L2", title: "Groceries"),
        ReminderList(id: "L3", title: "Home"),
        ReminderList(id: "L4", title: "home"),
    ]
    var items: [ReminderItem] = [
        ReminderItem(id: "r1", title: "Buy milk", list: "Groceries"),
        ReminderItem(id: "r2", title: "Call the plumber", list: "Reminders", due: ReminderDue(year: 2026, month: 12, day: 23, hour: 9, minute: 0)),
    ]
    var createdIn: [(NewReminder, ReminderList?)] = []
    var changed: [String] = []

    func lists() throws -> [ReminderList] { allLists }
    func reminders(in list: ReminderList?, includeCompleted: Bool) throws -> [ReminderItem] {
        items.filter { (list == nil || $0.list == list!.title) && (includeCompleted || !$0.completed) }
    }
    func reminder(id: String) throws -> ReminderItem? { items.first { $0.id == id } }
    func create(_ reminder: NewReminder, in list: ReminderList?) throws -> ReminderItem {
        createdIn.append((reminder, list))
        let item = ReminderItem(id: "r\(items.count + 1)", title: reminder.title, list: list?.title ?? "Reminders", due: reminder.due, notes: reminder.notes,
                                priority: reminder.priority?.eventKit ?? 0)
        items.append(item)
        return item
    }
    func setCompleted(id: String, _ completed: Bool) throws -> ReminderItem {
        changed.append("complete \(id) \(completed)")
        return items.first { $0.id == id }!
    }
    func update(id: String, _ changes: ReminderChanges) throws -> ReminderItem {
        changed.append("update \(id) \(changes.due)")
        return items.first { $0.id == id }!
    }
    func delete(id: String) throws -> ReminderItem {
        changed.append("delete \(id)")
        return items.first { $0.id == id }!
    }
}

private final class FakeNotes: NotesStore {
    var notes: [NoteDetail] = [
        NoteDetail(summary: NoteSummary(id: "n1", title: "Shopping", folder: "Notes"), text: "Shopping\nEggs"),
        NoteDetail(summary: NoteSummary(id: "n2", title: "Trip photos", folder: "Notes"), text: "Trip photos", attachments: 3),
        NoteDetail(summary: NoteSummary(id: "n3", title: "Bank", folder: "Notes"), text: "", locked: true),
    ]
    var appended: [(String, String)] = []
    var createdHTML: [String] = []

    func folders() throws -> [NoteFolder] { [NoteFolder(id: "f1", name: "Notes", account: "iCloud")] }
    func search(_ query: String, in folder: NoteFolder?, limit: Int) throws -> [NoteSummary] {
        notes.filter { query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) }.prefix(limit).map(\.summary)
    }
    func note(id: String) throws -> NoteDetail? { notes.first { $0.summary.id == id } }
    func create(html: String, in folder: NoteFolder?) throws -> NoteSummary {
        createdHTML.append(html)
        return NoteSummary(id: "n9", title: "New", folder: folder?.name ?? "Notes")
    }
    func append(id: String, html: String) throws -> NoteSummary {
        appended.append((id, html))
        return notes.first { $0.summary.id == id }!.summary
    }
}

private func object(_ text: String) -> [String: JSONValue] {
    try! JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)).objectValue!
}

private func failure(_ work: () throws -> Any) -> String? {
    do {
        _ = try work()
        return nil
    } catch let f as MCPToolFailure {
        return f.message
    } catch {
        return "\(error)"
    }
}

// MARK: - Tests

final class AppleConnectionsTests: XCTestCase {
    // MARK: The MCP server

    func testTheServerAnswersInitializeListAndCalls() throws {
        let server = MCPLineServer(provider: RemindersTools(store: FakeReminders()), version: "9")
        let initialize = object(server.handle(line: #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#)!)
        XCTAssertEqual(initialize["id"], .number(1))
        XCTAssertEqual(initialize["result"]?["protocolVersion"]?.stringValue, MCPLineServer.protocolVersion)
        XCTAssertTrue(initialize["result"]?["instructions"]?.stringValue?.contains("schedule__add") ?? false)

        XCTAssertNil(server.handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
        XCTAssertNil(server.handle(line: "   "))

        let list = object(server.handle(line: #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)!)
        guard case .array(let tools)? = list["result"]?["tools"] else { return XCTFail("no tools") }
        let readOnly = Dictionary(uniqueKeysWithValues: tools.map { ($0["name"]!.stringValue!, $0["annotations"]!["readOnlyHint"]!.boolValue!) })
        XCTAssertEqual(readOnly, ["lists": true, "list": true, "create": false, "complete": false, "update": false, "delete": false])

        let call = object(server.handle(line: #"{"jsonrpc":"2.0","id":"a","method":"tools/call","params":{"name":"lists","arguments":{}}}"#)!)
        XCTAssertEqual(call["id"], .string("a"))
        XCTAssertEqual(call["result"]?["isError"], .bool(false))
        XCTAssertTrue(call["result"]?["content"]?.jsonText.contains("Groceries") ?? false)

        let bad = object(server.handle(line: #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"create","arguments":{"title":""}}}"#)!)
        XCTAssertEqual(bad["result"]?["isError"], .bool(true))

        let unknown = object(server.handle(line: #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"run_script","arguments":{}}}"#)!)
        XCTAssertEqual(unknown["error"]?["code"], .number(-32602))
        XCTAssertEqual(object(server.handle(line: #"{"jsonrpc":"2.0","id":5,"method":"nope"}"#)!)["error"]?["code"], .number(-32601))
        XCTAssertEqual(object(server.handle(line: "{not json")!)["error"]?["code"], .number(-32700))
        // Each reply is one line.
        XCTAssertFalse(server.handle(line: #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)!.contains("\n"))
    }

    func testRunReadsLinesUntilTheInputEnds() {
        var lines = [#"{"jsonrpc":"2.0","id":1,"method":"ping"}"#, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#]
        var out: [String] = []
        MCPLineServer(provider: NotesTools(store: FakeNotes())).run(readLine: { lines.isEmpty ? nil : lines.removeFirst() }, write: { out.append($0) })
        XCTAssertEqual(out.count, 1)
    }

    // MARK: Contacts

    func testContactsSearchAndAdd() throws {
        let store = FakeContacts()
        let tools = ContactsTools(store: store)
        let found = try tools.call("search", arguments: ["query": .string("dan"), "limit": .number(1)])
        XCTAssertEqual(found["count"], .number(1))
        XCTAssertEqual(found["contacts"]?.jsonText.contains("dana@example.com"), true)
        XCTAssertEqual(failure { try tools.call("search", arguments: [:]) }, "query is needed.")
        XCTAssertNotNil(failure { try tools.call("read", arguments: ["id": .string("zzz")]) })

        XCTAssertEqual(failure { try tools.call("create", arguments: ["given_name": .string("Sam"), "emails": .array([.string("not an email")])]) },
                       "not an email isn't an email address.")
        XCTAssertEqual(failure { try tools.call("create", arguments: ["given_name": .string("Sam"), "phones": .string("call me")]) },
                       "call me isn't a phone number.")
        XCTAssertTrue(store.created.isEmpty)
        _ = try tools.call("create", arguments: ["given_name": .string("Sam"), "family_name": .string("Lee"),
                                                 "emails": .string("sam@example.com"), "phones": .array([.string("(714) 555-0199")])])
        XCTAssertEqual(store.created, [NewContact(givenName: "Sam", familyName: "Lee", emails: ["sam@example.com"], phones: ["(714) 555-0199"])])
    }

    // MARK: Reminders

    func testDueDatesParse() {
        XCTAssertEqual(ReminderDue.parse("2026-12-23"), ReminderDue(year: 2026, month: 12, day: 23))
        XCTAssertEqual(ReminderDue.parse("2026-12-23T17:00"), ReminderDue(year: 2026, month: 12, day: 23, hour: 17, minute: 0))
        XCTAssertEqual(ReminderDue.parse("2026-12-23 07:05:30"), ReminderDue(year: 2026, month: 12, day: 23, hour: 7, minute: 5))
        let la = TimeZone(identifier: "America/Los_Angeles")!
        XCTAssertEqual(ReminderDue.parse("2026-12-24T01:00Z", timeZone: la), ReminderDue(year: 2026, month: 12, day: 23, hour: 17, minute: 0))
        XCTAssertEqual(ReminderDue.parse("2026-12-23T20:00-05:00", timeZone: la), ReminderDue(year: 2026, month: 12, day: 23, hour: 17, minute: 0))
        for bad in ["tomorrow", "2026-02-30", "2026-13-01", "26-12-23", "2026-12-23T25:00", "2026-12-23T5pm", "2026-12-23X10:00", "2026-12-23T10:00+99:00"] {
            XCTAssertNil(ReminderDue.parse(bad), bad)
        }
        XCTAssertEqual(ReminderDue(year: 2026, month: 1, day: 2, hour: 3, minute: 4).text, "2026-01-02T03:04")
        XCTAssertEqual(ReminderDue(year: 2026, month: 1, day: 2).text, "2026-01-02")
    }

    func testRemindersFindListsByNameAndAdd() throws {
        let store = FakeReminders()
        let tools = RemindersTools(store: store)
        _ = try tools.call("create", arguments: ["title": .string("Eggs"), "list": .string("groceries"), "due": .string("2026-12-24"), "priority": .string("High")])
        XCTAssertEqual(store.createdIn.last?.1?.id, "L2")
        XCTAssertEqual(store.createdIn.last?.0.due, ReminderDue(year: 2026, month: 12, day: 24))
        XCTAssertEqual(store.createdIn.last?.0.priority, .high)
        _ = try tools.call("create", arguments: ["title": .string("Default list")])
        XCTAssertNil(store.createdIn.last?.1)

        XCTAssertEqual(failure { try tools.call("create", arguments: ["title": .string("x"), "list": .string("Work")]) },
                       "There's no list called Work. The lists are: Reminders, Groceries, Home, home.")
        XCTAssertNotNil(failure { try tools.call("create", arguments: ["title": .string("x"), "list": .string("HOME")]) })
        _ = try tools.call("create", arguments: ["title": .string("x"), "list": .string("L4")])
        XCTAssertEqual(store.createdIn.last?.1?.id, "L4")
        XCTAssertEqual(failure { try tools.call("create", arguments: ["title": .string("x"), "due": .string("Friday")]) },
                       "due must look like 2026-12-23 or 2026-12-23T17:00.")
        XCTAssertNotNil(failure { try tools.call("create", arguments: ["title": .string("x"), "priority": .string("urgent")]) })

        let listed = try tools.call("list", arguments: ["query": .string("plumber")])
        XCTAssertEqual(listed["count"], .number(1))
        XCTAssertTrue(listed.jsonText.contains("2026-12-23T09:00"))
    }

    func testChangesCheckTheTitleFirst() throws {
        let store = FakeReminders()
        let tools = RemindersTools(store: store)
        let wrong = failure { try tools.call("delete", arguments: ["id": .string("r1"), "current_title": .string("Call the plumber")]) }
        XCTAssertTrue(wrong?.contains("Nothing was changed") ?? false, wrong ?? "")
        XCTAssertNotNil(failure { try tools.call("complete", arguments: ["id": .string("r1")]) })
        XCTAssertNotNil(failure { try tools.call("complete", arguments: ["id": .string("r9"), "current_title": .string("Buy milk")]) })
        XCTAssertTrue(store.changed.isEmpty)

        _ = try tools.call("complete", arguments: ["id": .string("r1"), "current_title": .string(" buy MILK ")])
        _ = try tools.call("update", arguments: ["id": .string("r2"), "current_title": .string("Call the plumber"), "due": .null])
        _ = try tools.call("delete", arguments: ["id": .string("r1"), "current_title": .string("Buy milk")])
        XCTAssertEqual(store.changed, ["complete r1 true", "update r2 clear", "delete r1"])
        XCTAssertEqual(failure { try tools.call("update", arguments: ["id": .string("r1"), "current_title": .string("Buy milk")]) },
                       "Nothing to change: give a title, due, notes, priority or list.")
    }

    // MARK: Notes

    func testNotesHTMLEscapesEverything() {
        XCTAssertEqual(NotesHTML.escape(#"<script>"a" & 'b'</script>"#), "&lt;script&gt;&quot;a&quot; &amp; &#39;b&#39;&lt;/script&gt;")
        XCTAssertEqual(NotesHTML.note(title: "Plan <A>", text: "one\n\ntwo"), "<div><h1>Plan &lt;A&gt;</h1></div><div>one</div><div><br></div><div>two</div>")
        XCTAssertEqual(NotesHTML.note(title: "Only", text: nil), "<div><h1>Only</h1></div>")
    }

    func testNotesReadWriteAndRefuseRiskyChanges() throws {
        let store = FakeNotes()
        let tools = NotesTools(store: store)
        let read = try tools.call("read", arguments: ["id": .string("n1")])
        XCTAssertEqual(read["text"], .string("Shopping\nEggs"))
        XCTAssertEqual(failure { try tools.call("read", arguments: ["id": .string("n3")]) }, "That note is locked, so Kip can't read it.")

        _ = try tools.call("create", arguments: ["title": .string("Ideas"), "text": .string("<b>bold</b>"), "folder": .string("notes")])
        XCTAssertEqual(store.createdHTML, ["<div><h1>Ideas</h1></div><div>&lt;b&gt;bold&lt;/b&gt;</div>"])

        XCTAssertTrue(failure { try tools.call("append", arguments: ["id": .string("n2"), "current_title": .string("Trip photos"), "text": .string("x")]) }?
            .contains("pictures") ?? false)
        XCTAssertNotNil(failure { try tools.call("append", arguments: ["id": .string("n3"), "current_title": .string("Bank"), "text": .string("x")]) })
        XCTAssertNotNil(failure { try tools.call("append", arguments: ["id": .string("n1"), "current_title": .string("Bank"), "text": .string("x")]) })
        XCTAssertTrue(store.appended.isEmpty)
        _ = try tools.call("append", arguments: ["id": .string("n1"), "current_title": .string("Shopping"), "text": .string("Milk & bread")])
        XCTAssertEqual(store.appended.first?.1, "<div>Milk &amp; bread</div>")
    }

    // MARK: What Kip shows

    func testStatusDecodesWithEveryConnection() throws {
        let json = #"{"available":true,"connections":[{"id":"reminders","enabled":true,"access":"granted"},{"id":"photos","enabled":true},{"id":"notes","access":"not_determined"}]}"#
        let status = try JSONDecoder().decode(AppleConnections.self, from: Data(json.utf8))
        XCTAssertTrue(status.available)
        XCTAssertEqual(status.connections.map(\.kind), [.contacts, .notes, .reminders, .messages])
        XCTAssertEqual(status.connection(.reminders), .init(kind: .reminders, enabled: true, access: .granted))
        XCTAssertEqual(status.connection(.notes).access, .notDetermined)
        XCTAssertEqual(status.connection(.contacts), .init(kind: .contacts, enabled: false, access: .unknown))
        XCTAssertFalse(status.connection(.messages).enabled, "off until someone turns it on")

        // The Mac's own answer wins, except that "can't say" doesn't hide what the agent heard.
        let local = status.updatingAccess { $0 == .contacts ? .denied : .unknown }
        XCTAssertEqual(local.connection(.contacts).access, .denied)
        XCTAssertEqual(local.connection(.reminders).access, .granted)
        XCTAssertTrue(local.connection(.contacts).access.isBlocked)

        let off = try JSONDecoder().decode(AppleConnections.self, from: Data(#"{"available":false,"problem":"Needs Kip for Mac."}"#.utf8))
        XCTAssertFalse(off.available)
        XCTAssertEqual(off.problem, "Needs Kip for Mac.")
    }

    func testToolsReadAsWhatTheyDoAndAreNotFiles() {
        XCTAssertEqual(ToolLabel.describe("reminders.list"), "Checking Apple Reminders")
        XCTAssertEqual(ToolLabel.describe("reminders__create"), "Adding to Apple Reminders")
        XCTAssertEqual(ToolLabel.describe("schedule.list"), "Checking your reminders")
        XCTAssertEqual(ToolLabel.describe("contacts.search"), "Looking up a contact")
        XCTAssertEqual(ToolLabel.describe("notes.read"), "Reading a note")
        XCTAssertEqual(ToolLabel.describe("notes.create"), "Writing a new note")
        XCTAssertEqual(WorkKind(tool: "notes.read"), .other)
        XCTAssertEqual(WorkKind(tool: "exeat.read"), .readFile)
        XCTAssertFalse(AppleConnectionAsk.isAppleTool("contactsx.create"))
        XCTAssertFalse(AppleConnectionAsk.isAppleTool("schedule.add"))
    }

    func testApprovalCardsSayExactlyWhatWillHappen() throws {
        let la = TimeZone(identifier: "America/Los_Angeles")!
        let en = Locale(identifier: "en_US")
        let args = JSONValue.object(["title": .string("Buy milk"), "list": .string("Groceries"), "due": .string("2030-03-05T17:00"), "priority": .string("High")])
        let ask = try XCTUnwrap(AppleConnectionAsk.make(tool: "reminders.create", args: args, timeZone: la, locale: en))
        XCTAssertEqual(ask.title, "Add a reminder to Apple Reminders")
        XCTAssertEqual(ask.target, "Buy milk")
        XCTAssertEqual(ask.details, ["List: Groceries", "Due: Tue, Mar 5, 2030 at 5:00\u{202F}PM", "Priority: high"])

        let delete = try XCTUnwrap(AppleConnectionAsk.make(tool: "reminders__delete", args: .object(["id": .string("x"), "current_title": .string("Buy milk")])))
        XCTAssertEqual(delete.target, "Buy milk")
        XCTAssertTrue(delete.details.isEmpty)

        let contact = try XCTUnwrap(AppleConnectionAsk.make(tool: "contacts.create", args: .object([
            "given_name": .string("Sam"), "family_name": .string("Lee"), "emails": .array([.string("sam@example.com")]),
        ])))
        XCTAssertEqual(contact.target, "Sam Lee")
        XCTAssertEqual(contact.details, ["Email: sam@example.com"])
        XCTAssertNil(AppleConnectionAsk.make(tool: "exeat.write", args: nil))

        // The approval itself, as the agent sends it.
        let raw = #"{"id":"tc_1","kind":"tool","tool":"reminders.create","label":"reminders.create: Buy milk","args":{"title":"Buy milk","list":"Groceries"},"state":"pending"}"#
        let approval = try JSONDecoder().decode(PlanloopApproval.self, from: Data(raw.utf8)).approval
        XCTAssertEqual(approval.title, "Add a reminder to Apple Reminders")
        XCTAssertEqual(approval.target, "Buy milk")
        XCTAssertEqual(approval.detail, "List: Groceries")
    }

    func testJSONValueRoundTrips() throws {
        let v = JSONValue.object(["a": .array([.number(1), .number(1.5), .bool(true), .null, .string("x\ny")])])
        XCTAssertEqual(v.jsonText, #"{"a":[1,1.5,true,null,"x\ny"]}"#)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: Data(v.jsonText.utf8)), v)
        XCTAssertEqual(JSONValue.string("5").intValue, 5)
        XCTAssertNil(JSONValue.number(1.5).intValue)
    }
}

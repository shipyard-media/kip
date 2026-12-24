#if os(macOS)
import AppKit
import Contacts
import CoreServices
import EventKit
import Foundation
import MessagesReading

// MARK: - Contacts, Reminders and Notes as macOS keeps them
//
// Used by Kip's Mac helper (`kip-connections`), which the agent on the Mac starts. The helper
// never asks macOS for access: Kip for Mac does that, in the foreground, from Settings ›
// Connections (`AppleAccess.request`). Because Kip starts the agent, which starts the helper,
// macOS counts the helper as Kip and Kip's access covers it.

// MARK: Access

public enum AppleAccess {
    public static let notesBundleID = "com.apple.Notes"
    public static let messagesBundleID = "com.apple.MobileSMS"

    /// What macOS allows Kip now, without asking. Notes reads as unknown while the Notes app
    /// isn't open, since macOS only says for an app that's running.
    public static func state(_ kind: AppleConnections.Kind) -> AppleConnections.Access {
        switch kind {
        case .contacts:
            switch CNContactStore.authorizationStatus(for: .contacts) {
            case .authorized: return .granted
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notDetermined
            default: return .unknown
            }
        case .reminders:
            switch EKEventStore.authorizationStatus(for: .reminder) {
            case .fullAccess: return .granted
            case .notDetermined: return .notDetermined
            case .restricted: return .restricted
            case .denied, .writeOnly: return .denied
            default: return .unknown
            }
        case .notes:
            return automationState(ask: false)
        case .messages:
            return messagesState(MessagesReaderClient().status())
        }
    }

    /// Reading texts goes through Kip's reader, so this asks it: a moment's wait, never on the
    /// main thread. Whether macOS was never asked or said no can't be told apart from here, and
    /// the way on is the same: Set Up….
    static func messagesState(_ status: Result<MessagesAnswer.Access, MessagesReaderClient.Failure>) -> AppleConnections.Access {
        switch status {
        case .success(.granted), .success(.empty): return .granted
        case .success(.denied), .failure(.notRunning): return .notDetermined
        case .failure(.unsigned): return .restricted
        case .failure(.timedOut): return .unknown
        }
    }

    /// Asks macOS, which shows its own dialog the first time. Only Kip for Mac calls this, when
    /// you choose Allow Access…; it waits for your answer.
    public static func request(_ kind: AppleConnections.Kind) async -> AppleConnections.Access {
        switch kind {
        case .contacts:
            _ = try? await CNContactStore().requestAccess(for: .contacts)
        case .reminders:
            _ = try? await EKEventStore().requestFullAccessToReminders()
        case .notes:
            guard await openNotesInBackground() else { return .unknown }
            return await Task.detached(priority: .userInitiated) { automationState(ask: true) }.value
        case .messages:
            // Set up on its own sheet: macOS has no dialog for it.
            return await Task.detached(priority: .userInitiated) { state(.messages) }.value
        }
        return state(kind)
    }

    /// Whether Kip may have the Messages app send a text.
    public static func sendingState() -> AppleConnections.Access { automationState(ask: false, of: messagesBundleID) }

    /// Asks macOS whether Kip may have the Messages app send texts. macOS shows its own dialog
    /// the first time. Only Kip for Mac calls this, from the Messages setup.
    public static func requestSending() async -> AppleConnections.Access {
        guard await openInBackground(messagesBundleID) else { return .unknown }
        return await Task.detached(priority: .userInitiated) { automationState(ask: true, of: messagesBundleID) }.value
    }

    /// Whether Kip may control Notes, or another app. Asking blocks until you answer, so never
    /// on the main thread.
    static func automationState(ask: Bool, of bundleID: String = notesBundleID) -> AppleConnections.Access {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return .unknown }
        let status = AEDeterminePermissionToAutomateTarget(desc, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
        switch status {
        case 0: return .granted
        case -1743: return .denied // errAEEventNotPermitted
        case -1744: return .notDetermined // errAEEventWouldRequireUserConsent
        default: return .unknown // -600: Notes isn't running
        }
    }

    static var notesIsRunning: Bool { isRunning(notesBundleID) }

    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    /// Opens Notes without bringing it to the front, and waits up to 10 seconds for it.
    @discardableResult
    public static func openNotesInBackground() async -> Bool { await openInBackground(notesBundleID) }

    /// The same for any app.
    @discardableResult
    static func openInBackground(_ bundleID: String) async -> Bool {
        if isRunning(bundleID) { return true }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.hides = true
        configuration.addsToRecentItems = false
        _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        for _ in 0..<40 {
            if isRunning(bundleID) || automationState(ask: false, of: bundleID) != .unknown { return true }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return isRunning(bundleID)
    }

    /// Waits for an async call from synchronous code (the helper answers one call at a time).
    static func wait<T>(seconds: Double, _ work: @escaping @Sendable () async -> T) -> T? {
        let box = ResultBox<T>()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            box.value = await work()
            done.signal()
        }
        guard done.wait(timeout: .now() + seconds) == .success else { return nil }
        return box.value
    }
}

private final class ResultBox<T>: @unchecked Sendable {
    var value: T?
}

private func failure(for access: AppleConnections.Access, app: String) -> MCPToolFailure {
    access == .notDetermined || access == .unknown ? AppleAccessProblem.notAllowedYet(app) : AppleAccessProblem.turnedOff(app)
}

// MARK: Contacts

public final class ContactsFrameworkStore: ContactsStore {
    private let store = CNContactStore()

    public init() {}

    private static let keys: [CNKeyDescriptor] = [
        CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
        CNContactIdentifierKey as CNKeyDescriptor,
        CNContactNicknameKey as CNKeyDescriptor,
        CNContactOrganizationNameKey as CNKeyDescriptor,
        CNContactJobTitleKey as CNKeyDescriptor,
        CNContactEmailAddressesKey as CNKeyDescriptor,
        CNContactPhoneNumbersKey as CNKeyDescriptor,
        CNContactPostalAddressesKey as CNKeyDescriptor,
        CNContactBirthdayKey as CNKeyDescriptor,
    ]

    private func checkAccess() throws {
        let access = AppleAccess.state(.contacts)
        guard access == .granted else { throw failure(for: access, app: "Contacts") }
    }

    public func search(_ query: String, limit: Int) throws -> [ContactCard] {
        try checkAccess()
        let predicate: NSPredicate
        if query.contains("@") {
            predicate = CNContact.predicateForContacts(matchingEmailAddress: query)
        } else if query.filter(\.isNumber).count >= 3, ContactsTools.looksLikePhone(query) {
            predicate = CNContact.predicateForContacts(matching: CNPhoneNumber(stringValue: query))
        } else {
            predicate = CNContact.predicateForContacts(matchingName: query)
        }
        let found = try store.unifiedContacts(matching: predicate, keysToFetch: Self.keys)
        return found.prefix(limit).map(Self.card)
    }

    public func contact(id: String) throws -> ContactCard? {
        try checkAccess()
        do {
            return Self.card(try store.unifiedContact(withIdentifier: id, keysToFetch: Self.keys))
        } catch let error as CNError where error.code == .recordDoesNotExist {
            return nil
        }
    }

    public func create(_ new: NewContact) throws -> ContactCard {
        try checkAccess()
        let contact = CNMutableContact()
        contact.givenName = new.givenName
        contact.familyName = new.familyName ?? ""
        contact.organizationName = new.organization ?? ""
        contact.emailAddresses = new.emails.map { CNLabeledValue(label: CNLabelOther, value: $0 as NSString) }
        contact.phoneNumbers = new.phones.map { CNLabeledValue(label: CNLabelPhoneNumberMobile, value: CNPhoneNumber(stringValue: $0)) }
        let request = CNSaveRequest()
        request.add(contact, toContainerWithIdentifier: nil)
        try store.execute(request)
        return try self.contact(id: contact.identifier) ?? Self.card(contact)
    }

    static func label(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        return CNLabeledValue<NSString>.localizedString(forLabel: raw)
    }

    static func card(_ c: CNContact) -> ContactCard {
        let name = CNContactFormatter.string(from: c, style: .fullName)
            ?? (c.isKeyAvailable(CNContactOrganizationNameKey) && !c.organizationName.isEmpty ? c.organizationName : "No Name")
        let addresses = c.postalAddresses.map { item in
            LabeledValue(label: label(item.label),
                         value: CNPostalAddressFormatter.string(from: item.value, style: .mailingAddress)
                             .split(separator: "\n").joined(separator: ", "))
        }
        var birthday: String?
        if let b = c.birthday, let month = b.month, let day = b.day {
            birthday = b.year.map { String(format: "%04d-%02d-%02d", $0, month, day) } ?? String(format: "--%02d-%02d", month, day)
        }
        return ContactCard(
            id: c.identifier,
            name: name,
            nickname: c.nickname.isEmpty ? nil : c.nickname,
            organization: c.organizationName.isEmpty ? nil : c.organizationName,
            jobTitle: c.jobTitle.isEmpty ? nil : c.jobTitle,
            emails: c.emailAddresses.map { LabeledValue(label: label($0.label), value: $0.value as String) },
            phones: c.phoneNumbers.map { LabeledValue(label: label($0.label), value: $0.value.stringValue) },
            addresses: addresses,
            birthday: birthday
        )
    }
}

// MARK: Reminders

public final class EventKitRemindersStore: RemindersStore {
    private let store = EKEventStore()

    public init() {}

    private func checkAccess() throws {
        let access = AppleAccess.state(.reminders)
        guard access == .granted else { throw failure(for: access, app: "Reminders") }
    }

    private func reminderCalendars() -> [EKCalendar] {
        store.calendars(for: .reminder)
    }

    public func lists() throws -> [ReminderList] {
        try checkAccess()
        let defaultID = store.defaultCalendarForNewReminders()?.calendarIdentifier
        return reminderCalendars().map { ReminderList(id: $0.calendarIdentifier, title: $0.title, isDefault: $0.calendarIdentifier == defaultID) }
    }

    public func reminders(in list: ReminderList?, includeCompleted: Bool) throws -> [ReminderItem] {
        try checkAccess()
        var calendars = reminderCalendars()
        if let list {
            calendars = calendars.filter { $0.calendarIdentifier == list.id }
            guard !calendars.isEmpty else { throw MCPToolFailure("That list is gone. Check reminders__lists again.") }
        }
        let predicate = includeCompleted
            ? store.predicateForReminders(in: calendars)
            : store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: calendars)
        let box = ResultBox<[ReminderItem]>()
        let done = DispatchSemaphore(value: 0)
        _ = store.fetchReminders(matching: predicate) { found in
            box.value = (found ?? []).map(Self.item)
            done.signal()
        }
        guard done.wait(timeout: .now() + 30) == .success else {
            throw MCPToolFailure("Reminders took too long to answer. Try again in a moment.")
        }
        return (box.value ?? []).sorted(by: Self.order)
    }

    /// Incomplete first, then the soonest due (undated last), then by title.
    static func order(_ a: ReminderItem, _ b: ReminderItem) -> Bool {
        if a.completed != b.completed { return !a.completed }
        switch (a.due?.text, b.due?.text) {
        case let (x?, y?) where x != y: return x < y
        case (.some, nil): return true
        case (nil, .some): return false
        default: return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    private func ekReminder(_ id: String) throws -> EKReminder {
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw MCPToolFailure("There's no reminder with that id. List the reminders again.")
        }
        return r
    }

    private func calendar(_ list: ReminderList) throws -> EKCalendar {
        guard let c = store.calendar(withIdentifier: list.id) else { throw MCPToolFailure("That list is gone. Check reminders__lists again.") }
        guard c.allowsContentModifications else { throw MCPToolFailure("The list \(c.title) can't be changed.") }
        return c
    }

    public func reminder(id: String) throws -> ReminderItem? {
        try checkAccess()
        return (store.calendarItem(withIdentifier: id) as? EKReminder).map(Self.item)
    }

    public func create(_ new: NewReminder, in list: ReminderList?) throws -> ReminderItem {
        try checkAccess()
        let r = EKReminder(eventStore: store)
        r.title = new.title
        if let list {
            r.calendar = try calendar(list)
        } else if let c = store.defaultCalendarForNewReminders() {
            r.calendar = c
        } else {
            throw MCPToolFailure("Reminders has no default list. Name a list.")
        }
        setDue(r, new.due)
        r.notes = new.notes
        if let p = new.priority { r.priority = p.eventKit }
        try store.save(r, commit: true)
        return Self.item(r)
    }

    public func setCompleted(id: String, _ completed: Bool) throws -> ReminderItem {
        try checkAccess()
        let r = try ekReminder(id)
        r.isCompleted = completed
        try store.save(r, commit: true)
        return Self.item(r)
    }

    public func update(id: String, _ changes: ReminderChanges) throws -> ReminderItem {
        try checkAccess()
        let r = try ekReminder(id)
        if let title = changes.title { r.title = title }
        switch changes.due {
        case .keep: break
        case .clear: setDue(r, nil)
        case .set(let due): setDue(r, due)
        }
        if let notes = changes.notes { r.notes = notes }
        if let p = changes.priority { r.priority = p.eventKit }
        if let list = changes.list { r.calendar = try calendar(list) }
        try store.save(r, commit: true)
        return Self.item(r)
    }

    public func delete(id: String) throws -> ReminderItem {
        try checkAccess()
        let r = try ekReminder(id)
        let was = Self.item(r)
        try store.remove(r, commit: true)
        return was
    }

    /// A day, or a day and time with an alert then, the way the Reminders app sets one.
    private func setDue(_ r: EKReminder, _ due: ReminderDue?) {
        r.alarms?.forEach { r.removeAlarm($0) }
        guard let due else {
            r.dueDateComponents = nil
            return
        }
        var components = due.dateComponents
        components.calendar = Calendar.current
        components.timeZone = due.hasTime ? TimeZone.current : nil
        r.dueDateComponents = components
        if due.hasTime, let date = Calendar.current.date(from: due.dateComponents) {
            r.addAlarm(EKAlarm(absoluteDate: date))
        }
    }

    static func item(_ r: EKReminder) -> ReminderItem {
        ReminderItem(id: r.calendarItemIdentifier,
                     title: r.title ?? "",
                     list: r.calendar?.title ?? "",
                     due: r.dueDateComponents.flatMap(ReminderDue.init),
                     notes: r.notes,
                     priority: r.priority,
                     completed: r.isCompleted,
                     completedAt: r.completionDate)
    }
}

// MARK: AppleScript

/// Calling a handler of a compiled script with typed parameters: what a model or anyone else
/// wrote is only ever a value, never part of a script.
enum ScriptCall {
    static func fourCC(_ s: String) -> FourCharCode {
        s.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) }
    }

    static func event(_ handler: String, _ parameters: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: fourCC("ascr"), // kASAppleScriptSuite
            eventID: fourCC("psbr"), // kASSubroutineEvent
            targetDescriptor: NSAppleEventDescriptor.currentProcess(),
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        event.setDescriptor(NSAppleEventDescriptor(string: handler.lowercased()), forKeyword: fourCC("snam")) // keyASSubroutineName
        let list = NSAppleEventDescriptor.list()
        for (i, p) in parameters.enumerated() { list.insert(p, at: i + 1) }
        event.setDescriptor(list, forKeyword: fourCC("----")) // keyDirectObject
        return event
    }
}

// MARK: Notes

/// Apple Notes, through a fixed AppleScript compiled once and called with typed parameters.
/// Nothing the model sends becomes script source: every value goes in as a parameter. Notes
/// can't name the folder of a note someone shared, so asking for it never fails the call.
public final class AppleScriptNotesStore: NotesStore {
    static let source = #"""
    on kipFolders()
        tell application "Notes"
            set out to {}
            repeat with a in accounts
                repeat with f in folders of a
                    set end of out to {id of f as text, name of f as text, name of a as text}
                end repeat
            end repeat
            return out
        end tell
    end kipFolders

    on kipSearch(q, folderID, maxCount)
        tell application "Notes"
            if folderID is "" then
                if q is "" then
                    set found to notes
                else
                    set found to (notes whose name contains q or plaintext contains q)
                end if
            else
                if q is "" then
                    set found to notes of folder id folderID
                else
                    set found to (notes of folder id folderID whose name contains q or plaintext contains q)
                end if
            end if
            set out to {}
            set n to 0
            repeat with x in found
                set n to n + 1
                if n > maxCount then exit repeat
                set snippet to ""
                if not (password protected of x) then set snippet to plaintext of x
                set folderName to ""
                try
                    set folderName to name of (container of x) as text
                end try
                set end of out to {id of x as text, name of x as text, folderName, modification date of x, snippet}
            end repeat
            return out
        end tell
    end kipSearch

    on kipRead(noteID)
        tell application "Notes"
            set x to note id noteID
            set isLocked to password protected of x
            set theText to ""
            if not isLocked then set theText to plaintext of x
            set folderName to ""
            try
                set folderName to name of (container of x) as text
            end try
            return {id of x as text, name of x as text, folderName, modification date of x, theText, (count of attachments of x), isLocked}
        end tell
    end kipRead

    on kipCreate(theBody, folderID)
        tell application "Notes"
            if folderID is "" then
                set f to default folder of default account
            else
                set f to folder id folderID
            end if
            set x to make new note at f with properties {body:theBody}
            return {id of x as text, name of x as text, name of (container of x) as text, modification date of x, ""}
        end tell
    end kipCreate

    on kipAppend(noteID, extraBody)
        tell application "Notes"
            set x to note id noteID
            if password protected of x then error "locked" number 1002
            if (count of attachments of x) > 0 then error "attachments" number 1001
            set body of x to (body of x) & extraBody
            set folderName to ""
            try
                set folderName to name of (container of x) as text
            end try
            return {id of x as text, name of x as text, folderName, modification date of x, ""}
        end tell
    end kipAppend
    """#

    private var compiled: NSAppleScript?

    public init() {}

    private func script() throws -> NSAppleScript {
        if let compiled { return compiled }
        guard let s = NSAppleScript(source: Self.source) else { throw MCPToolFailure("Notes couldn't be reached.") }
        var error: NSDictionary?
        guard s.compileAndReturnError(&error) else { throw MCPToolFailure("Notes couldn't be reached.") }
        compiled = s
        return s
    }

    private func checkAccess() throws {
        // macOS answers for an app that's running, and only then. Asked first, because this
        // helper has no main run loop, so its own list of running apps can be out of date.
        if AppleAccess.automationState(ask: false) == .granted { return }
        if !AppleAccess.notesIsRunning {
            _ = AppleAccess.wait(seconds: 12) { await AppleAccess.openNotesInBackground() }
        }
        let access = AppleAccess.automationState(ask: false)
        if access == .granted { return }
        if access == .unknown, !AppleAccess.notesIsRunning {
            throw MCPToolFailure("The Notes app didn't open on the Mac. Try again in a moment.")
        }
        throw failure(for: access, app: "Notes")
    }

    /// Calls one of the script's handlers with these parameters.
    private func call(_ handler: String, _ parameters: [NSAppleEventDescriptor]) throws -> NSAppleEventDescriptor {
        try checkAccess()
        let event = ScriptCall.event(handler, parameters)
        var error: NSDictionary?
        let result = try script().executeAppleEvent(event, error: &error)
        if let error {
            let number = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? 0
            switch number {
            case -1743: throw AppleAccessProblem.turnedOff("Notes")
            case -1744: throw AppleAccessProblem.notAllowedYet("Notes")
            case -1728, -1719: throw MCPToolFailure("There's no note or folder with that id. Search again.")
            case 1001: throw MCPToolFailure("That note has pictures, files or drawings, which could be lost if Kip changed it. Offer to make a new note instead.")
            case 1002: throw MCPToolFailure("That note is locked, so Kip can't change it.")
            default: throw MCPToolFailure("Notes couldn't do that (error \(number)).")
            }
        }
        return result
    }

    private static func items(_ d: NSAppleEventDescriptor) -> [NSAppleEventDescriptor] {
        guard d.numberOfItems > 0 else { return [] }
        return (1...d.numberOfItems).compactMap { d.atIndex($0) }
    }

    private static func summary(_ d: NSAppleEventDescriptor) -> NoteSummary? {
        let f = items(d)
        guard f.count >= 5, let id = f[0].stringValue else { return nil }
        let text = f[4].stringValue ?? ""
        let snippet = text.split(whereSeparator: \.isNewline).dropFirst().joined(separator: " ").prefix(200)
        return NoteSummary(id: id, title: f[1].stringValue ?? "", folder: f[2].stringValue ?? "", modified: f[3].dateValue,
                           snippet: snippet.isEmpty ? nil : String(snippet))
    }

    public func folders() throws -> [NoteFolder] {
        Self.items(try call("kipFolders", [])).compactMap { d in
            let f = Self.items(d)
            guard f.count == 3, let id = f[0].stringValue else { return nil }
            return NoteFolder(id: id, name: f[1].stringValue ?? "", account: f[2].stringValue ?? "")
        }
    }

    public func search(_ query: String, in folder: NoteFolder?, limit: Int) throws -> [NoteSummary] {
        let result = try call("kipSearch", [
            NSAppleEventDescriptor(string: query),
            NSAppleEventDescriptor(string: folder?.id ?? ""),
            NSAppleEventDescriptor(int32: Int32(limit)),
        ])
        return Self.items(result).compactMap(Self.summary)
    }

    public func note(id: String) throws -> NoteDetail? {
        let d: NSAppleEventDescriptor
        do {
            d = try call("kipRead", [NSAppleEventDescriptor(string: id)])
        } catch let f as MCPToolFailure where f.message.hasPrefix("There's no note") {
            return nil
        }
        let f = Self.items(d)
        guard f.count >= 7, let summary = Self.summary(d) else { return nil }
        return NoteDetail(summary: NoteSummary(id: summary.id, title: summary.title, folder: summary.folder, modified: summary.modified),
                          text: f[4].stringValue ?? "",
                          attachments: Int(f[5].int32Value),
                          locked: f[6].booleanValue)
    }

    public func create(html: String, in folder: NoteFolder?) throws -> NoteSummary {
        let d = try call("kipCreate", [NSAppleEventDescriptor(string: html), NSAppleEventDescriptor(string: folder?.id ?? "")])
        guard let s = Self.summary(d) else { throw MCPToolFailure("Notes made the note but didn't say which.") }
        return s
    }

    public func append(id: String, html: String) throws -> NoteSummary {
        let d = try call("kipAppend", [NSAppleEventDescriptor(string: id), NSAppleEventDescriptor(string: html)])
        guard let s = Self.summary(d) else { throw MCPToolFailure("Notes changed the note but didn't say which.") }
        return s
    }
}

// MARK: Messages

/// Names for the people in texts, from Contacts, when macOS lets Kip look. Each number is looked
/// up once.
public final class ContactsPeople: PeopleStore {
    private let contacts = ContactsFrameworkStore()
    private var known: [String: ContactCard?] = [:]

    public init() {}

    public var available: Bool { AppleAccess.state(.contacts) == .granted }

    public func people(named name: String) throws -> [ContactCard] { try contacts.search(name, limit: 25) }

    public func person(at address: String) throws -> ContactCard? {
        let key = MessagesAddress.key(address)
        if let found = known[key] { return found }
        let found = try contacts.search(address, limit: 5)
            .first { card in MessagesTools.addresses(card).contains { MessagesAddress.same($0, address) } }
        known[key] = .some(found)
        return found
    }
}

/// Texts on this Mac: the history through Kip's reader, and sending through the Messages app,
/// with a fixed AppleScript that's called with typed parameters.
public final class MacMessagesStore: MessagesStore {
    static let source = #"""
    on kipFindChat(theEnd)
        tell application "Messages" to set allIDs to id of every chat
        repeat with x in allIDs
            if (x as text) ends with theEnd then return (x as text)
        end repeat
        return ""
    end kipFindChat

    on kipSendToChat(chatID, theText)
        tell application "Messages" to send theText to chat id chatID
        return "ok"
    end kipSendToChat

    on kipSendToAddress(theAddress, bySMS, theText)
        tell application "Messages"
            if bySMS then
                set theAccount to first account whose service type is SMS and enabled is true
            else
                set theAccount to first account whose service type is iMessage and enabled is true
            end if
            send theText to participant theAddress of theAccount
        end tell
        return "ok"
    end kipSendToAddress
    """#

    private let reader = MessagesReaderClient()
    private var compiled: NSAppleScript?

    public init() {}

    public func ask(_ request: MessagesRequest) throws -> MessagesAnswer {
        do {
            return try reader.ask(request)
        } catch MessagesReaderClient.Failure.timedOut {
            throw MCPToolFailure("Messages took too long to answer. Try again in a moment.")
        } catch MessagesReaderClient.Failure.unsigned {
            throw MCPToolFailure("This copy of Kip isn't signed by a developer, so macOS can't give it access to Messages.")
        } catch {
            throw AppleAccessProblem.messagesNotSetUp
        }
    }

    public func pause(seconds: Double) { Thread.sleep(forTimeInterval: seconds) }

    public func send(_ text: String, to destination: TextDestination) throws {
        try checkAccess()
        let words = NSAppleEventDescriptor(string: text)
        switch destination {
        case .chat(let id):
            // The app and its history don't always agree on the first part of a conversation's
            // id (`any;-;`, `iMessage;-;`), so it's found by the rest.
            let end = String(id.drop { $0 != ";" })
            var found = ""
            if end.count > 3 { found = try call("kipFindChat", [NSAppleEventDescriptor(string: end)]).stringValue ?? "" }
            if !found.isEmpty {
                _ = try call("kipSendToChat", [NSAppleEventDescriptor(string: found), words])
            } else if end.hasPrefix(";-;") {
                // One person whose conversation the app no longer lists.
                let bySMS = id.hasPrefix("SMS")
                _ = try call("kipSendToAddress", [NSAppleEventDescriptor(string: String(end.dropFirst(3))), NSAppleEventDescriptor(boolean: bySMS), words])
            } else {
                throw MCPToolFailure("Nothing was sent: the Messages app doesn't show that group. Tell the user to open it in Messages once, then ask again.")
            }
        case .address(let address, let sms):
            _ = try call("kipSendToAddress", [NSAppleEventDescriptor(string: Self.plain(address)), NSAppleEventDescriptor(boolean: sms), words])
        }
    }

    /// A number the way Messages takes it: digits, with the plus when there is one.
    static func plain(_ address: String) -> String {
        guard !address.contains("@") else { return address.trimmingCharacters(in: .whitespaces) }
        let digits = address.filter { $0.isASCII && $0.isNumber }
        return address.trimmingCharacters(in: .whitespaces).hasPrefix("+") ? "+" + digits : digits
    }

    private func checkAccess() throws {
        if AppleAccess.sendingState() == .granted { return }
        if !AppleAccess.isRunning(AppleAccess.messagesBundleID) {
            _ = AppleAccess.wait(seconds: 12) { await AppleAccess.openInBackground(AppleAccess.messagesBundleID) }
        }
        switch AppleAccess.sendingState() {
        case .granted: return
        case .denied, .restricted:
            throw MCPToolFailure("Nothing was sent: Kip isn't allowed to use the Messages app. Tell the user to turn on Messages under Kip in the Mac's System Settings › Privacy & Security › Automation.")
        case .notDetermined:
            throw MCPToolFailure("Nothing was sent: Kip hasn't been allowed to send yet. Tell the user to open Kip on their Mac, go to Settings › Connections, choose Set Up… under Messages, and allow sending.")
        case .unknown:
            throw MCPToolFailure("Nothing was sent: the Messages app didn't open on the Mac. Try again in a moment.")
        }
    }

    private func call(_ handler: String, _ parameters: [NSAppleEventDescriptor]) throws -> NSAppleEventDescriptor {
        if compiled == nil {
            var error: NSDictionary?
            guard let s = NSAppleScript(source: Self.source), s.compileAndReturnError(&error) else {
                throw MCPToolFailure("Nothing was sent: the Messages app couldn't be reached.")
            }
            compiled = s
        }
        var error: NSDictionary?
        let result = compiled?.executeAppleEvent(ScriptCall.event(handler, parameters), error: &error)
        if let error {
            let number = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? 0
            switch number {
            case -1743, -1744: throw MCPToolFailure("Nothing was sent: Kip isn't allowed to use the Messages app. Tell the user to turn on Messages under Kip in the Mac's System Settings › Privacy & Security › Automation.")
            case -1728, -1719: throw MCPToolFailure("Nothing was sent: Messages has no account on this Mac that can send this. iMessage needs the user to be signed in; SMS needs Text Message Forwarding turned on for this Mac on their iPhone, in Settings › Apps › Messages.")
            // It may have gone out all the same, for example when the app was slow to answer.
            default: throw MCPToolFailure("Messages didn't confirm it (error \(number)). Tell the user to check in the Messages app before anything is sent again.")
            }
        }
        guard let result else { throw MCPToolFailure("Messages didn't confirm it. Tell the user to check in the Messages app before anything is sent again.") }
        return result
    }
}
#endif

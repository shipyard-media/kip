import Foundation

/// The real thing Kip wants your OK for, drawn as what it is on the card: the reminder as it will
/// look, the email with its words (kip#158). Built from the exact request. When the request has
/// something in it that this doesn't know, there's no drawing, and the card shows the request in
/// words, so nothing you say yes to is ever left out.
public struct AskedThing: Hashable, Sendable {
    public enum Shape: Hashable, Sendable {
        case reminder, note, contact, email, event, text
    }

    public var shape: Shape
    public var title: String
    /// Short facts under the title: "Tue, Dec 23 at 5:00 PM", "Groceries".
    public var facts: [String]
    /// The note's or the email's own words, all of them.
    public var text: String?

    public init(shape: Shape, title: String, facts: [String] = [], text: String? = nil) {
        self.shape = shape
        self.title = title
        self.facts = facts
        self.text = text
    }

    public var symbol: String {
        switch shape {
        case .reminder: return "circle"
        case .note: return "note.text"
        case .contact: return "person.crop.circle"
        case .email: return "envelope"
        case .event: return "calendar"
        case .text: return "message"
        }
    }

    static func make(tool: String?, args: JSONValue?, timeZone: TimeZone = .current, locale: Locale = .current) -> AskedThing? {
        guard let deed = Deed.Kind(tool: tool), let a = args?.objectValue else { return nil }
        if deed == .sendText {
            return TextAsk(args).map { AskedThing(shape: .text, title: $0.title, facts: $0.facts, text: $0.text) }
        }
        var known = Set<String>()
        func text(_ key: String) -> String? {
            known.insert(key)
            guard let s = a[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        func list(_ key: String) -> [String] {
            known.insert(key)
            switch a[key] {
            case .array(let items): return items.compactMap(\.stringValue).filter { !$0.isEmpty }
            case .string(let s): return s.isEmpty ? [] : [s]
            default: return []
            }
        }
        func when(_ raw: String) -> String { AppleConnectionAsk.dueText(raw, timeZone: timeZone, locale: locale) }

        var facts: [String] = []
        let thing: AskedThing
        switch deed {
        case .addReminder:
            guard let title = text("title") else { return nil }
            if let due = text("due") { facts.append(when(due)) }
            if let list = text("list") { facts.append(list) }
            if let priority = text("priority"), priority.lowercased() != "none" {
                facts.append(String(localized: "Priority: \(priority.lowercased())"))
            }
            thing = AskedThing(shape: .reminder, title: title, facts: facts, text: text("notes"))
        case .addNote:
            let title = text("title")
            if let folder = text("folder") { facts.append(String(localized: "Folder: \(folder)")) }
            thing = AskedThing(shape: .note, title: title ?? String(localized: "New note"), facts: facts, text: text("text"))
        case .addToNote:
            // The id only finds the note; its title says which one it is.
            known.insert("id")
            guard let title = text("current_title"), let more = text("text") else { return nil }
            thing = AskedThing(shape: .note, title: title, facts: [String(localized: "At the end of the note:")], text: more)
        case .addContact:
            let name = [text("given_name"), text("family_name")].compactMap { $0 }.joined(separator: " ")
            let company = text("organization")
            guard let title = name.isEmpty ? company : name else { return nil }
            if !name.isEmpty, let company { facts.append(company) }
            facts += list("phones") + list("emails")
            thing = AskedThing(shape: .contact, title: title, facts: facts)
        case .sendEmail:
            let to = list("to"), cc = list("cc")
            guard !to.isEmpty else { return nil }
            facts.append(String(localized: "To: \(to.joined(separator: ", "))"))
            if !cc.isEmpty { facts.append(String(localized: "Cc: \(cc.joined(separator: ", "))")) }
            if text("reply_to") != nil { facts.append(String(localized: "A reply to an email")) }
            thing = AskedThing(shape: .email, title: text("subject") ?? String(localized: "No subject"), facts: facts, text: text("body"))
        case .addEvent:
            guard let title = text("summary"), let start = text("start") else { return nil }
            let from = when(start)
            if let end = text("end").map(when) {
                facts.append(Self.span(from: from, to: end))
            } else {
                facts.append(from)
            }
            if let place = text("location") { facts.append(place) }
            let guests = list("attendees")
            if !guests.isEmpty { facts.append(String(localized: "Invites \(guests.joined(separator: ", "))")) }
            if let calendar = text("calendar"), calendar != "primary" { facts.append(String(localized: "Calendar: \(calendar)")) }
            thing = AskedThing(shape: .event, title: title, facts: facts, text: text("description"))
        default:
            // A change, a check or a delete is about something that's already there.
            return nil
        }
        // Anything else in the request has to be seen, so the words are shown instead.
        let extra = a.filter { !known.contains($0.key) && $0.value != .null }
        return extra.isEmpty ? thing : nil
    }

    /// "Tue, Dec 23 at 12:00 PM to 1:00 PM" when both are on one day.
    static func span(from: String, to: String) -> String {
        let split = { (s: String) -> (day: String, time: String)? in
            guard let at = s.range(of: " at ") else { return nil }
            return (String(s[..<at.lowerBound]), String(s[at.upperBound...]))
        }
        if let a = split(from), let b = split(to), a.day == b.day { return String(localized: "\(from) to \(b.time)") }
        return from == to ? from : String(localized: "\(from) to \(to)")
    }
}

/// Something Kip does for you that it asks about first, in the words for before, during and
/// after: "Add this to Reminders?", then "Added "Book the campsite" to Reminders".
public struct Deed: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case addReminder, checkOffReminder, changeReminder, deleteReminder
        case addNote, addToNote
        case addContact
        case sendEmail, trashEmail
        case addEvent, changeEvent, deleteEvent
        case sendText
        case runCommand

        /// Nil for a tool with no words of its own here.
        init?(tool: String?) {
            guard let tool = tool?.lowercased().replacingOccurrences(of: "__", with: ".") else { return nil }
            switch tool {
            case "reminders.create": self = .addReminder
            case "reminders.complete": self = .checkOffReminder
            case "reminders.update": self = .changeReminder
            case "reminders.delete": self = .deleteReminder
            case "notes.create": self = .addNote
            case "notes.append": self = .addToNote
            case "contacts.create": self = .addContact
            case "google.mail_send": self = .sendEmail
            case "google.mail_trash": self = .trashEmail
            case "google.calendar_create": self = .addEvent
            case "google.calendar_update": self = .changeEvent
            case "google.calendar_delete": self = .deleteEvent
            case "messages.send": self = .sendText
            case CommandAsk.tool: self = .runCommand
            default: return nil
            }
        }
    }

    public var kind: Kind
    /// What it's about: a reminder's or a note's title, a person's name, an email's subject.
    public var name: String?

    public init(kind: Kind, name: String? = nil) {
        self.kind = kind
        self.name = name
    }

    init?(tool: String?, name: String?) {
        guard let kind = Kind(tool: tool) else { return nil }
        self.init(kind: kind, name: name?.isEmpty == false ? name : nil)
    }

    /// The name in an ask's label, for the ones the agent words itself: "Friday" in "Send email
    /// to ann@example.com: Friday", "Lunch" in "Add to calendar: Lunch, 2026-12-23T12:00, invites…".
    static func name(in label: String?) -> String? {
        // A text's label has who it goes to and never its words: "Send a text to Dana Lee".
        let text = "Send a text to "
        if let label, label.hasPrefix(text) { return String(label.dropFirst(text.count)) }
        guard let label, let colon = label.range(of: ": ") else { return nil }
        var name = String(label[colon.upperBound...])
        if let date = name.range(of: #", \d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
            name = String(name[..<date.lowerBound])
        } else if let guests = name.range(of: ", invites ") {
            name = String(name[..<guests.lowerBound])
        }
        return name.isEmpty ? nil : name
    }

    /// The card's question.
    public var question: String {
        switch kind {
        case .addReminder: return String(localized: "Add this to Reminders?")
        case .checkOffReminder: return String(localized: "Check this off in Reminders?")
        case .changeReminder: return String(localized: "Change this reminder?")
        case .deleteReminder: return String(localized: "Delete this reminder?")
        case .addNote: return String(localized: "Make this note?")
        case .addToNote: return String(localized: "Add this to your note?")
        case .addContact: return String(localized: "Add this to Contacts?")
        case .sendEmail: return String(localized: "Send this email?")
        case .trashEmail: return String(localized: "Move this email to the trash?")
        case .addEvent: return String(localized: "Add this to your calendar?")
        case .changeEvent: return String(localized: "Change this event?")
        case .deleteEvent: return String(localized: "Delete this event?")
        case .sendText: return String(localized: "Send this text?")
        case .runCommand: return String(localized: "Run this on your Mac?")
        }
    }

    /// The one line the card shrinks to. `worked` is nil until it's really done, so Kip never
    /// says it added something when you only said that it may.
    public func line(_ outcome: Record.Outcome, worked: Bool?) -> String {
        // A text goes by the person, and a person isn't in quotation marks.
        let it = kind == .sendText
            ? name ?? String(localized: "them")
            : name.map { "\u{201C}\($0)\u{201D}" } ?? String(localized: "it")
        switch (outcome, worked) {
        case (.allowed, true?): return done(it)
        // It may have run and ended with an error, or not run at all: the reply says which.
        case (.allowed, false?) where kind == .runCommand: return String(localized: "\(it) didn\u{2019}t work")
        case (.allowed, false?): return String(localized: "Couldn\u{2019}t \(verb(it))")
        case (.allowed, nil): return String(localized: "You said yes to: \(verb(it))")
        case (.denied, _), (.declined, _): return String(localized: "Didn\u{2019}t \(verb(it))")
        case (.unanswered, _): return String(localized: "Not answered, so Kip didn\u{2019}t \(verb(it))")
        }
    }

    private func verb(_ it: String) -> String {
        switch kind {
        case .addReminder: return String(localized: "add \(it) to Reminders")
        case .checkOffReminder: return String(localized: "check off \(it)")
        case .changeReminder, .changeEvent: return String(localized: "change \(it)")
        case .deleteReminder, .deleteEvent: return String(localized: "delete \(it)")
        case .addNote: return String(localized: "make the note \(it)")
        case .addToNote: return String(localized: "add to the note \(it)")
        case .addContact: return String(localized: "add \(it) to Contacts")
        case .sendEmail: return String(localized: "send \(it)")
        case .trashEmail: return String(localized: "move \(it) to the trash")
        case .addEvent: return String(localized: "add \(it) to your calendar")
        case .sendText: return String(localized: "text \(it)")
        case .runCommand: return String(localized: "run \(it)")
        }
    }

    private func done(_ it: String) -> String {
        switch kind {
        case .addReminder: return String(localized: "Added \(it) to Reminders")
        case .checkOffReminder: return String(localized: "Checked off \(it)")
        case .changeReminder, .changeEvent: return String(localized: "Changed \(it)")
        case .deleteReminder, .deleteEvent: return String(localized: "Deleted \(it)")
        case .addNote: return String(localized: "Made the note \(it)")
        case .addToNote: return String(localized: "Added to the note \(it)")
        case .addContact: return String(localized: "Added \(it) to Contacts")
        case .sendEmail: return String(localized: "Sent \(it)")
        case .trashEmail: return String(localized: "Moved \(it) to the trash")
        case .addEvent: return String(localized: "Added \(it) to your calendar")
        case .sendText: return String(localized: "Texted \(it)")
        case .runCommand: return String(localized: "Ran \(it) on your Mac")
        }
    }
}

import Foundation

/// Apple Contacts, Notes, Reminders and Messages on your Mac, as your Mac reports them
/// (`GET /v1/connections/apple`): whether this Mac can offer them, and for each whether it's
/// on and what macOS allows Kip.
///
/// They work through your Mac, so an iPhone or iPad uses your Mac's contacts, notes, reminders
/// and texts. Access is given once for each, in Kip on the Mac.
public struct AppleConnections: Decodable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Hashable, Sendable, Identifiable {
        case contacts, notes, reminders, messages

        public var id: String { rawValue }

        /// The app's own name.
        public var title: String {
            switch self {
            case .contacts: return String(localized: "Contacts")
            case .notes: return String(localized: "Notes")
            case .reminders: return String(localized: "Reminders")
            case .messages: return String(localized: "Messages")
            }
        }

        /// What Kip can do with it, in a few words.
        public var summary: String {
            switch self {
            case .contacts: return String(localized: "Look up names, emails and phone numbers")
            case .notes: return String(localized: "Search, read and write notes")
            case .reminders: return String(localized: "Your lists in the Reminders app")
            case .messages: return String(localized: "Read your texts, and send ones you\u{2019}ve approved")
            }
        }

        /// The SF Symbol for its row.
        public var symbol: String {
            switch self {
            case .contacts: return "person.crop.circle"
            case .notes: return "note.text"
            case .reminders: return "checklist"
            case .messages: return "message"
            }
        }

        /// Where to turn access back on in System Settings › Privacy & Security.
        public var privacySettingsURL: URL {
            switch self {
            case .contacts: return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!
            case .notes: return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!
            case .reminders: return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!
            case .messages: return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
            }
        }
    }

    /// What macOS allows Kip.
    public enum Access: String, Hashable, Sendable {
        case granted, denied, restricted
        case notDetermined = "not_determined"
        /// Your Mac couldn't say (Notes reads this way while the Notes app is closed).
        case unknown

        /// Kip can use it.
        public var isGranted: Bool { self == .granted }
        /// Turned off in System Settings, or by whoever manages this Mac.
        public var isBlocked: Bool { self == .denied || self == .restricted }
    }

    public struct Connection: Hashable, Sendable, Identifiable {
        public var kind: Kind
        public var enabled: Bool
        public var access: Access

        public init(kind: Kind, enabled: Bool, access: Access) {
            self.kind = kind
            self.enabled = enabled
            self.access = access
        }

        public var id: String { kind.rawValue }
    }

    /// This Mac can offer them: Kip for Mac runs the agent here.
    public var available: Bool
    public var connections: [Connection]
    /// Why they aren't available, in plain words.
    public var problem: String?

    public init(available: Bool, connections: [Connection], problem: String? = nil) {
        self.available = available
        self.connections = connections
        self.problem = problem
    }

    public func connection(_ kind: Kind) -> Connection {
        connections.first { $0.kind == kind } ?? Connection(kind: kind, enabled: false, access: .unknown)
    }

    /// With what Kip on this Mac knows itself about access put in, which is fresher than what
    /// the agent last heard.
    public func updatingAccess(_ access: (Kind) -> Access?) -> AppleConnections {
        var copy = self
        copy.connections = Kind.allCases.map { kind in
            var c = connection(kind)
            if let a = access(kind), a != .unknown || c.access == .unknown { c.access = a }
            return c
        }
        return copy
    }

    enum CodingKeys: String, CodingKey { case available, connections, problem }

    struct Wire: Decodable {
        var id: String
        var enabled: Bool?
        var access: String?
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        available = try c.decodeIfPresent(Bool.self, forKey: .available) ?? false
        problem = try c.decodeIfPresent(String.self, forKey: .problem)
        let wire = (try? c.decodeIfPresent([Lenient<Wire>].self, forKey: .connections))?.compactMap(\.value) ?? []
        connections = Kind.allCases.map { kind in
            let w = wire.first { $0.id == kind.rawValue }
            return Connection(kind: kind, enabled: w?.enabled ?? false, access: Access(rawValue: w?.access ?? "") ?? .unknown)
        }
    }
}

/// What Kip asks you before the agent changes your contacts, notes or reminders, or sends a text: one line for
/// what it wants to do, and the details from the exact request it will make, never from the
/// agent's own description of it.
public struct AppleConnectionAsk: Hashable, Sendable {
    public var title: String
    /// The thing it's about: a reminder's title, a note's title, a person's name.
    public var target: String?
    /// Each detail as one line: "List: Groceries", "Due: Tue, Dec 23 at 5:00 PM".
    public var details: [String]

    public init(title: String, target: String? = nil, details: [String] = []) {
        self.title = title
        self.target = target
        self.details = details
    }

    /// The server's name and the tool's, from `reminders.create` or `reminders__create`.
    static func split(_ tool: String) -> (server: String, verb: String)? {
        let lower = tool.lowercased()
        let parts: [String]
        if lower.contains("__") {
            parts = lower.components(separatedBy: "__")
        } else {
            parts = lower.split(separator: ".", maxSplits: 1).map(String.init)
        }
        guard parts.count == 2, AppleConnections.Kind(rawValue: parts[0]) != nil else { return nil }
        return (parts[0], parts[1])
    }

    /// Whether this is one of the Contacts, Notes, Reminders or Messages tools.
    public static func isAppleTool(_ tool: String?) -> Bool {
        tool.flatMap(split) != nil
    }

    /// A short phrase for what the agent is doing: "Adding to Apple Reminders".
    public static func activity(_ tool: String) -> String? {
        guard let parts = split(tool) else { return nil }
        switch (parts.server, parts.verb) {
        case ("contacts", "create"): return String(localized: "Adding a contact")
        case ("contacts", _): return String(localized: "Looking up a contact")
        case ("notes", "read"): return String(localized: "Reading a note")
        case ("notes", "create"): return String(localized: "Writing a new note")
        case ("notes", "append"): return String(localized: "Adding to a note")
        case ("notes", _): return String(localized: "Searching your notes")
        case ("reminders", "create"): return String(localized: "Adding to Apple Reminders")
        case ("reminders", "complete"): return String(localized: "Checking off a reminder")
        case ("reminders", "update"): return String(localized: "Changing a reminder")
        case ("reminders", "delete"): return String(localized: "Deleting a reminder")
        case ("reminders", _): return String(localized: "Checking Apple Reminders")
        case ("messages", "send"): return String(localized: "Sending a text")
        case ("messages", "search"): return String(localized: "Searching your messages")
        case ("messages", _): return String(localized: "Looking in Messages")
        default: return nil
        }
    }

    /// The card for a change, from the tool and the exact arguments it will run with. Nil for a
    /// tool that isn't one of these.
    public static func make(tool: String?, args: JSONValue?, timeZone: TimeZone = .current, locale: Locale = .current) -> AppleConnectionAsk? {
        guard let tool, let parts = split(tool) else { return nil }
        let (server, verb) = parts
        let a = args?.objectValue ?? [:]
        func text(_ key: String) -> String? {
            guard let s = a[key]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        func list(_ key: String) -> [String] {
            switch a[key] {
            case .array(let items): return items.compactMap(\.stringValue).filter { !$0.isEmpty }
            case .string(let s): return s.isEmpty ? [] : [s]
            default: return []
            }
        }
        func excerpt(_ s: String) -> String {
            let flat = s.split(whereSeparator: \.isNewline).joined(separator: " ")
            return flat.count > 160 ? String(flat.prefix(160)) + "…" : flat
        }
        var details: [String] = []
        switch (server, verb) {
        case ("contacts", "create"):
            let name = [text("given_name"), text("family_name")].compactMap { $0 }.joined(separator: " ")
            if let org = text("organization") { details.append(String(localized: "Company: \(org)")) }
            let emails = list("emails"), phones = list("phones")
            if !emails.isEmpty { details.append(String(localized: "Email: \(emails.joined(separator: ", "))")) }
            if !phones.isEmpty { details.append(String(localized: "Phone: \(phones.joined(separator: ", "))")) }
            return AppleConnectionAsk(title: String(localized: "Add a contact"), target: name.isEmpty ? nil : name, details: details)
        case ("notes", "create"):
            if let folder = text("folder") { details.append(String(localized: "Folder: \(folder)")) }
            if let body = text("text") { details.append(excerpt(body)) }
            return AppleConnectionAsk(title: String(localized: "Make a new note"), target: text("title"), details: details)
        case ("notes", "append"):
            if let body = text("text") { details.append(excerpt(body)) }
            return AppleConnectionAsk(title: String(localized: "Add to the end of a note"), target: text("current_title"), details: details)
        case ("reminders", "create"):
            details.append(String(localized: "List: \(text("list") ?? String(localized: "your default list"))"))
            if let due = text("due") { details.append(String(localized: "Due: \(dueText(due, timeZone: timeZone, locale: locale))")) }
            if let p = text("priority"), p.lowercased() != "none" { details.append(String(localized: "Priority: \(p.lowercased())")) }
            if let notes = text("notes") { details.append(excerpt(notes)) }
            return AppleConnectionAsk(title: String(localized: "Add a reminder to Apple Reminders"), target: text("title"), details: details)
        case ("reminders", "complete"):
            let undo = a["completed"]?.boolValue == false || a["completed"]?.stringValue?.lowercased() == "false"
            return AppleConnectionAsk(title: undo ? String(localized: "Uncheck a reminder in Apple Reminders") : String(localized: "Check off a reminder in Apple Reminders"),
                                      target: text("current_title"))
        case ("reminders", "update"):
            if let title = text("title") { details.append(String(localized: "New title: \(title)")) }
            if a["due"] == .null { details.append(String(localized: "Due: none")) }
            if let due = text("due") { details.append(String(localized: "Due: \(dueText(due, timeZone: timeZone, locale: locale))")) }
            if let list = text("list") { details.append(String(localized: "Move to: \(list)")) }
            if let p = text("priority") { details.append(String(localized: "Priority: \(p.lowercased())")) }
            if let notes = text("notes") { details.append(String(localized: "Notes: \(excerpt(notes))")) }
            return AppleConnectionAsk(title: String(localized: "Change a reminder in Apple Reminders"), target: text("current_title"), details: details)
        case ("reminders", "delete"):
            return AppleConnectionAsk(title: String(localized: "Delete a reminder from Apple Reminders"), target: text("current_title"))
        case ("messages", "send"):
            guard let ask = TextAsk(args) else { return AppleConnectionAsk(title: String(localized: "Send a text"), details: [args?.summary ?? ""]) }
            return AppleConnectionAsk(title: String(localized: "Send a text"), target: ask.title, details: ask.facts + [ask.text])
        default:
            return nil
        }
    }

    /// "Tue, Dec 23 at 5:00 PM", "Tue, Dec 23", or the text as sent when it doesn't read as a date.
    static func dueText(_ raw: String, timeZone: TimeZone, locale: Locale) -> String {
        guard let due = ReminderDue.parse(raw, timeZone: timeZone) else { return raw }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard let date = calendar.date(from: due.dateComponents) else { return raw }
        let day = DateFormatter()
        day.locale = locale
        day.timeZone = timeZone
        day.setLocalizedDateFormatFromTemplate("EEE MMM d y")
        if calendar.component(.year, from: date) == calendar.component(.year, from: .now) {
            day.setLocalizedDateFormatFromTemplate("EEE MMM d")
        }
        guard due.hasTime else { return day.string(from: date) }
        let time = DateFormatter()
        time.locale = locale
        time.timeZone = timeZone
        time.timeStyle = .short
        time.dateStyle = .none
        return String(localized: "\(day.string(from: date)) at \(time.string(from: date))")
    }
}

/// A text Kip wants to send, from the exact request: who gets it, with the number or address of
/// each, and all of its words.
struct TextAsk: Hashable {
    /// The person's name, the group's name, or the number when that's all there is.
    var title: String
    var facts: [String]
    var text: String

    /// Nil when the request isn't one that names everyone: then the card shows it as it is.
    init?(_ args: JSONValue?) {
        guard let a = args?.objectValue, let words = a["text"]?.stringValue, !words.isEmpty,
              case .array(let list)? = a["to"], !list.isEmpty
        else { return nil }
        let people: [(name: String?, address: String)] = list.compactMap { p in
            guard let address = p["address"]?.stringValue, !address.isEmpty else { return nil }
            return (p["name"]?.stringValue, address)
        }
        // Anything in the request that isn't drawn here has to be seen too.
        let known: Set<String> = ["to", "text", "service", "group", "chat", "notes"]
        guard people.count == list.count, a.keys.allSatisfy({ known.contains($0) }) else { return nil }
        text = words
        facts = []
        if let group = a["group"]?.stringValue {
            title = group
            facts += people.map { p in p.name.map { "\($0), \(p.address)" } ?? p.address }
        } else if people.count == 1, let name = people[0].name {
            title = name
            facts.append(people[0].address)
        } else {
            title = people.map { $0.name ?? $0.address }.joined(separator: ", ")
            facts += people.filter { $0.name != nil }.map { $0.address }
        }
        if let service = a["service"]?.stringValue {
            facts.append(service == "SMS" ? String(localized: "Text message (SMS)") : service)
        }
        if case .array(let notes)? = a["notes"] { facts += notes.compactMap(\.stringValue) }
    }
}

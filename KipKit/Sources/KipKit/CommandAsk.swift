import Foundation
#if canImport(CryptoKit)
import CryptoKit
#endif

/// One command Kip asks to run on your own Mac (kip#226): exactly what will run, where, on which
/// Mac and why. Read from the request itself. When any of that is missing there is no
/// `CommandAsk`, and the card offers no Allow.
public struct CommandAsk: Hashable, Sendable {
    /// The Mac it would run on.
    public struct Mac: Hashable, Sendable {
        /// The Mac's own name for its Kip, never shown.
        public var id: String
        public var name: String
        /// The Mac login Kip runs in there.
        public var login: String
        /// Kip's agent runs in that very login, so an OK from any of the owner's devices counts.
        public var sameLogin: Bool

        public init(id: String, name: String, login: String = "", sameLogin: Bool = false) {
            self.id = id
            self.name = name
            self.login = login
            self.sameLogin = sameLogin
        }
    }

    /// Something other people wrote that Kip read before it asked.
    public struct Read: Hashable, Sendable {
        public var kind: String
        public var name: String?

        public init(kind: String, name: String? = nil) {
            self.kind = kind
            self.name = name
        }
    }

    public var id: String
    public var command: String
    public var folder: String
    public var why: String
    /// Unix seconds.
    public var expires: Int64
    public var mac: Mac
    public var read: [Read]
    /// What makes this one risky, as the agent read it: `deletes`, `publishes`, `installs`,
    /// `keys`, `settings`, `outside`, `internet` or `unclear`. Nil for an ordinary one. Only for
    /// the card's words: the Mac reads the command again itself before it runs one unasked.
    public var risk: String?
    /// The card can offer Allow All in This Chat (kip#238).
    public var wholeChat: Bool

    public init(id: String, command: String, folder: String = "~", why: String, expires: Int64, mac: Mac, read: [Read] = [],
                risk: String? = nil, wholeChat: Bool = false) {
        self.id = id
        self.command = command
        self.folder = folder
        self.why = why
        self.expires = expires
        self.mac = mac
        self.read = read
        self.risk = risk
        self.wholeChat = wholeChat
    }

    public static let tool = "mac.run"

    public static func isTool(_ tool: String?) -> Bool {
        tool?.lowercased().replacingOccurrences(of: "__", with: ".") == Self.tool
    }

    init?(tool: String?, args: JSONValue?) {
        guard Self.isTool(tool), let a = args?.objectValue,
              let id = a["id"]?.stringValue, !id.isEmpty,
              let command = a["command"]?.stringValue, !command.isEmpty,
              let folder = a["folder"]?.stringValue, !folder.isEmpty,
              case .number(let expires)? = a["expires"], expires > 0, expires < 1e12,
              let m = a["mac"]?.objectValue,
              let macID = m["id"]?.stringValue, !macID.isEmpty,
              let name = m["name"]?.stringValue, !name.isEmpty
        else { return nil }
        var same = false
        if case .bool(let value)? = m["same_login"] { same = value }
        let risk = a["risk"]?.stringValue
        var wholeChat = false
        if risk == nil, case .bool(let value)? = a["whole_chat"] { wholeChat = value }
        var read: [Read] = []
        if case .array(let items)? = a["read"] {
            read = items.compactMap { item in
                guard let o = item.objectValue, let kind = o["kind"]?.stringValue else { return nil }
                return Read(kind: kind, name: o["name"]?.stringValue)
            }
        }
        self.init(id: id, command: command, folder: folder, why: a["why"]?.stringValue ?? "",
                  expires: Int64(expires),
                  mac: Mac(id: macID, name: name, login: m["login"]?.stringValue ?? "", sameLogin: same),
                  read: read, risk: risk, wholeChat: wholeChat)
    }

    // MARK: Words

    /// "Run this on Studio?"
    public var question: String { String(localized: "Run this on \(mac.name)?") }

    /// "In the home folder of sam", "In ~/Downloads".
    public var place: String {
        guard folder == "~" || folder == "~/" else { return String(localized: "In \(folder)") }
        return mac.login.isEmpty
            ? String(localized: "In your home folder")
            : String(localized: "In the home folder of \(mac.login)")
    }

    /// "Kip read example.com and an email before it asked. Allow this only if it's what you want."
    /// Nil when it read nothing that other people wrote.
    public var readNote: String? {
        var things: [String] = []
        for r in read {
            let thing: String
            switch r.kind {
            case "web": thing = r.name ?? String(localized: "a web page")
            case "search": thing = String(localized: "web search results")
            case "mail": thing = String(localized: "your email")
            case "calendar": thing = String(localized: "your calendar")
            case "github": thing = "GitHub"
            case "messages": thing = String(localized: "your texts")
            case "apple": thing = String(localized: "your contacts, notes or reminders")
            case "file": thing = r.name.map { "\u{201C}\($0)\u{201D}" } ?? String(localized: "a file")
            case "service": thing = r.name ?? String(localized: "a connected service")
            default: thing = String(localized: "something from outside")
            }
            if !things.contains(thing) { things.append(thing) }
        }
        guard !things.isEmpty else { return nil }
        let list = ListFormatter.localizedString(byJoining: things)
        return String(localized: "Kip read \(list) before it asked. Allow this only if it\u{2019}s what you wanted.")
    }

    /// Why Kip asks about this one also when the chat's commands are allowed. Nil when it's an
    /// ordinary one.
    public var riskNote: String? {
        switch risk {
        case nil: return nil
        case "deletes": return String(localized: "This deletes something.")
        case "publishes": return String(localized: "This sends or publishes something.")
        case "installs": return String(localized: "This installs software on your Mac.")
        case "keys": return String(localized: "This uses a key, a password or a sign-in.")
        case "settings": return String(localized: "This changes how your Mac is set up.")
        case "outside": return String(localized: "This reaches outside the project\u{2019}s folder.")
        case "internet": return String(localized: "This gets something from the internet.")
        default: return String(localized: "Kip can\u{2019}t tell everything this would do.")
        }
    }

    // MARK: The proof

    /// The bytes a proof is made over. The Mac that runs the command builds the same ones from
    /// what it is asked to run, so a card that showed anything else proves nothing
    /// (planloop's `mac_command.rs`, `Allowance::message`; the tests share a case).
    public var proofMessage: Data {
        var m = Data("kip-mac-command/1\n\(id)\n\(mac.id)\n\(expires)\n\(folder.utf8.count)\n".utf8)
        m.append(Data(folder.utf8))
        m.append(Data("\n\(command.utf8.count)\n".utf8))
        m.append(Data(command.utf8))
        return m
    }

    public func proof(key: String) -> String? { CommandProof.tag(key: key, message: proofMessage) }

    /// Whether this device can allow it, and how.
    public enum Way: Hashable, Sendable {
        /// This is the Mac it runs on.
        case here
        /// Kip's agent runs in that Mac login and passes your OK along.
        case agent
        /// This iPhone was linked to that Mac, with this key.
        case linked(key: String)
        /// It has to be allowed on that Mac, or this device linked to it first.
        case notFromHere
    }

    public func way(thisDevice: String, links: [CommandLink]) -> Way {
        if mac.id == thisDevice { return .here }
        if mac.sameLogin { return .agent }
        if let link = links.first(where: { $0.mac == mac.id }) { return .linked(key: link.key) }
        return .notFromHere
    }

    /// What Kip for Mac hands the program that checks and runs it.
    struct Allowance: Codable, Hashable, Sendable {
        var id: String
        var mac: String
        var command: String
        var folder: String
        var expires: Int64
    }

    var allowance: Allowance {
        Allowance(id: id, mac: mac.id, command: command, folder: folder, expires: expires)
    }
}

/// Allow All in This Chat (kip#238): the ordinary commands of one conversation, on one Mac, until
/// then. A risky one still asks.
public struct ChatOk: Codable, Hashable, Sendable {
    public var chat: String
    public var mac: String
    /// Unix seconds.
    public var at: Int64
    public var until: Int64

    static let days: Int64 = 30

    public init(chat: String, mac: String, now: Date = Date()) {
        self.init(chat: chat, mac: mac, at: Int64(now.timeIntervalSince1970))
    }

    init(chat: String, mac: String, at: Int64) {
        self.chat = chat
        self.mac = mac
        self.at = at
        until = at + Self.days * 24 * 60 * 60
    }

    /// The same bytes as planloop's `mac_command.rs`, `ChatOk::message`; the tests share a case.
    var proofMessage: Data { Data("kip-mac-chat/1\n\(mac)\n\(at)\n\(until)\n\(chat)".utf8) }

    public func proof(key: String) -> String? { CommandProof.tag(key: key, message: proofMessage) }
}

/// What goes to the agent with Allow when it's for the whole chat.
public struct ChatGrant: Encodable, Hashable, Sendable {
    public var at: Int64
    public var until: Int64
    /// From an iPhone linked to that Mac.
    public var proof: String?

    public init(_ ok: ChatOk, proof: String? = nil) {
        at = ok.at
        until = ok.until
        self.proof = proof
    }
}

/// The answers a Mac keeps for itself, beside its record of what ran: which chats' commands are
/// allowed, and whether Kip asks before each command or only before risky ones. The program that
/// runs a command goes by these files, and by nothing the agent says.
public struct MacAnswers: Sendable {
    public var folder: URL

    public init(folder: URL) { self.folder = folder }

    /// When Kip asks. Every command, until you change it.
    public enum Ask: String, Codable, CaseIterable, Sendable {
        case every, risky
    }

    private struct Setting: Codable { var ask: Ask }

    public var ask: Ask {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("asks.json", isDirectory: false)),
              let setting = try? JSONDecoder().decode(Setting.self, from: data) else { return .every }
        return setting.ask
    }

    public func setAsk(_ ask: Ask) throws {
        try write(Setting(ask: ask), to: folder.appendingPathComponent("asks.json", isDirectory: false))
    }

    /// You pressed Allow All in This Chat on this Mac's own screen.
    public func keep(_ ok: ChatOk) throws {
        struct Kept: Encodable {
            var mac: String
            var at: Int64
            var until: Int64
            var by = "this Mac"
        }
        guard let file = file(for: ok.chat) else { throw AgentError.badResponse }
        try write(Kept(mac: ok.mac, at: ok.at, until: ok.until), to: file)
    }

    /// Kip asks again in that chat, and no answer given before `at` counts any more.
    public func forget(_ chat: String, at: Int64 = Int64(Date().timeIntervalSince1970)) throws {
        struct Off: Encodable { var off: Int64 }
        guard let file = file(for: chat) else { throw AgentError.badResponse }
        try write(Off(off: at), to: file)
    }

    /// Nil for a name that isn't a conversation's: it becomes a file's name.
    private func file(for chat: String) -> URL? {
        let plain = !chat.isEmpty && chat.count <= 64 && chat.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "_" || $0 == "-"
        }
        guard plain else { return nil }
        return folder.appendingPathComponent("chats", isDirectory: true).appendingPathComponent("\(chat).json", isDirectory: false)
    }

    private func write(_ value: some Encodable, to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(value).write(to: file, options: .atomic)
    }
}

/// HMAC-SHA256 in hex, the way both sides make proofs.
public enum CommandProof {
    public static func tag(key: String, message: Data) -> String? {
        #if canImport(CryptoKit)
        let code = HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: Data(key.utf8)))
        return code.map { String(format: "%02x", $0) }.joined()
        #else
        return nil
        #endif
    }

    /// Shows the agent that Kip runs in its own Mac login: made with a key file only that login
    /// can read.
    public static func login(key: String, mac: String) -> String? {
        tag(key: key, message: Data("kip-mac-login/1\n\(mac)".utf8))
    }

    static func looksLikeAKey(_ key: String) -> Bool {
        key.count == 64 && key.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }

    /// 32 random bytes in hex.
    public static func newKey() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }
}

/// What an iPhone keeps once it scanned the code on a Mac's screen: the key with which that Mac
/// knows its OK. The agent in between never sees it. `kip://commands?mac=…&name=…&key=…`.
public struct CommandLink: Hashable, Sendable, Codable, Identifiable {
    public var id: String { key }
    /// The Mac's own name for its Kip (`CommandAsk.Mac.id`).
    public var mac: String
    /// The Mac's name, as people see it.
    public var name: String
    public var key: String

    public init(mac: String, name: String, key: String) {
        self.mac = mac
        self.name = name
        self.key = key
    }

    public init?(link text: String) {
        guard let c = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme == "kip", c.host == "commands",
              let items = c.queryItems,
              let mac = items.first(where: { $0.name == "mac" })?.value,
              (8...64).contains(mac.count),
              let name = items.first(where: { $0.name == "name" })?.value, !name.isEmpty,
              let key = items.first(where: { $0.name == "key" })?.value, CommandProof.looksLikeAKey(key)
        else { return nil }
        self.init(mac: mac, name: String(name.prefix(60)), key: key)
    }

    public var link: String {
        var c = URLComponents()
        c.scheme = "kip"
        c.host = "commands"
        c.queryItems = [
            URLQueryItem(name: "mac", value: mac),
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "key", value: key),
        ]
        return c.string ?? ""
    }
}

/// On a Mac: an iPhone or iPad that may allow commands here.
public struct LinkedCommandDevice: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var key: String
    public var added: Date

    public init(id: String = UUID().uuidString, name: String, key: String, added: Date = Date()) {
        self.id = id
        self.name = name
        self.key = key
        self.added = added
    }
}

// MARK: What Kip for Mac and the agent say to each other

/// What Kip for Mac says about itself each time it asks for work.
public struct MacHello: Encodable, Hashable, Sendable {
    public var runner: String
    public var name: String
    public var login: String
    public var commands: Bool
    public var login_proof: String?
    /// When this Mac asks: `every` or `risky`. An older Kip says nothing and asks every time.
    public var asks: String?

    public init(runner: String, name: String, login: String, commands: Bool, loginProof: String? = nil,
                asks: MacAnswers.Ask? = nil) {
        self.runner = runner
        self.name = name
        self.login = login
        self.commands = commands
        self.login_proof = loginProof
        self.asks = asks?.rawValue
    }
}

/// Work for this Mac: `check` (say you're there), `run`, `stop`, or `forget` (ask again in a chat).
public struct MacJob: Decodable, Hashable, Sendable {
    public var type: String
    public var id: String
    var ask: CommandAsk.Allowance?
    var proofs: Proofs?
    /// The conversation it's for, and your Allow All in This Chat with proofs of its own.
    public var chat: String?
    var chat_ok: ChatOk?
    var chat_proofs: Proofs?
    /// On `forget`: when you took it back.
    public var at: Int64?

    struct Proofs: Codable, Hashable, Sendable {
        var device: String?
        var agent: String?
    }

    public init(type: String, id: String) {
        self.type = type
        self.id = id
    }
}

/// The one line `planloopd run-on-this-mac` reads. It checks all of it before anything runs.
public struct MacOrder: Encodable, Sendable {
    var ask: CommandAsk.Allowance
    var mac: String
    var proofs: MacJob.Proofs
    var allowed_here: CommandAsk.Allowance?
    var linked: [Linked]
    var login_key: String?
    var log: String
    var protect: [String]
    var ports: [UInt16]
    var chat: String?
    var chat_ok: ChatOk?
    var chat_proofs: MacJob.Proofs?

    struct Linked: Encodable, Sendable {
        var name: String
        var key: String
    }

    /// `allowedHere` is what you pressed Allow on here, as the card showed it, or nil.
    /// nil when the job isn't one to run.
    public init?(job: MacJob, thisMac: String, allowedHere: CommandAsk?, linked: [LinkedCommandDevice],
                 loginKey: URL?, log: URL, protect: [URL], ports: [UInt16]) {
        guard job.type == "run", let ask = job.ask, ask.id == job.id else { return nil }
        self.ask = ask
        self.mac = thisMac
        self.proofs = job.proofs ?? MacJob.Proofs()
        self.allowed_here = allowedHere?.allowance
        self.linked = linked.map { Linked(name: $0.name, key: $0.key) }
        self.login_key = loginKey?.path
        self.log = log.path
        self.protect = protect.map(\.path)
        self.ports = ports
        self.chat = job.chat
        self.chat_ok = job.chat_ok
        self.chat_proofs = job.chat_proofs
    }

    /// One line of JSON, with its newline.
    public func line() throws -> Data {
        var data = try JSONEncoder().encode(self)
        data.append(0x0A)
        return data
    }
}

/// One line of the record of what ran on this Mac, newest first in `list`.
public struct RanCommand: Identifiable, Hashable, Sendable {
    public var id: String
    public var command: String
    public var folder: String
    public var at: Date?
    /// Where it was allowed: "this Mac", or the iPhone's name. "this chat" or "your setting" when
    /// it ran without a card.
    public var allowedOn: String
    /// `done`, `stopped`, `timed_out` or `refused`; nil while it runs, or when Kip closed first.
    public var state: String?
    public var exit: Int?

    /// Why it ran without a card, when it did: "Allowed for the chat".
    public var unasked: String? {
        switch allowedOn {
        case "this chat": return String(localized: "Allowed for the chat")
        case "your setting": return String(localized: "Ran without asking")
        default: return nil
        }
    }

    /// Reads the record: a line when a command starts and one when it ends.
    public static func list(_ record: String) -> [RanCommand] {
        var all: [RanCommand] = []
        var place: [String: Int] = [:]
        for line in record.split(separator: "\n") {
            guard let o = (try? JSONDecoder().decode(JSONValue.self, from: Data(line.utf8)))?.objectValue,
                  let id = o["id"]?.stringValue else { continue }
            if o["state"]?.stringValue == "started" {
                place[id] = all.count
                all.append(RanCommand(id: id, command: o["command"]?.stringValue ?? "",
                                      folder: o["folder"]?.stringValue ?? "~",
                                      at: Timestamp.date(o["at"]?.stringValue),
                                      allowedOn: o["allowed_on"]?.stringValue ?? ""))
            } else if let i = place[id] {
                all[i].state = o["state"]?.stringValue
                if case .number(let code)? = o["exit"], abs(code) < 1e6 { all[i].exit = Int(code) }
            }
        }
        return all.reversed()
    }

    /// "Worked", "Ended with a problem", "Stopped".
    public var outcome: String {
        switch (state, exit) {
        case ("done", 0): return String(localized: "Worked")
        case ("done", _): return String(localized: "Ended with a problem")
        case ("stopped", _): return String(localized: "Stopped")
        case ("timed_out", _): return String(localized: "Took too long")
        case (nil, _): return String(localized: "Didn\u{2019}t finish")
        default: return String(localized: "Didn\u{2019}t run")
        }
    }
}

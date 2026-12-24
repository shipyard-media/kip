#if os(macOS)
import Darwin
import Foundation
import SQLite3

/// The Messages history of the Mac login this runs in, read-only (shipyard-media/kip#73).
///
/// It opens one file, `~/Library/Messages/chat.db`, for one question at a time, and closes it
/// again: Messages itself can quit when another program keeps the file open. Every query is one
/// of the fixed ones below with bound values. Nothing is copied or kept.
///
/// Each macOS login has a history of its own, and this only ever opens the one of the login
/// it runs in, whatever macOS would allow.
public final class MessagesArchive {
    /// A search stops here even when it hasn't reached the start.
    static let searchSeconds: TimeInterval = 8
    static let searchRows = 200_000
    /// The longest text it hands on from one message.
    static let maxText = 4_000

    private let path: String

    /// This login's own history. The home folder comes from the account, not from `$HOME`,
    /// which anything that starts a program can set.
    public convenience init() {
        var home = NSHomeDirectory()
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir { home = String(cString: dir) }
        self.init(path: home + "/Library/Messages/chat.db")
    }

    /// Another file, for tests.
    init(path: String) { self.path = path }

    // MARK: Questions

    public func answer(_ request: MessagesRequest) -> MessagesAnswer {
        let access = self.access()
        guard access == .granted else { return MessagesAnswer(access: access) }
        if case .status = request { return MessagesAnswer() }
        do {
            let db = try Database(path: path)
            defer { db.close() }
            let columns = try Columns(db)
            switch request {
            case .status: return MessagesAnswer()
            case .chats(let q): return try chats(q, db, columns)
            case .read(let q): return try read(q, db, columns)
            case .search(let q): return try search(q, db, columns)
            case .sent(let q): return try sent(q, db, columns)
            }
        } catch {
            return MessagesAnswer(problem: "The Messages history couldn't be read just now.")
        }
    }

    /// Whether macOS lets this process open the file. It really opens it, since only that
    /// counts; it reads nothing.
    func access() -> MessagesAnswer.Access {
        let file = open(path, O_RDONLY | O_CLOEXEC)
        if file >= 0 {
            close(file)
            return .granted
        }
        return errno == ENOENT ? .empty : .denied
    }

    // MARK: Conversations

    private func chats(_ q: ChatsQuery, _ db: Database, _ columns: Columns) throws -> MessagesAnswer {
        let rows = try chatRows(db, columns)
        let limit = min(max(q.limit, 1), ChatsQuery.maxLimit)
        var out: [MessagesChat] = []
        var more = false
        for group in Self.together(rows) {
            if let id = q.id, !group.contains(where: { $0.guid == id }) { continue }
            let addresses = try participants(of: group, db)
            if let wanted = q.addresses, !wanted.contains(where: { w in addresses.contains { MessagesAddress.same($0, w) } }) { continue }
            if out.count == limit {
                more = true
                break
            }
            out.append(try chat(group, addresses: addresses, db))
        }
        return MessagesAnswer(chats: out, more: more)
    }

    struct ChatRow {
        var rowid: Int64
        var guid: String
        var identifier: String
        var isGroup: Bool
        var name: String?
        var filtered: Bool
        var last: Int64
    }

    static func chatsSQL(_ columns: Columns) -> String {
        """
        SELECT c.ROWID, c.guid, c.chat_identifier, c.style, c.display_name, \(columns.chat("is_filtered")), MAX(cmj.message_date) AS last
        FROM chat c JOIN chat_message_join cmj ON cmj.chat_id = c.ROWID
        GROUP BY c.ROWID ORDER BY last DESC
        """
    }

    private func chatRows(_ db: Database, _ columns: Columns) throws -> [ChatRow] {
        try db.rows(Self.chatsSQL(columns)) { r in
            guard let guid = r.string(1) else { return nil }
            return ChatRow(rowid: r.int(0), guid: guid, identifier: r.string(2) ?? "", isGroup: r.int(3) == 43,
                           name: r.string(4).flatMap { $0.isEmpty ? nil : $0 }, filtered: r.int(5) > 0, last: r.int(6))
        }
    }

    /// One person can have a row for iMessage and one for SMS. Messages shows them as one
    /// conversation, and so does this. The latest row comes first.
    static func together(_ rows: [ChatRow]) -> [[ChatRow]] {
        var order: [String] = []
        var groups: [String: [ChatRow]] = [:]
        for row in rows {
            let key = row.isGroup || row.identifier.isEmpty ? "g:" + row.guid : "p:" + row.identifier.lowercased()
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(row)
        }
        return order.compactMap { groups[$0] }
    }

    static let participantsSQL = """
        SELECT h.id FROM chat_handle_join chj JOIN handle h ON h.ROWID = chj.handle_id WHERE chj.chat_id = ?1 ORDER BY h.ROWID
        """

    private func participants(of group: [ChatRow], _ db: Database) throws -> [String] {
        var seen: [String] = []
        for row in group {
            let found = try db.rows(Self.participantsSQL, [.int(row.rowid)]) { $0.string(0) }
            for address in found where !seen.contains(where: { MessagesAddress.same($0, address) }) { seen.append(address) }
        }
        if seen.isEmpty, let first = group.first, !first.isGroup, !first.identifier.isEmpty { seen = [first.identifier] }
        return seen
    }

    static let latestServiceSQL = """
        SELECT m.service FROM chat_message_join cmj JOIN message m ON m.ROWID = cmj.message_id
        WHERE cmj.chat_id = ?1 AND COALESCE(m.item_type, 0) = 0 ORDER BY cmj.message_date DESC LIMIT 1
        """

    static let unreadSQL = """
        SELECT COUNT(*) FROM chat_message_join cmj JOIN message m ON m.ROWID = cmj.message_id
        WHERE cmj.chat_id = ?1 AND cmj.message_date >= ?2 AND m.is_read = 0 AND m.is_from_me = 0
          AND COALESCE(m.item_type, 0) = 0 AND COALESCE(m.associated_message_type, 0) = 0
        """

    private func chat(_ group: [ChatRow], addresses: [String], _ db: Database) throws -> MessagesChat {
        let first = group[0]
        let service = try db.rows(Self.latestServiceSQL, [.int(first.rowid)]) { $0.string(0) }.first
        let since = Self.stamp(Date(timeIntervalSinceNow: -30 * 86_400), like: first.last)
        var unread = 0
        for row in group {
            unread += Int(try db.rows(Self.unreadSQL, [.int(row.rowid), .int(since)]) { $0.int(0) }.first ?? 0)
        }
        return MessagesChat(id: first.guid, name: first.name, isGroup: first.isGroup, addresses: addresses, service: service,
                            last: first.last > 0 ? Self.date(first.last) : nil, unread: unread, filtered: group.allSatisfy(\.filtered))
    }

    /// The rows of the conversation with this id.
    private func group(_ id: String, _ db: Database, _ columns: Columns) throws -> [ChatRow] {
        Self.together(try chatRows(db, columns)).first { $0.contains { $0.guid == id } } ?? []
    }

    // MARK: Messages

    struct Row {
        var rowid: Int64
        var guid: String
        var text: String?
        var body: Data?
        var isFromMe: Bool
        var date: Int64
        var sender: String?
        var service: String?
        var hasAttachments: Bool
        var edited: Int64
        var retracted: Int64
        var balloon: String?
        var chat: String
    }

    /// What every message query reads, and the messages it leaves out: joining, leaving and
    /// renaming a group, and reactions, which go with the message they're about.
    static func messagesSQL(_ columns: Columns, where condition: String, limit: String) -> String {
        """
        SELECT m.ROWID, m.guid, m.text, m.attributedBody, m.is_from_me, cmj.message_date, h.id, m.service, m.cache_has_attachments,
               \(columns.message("date_edited")), \(columns.message("date_retracted")), m.balloon_bundle_id, c.guid
        FROM chat_message_join cmj JOIN message m ON m.ROWID = cmj.message_id JOIN chat c ON c.ROWID = cmj.chat_id
             LEFT JOIN handle h ON h.ROWID = m.handle_id
        WHERE \(condition) AND COALESCE(m.item_type, 0) = 0 AND COALESCE(m.associated_message_type, 0) NOT BETWEEN 2000 AND 3999
        ORDER BY cmj.message_date DESC, m.ROWID DESC LIMIT \(limit)
        """
    }

    private static func row(_ r: Database.Row) -> Row {
        Row(rowid: r.int(0), guid: r.string(1) ?? "", text: r.string(2), body: r.data(3), isFromMe: r.int(4) != 0, date: r.int(5),
            sender: r.string(6), service: r.string(7), hasAttachments: r.int(8) != 0, edited: r.int(9), retracted: r.int(10),
            balloon: r.string(11), chat: r.string(12) ?? "")
    }

    /// `?,?,?`, numbered, for a list of row ids. Ids are this code's own numbers.
    private static func places(_ count: Int, from first: Int) -> String {
        (0..<count).map { "?\(first + $0)" }.joined(separator: ", ")
    }

    private func read(_ q: ReadQuery, _ db: Database, _ columns: Columns) throws -> MessagesAnswer {
        let group = try self.group(q.chat, db, columns)
        guard let first = group.first else { return MessagesAnswer(problem: "There's no conversation with that id.") }
        let limit = min(max(q.limit, 1), ReadQuery.maxLimit)
        let since = q.since.map { Self.stamp($0, like: first.last) } ?? 0
        let until = q.until.map { Self.stamp($0, like: first.last) } ?? Int64.max
        let ids = group.map { Database.Value.int($0.rowid) }
        let sql = Self.messagesSQL(columns, where: "cmj.chat_id IN (\(Self.places(ids.count, from: 4))) AND cmj.message_date >= ?1 AND cmj.message_date < ?2", limit: "?3")
        var rows = try db.rows(sql, [Database.Value.int(since), .int(until), .int(Int64(limit + 1))] + ids) { Self.row($0) }
        let more = rows.count > limit
        rows = Array(rows.prefix(limit).reversed())
        var messages = try rows.map { try message($0, db) }
        for m in messages.indices { messages[m].chat = first.guid }
        try addReactions(to: &messages, since: rows.first?.date ?? 0, chats: ids, db, columns)
        return MessagesAnswer(messages: messages, more: more)
    }

    private func search(_ q: SearchQuery, _ db: Database, _ columns: Columns) throws -> MessagesAnswer {
        let limit = min(max(q.limit, 1), SearchQuery.maxLimit)
        let all = try chatRows(db, columns)
        let newest = all.first?.last ?? 0
        let since = q.since.map { Self.stamp($0, like: newest) } ?? 0
        var condition = "cmj.message_date >= ?1"
        var values: [Database.Value] = [.int(since)]
        if let id = q.chat {
            let ids = Self.together(all).first { $0.contains { $0.guid == id } } ?? []
            guard !ids.isEmpty else { return MessagesAnswer(problem: "There's no conversation with that id.") }
            condition += " AND cmj.chat_id IN (\(Self.places(ids.count, from: 2)))"
            values += ids.map { Database.Value.int($0.rowid) }
        }
        let started = Date()
        var found: [Row] = []
        var seen = 0
        var stoppedAt: Int64?
        // The words are in an archive, so the matching happens here and not in the query. It
        // goes over the text with codes hidden, so searching can't be a way to guess one.
        try db.each(Self.messagesSQL(columns, where: condition, limit: "\(Self.searchRows)"), values) { r in
            let row = Self.row(r)
            seen += 1
            if let words = Self.words(row), Self.contains(CodeHider.hide(in: words, sender: row.isFromMe ? nil : row.sender ?? "").text, q.text) {
                found.append(row)
            }
            if found.count > limit { return false }
            if seen == Self.searchRows || (seen % 256 == 0 && Date().timeIntervalSince(started) > Self.searchSeconds) {
                stoppedAt = row.date
                return false
            }
            return true
        }
        let messages = try found.prefix(limit).map { try message($0, db) }
        return MessagesAnswer(messages: messages, more: found.count > limit, searchedBackTo: stoppedAt.map(Self.date))
    }

    static func contains(_ text: String, _ words: String) -> Bool {
        text.range(of: words, options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]) != nil
    }

    /// A row's own words, before anything is hidden: nil when it has none.
    static func words(_ row: Row) -> String? {
        var text = row.text ?? ""
        if text.isEmpty, let body = row.body { text = TypedStream.string(in: body) ?? "" }
        // Where a picture or a file sits in the text, there's a stand-in character.
        text = text.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private func message(_ row: Row, _ db: Database) throws -> TextMessage {
        let attachments = try row.hasAttachments ? self.attachments(of: row.rowid, db) : []
        let words = Self.words(row)
        // Undo Send leaves the row without its words. Older systems only mark it as edited.
        let unsent = row.retracted > 0 || (words == nil && row.edited > 0 && attachments.isEmpty)
        let sender = row.isFromMe ? nil : row.sender
        // An empty sender reads as a service, so with nobody named, codes are hidden.
        let shown = unsent ? (text: "", hid: false) : CodeHider.hide(in: words ?? "", sender: row.isFromMe ? nil : row.sender ?? "")
        return TextMessage(id: row.guid, chat: row.chat, date: Self.date(row.date), from: sender, isFromMe: row.isFromMe,
                           text: shown.text.count > Self.maxText ? String(shown.text.prefix(Self.maxText)) + "…" : shown.text,
                           service: row.service, edited: row.edited > 0 && !unsent, unsent: unsent, hidCode: shown.hid,
                           unreadable: words == nil && attachments.isEmpty && !unsent, attachments: attachments)
    }

    static let attachmentsSQL = """
        SELECT a.transfer_name, a.mime_type, a.total_bytes FROM message_attachment_join maj JOIN attachment a ON a.ROWID = maj.attachment_id
        WHERE maj.message_id = ?1 ORDER BY a.ROWID LIMIT 20
        """

    private func attachments(of rowid: Int64, _ db: Database) throws -> [TextMessage.Attachment] {
        try db.rows(Self.attachmentsSQL, [.int(rowid)]) { r in
            let name = r.string(0)
            // The preview of a link is kept as an attachment too.
            if name?.hasSuffix(".pluginPayloadAttachment") == true { return nil }
            return TextMessage.Attachment(name: name.map { String($0.prefix(200)) }, type: r.string(1), bytes: Int(exactly: r.int(2)))
        }
    }

    // MARK: Reactions

    static func reactionsSQL(_ columns: Columns, chats: String) -> String {
        """
        SELECT m.associated_message_guid, m.associated_message_type, \(columns.message("associated_message_emoji")), m.is_from_me, h.id
        FROM chat_message_join cmj JOIN message m ON m.ROWID = cmj.message_id LEFT JOIN handle h ON h.ROWID = m.handle_id
        WHERE cmj.chat_id IN (\(chats)) AND cmj.message_date >= ?1 AND m.associated_message_type BETWEEN 2000 AND 3999
        ORDER BY cmj.message_date, m.ROWID LIMIT 5000
        """
    }

    private func addReactions(to messages: inout [TextMessage], since: Int64, chats ids: [Database.Value], _ db: Database, _ columns: Columns) throws {
        guard !messages.isEmpty else { return }
        let index = Dictionary(messages.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
        try db.each(Self.reactionsSQL(columns, chats: Self.places(ids.count, from: 2)), [Database.Value.int(since)] + ids) { r in
            guard let about = r.string(0).map(Self.target), let i = index[about] else { return true }
            let from = r.int(3) != 0 ? nil : r.string(4) ?? ""
            let type = r.int(1)
            // One each: a new one takes the place of the last, and 3000 and up takes it away.
            messages[i].reactions.removeAll { $0.from == from }
            if type < 3000, let symbol = Self.symbol(type, emoji: r.string(2)) {
                messages[i].reactions.append(.init(symbol: symbol, from: from))
            }
            return true
        }
    }

    /// The message a reaction is about, from `p:0/GUID`, `bp:GUID` or a bare GUID.
    static func target(_ raw: String) -> String {
        if let slash = raw.lastIndex(of: "/") { return String(raw[raw.index(after: slash)...]) }
        return raw.hasPrefix("bp:") ? String(raw.dropFirst(3)) : raw
    }

    static func symbol(_ type: Int64, emoji: String?) -> String? {
        switch type {
        case 2000: return "❤️"
        case 2001: return "👍"
        case 2002: return "👎"
        case 2003: return "😂"
        case 2004: return "‼️"
        case 2005: return "❓"
        case 2006: return emoji ?? "emoji"
        case 2007: return "sticker"
        default: return nil
        }
    }

    // MARK: After a send

    static func sentSQL(_ columns: Columns, where condition: String) -> String {
        """
        SELECT m.text, m.attributedBody, m.service, m.is_sent, m.is_delivered, m.error
        FROM chat_message_join cmj JOIN message m ON m.ROWID = cmj.message_id JOIN chat c ON c.ROWID = cmj.chat_id
        WHERE cmj.message_date >= ?1 AND m.is_from_me = 1 AND COALESCE(m.item_type, 0) = 0 AND COALESCE(m.associated_message_type, 0) = 0
          AND \(condition)
        ORDER BY cmj.message_date DESC LIMIT 50
        """
    }

    private func sent(_ q: SentQuery, _ db: Database, _ columns: Columns) throws -> MessagesAnswer {
        let all = try chatRows(db, columns)
        var ids: [Int64] = []
        if let chat = q.chat {
            ids = (Self.together(all).first { $0.contains { $0.guid == chat } } ?? []).map(\.rowid)
        } else if let address = q.address {
            ids = all.filter { !$0.isGroup && MessagesAddress.same($0.identifier, address) }.map(\.rowid)
        }
        guard !ids.isEmpty else { return MessagesAnswer(sent: SentState(outcome: .notFound)) }
        let since = Self.stamp(q.since, like: all.first?.last ?? 0)
        let wanted = q.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var state = SentState(outcome: .notFound)
        try db.each(Self.sentSQL(columns, where: "cmj.chat_id IN (\(Self.places(ids.count, from: 2)))"), [Database.Value.int(since)] + ids.map { Database.Value.int($0) }) { r in
            var text = r.string(0) ?? ""
            if text.isEmpty, let body = r.data(1) { text = TypedStream.string(in: body) ?? "" }
            guard text.trimmingCharacters(in: .whitespacesAndNewlines) == wanted else { return true }
            let outcome: SentState.Outcome = r.int(5) != 0 ? .failed : r.int(4) != 0 ? .delivered : r.int(3) != 0 ? .sent : .sending
            state = SentState(outcome: outcome, service: r.string(2))
            return false
        }
        return MessagesAnswer(sent: state)
    }

    // MARK: Dates

    /// Messages counts nanoseconds from the start of 2001; histories from long ago, seconds.
    static func date(_ stamp: Int64) -> Date {
        let seconds = abs(stamp) >= 1_000_000_000_000 ? Double(stamp) / 1e9 : Double(stamp)
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    /// A date as this history counts, told from one of its own.
    static func stamp(_ date: Date, like example: Int64) -> Int64 {
        let seconds = min(max(date.timeIntervalSinceReferenceDate, 0), 9e9)
        return example != 0 && abs(example) < 1_000_000_000_000 ? Int64(seconds) : Int64(seconds * 1e9)
    }

    /// Columns that not every macOS has. One that's missing reads as NULL.
    struct Columns {
        var ofMessage: Set<String>
        var ofChat: Set<String>

        init(ofMessage: Set<String>, ofChat: Set<String>) {
            self.ofMessage = ofMessage
            self.ofChat = ofChat
        }

        init(_ db: Database) throws {
            ofMessage = Set(try db.rows("PRAGMA table_info(message)") { $0.string(1) })
            ofChat = Set(try db.rows("PRAGMA table_info(chat)") { $0.string(1) })
        }

        func message(_ name: String) -> String { ofMessage.contains(name) ? "m.\(name)" : "NULL" }
        func chat(_ name: String) -> String { ofChat.contains(name) ? "c.\(name)" : "NULL" }
    }
}

// MARK: - SQLite

/// A read-only connection for one question.
final class Database {
    struct Failure: Error { var code: Int32 }

    enum Value {
        case int(Int64)
    }

    struct Row {
        fileprivate let statement: OpaquePointer

        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }

        func string(_ column: Int32) -> String? {
            guard let text = sqlite3_column_text(statement, column) else { return nil }
            return String(cString: text)
        }

        func data(_ column: Int32) -> Data? {
            guard let bytes = sqlite3_column_blob(statement, column) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
        }
    }

    private var handle: OpaquePointer?

    init(path: String) throws {
        // Read-only, and never as `immutable`: Messages is writing to it at the same time.
        let uri = URL(fileURLWithPath: path).absoluteString + "?mode=ro"
        let opened = sqlite3_open_v2(uri, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil)
        guard opened == SQLITE_OK else {
            close()
            throw Failure(code: opened)
        }
        sqlite3_busy_timeout(handle, 2_000)
        do {
            try run("PRAGMA query_only = 1")
            try run("BEGIN") // One moment of the history for the whole answer.
        } catch {
            close()
            throw error
        }
    }

    func close() {
        sqlite3_close_v2(handle)
        handle = nil
    }

    private func run(_ sql: String) throws {
        let code = sqlite3_exec(handle, sql, nil, nil, nil)
        guard code == SQLITE_OK else { throw Failure(code: code) }
    }

    /// Runs a query; `body` says whether to go on to the next row.
    func each(_ sql: String, _ values: [Value] = [], _ body: (Row) throws -> Bool) throws {
        var statement: OpaquePointer?
        let prepared = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard prepared == SQLITE_OK, let statement else { throw Failure(code: prepared) }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            switch value {
            case .int(let n): sqlite3_bind_int64(statement, Int32(i + 1), n)
            }
        }
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { return }
            guard step == SQLITE_ROW else { throw Failure(code: step) }
            if try !body(Row(statement: statement)) { return }
        }
    }

    func rows<T>(_ sql: String, _ values: [Value] = [], _ make: (Row) throws -> T?) throws -> [T] {
        var out: [T] = []
        try each(sql, values) { row in
            if let value = try make(row) { out.append(value) }
            return true
        }
        return out
    }
}
#endif

import Foundation

// What Kip can ask its Messages reader, and what the reader answers. The reader ("Kip Messages")
// is the only part of Kip that macOS lets open the Messages history, so the list is short and
// closed: no paths, no query language, and every answer is limited in size.

/// One question for the reader.
public enum MessagesRequest: Codable, Hashable, Sendable {
    /// Whether macOS lets the reader open the history. Reads nothing.
    case status
    case chats(ChatsQuery)
    case read(ReadQuery)
    case search(SearchQuery)
    case sent(SentQuery)
}

/// Conversations, the latest first.
public struct ChatsQuery: Codable, Hashable, Sendable {
    public static let maxLimit = 200
    /// Only conversations with one of these numbers or email addresses in them.
    public var addresses: [String]?
    /// Only the conversation with this id.
    public var id: String?
    public var limit: Int

    public init(addresses: [String]? = nil, id: String? = nil, limit: Int = 20) {
        self.addresses = addresses
        self.id = id
        self.limit = limit
    }
}

/// The latest messages of one conversation.
public struct ReadQuery: Codable, Hashable, Sendable {
    public static let maxLimit = 50
    public var chat: String
    public var since: Date?
    public var until: Date?
    public var limit: Int

    public init(chat: String, since: Date? = nil, until: Date? = nil, limit: Int = 20) {
        self.chat = chat
        self.since = since
        self.until = until
        self.limit = limit
    }
}

/// Messages with these words, the latest first.
public struct SearchQuery: Codable, Hashable, Sendable {
    public static let maxLimit = 30
    public var text: String
    /// Only in this conversation.
    public var chat: String?
    public var since: Date?
    public var limit: Int

    public init(text: String, chat: String? = nil, since: Date? = nil, limit: Int = 10) {
        self.text = text
        self.chat = chat
        self.since = since
        self.limit = limit
    }
}

/// Whether a message Kip just handed to the Messages app is in the history, and how it went.
public struct SentQuery: Codable, Hashable, Sendable {
    public var text: String
    public var since: Date
    /// The conversation, or the number or address it went to.
    public var chat: String?
    public var address: String?

    public init(text: String, since: Date, chat: String? = nil, address: String? = nil) {
        self.text = text
        self.since = since
        self.chat = chat
        self.address = address
    }
}

public struct MessagesAnswer: Codable, Hashable, Sendable {
    public enum Access: String, Codable, Hashable, Sendable {
        case granted
        /// macOS doesn't let the reader open the history (yet).
        case denied
        /// There's no history in this Mac login: nobody has used Messages here.
        case empty
    }

    public var access: Access
    public var chats: [MessagesChat]
    public var messages: [TextMessage]
    /// There are more than were asked for.
    public var more: Bool
    /// How far back a search got, when it stopped before the start.
    public var searchedBackTo: Date?
    public var sent: SentState?
    /// Why it couldn't answer, in plain words.
    public var problem: String?

    public init(access: Access = .granted, chats: [MessagesChat] = [], messages: [TextMessage] = [], more: Bool = false,
                searchedBackTo: Date? = nil, sent: SentState? = nil, problem: String? = nil) {
        self.access = access
        self.chats = chats
        self.messages = messages
        self.more = more
        self.searchedBackTo = searchedBackTo
        self.sent = sent
        self.problem = problem
    }
}

public struct MessagesChat: Codable, Hashable, Sendable, Identifiable {
    /// Messages' own id for it: `any;-;+15550100123`, `iMessage;+;chat123`.
    public var id: String
    /// The name someone gave a group.
    public var name: String?
    public var isGroup: Bool
    /// Everyone else in it: numbers and email addresses.
    public var addresses: [String]
    /// How its latest message went: `iMessage`, `SMS` or `RCS`.
    public var service: String?
    public var last: Date?
    /// Unread messages from the last 30 days.
    public var unread: Int
    /// Messages itself put it with unknown senders or junk.
    public var filtered: Bool

    public init(id: String, name: String? = nil, isGroup: Bool = false, addresses: [String], service: String? = nil,
                last: Date? = nil, unread: Int = 0, filtered: Bool = false) {
        self.id = id
        self.name = name
        self.isGroup = isGroup
        self.addresses = addresses
        self.service = service
        self.last = last
        self.unread = unread
        self.filtered = filtered
    }
}

public struct TextMessage: Codable, Hashable, Sendable {
    public struct Reaction: Codable, Hashable, Sendable {
        /// ❤️, 👍 and so on, or "sticker".
        public var symbol: String
        /// Nil when it's yours.
        public var from: String?

        public init(symbol: String, from: String? = nil) {
            self.symbol = symbol
            self.from = from
        }
    }

    /// What's attached: its name, kind and size, never the file or where it is.
    public struct Attachment: Codable, Hashable, Sendable {
        public var name: String?
        public var type: String?
        public var bytes: Int?

        public init(name: String? = nil, type: String? = nil, bytes: Int? = nil) {
            self.name = name
            self.type = type
            self.bytes = bytes
        }
    }

    public var id: String
    public var chat: String
    public var date: Date
    /// Nil when it's yours.
    public var from: String?
    public var isFromMe: Bool
    /// With sign-in codes hidden. Empty when there's only an attachment.
    public var text: String
    public var service: String?
    public var edited: Bool
    public var unsent: Bool
    /// A code or a sign-in link was taken out of `text`.
    public var hidCode: Bool
    /// Messages has something here that Kip can't read, like a game or a payment.
    public var unreadable: Bool
    public var reactions: [Reaction]
    public var attachments: [Attachment]

    public init(id: String, chat: String, date: Date, from: String? = nil, isFromMe: Bool = false, text: String,
                service: String? = nil, edited: Bool = false, unsent: Bool = false, hidCode: Bool = false, unreadable: Bool = false,
                reactions: [Reaction] = [], attachments: [Attachment] = []) {
        self.id = id
        self.chat = chat
        self.date = date
        self.from = from
        self.isFromMe = isFromMe
        self.text = text
        self.service = service
        self.edited = edited
        self.unsent = unsent
        self.hidCode = hidCode
        self.unreadable = unreadable
        self.reactions = reactions
        self.attachments = attachments
    }
}

public struct SentState: Codable, Hashable, Sendable {
    public enum Outcome: String, Codable, Hashable, Sendable {
        /// In the history and on its way.
        case sent
        /// The other device has it.
        case delivered
        /// Messages shows Not Delivered.
        case failed
        /// In the history, but Messages hasn't said how it went yet.
        case sending
        /// Not in the history (yet).
        case notFound
    }

    public var outcome: Outcome
    public var service: String?

    public init(outcome: Outcome, service: String? = nil) {
        self.outcome = outcome
        self.service = service
    }
}

/// Comparing numbers and email addresses that were written in different ways.
public enum MessagesAddress {
    /// An email address in lower case, or a phone number's digits.
    public static func key(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.contains("@") { return s }
        let digits = s.filter { $0.isASCII && $0.isNumber }
        return digits.isEmpty ? s : digits
    }

    /// Whether two are the same: `(555) 010-0123` and `+15550100123`, `07700 900123` and
    /// `+447700900123`. Numbers without the country need nine digits in common, so two short
    /// numbers never count as one.
    public static func same(_ a: String, _ b: String) -> Bool {
        let x = key(a), y = key(b)
        if x == y { return !x.isEmpty }
        guard !a.contains("@"), !b.contains("@"), x.allSatisfy(\.isNumber), y.allSatisfy(\.isNumber) else { return false }
        let p = x.drop { $0 == "0" }, q = y.drop { $0 == "0" }
        let (short, long) = p.count <= q.count ? (p, q) : (q, p)
        return short.count >= 9 && long.hasSuffix(short)
    }
}

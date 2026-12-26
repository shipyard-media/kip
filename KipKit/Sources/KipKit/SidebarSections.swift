import Foundation

/// One group of the conversation list: what needs you, what Kip is working on, what you pinned,
/// then the rest by day.
public struct SidebarSection: Identifiable, Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case needsYou, working, pinned, today, yesterday, previousWeek, earlier

        /// Whether the heading alone says when its conversations were last used, so rows under it
        /// needn't repeat it. Under Today, rows still show the time.
        public var saysTheDay: Bool { self == .yesterday }
    }

    public var kind: Kind
    public var entries: [SidebarEntry]

    public var id: String { kind.rawValue }

    public init(kind: Kind, entries: [SidebarEntry]) {
        self.kind = kind
        self.entries = entries
    }

    /// Sorts conversations into sections, leaving out the empty ones. Each conversation is in
    /// exactly one: a pinned one stays under Pinned while Kip works in it, so it doesn't move
    /// around, but one that waits for you always comes first.
    ///
    /// Everything is newest first, except pinned conversations, which keep the order you gave them.
    ///
    /// With `gathersWorking` off, as on the Mac, a conversation Kip works in is under Today, where
    /// it will be when Kip is done, so no section comes and goes with every reply (kip#170).
    public static func sections(of conversations: [ConversationSummary], needsYou: Set<String> = [],
                                working: Set<String> = [], gathersWorking: Bool = true,
                                pinned: [String] = [], now: Date = Date(),
                                calendar: Calendar = .current) -> [SidebarSection] {
        var places: [String: Int] = [:]
        for (i, id) in pinned.enumerated() where places[id] == nil { places[id] = i }

        // The agent's list can have no date yet, or an old one, for a conversation it's still
        // answering in. Without a section of its own, that would send it to the wrong day.
        let dated = gathersWorking ? conversations : conversations.map { conversation -> ConversationSummary in
            guard working.contains(conversation.id),
                  day(of: conversation.updated, now: now, calendar: calendar) != .today else { return conversation }
            var today = conversation
            today.updated = now
            return today
        }

        var groups: [Kind: [ConversationSummary]] = [:]
        for conversation in newestFirst(dated) {
            let kind: Kind
            if needsYou.contains(conversation.id) {
                kind = .needsYou
            } else if places[conversation.id] != nil {
                kind = .pinned
            } else if gathersWorking, working.contains(conversation.id) {
                kind = .working
            } else {
                kind = day(of: conversation.updated, now: now, calendar: calendar)
            }
            groups[kind, default: []].append(conversation)
        }
        groups[.pinned]?.sort { (places[$0.id] ?? 0) < (places[$1.id] ?? 0) }

        return Kind.allCases.compactMap { kind in
            guard let group = groups[kind] else { return nil }
            switch kind {
            case .needsYou, .working, .pinned:
                return SidebarSection(kind: kind, entries: group.map(SidebarEntry.conversation))
            case .today, .yesterday, .previousWeek, .earlier:
                return SidebarSection(kind: kind, entries: stacked(group, in: kind))
            }
        }
    }

    /// Newest first. Conversations with the same date, or none, keep the order they came in.
    public static func newestFirst(_ conversations: [ConversationSummary]) -> [ConversationSummary] {
        conversations.enumerated().sorted { a, b in
            let first = a.element.updated ?? .distantPast
            let second = b.element.updated ?? .distantPast
            return first == second ? a.offset < b.offset : first > second
        }.map(\.element)
    }

    static func day(of date: Date?, now: Date, calendar: Calendar) -> Kind {
        guard let date else { return .earlier }
        let from = calendar.startOfDay(for: date)
        let to = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: from, to: to).day ?? 0
        switch days {
        // A clock a little ahead of this one still means today.
        case ...0: return .today
        case 1: return .yesterday
        case 2...7: return .previousWeek
        default: return .earlier
        }
    }

    /// Folds conversations with the same name into one entry, where the newest of them would
    /// be. A name you gave a conversation yourself never folds.
    private static func stacked(_ conversations: [ConversationSummary], in kind: Kind) -> [SidebarEntry] {
        var names: [String: [ConversationSummary]] = [:]
        for conversation in conversations {
            if let name = stackName(of: conversation) { names[name, default: []].append(conversation) }
        }
        var folded = Set<String>()
        return conversations.compactMap { conversation -> SidebarEntry? in
            guard let name = stackName(of: conversation), let same = names[name], same.count > 1 else {
                return .conversation(conversation)
            }
            guard folded.insert(name).inserted else { return nil }
            return .stack(id: "stack-\(kind.rawValue)-\(name)",
                          title: PlainText.title(conversation.title ?? ""), conversations: same)
        }
    }

    private static func stackName(of conversation: ConversationSummary) -> String? {
        guard !conversation.renamed, let title = conversation.title else { return nil }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return name.isEmpty ? nil : name
    }
}

/// A row of the conversation list: one conversation, or a few with the same name folded together.
public enum SidebarEntry: Identifiable, Equatable, Sendable {
    case conversation(ConversationSummary)
    case stack(id: String, title: String, conversations: [ConversationSummary])

    public var id: String {
        switch self {
        case .conversation(let conversation): return conversation.id
        case .stack(let id, _, _): return id
        }
    }

    public var conversations: [ConversationSummary] {
        switch self {
        case .conversation(let conversation): return [conversation]
        case .stack(_, _, let conversations): return conversations
        }
    }
}

/// The conversations you pinned, in your own order. Kept on this device, as one string in its
/// defaults.
public struct PinnedConversations: RawRepresentable, Equatable, Sendable {
    public private(set) var ids: [String]

    public init(ids: [String] = []) {
        var seen = Set<String>()
        self.ids = ids.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    public init(rawValue: String) {
        self.init(ids: rawValue.split(separator: "\n").map(String.init))
    }

    public var rawValue: String { ids.joined(separator: "\n") }

    public func contains(_ id: String) -> Bool { ids.contains(id) }

    /// Pins a conversation after the ones already pinned, or unpins it.
    public mutating func toggle(_ id: String) {
        if let i = ids.firstIndex(of: id) {
            ids.remove(at: i)
        } else if !id.isEmpty {
            ids.append(id)
        }
    }

    /// Moves pinned conversations, as SwiftUI's `onMove` asks. `shown` is what the list shows:
    /// a pinned conversation that isn't there now (it waits for you, or its Mac is away) keeps
    /// its place after the ones that are.
    public mutating func move(shown: [String], fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.filter { shown.indices.contains($0) }.map { shown[$0] }
        guard !moving.isEmpty else { return }
        let target = min(max(destination, 0), shown.count)
        let before = shown[..<target].filter { !moving.contains($0) }
        let after = shown[target...].filter { !moving.contains($0) }
        let order = before + moving + after
        self = PinnedConversations(ids: order + ids.filter { !order.contains($0) })
    }
}

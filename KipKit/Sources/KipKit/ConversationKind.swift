import Foundation

/// What a conversation is mostly about, for its picture in the list: the newest thing Kip made
/// in it, else a reminder, else work on files, else just talk, about the subject your Mac picked.
public enum ConversationKind: Equatable, Sendable {
    case made(AgentPreview)
    case reminder
    case code
    /// Just talk. The symbol is for its subject; nil when none fits.
    case chat(String?)

    /// The symbols a subject can have. Anything else a Mac sends is left out, so a name this
    /// version doesn't know can't leave an empty square.
    public static let topics: Set<String> = [
        "fork.knife", "cart", "house", "hammer", "leaf", "pawprint", "tshirt", "person.2", "heart",
        "gift", "stethoscope", "dumbbell", "bed.double", "hand.wave", "airplane", "car", "map",
        "mountain.2", "cloud.sun", "camera", "trophy", "creditcard", "briefcase", "envelope",
        "checklist", "chart.bar", "desktopcomputer", "building.columns", "book", "graduationcap",
        "scroll", "atom", "x.squareroot", "character.book.closed", "newspaper", "lightbulb",
        "pencil", "music.note", "film", "gamecontroller", "paintpalette", "theatermasks",
    ]

    public static func of(messages: [ChatMessage], previews: [AgentPreview], work: [WorkStep],
                          symbol: String? = nil) -> ConversationKind {
        if let newest = previews.last { return .made(newest) }
        if messages.contains(where: { $0.isScheduleCard || $0.isReminder }) { return .reminder }
        if work.contains(where: { $0.kind == .editFile || $0.kind == .project }) { return .code }
        return .chat(symbol.flatMap { topics.contains($0) ? $0 : nil })
    }

    /// The SF Symbol for it.
    public var symbol: String {
        switch self {
        case .made(let preview): return preview.symbol
        case .reminder: return "bell"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .chat(let topic): return topic ?? "bubble.left"
        }
    }

    /// What a plain chat's color stands for. Few, so that each keeps one meaning.
    public enum Subject: String, CaseIterable, Sendable {
        case food, travel, health, work, home

        var symbols: Set<String> {
            switch self {
            case .food: return ["fork.knife", "cart"]
            case .travel: return ["airplane", "car", "map", "mountain.2", "cloud.sun"]
            case .health: return ["stethoscope", "dumbbell"]
            case .work: return ["briefcase", "envelope", "chart.bar", "creditcard", "building.columns"]
            case .home: return ["house", "hammer", "leaf", "pawprint", "tshirt"]
            }
        }
    }

    /// nil: its symbol stays gray.
    public var subject: Subject? {
        guard case .chat(let topic?) = self else { return nil }
        return Subject.allCases.first { $0.symbols.contains(topic) }
    }
}

import Foundation

/// What a conversation is mostly about, for its picture in the list: the newest thing Kip made
/// in it, else a reminder, else work on files, else just talk.
public enum ConversationKind: Equatable, Sendable {
    case made(AgentPreview)
    case reminder
    case code
    case chat

    public static func of(messages: [ChatMessage], previews: [AgentPreview], work: [WorkStep]) -> ConversationKind {
        if let newest = previews.last { return .made(newest) }
        if messages.contains(where: { $0.isScheduleCard || $0.isReminder }) { return .reminder }
        if work.contains(where: { $0.kind == .editFile || $0.kind == .project }) { return .code }
        return .chat
    }

    /// The SF Symbol for it.
    public var symbol: String {
        switch self {
        case .made(let preview): return preview.symbol
        case .reminder: return "bell"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .chat: return "bubble.left"
        }
    }
}

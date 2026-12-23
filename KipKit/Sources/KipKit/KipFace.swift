import Foundation

/// Where Kip's boat goes beside a conversation's rows: next to the first thing Kip says after
/// you, with the rest of its side lined up under it.
public enum KipFace: Equatable, Sendable {
    /// Yours, or a line across the whole column.
    case none
    /// The boat, beside this row.
    case shown
    /// Kip's too, under a row that has the boat.
    case indented

    /// What a row is, as far as the boat is concerned.
    public enum Part: Equatable, Sendable {
        /// Something you wrote.
        case you
        /// Something Kip said, made or set.
        case kip
        /// The line on what Kip did, which draws the boat itself.
        case work
        /// The time between messages: a new start.
        case time
        /// A centered note, such as "Allowed".
        case note
    }

    public static func places(for parts: [Part]) -> [KipFace] {
        var shown = false
        return parts.map { part -> KipFace in
            switch part {
            case .you, .time:
                shown = false
                return .none
            case .work:
                shown = true
                return .none
            case .note:
                return .none
            case .kip:
                defer { shown = true }
                return shown ? .indented : .shown
            }
        }
    }
}

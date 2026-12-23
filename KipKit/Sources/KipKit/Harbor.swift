import Foundation

/// The harbor on the New Message screen (kip#165): a boat for each busy conversation. With
/// nothing busy there's no harbor, only Kip's own boat at rest.
public struct Harbor: Equatable, Sendable {
    public struct Boat: Identifiable, Hashable, Sendable {
        public enum State: Int, Hashable, Sendable {
            /// It waits for your OK or your answer.
            case needsYou
            case working
            /// It finished while you were looking, and is tied up at the pier.
            case done
        }

        /// The conversation.
        public var id: String
        public var name: String
        public var state: State
    }

    /// Boats that fit with their names.
    public static let most = 4

    public var boats: [Boat]
    /// How many more there are.
    public var more: Int

    /// - Parameter finished: conversations that finished while the harbor showed.
    public init?(conversations: [ConversationSummary], needsYou: Set<String>, working: Set<String>,
                 finished: Set<String> = [], name: (String) -> String) {
        let all = conversations.compactMap { conversation -> Boat? in
            let id = conversation.id
            let state: Boat.State
            if needsYou.contains(id) {
                state = .needsYou
            } else if working.contains(id) {
                state = .working
            } else if finished.contains(id) {
                state = .done
            } else {
                return nil
            }
            return Boat(id: id, name: name(id), state: state)
        }
        guard !all.isEmpty else { return nil }
        // Stable: boats of one kind keep the list's order.
        let sorted = all.enumerated().sorted { a, b in
            (a.element.state.rawValue, a.offset) < (b.element.state.rawValue, b.offset)
        }.map(\.element)
        boats = Array(sorted.prefix(Self.most))
        more = sorted.count - boats.count
    }
}

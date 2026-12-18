import Foundation

/// The steps the agent is working through for your latest request, as your Mac sends them
/// (the `plan` event, and `plan` on a conversation's history). Kip shows them as a checklist
/// above the conversation, so the agent doesn't have to describe them in its replies.
public struct AgentPlan: Decodable, Hashable, Sendable {
    public struct Step: Decodable, Hashable, Identifiable, Sendable {
        public enum State: String, Decodable, Hashable, Sendable {
            case done
            /// The step the agent is on. Your Mac only says so while it's working.
            case active
            case pending

            public init(from decoder: Decoder) throws {
                let raw = try decoder.singleValueContainer().decode(String.self)
                self = State(rawValue: raw) ?? .pending
            }
        }

        public var id: String
        public var text: String
        public var state: State

        public init(id: String, text: String, state: State) {
            self.id = id
            self.text = text
            self.state = state
        }

        enum CodingKeys: String, CodingKey {
            case id, text, state
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(String.self, forKey: .id) ?? ""
            text = try c.decode(String.self, forKey: .text)
            state = try c.decodeIfPresent(State.self, forKey: .state) ?? .pending
        }
    }

    /// Your request, in your words.
    public var title: String
    public var steps: [Step]
    /// The run these steps belong to, when your Mac says.
    public var run: String?

    public init(title: String = "", steps: [Step], run: String? = nil) {
        self.title = title
        self.steps = steps
        self.run = run
    }

    enum CodingKeys: String, CodingKey {
        case title, steps, run
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        // A step that doesn't decode, or has no text, is skipped rather than failing the whole
        // list. A step someone added by hand may have no id: it gets one from its place.
        var seen: Set<String> = []
        steps = (try c.decodeIfPresent([Lenient<Step>].self, forKey: .steps) ?? [])
            .compactMap(\.value)
            .filter { !$0.text.isEmpty }
            .enumerated()
            .map { i, step in
                var step = step
                if step.id.isEmpty || seen.contains(step.id) { step.id = "step-\(i)" }
                seen.insert(step.id)
                return step
            }
        run = try c.decodeIfPresent(String.self, forKey: .run)
    }

    public var doneCount: Int { steps.filter { $0.state == .done }.count }

    public var isFinished: Bool { !steps.isEmpty && steps.allSatisfy { $0.state == .done } }

    /// Worth showing: a request the agent broke into two or more steps. One step is just the
    /// answer, which the conversation already shows.
    public var isWorthShowing: Bool { steps.count >= 2 }

    /// The step to show when the checklist is folded: the one in progress, or else the first
    /// one not done yet, or else the last one.
    public var current: Step? {
        steps.first { $0.state == .active } ?? steps.first { $0.state != .done } ?? steps.last
    }

    /// Whether Kip should show this checklist now. While the agent works, always (when there
    /// are steps to show). Once it stops, only if something is left undone: a finished task's
    /// steps are in the reply, so they're put away.
    public func isShown(whileWorking working: Bool) -> Bool {
        isWorthShowing && (working || !isFinished)
    }
}

/// Decodes a value, or nil when that one element doesn't decode.
private struct Lenient<T: Decodable>: Decodable {
    var value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

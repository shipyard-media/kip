import Foundation

/// The line at the end of a conversation while Kip works: what it's doing now, and which step
/// it's on when it knows how many there are (kip#174). Once Kip is done, the reply's buttons take
/// its place. While Kip waits for you, the card that asks says so and no line is drawn (kip#231).
public struct LiveLine: Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case working
        /// Something waits for your OK or your answer.
        case needsYou
    }

    /// The step Kip is on, from 1, and how many it knows it has.
    public struct Course: Hashable, Sendable {
        public var step: Int
        public var count: Int

        public init(step: Int, count: Int) {
            self.step = step
            self.count = count
        }
    }

    public enum Ask: Hashable, Sendable {
        case approval
        case question

        var words: String {
            switch self {
            case .approval: return String(localized: "Waiting for your OK")
            case .question: return String(localized: "Waiting for your answer")
            }
        }
    }

    public var state: State
    public var words: String
    /// What Kip said, as opposed to the name of a step. It can be longer.
    public var isKipsWords = false
    public var course: Course?

    public init(state: State, words: String, isKipsWords: Bool = false, course: Course? = nil) {
        self.state = state
        self.words = words
        self.isKipsWords = isKipsWords
        self.course = course
    }

    /// The line for a conversation, or nil while Kip rests.
    /// - Parameters:
    ///   - live: what Kip is doing, while it works.
    ///   - said: the same in Kip's own words, when it just said what it's about to do.
    ///   - plan: its checklist, when there's one to show.
    ///   - steps: what it did so far for this request.
    ///   - asks: whether something waits for you, and whether that's a question.
    public static func reading(live: String?, said: String? = nil, plan: AgentPlan?, steps: [WorkStep], asks: Ask?) -> LiveLine? {
        if let asks { return LiveLine(state: .needsYou, words: asks.words) }
        guard var live else { return nil }
        if let said { live = said }
        let words = live.hasSuffix("\u{2026}") ? live : live + "\u{2026}"
        return LiveLine(state: .working, words: words, isKipsWords: said != nil, course: plan.flatMap(course(of:)) ?? course(ofStagesIn: steps))
    }

    static func course(of plan: AgentPlan) -> Course? {
        guard plan.steps.count > 1 else { return nil }
        let at = plan.steps.firstIndex { $0.state == .active } ?? plan.steps.firstIndex { $0.state != .done } ?? plan.steps.count - 1
        return Course(step: at + 1, count: plan.steps.count)
    }

    /// A coding job goes through the same stages every time, so the ones ahead are known. What
    /// a check or a review finds can add some.
    static func course(ofStagesIn steps: [WorkStep]) -> Course? {
        let stages = steps.compactMap { step -> WorkStage? in
            guard case .stage(let stage) = step.role else { return nil }
            return stage
        }
        guard let last = stages.last else { return nil }
        let ahead: Int
        switch last {
        case .plan: ahead = 3
        case .code: ahead = 2
        case .verify: ahead = 1
        case .revise: ahead = 1
        case .review, .reReview: ahead = 0
        }
        // Between two stages it's still at the one that ended.
        return Course(step: stages.count, count: stages.count + ahead)
    }

    /// The whole of it in words, for VoiceOver.
    public var spoken: String {
        guard state == .working else { return words }
        guard let course else { return String(localized: "Kip is working: \(words)") }
        return String(localized: "Kip is working, step \(course.step) of \(course.count): \(words)")
    }
}

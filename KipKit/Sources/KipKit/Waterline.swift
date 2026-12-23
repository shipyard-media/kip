import Foundation

/// Where Kip's boat is on the water above the message field, and what it says there (kip#156).
/// The boat rests at the left, drifts from dot to dot while Kip works, and stops when it needs
/// you. This is the one place that says what Kip is doing right now.
public struct Waterline: Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case resting
        case working
        /// Something waits for your OK or your answer.
        case needsYou
        /// It couldn't finish. The note in the conversation says why.
        case stuck
    }

    /// The steps Kip knows it has: how many, and which it's on, from 1.
    public struct Course: Hashable, Sendable {
        public var step: Int
        public var count: Int
        /// Steps that are done.
        public var done: Int

        public init(step: Int, count: Int, done: Int) {
            self.step = step
            self.count = count
            self.done = done
        }

        /// More than this many show as one thin line that fills, since dots would run together.
        public static let mostDots = 8
        public var showsDots: Bool { count <= Self.mostDots }
        public var fraction: Double { count > 0 ? Double(done) / Double(count) : 0 }
    }

    public var state: State
    /// The one line beside the boat. Nil while it rests with nothing left to do.
    public var words: String?
    public var course: Course?
    /// Across the water, from 0 to 1.
    public var position: Double

    public init(state: State, words: String? = nil, course: Course? = nil, position: Double = Waterline.rest) {
        self.state = state
        self.words = words
        self.course = course
        self.position = position
    }

    public static let rest = 0.07
    /// Where the boat ends up when it's done, before it goes back to rest.
    public static let arrival = 0.92
    /// The first and the last dot.
    static let dots = 0.2 ... 0.8

    /// Where each dot is.
    public static func dot(_ i: Int, of count: Int) -> Double {
        guard count > 1 else { return dots.lowerBound }
        return dots.lowerBound + (dots.upperBound - dots.lowerBound) * Double(i) / Double(count - 1)
    }

    /// The water for a conversation.
    /// - Parameters:
    ///   - live: what Kip is doing, while it works.
    ///   - plan: its checklist, when there's one to show.
    ///   - steps: what it did so far for this request.
    ///   - asks: whether something waits for you, and whether that's a question.
    public static func reading(live: String?, plan: AgentPlan?, steps: [WorkStep], asks: Ask?, stuck: Bool) -> Waterline {
        guard live != nil || asks != nil else {
            if stuck { return Waterline(state: .stuck, position: 0.2) }
            // A checklist with something left on it stays within reach.
            let left = plan.map { String(localized: "\($0.doneCount) of \($0.steps.count) done") }
            return Waterline(state: .resting, words: left)
        }
        let course = plan.flatMap(Self.course(of:)) ?? Self.course(ofStagesIn: steps)
        let position: Double
        if let course {
            position = course.showsDots ? dot(course.step - 1, of: course.count)
                : dots.lowerBound + (dots.upperBound - dots.lowerBound) * course.fraction
        } else {
            // No steps to steer by: a little further with each thing it does, never quite there.
            position = min(dots.lowerBound + 0.06 * Double(steps.count), 0.65)
        }
        if let asks {
            return Waterline(state: .needsYou, words: asks.words, course: course, position: position)
        }
        return Waterline(state: .working, words: live, course: course, position: position)
    }

    public enum Ask: Hashable, Sendable {
        case approval
        case question

        var words: String {
            switch self {
            case .approval: return String(localized: "Needs your OK")
            case .question: return String(localized: "Has a question for you")
            }
        }
    }

    static func course(of plan: AgentPlan) -> Course? {
        guard plan.steps.count > 1 else { return nil }
        let at = plan.steps.firstIndex { $0.state == .active } ?? plan.steps.firstIndex { $0.state != .done } ?? plan.steps.count - 1
        return Course(step: at + 1, count: plan.steps.count, done: plan.doneCount)
    }

    /// A coding job goes through the same stages every time, so the ones ahead are known. What
    /// a check or a review finds can add some.
    static func course(ofStagesIn steps: [WorkStep]) -> Course? {
        let stages = steps.compactMap { step -> (WorkStage, Bool)? in
            guard case .stage(let stage) = step.role else { return nil }
            return (stage, step.finished)
        }
        guard let last = stages.last else { return nil }
        let ahead: Int
        switch last.0 {
        case .plan: ahead = 3
        case .code: ahead = 2
        case .verify: ahead = 1
        case .revise: ahead = 1
        case .review, .reReview: ahead = 0
        }
        let done = stages.filter { $0.1 }.count
        // Between two stages the boat waits at the one that ended.
        return Course(step: stages.count, count: stages.count + ahead, done: done)
    }

    /// The whole of it in words, for VoiceOver.
    public var spoken: String {
        switch state {
        case .resting: return words.map { String(localized: "Kip is resting. \($0).") } ?? String(localized: "Kip is resting")
        case .stuck: return String(localized: "Kip couldn\u{2019}t finish")
        case .needsYou: return String(localized: "Kip: \(words ?? "")")
        case .working:
            let words = words ?? ""
            guard let course else { return String(localized: "Kip is working: \(words)") }
            return String(localized: "Kip is working, step \(course.step) of \(course.count): \(words)")
        }
    }
}

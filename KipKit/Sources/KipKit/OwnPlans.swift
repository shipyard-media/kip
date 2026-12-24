import Foundation

/// A plan of the person using this device, and where it stands: `GET /v1/plans`. Never anyone
/// else's (kip#137).
public struct OwnPlan: Decodable, Identifiable, Hashable, Sendable {
    public enum State: String, Sendable {
        case ready
        /// It worked before, and the service ended the sign-in.
        case signInAgain = "sign_in_again"
        case signIn = "sign_in"
        /// The Mac is downloading what it signs in with.
        case adding
        case notAdded = "not_added"
        case unavailable
    }

    public var id: String
    public var name: String
    public var signedIn: Bool
    public var state: State

    enum CodingKeys: String, CodingKey {
        case id, name, state
        case signedIn = "signed_in"
    }

    public init(id: String, name: String, signedIn: Bool = false, state: State) {
        self.id = id
        self.name = name
        self.signedIn = signedIn
        self.state = state
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ModelPlan.plan(id)?.name ?? id
        signedIn = try c.decodeIfPresent(Bool.self, forKey: .signedIn) ?? false
        state = State(rawValue: try c.decodeIfPresent(String.self, forKey: .state) ?? "") ?? .unavailable
    }

    /// What people know it by, such as "Pro, Max or Ultra".
    public var summary: String { ModelPlan.plan(id)?.summary ?? "" }

    /// The plans to list, in the order Settings lists them. Google AI's sign-in doesn't work on
    /// the Mac yet (exeat#66), so it shows only for someone who has it.
    public static func listed(_ plans: [OwnPlan]) -> [OwnPlan] {
        ModelPlan.all.compactMap { known in
            guard let plan = plans.first(where: { $0.id == known.id }) else { return nil }
            return known.canBeOffered || plan.signedIn ? plan : nil
        }
    }

    /// Under Your Plans, for someone in the family.
    public static func note(_ plans: [OwnPlan]) -> String? {
        switch plans.filter({ $0.state == .ready }).count {
        case 0: nil
        case 1: String(localized: "Kip uses it when a job suits it.")
        default: String(localized: "Kip picks the plan that suits the job, and uses the other one when a plan reaches its limit.")
        }
    }
}

public struct OwnPlanList: Decodable, Sendable {
    public var plans: [OwnPlan]
    public init(plans: [OwnPlan]) { self.plans = plans }
}

/// Whether someone is signed in to a plan, and a sign-in under way: `/v1/plans/{id}/sign-in`.
/// The same for every plan. No field here holds a password or what the sign-in brings: that
/// stays on the Mac.
public struct PlanSignIn: Decodable, Equatable, Sendable {
    public struct Progress: Decodable, Equatable, Sendable {
        public enum State: String, Sendable { case starting, waiting, done, failed, cancelled }

        public var state: State
        /// The service's page. Only an `https` address of a service Kip knows is kept.
        public var url: URL?
        /// The code to enter on that page.
        public var showCode: String?
        /// That page gives a code to bring back.
        public var pasteCode: Bool
        /// Seconds until the service gives up on it.
        public var expiresIn: Int?
        public var error: String?

        enum CodingKeys: String, CodingKey {
            case state, url, error
            case showCode = "show_code"
            case pasteCode = "paste_code"
            case expiresIn = "expires_in"
        }

        public init(state: State, url: URL? = nil, showCode: String? = nil, pasteCode: Bool = false,
                    expiresIn: Int? = nil, error: String? = nil) {
            self.state = state
            self.url = url.flatMap(AccountSignIn.safePage)
            self.showCode = showCode.flatMap(AccountSignIn.safeCode)
            self.pasteCode = pasteCode
            self.expiresIn = expiresIn
            self.error = error
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                state: State(rawValue: try c.decodeIfPresent(String.self, forKey: .state) ?? "") ?? .failed,
                url: (try c.decodeIfPresent(String.self, forKey: .url)).flatMap(URL.init(string:)),
                showCode: try c.decodeIfPresent(String.self, forKey: .showCode),
                pasteCode: try c.decodeIfPresent(Bool.self, forKey: .pasteCode) ?? false,
                expiresIn: try c.decodeIfPresent(Int.self, forKey: .expiresIn),
                error: try c.decodeIfPresent(String.self, forKey: .error)
            )
        }
    }

    public var id: String
    public var signedIn: Bool
    public var progress: Progress?

    enum CodingKeys: String, CodingKey {
        case id
        case signedIn = "signed_in"
        case progress = "sign_in"
    }

    public init(id: String, signedIn: Bool = false, progress: Progress? = nil) {
        self.id = id
        self.signedIn = signedIn
        self.progress = progress
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        signedIn = try c.decodeIfPresent(Bool.self, forKey: .signedIn) ?? false
        progress = try c.decodeIfPresent(Progress.self, forKey: .progress)
    }
}

/// A plan reached its own limit during a reply: what answered instead, and when the plan is ready
/// again if the service said. The event `plans.at_limit`, and `plan_limits` in a conversation.
public struct PlanLimit: Decodable, Hashable, Sendable {
    public enum AnswersWith: String, Sendable {
        /// A key saved on the Mac, which its owner pays for.
        case key
        /// A model on the Mac itself.
        case mac
    }

    public var run: String
    public var plan: String
    public var until: Date?
    /// nil when another of the person's plans took over, or nothing could.
    public var answersWith: AnswersWith?
    /// The key's service, such as "OpenRouter".
    public var provider: String?
    /// The reply ended here.
    public var stopped: Bool

    enum CodingKeys: String, CodingKey {
        case run, plan, until, stopped
        case answersWith = "answers_with"
        case provider = "provider_name"
    }

    public init(run: String, plan: String, until: Date? = nil, answersWith: AnswersWith? = nil,
                provider: String? = nil, stopped: Bool = false) {
        self.run = run
        self.plan = plan
        self.until = until
        self.answersWith = answersWith
        self.provider = provider
        self.stopped = stopped
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        run = try c.decode(String.self, forKey: .run)
        plan = try c.decode(String.self, forKey: .plan)
        until = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .until))
        answersWith = (try c.decodeIfPresent(String.self, forKey: .answersWith)).flatMap(AnswersWith.init(rawValue:))
        provider = try c.decodeIfPresent(String.self, forKey: .provider)
        stopped = try c.decodeIfPresent(Bool.self, forKey: .stopped) ?? false
    }

    public var planName: String { ModelPlan.plan(plan)?.name ?? plan }

    /// Under the reply it happened in, once. nil when another plan of theirs took over: nothing
    /// changed for the person then.
    public func note(isOwner: Bool, now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let answersWith else { return nil }
        var words: [String] = []
        if let until {
            words.append(String(localized: "Your \(planName) plan is at its limit until \(Self.when(until, now: now, calendar: calendar))."))
        } else {
            words.append(String(localized: "Your \(planName) plan is at its limit for now."))
        }
        // A model on the Mac costs nothing, so there's nothing to say about it.
        if answersWith == .key {
            switch (isOwner, provider) {
            case (false, _):
                words.append(String(localized: "Until then, Kip uses the model your family shares."))
            case (true, let provider?):
                words.append(String(localized: "Until then, Kip uses your \(provider) key, which you pay for."))
            case (true, nil):
                words.append(String(localized: "Until then, Kip uses your API key, which you pay for."))
            }
        }
        return words.joined(separator: " ")
    }

    /// "5:00 PM" today, "Friday at 5:00 PM" this week, "Jan 2 at 5:00 PM" later.
    public static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        style.locale = calendar.locale ?? .current
        let time = date.formatted(style.hour().minute())
        if calendar.isDate(date, inSameDayAs: now) { return time }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let day = (1..<7).contains(days)
            ? date.formatted(style.weekday(.wide))
            : date.formatted(style.month(.abbreviated).day())
        return String(localized: "\(day) at \(time)")
    }
}

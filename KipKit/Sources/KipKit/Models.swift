import Foundation

/// `GET /v1/health`.
public struct AgentHealth: Decodable, Hashable, Sendable {
    public var name: String
    public var version: String?
    public var apiVersion: Int?
    public var capabilities: [String]

    enum CodingKeys: String, CodingKey {
        case name, version, capabilities
        case apiVersion = "api_version"
    }

    public init(name: String, version: String?, apiVersion: Int?, capabilities: [String]) {
        self.name = name
        self.version = version
        self.apiVersion = apiVersion
        self.capabilities = capabilities
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        apiVersion = try c.decodeIfPresent(Int.self, forKey: .apiVersion)
        capabilities = try c.decodeIfPresent([String].self, forKey: .capabilities) ?? []
    }

    /// "planloop 0.1.0"
    public var displayName: String {
        [name, version].compactMap { $0 }.joined(separator: " ")
    }

    public var supportsFastSubmit: Bool { capabilities.contains("fast_submit") }
    public var supportsMidRunSteer: Bool { capabilities.contains("mid_run_steer") }
    public var supportsCreateAndSend: Bool { capabilities.contains("create_and_send") }
}

/// How the daemon should handle a newly submitted message relative to an active run.
public enum SendMode: String, Encodable, Hashable, Sendable {
    case auto, steer, interrupt, queue
}

/// What the daemon did with a submitted message.
public enum SendDisposition: Hashable, Sendable, Decodable {
    case started
    case steered
    case interrupted
    case stopped
    case queued
    /// "Always allow", typed while a card was up: it counted as the answer, and started nothing.
    case allowed
    case unknown(String)

    public init(rawValue: String) {
        switch rawValue {
        case "started": self = .started
        case "steered": self = .steered
        case "interrupted": self = .interrupted
        case "stopped": self = .stopped
        case "queued": self = .queued
        case "allowed": self = .allowed
        default: self = .unknown(rawValue)
        }
    }

    /// The message went to a request that was running already, so no request is its own.
    var startsNothing: Bool { self == .steered || self == .stopped || self == .allowed }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self.init(rawValue: raw)
    }
}

/// Lifecycle state of a message steered into an active run.
public enum SteerState: Hashable, Sendable {
    case pending
    case applied(at: String?)
    case rejected(reason: String)

    /// Plain-English caption shown below a steered user bubble.
    public var caption: String {
        switch self {
        case .pending:
            return String(localized: "Steering\u{2026}")
        case .applied:
            return String(localized: "Added to current task")
        case .rejected(let reason):
            switch reason {
            case "run_ended":
                return String(localized: "Not added \u{2014} Kip had already finished")
            case "run_cancelled":
                return String(localized: "Not added \u{2014} stopped before it reached Kip")
            case "run_errored":
                return String(localized: "Not added \u{2014} the task ended with an error")
            default:
                return String(localized: "Not added to current task")
            }
        }
    }
}

/// One row of `GET /v1/conversations`. The title is the first thing you said, on one line.
public struct ConversationSummary: Decodable, Identifiable, Hashable, Sendable {
    public var id: String
    public var title: String?
    /// The title is a name you gave it, not the agent's suggestion or the first message.
    public var renamed: Bool
    public var runs: Int
    public var lastRun: String?
    /// How the last run went: "success", "error", "cancelled" or "running". nil from an older Mac.
    public var lastState: String?
    public var updated: Date?
    public var activeRun: String?
    /// How many user messages are waiting behind the active run.
    public var queuedCount: Int
    /// The model this conversation keeps. nil: it follows the app-wide default.
    public var alias: String?
    /// The symbol your Mac picked for what it's about (`ConversationPicture.tints`). nil: none fits,
    /// or an older Mac.
    public var symbol: String?

    enum CodingKeys: String, CodingKey {
        case id, title, renamed, runs, updated, alias, symbol
        case lastRun = "last_run"
        case lastState = "last_state"
        case activeRun = "active_run"
        case queuedCount = "queued_count"
    }

    public init(id: String, title: String?, renamed: Bool = false, runs: Int = 0, lastRun: String? = nil, lastState: String? = nil, updated: Date? = nil, activeRun: String? = nil, queuedCount: Int = 0, alias: String? = nil, symbol: String? = nil) {
        self.alias = alias
        self.symbol = symbol
        self.id = id
        self.title = title
        self.renamed = renamed
        self.runs = runs
        self.lastRun = lastRun
        self.lastState = lastState
        self.updated = updated
        self.activeRun = activeRun
        self.queuedCount = queuedCount
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        renamed = try c.decodeIfPresent(Bool.self, forKey: .renamed) ?? false
        runs = try c.decodeIfPresent(Int.self, forKey: .runs) ?? 0
        lastRun = try c.decodeIfPresent(String.self, forKey: .lastRun)
        lastState = try c.decodeIfPresent(String.self, forKey: .lastState)
        updated = Timestamp.date(try c.decodeIfPresent(String.self, forKey: .updated))
        activeRun = try c.decodeIfPresent(String.self, forKey: .activeRun)
        queuedCount = try c.decodeIfPresent(Int.self, forKey: .queuedCount) ?? 0
        alias = try c.decodeIfPresent(String.self, forKey: .alias)
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
    }
}

/// A message in a conversation, as Kip shows it.
public struct ChatMessage: Identifiable, Hashable, Sendable {
    public enum Role: String, Sendable, Decodable {
        case user, assistant
    }

    public enum Status: Hashable, Sendable {
        /// Saved in the agent's trace.
        case sent
        /// Yours, posted, not yet confirmed.
        case sending
        /// Yours, accepted and waiting behind the active run.
        case queued
        /// Yours, and the agent refused it.
        case failed(String)
        /// The agent's reply, still arriving.
        case streaming
    }

    /// Most rows are plain messages. The rest keep what waited for you in the conversation
    /// once it's answered: the agent's question, your answer, or what you decided.
    public enum Kind: Hashable, Sendable {
        case message
        /// A note the agent sent mid-run.
        case note
        /// The agent asked you this (the text). Shown as its message once you've answered.
        case question
        /// Your answer to a question (the text).
        case answer
        /// One line on what became of something that waited for you: "Allowed", "Not answered".
        case record(Record)
        /// A reminder or task the agent set, as it was set; the store says what became of it.
        case schedule(ScheduledItem)
        /// A reminder going off (the text). `late` when your Mac was asleep at the time.
        case reminder(late: Bool)
        /// Where a reply you stopped ended: one quiet "Stopped" line (kip#149).
        case stopped
    }

    public var id: String
    public var role: Role
    public var text: String
    public var run: String?
    public var date: Date?
    public var status: Status
    /// Photos, videos and files sent with it.
    public var attachments: [Attachment]
    public var kind: Kind
    /// The question or approval a question, answer or record is about; the reminder a
    /// schedule card or reminder is.
    public var about: String?
    /// Yours, but posted by a scheduled task (its id) rather than typed just now.
    public var scheduled: String?
    /// The model step this reply text came from; live only, nil from history.
    public var segment: Int?
    /// Yours, typed while Kip was already working on an earlier message, and not yet confirmed
    /// by your Mac. Live only; history doesn't carry it.
    public var sentWhileBusy = false
    /// Client-generated idempotency key used to reconcile receipts, SSE echoes, and history.
    public var clientMessageID: String?
    public var disposition: SendDisposition?
    public var steerID: String?
    public var targetRun: String?
    public var steerState: SteerState?
    /// Kip's line before long work, which only says what it's about to do (kip#215). It goes
    /// once the answer is there.
    public var isOpening = false
    /// How many steps Kip started after it said this, while the request is still going. Live
    /// only: a finished request tells its answer from the rest by what comes last.
    public var stepsAfter = 0

    public init(id: String, role: Role, text: String, run: String? = nil, date: Date? = nil, status: Status = .sent,
                attachments: [Attachment] = [], kind: Kind = .message, about: String? = nil, scheduled: String? = nil,
                segment: Int? = nil, clientMessageID: String? = nil, disposition: SendDisposition? = nil,
                steerID: String? = nil, targetRun: String? = nil, steerState: SteerState? = nil) {
        self.id = id
        self.role = role
        self.text = text
        self.run = run
        self.date = date
        self.status = status
        self.attachments = attachments
        self.kind = kind
        self.about = about
        self.scheduled = scheduled
        self.segment = segment
        self.clientMessageID = clientMessageID
        self.disposition = disposition
        self.steerID = steerID
        self.targetRun = targetRun
        self.steerState = steerState
    }

    /// A bubble, as opposed to a one-line record.
    public var isBubble: Bool {
        if case .record = kind { return false }
        return true
    }

    /// A reminder or task the agent set, shown as its card.
    public var isScheduleCard: Bool {
        if case .schedule = kind { return true }
        return false
    }

    /// A reminder going off.
    public var isReminder: Bool {
        if case .reminder = kind { return true }
        return false
    }
}

/// What became of something that waited for you, kept in the conversation as one line.
public struct Record: Hashable, Sendable {
    public enum Outcome: Hashable, Sendable {
        /// You allowed it.
        case allowed
        /// You didn't allow it.
        case denied
        /// You chose not to answer the question.
        case declined
        /// Nobody answered in time, or the agent stopped first, so it didn't go ahead.
        case unanswered
    }

    public var outcome: Outcome
    /// What it was, in plain words ("Reading a file"). Nil for a question: its text is above.
    public var title: String?
    /// What it was about, when there's one thing: "README.md".
    public var target: String?
    /// What it was, when Kip has better words for it than the title ("Added … to Reminders").
    public var deed: Deed?
    /// Once you allowed it: whether it was done. Nil until Kip knows.
    public var worked: Bool?

    public init(outcome: Outcome, title: String? = nil, target: String? = nil, deed: Deed? = nil, worked: Bool? = nil) {
        self.deed = deed
        self.worked = worked
        self.outcome = outcome
        self.title = title
        self.target = target
    }
}

/// `GET /v1/conversations/{id}/messages`.
public struct ConversationHistory: Decodable, Sendable {
    /// The steps for the latest request, from an agent that sends them.
    public var plan: AgentPlan? = nil
    public var id: String
    public var messages: [ChatMessage]
    /// Messages waiting behind the active run, oldest first.
    public var queued: [ChatMessage] = []
    public var activeRun: String?
    /// What the agent showed you, oldest first. Empty from an agent too old to show anything.
    public var previews: [AgentPreview]
    /// Carts the agent filled for you to check out, oldest first.
    public var carts: [AgentCart] = []
    /// What the agent did for each reply, oldest first. Empty from an agent that doesn't say.
    public var work: [WorkStep] = []
    /// How long each finished reply took. Empty from an agent that doesn't say.
    public var runTimes: [RunTime] = []
    /// What you ticked in the lists in the replies.
    public var ticks: [Tick] = []
    /// The better model Kip suggested under its last answer, while it waits for you.
    public var modelOffer: ModelOffer?
    /// Replies in which a plan reached its own limit.
    public var planLimits: [PlanLimit] = []
    /// You chose Allow All in This Chat for commands on your Mac.
    public var commandsAllowed = false

    /// A row of the history. Notes the agent sent mid-run, questions you answered and
    /// approvals you decided come with a `kind` (note, question, answer, approval), the `id` they're about, and for answers and
    /// approvals a `state`; approvals add the `tool` and `label` they were asked with. A
    /// reminder or task the agent set is `kind: "schedule"` with the item as it was set, a
    /// reminder going off is `kind: "reminder"`, and a request a scheduled task posted carries
    /// `scheduled`.
    struct Line: Decodable {
        var seq: Int
        var ts: String?
        var run: String?
        var role: ChatMessage.Role
        var content: String?
        var attachments: [Attachment]?
        var kind: String?
        var id: String?
        var state: String?
        var tool: String?
        var label: String?
        var schedule: Lenient<ScheduledItem>?
        var late: Bool?
        var scheduled: String?
        var client_message_id: Lenient<String>?
        var disposition: Lenient<SendDisposition>?
        var steered: Lenient<Bool>?
        var steer_id: Lenient<String>?
        var target_run: Lenient<String>?
        var opening: Lenient<Bool>?

        /// The row as Kip shows it, or nil for a kind this Kip doesn't know.
        func message(in conv: String) -> ChatMessage? {
            let kind: ChatMessage.Kind
            switch self.kind {
            case nil, "message":
                kind = .message
            case "note":
                kind = .note
            case "question":
                kind = .question
            case "answer":
                switch state {
                case nil, "answered": kind = .answer
                case "declined": kind = .record(Record(outcome: .declined))
                default: kind = .record(Record(outcome: .unanswered))
                }
            case "approval":
                let outcome: Record.Outcome
                switch state {
                case "approved": outcome = .allowed
                case "denied": outcome = .denied
                default: outcome = .unanswered
                }
                // A sandbox's approvals (ap_) carry the tool that was running when it asked;
                // their label alone says what it was.
                let sandbox = id?.hasPrefix("ap_") ?? false
                let plain = ToolLabel.approval(tool: sandbox ? nil : tool, label: ToolLabel.isPlaceholder(label) ? nil : label)
                kind = .record(Record(outcome: outcome, title: plain.title, target: plain.target,
                                      deed: sandbox ? nil : Deed(tool: tool, name: plain.target ?? Deed.name(in: label))))
            case "schedule":
                guard let item = schedule?.value else { return nil }
                kind = .schedule(item)
            case "reminder":
                kind = .reminder(late: late ?? false)
            case "stopped":
                kind = .stopped
            default:
                return nil
            }
            let resolvedDisposition = disposition?.value ?? (steered?.value == true ? .steered : nil)
            let resolvedSteerState: SteerState? = (resolvedDisposition == .steered || steered?.value == true)
                ? .applied(at: nil)
                : nil
            let clientMessageID = client_message_id?.value.flatMap { $0.isEmpty ? nil : $0 }
            let steerID = steer_id?.value.flatMap { $0.isEmpty ? nil : $0 }
            let targetRun = target_run?.value.flatMap { $0.isEmpty ? nil : $0 }
            var message = ChatMessage(
                id: "\(conv)#\(seq)",
                role: role,
                text: content ?? "",
                run: run,
                date: Timestamp.date(ts),
                attachments: attachments ?? [],
                kind: kind,
                about: id,
                scheduled: scheduled,
                clientMessageID: clientMessageID,
                disposition: resolvedDisposition,
                steerID: steerID,
                targetRun: targetRun,
                steerState: resolvedSteerState
            )
            message.isOpening = opening?.value ?? false
            return message
        }
    }

    struct QueuedLine: Decodable {
        var run: String
        var role: ChatMessage.Role?
        var content: String?
        var ts: String?
        var attachments: [Attachment]?
        var scheduled: String?
        var client_message_id: Lenient<String>?
        var disposition: Lenient<SendDisposition>?
        var steered: Lenient<Bool>?
        var steer_id: Lenient<String>?
        var target_run: Lenient<String>?

        func message(in conv: String) -> ChatMessage {
            let clientMessageID = client_message_id?.value.flatMap { $0.isEmpty ? nil : $0 }
            let steerID = steer_id?.value.flatMap { $0.isEmpty ? nil : $0 }
            let targetRun = target_run?.value.flatMap { $0.isEmpty ? nil : $0 }
            return ChatMessage(
                id: "\(conv)#queued-\(run)",
                role: role ?? .user,
                text: content ?? "",
                run: run,
                date: Timestamp.date(ts),
                status: .queued,
                attachments: attachments ?? [],
                scheduled: scheduled,
                clientMessageID: clientMessageID,
                disposition: disposition?.value ?? .queued,
                steerID: steerID,
                targetRun: targetRun
            )
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, messages, queued, previews, work, steps, runs, ticks, carts
        case activeRun = "active_run"
        case planLimits = "plan_limits"
        case plan
        case modelOffer = "model_offer"
        case commandsAllowed = "commands_allowed"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        commandsAllowed = (try? c.decodeIfPresent(Bool.self, forKey: .commandsAllowed)) ?? false
        let conv = id
        messages = try c.decode([Line].self, forKey: .messages).compactMap { $0.message(in: conv) }
        let queuedLines = (try? c.decodeIfPresent([Lenient<QueuedLine>].self, forKey: .queued))?.compactMap(\.value) ?? []
        queued = queuedLines.map { $0.message(in: conv) }
        activeRun = try c.decodeIfPresent(String.self, forKey: .activeRun)
        plan = try? c.decodeIfPresent(AgentPlan.self, forKey: .plan)
        // One card the app can't read shouldn't hide the conversation.
        previews = (try? c.decodeIfPresent([Lenient<AgentPreview>].self, forKey: .previews))?.compactMap(\.value) ?? []
        carts = (try? c.decodeIfPresent([Lenient<AgentCart>].self, forKey: .carts))?.compactMap(\.value) ?? []
        let lines = (try? c.decodeIfPresent([Lenient<WorkStep.Line>].self, forKey: .work))?.compactMap(\.value) ?? []
        // `steps` says the same and more. An agent that doesn't send it still sends `work`.
        let steps = (try? c.decodeIfPresent([Lenient<WorkStep.Row>].self, forKey: .steps))?.compactMap(\.value?.step) ?? []
        work = steps.isEmpty ? lines.enumerated().map { $0.element.step(at: $0.offset) } : steps
        runTimes = (try? c.decodeIfPresent([Lenient<RunTime>].self, forKey: .runs))?.compactMap(\.value) ?? []
        ticks = (try? c.decodeIfPresent([Lenient<Tick>].self, forKey: .ticks))?.compactMap(\.value) ?? []
        modelOffer = try? c.decodeIfPresent(ModelOffer.self, forKey: .modelOffer)
        planLimits = (try? c.decodeIfPresent([Lenient<PlanLimit>].self, forKey: .planLimits))?.compactMap(\.value) ?? []
    }
}

/// What `POST /v1/conversations/{id}/messages` returns: the run id and whether it is waiting
/// behind an active run.
public struct SendReceipt: Decodable, Hashable, Sendable {
    public var run: String
    public var queued: Bool
    public var position: Int?
    public var disposition: SendDisposition?
    public var targetRun: String?
    public var clientMessageID: String?
    public var steerID: String?

    enum CodingKeys: String, CodingKey {
        case run, queued, position, disposition
        case targetRun = "target_run"
        case clientMessageID = "client_message_id"
        case steerID = "steer_id"
    }

    public init(
        run: String,
        queued: Bool = false,
        position: Int? = nil,
        disposition: SendDisposition? = nil,
        targetRun: String? = nil,
        clientMessageID: String? = nil,
        steerID: String? = nil
    ) {
        self.run = run
        self.queued = queued
        self.position = position
        self.disposition = disposition
        self.targetRun = targetRun
        self.clientMessageID = clientMessageID
        self.steerID = steerID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        run = try c.decode(String.self, forKey: .run)
        queued = try c.decodeIfPresent(Bool.self, forKey: .queued) ?? false
        position = try c.decodeIfPresent(Int.self, forKey: .position)
        disposition = try? c.decodeIfPresent(SendDisposition.self, forKey: .disposition)
        targetRun = (try? c.decodeIfPresent(String.self, forKey: .targetRun)).flatMap { $0.isEmpty ? nil : $0 }
        clientMessageID = (try? c.decodeIfPresent(String.self, forKey: .clientMessageID)).flatMap { $0.isEmpty ? nil : $0 }
        steerID = (try? c.decodeIfPresent(String.self, forKey: .steerID)).flatMap { $0.isEmpty ? nil : $0 }
    }

    public var effectiveDisposition: SendDisposition {
        disposition ?? (queued ? .queued : .started)
    }
}

/// Nested initial message payload for one-shot `POST /v1/conversations`.
public struct CreateConversationMessage: Encodable, Hashable, Sendable {
    public var content: String
    public var clientMessageID: String?
    public var mode: SendMode?
    public var client: String
    public var timeZone: String

    enum CodingKeys: String, CodingKey {
        case content, mode, client
        case clientMessageID = "client_message_id"
        case timeZone = "time_zone"
    }

    public init(
        content: String,
        clientMessageID: String? = nil,
        mode: SendMode? = nil,
        client: String = "kip",
        timeZone: String = TimeZone.current.identifier
    ) {
        self.content = content
        self.clientMessageID = clientMessageID
        self.mode = mode
        self.client = client
        self.timeZone = timeZone
    }
}

/// Response from `POST /v1/conversations`, optionally carrying the initial run receipt.
public struct CreatedConversation: Decodable, Hashable, Sendable {
    public var id: String
    public var alias: String?
    public var run: String?
    public var queued: Bool?
    public var position: Int?
    public var disposition: SendDisposition?
    public var targetRun: String?
    public var clientMessageID: String?
    public var steerID: String?
    public var receipt: SendReceipt?

    enum CodingKeys: String, CodingKey {
        case id, alias, run, queued, position, disposition, receipt
        case targetRun = "target_run"
        case clientMessageID = "client_message_id"
        case steerID = "steer_id"
    }

    public init(
        id: String,
        alias: String? = nil,
        run: String? = nil,
        queued: Bool? = nil,
        position: Int? = nil,
        disposition: SendDisposition? = nil,
        targetRun: String? = nil,
        clientMessageID: String? = nil,
        steerID: String? = nil,
        receipt: SendReceipt? = nil
    ) {
        self.id = id
        self.alias = alias
        self.run = run
        self.queued = queued
        self.position = position
        self.disposition = disposition
        self.targetRun = targetRun
        self.clientMessageID = clientMessageID
        self.steerID = steerID
        self.receipt = receipt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        alias = try? c.decodeIfPresent(String.self, forKey: .alias)
        run = (try? c.decodeIfPresent(String.self, forKey: .run)).flatMap { $0.isEmpty ? nil : $0 }
        queued = try? c.decodeIfPresent(Bool.self, forKey: .queued)
        position = try? c.decodeIfPresent(Int.self, forKey: .position)
        disposition = try? c.decodeIfPresent(SendDisposition.self, forKey: .disposition)
        targetRun = (try? c.decodeIfPresent(String.self, forKey: .targetRun)).flatMap { $0.isEmpty ? nil : $0 }
        clientMessageID = (try? c.decodeIfPresent(String.self, forKey: .clientMessageID)).flatMap { $0.isEmpty ? nil : $0 }
        steerID = (try? c.decodeIfPresent(String.self, forKey: .steerID)).flatMap { $0.isEmpty ? nil : $0 }
        receipt = try? c.decodeIfPresent(SendReceipt.self, forKey: .receipt)
    }

    public var effectiveReceipt: SendReceipt? {
        if let receipt { return receipt }
        guard let run else { return nil }
        return SendReceipt(
            run: run,
            queued: queued ?? (disposition == .queued),
            position: position,
            disposition: disposition,
            targetRun: targetRun,
            clientMessageID: clientMessageID,
            steerID: steerID
        )
    }
}

/// A run record (`GET /v1/runs/{id}` and the `run` event).
public struct RunInfo: Decodable, Hashable, Sendable {
    public var id: String
    public var conv: String
    public var state: String
    public var alias: String?
    public var error: String?
    /// Structured error metadata when a run fails (for example `subscription_sign_in_required`).
    public var errorCode: String?
    public var errorAgent: String?
    /// The run stopped because today's usage limit was reached.
    public var limit: UsageLimitHit?
    /// The run ended before its work was done, and why. Its answer says what it found.
    public var earlyStop: EarlyStop?

    enum CodingKeys: String, CodingKey {
        case id, conv, state, alias, error, limit
        case earlyStop = "early_stop"
        case errorCode = "code"
        case errorAgent = "agent"
    }

    public init(id: String, conv: String, state: String, alias: String? = nil, error: String? = nil,
                errorCode: String? = nil, errorAgent: String? = nil, limit: UsageLimitHit? = nil, earlyStop: EarlyStop? = nil) {
        self.id = id
        self.conv = conv
        self.state = state
        self.alias = alias
        self.error = error
        self.errorCode = errorCode
        self.errorAgent = errorAgent
        self.limit = limit
        self.earlyStop = earlyStop
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        conv = try c.decode(String.self, forKey: .conv)
        state = try c.decode(String.self, forKey: .state)
        alias = try c.decodeIfPresent(String.self, forKey: .alias)
        error = try c.decodeIfPresent(String.self, forKey: .error)
        errorCode = (try? c.decodeIfPresent(Lenient<String>.self, forKey: .errorCode))?.value
        errorAgent = (try? c.decodeIfPresent(Lenient<String>.self, forKey: .errorAgent))?.value
        limit = try? c.decodeIfPresent(UsageLimitHit.self, forKey: .limit)
        earlyStop = try? c.decodeIfPresent(EarlyStop.self, forKey: .earlyStop)
    }

    public var isRunning: Bool { state == "running" }
    public var isQueued: Bool { state == "queued" }

    public var subscriptionSignInRequirement: SubscriptionSignInRequirement? {
        guard state == "error" else { return nil }
        return SubscriptionSignInRequirement.extract(code: errorCode, agent: errorAgent, error: error, run: id)
    }
    public var isCancelling: Bool { state == "cancelling" }
    public var isActive: Bool { isRunning || isCancelling }
    public var isTerminal: Bool { !isRunning && !isQueued && !isCancelling }
    /// Done as it should be: not stopped, not failed, not out of today's limit.
    public var endedWell: Bool { state == "success" || state == "done" }
}

/// Something waiting for you: a tool call planloop asks about, a question the agent put to
/// you, a sandbox request from exeat (forwarded by planloop), or a website the agent wants to
/// open that you haven't allowed yet.
public struct Approval: Identifiable, Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case tool, question, sandbox
        /// A website nobody has allowed or refused yet. You can allow it once, always, or not.
        case site
        /// Software the agent wants to install in its workspace. You can allow it once, always
        /// for that kind of software, or not.
        case install
    }

    public var id: String
    public var kind: Kind
    /// What it's about, in plain words: "Reading a file", the question, or "Connecting to a
    /// website". Never a tool's own name.
    public var title: String
    /// What the agent wants to do it to, when there's one thing: "README.md", "api.github.com".
    public var target: String?
    /// The tool name (`shell.exec`), when there is one.
    public var tool: String?
    /// The arguments or exeat's detail, ready to show.
    public var detail: String?
    public var conv: String?
    public var run: String?
    public var created: Date?
    public var state: String
    public var timeoutSecs: Int?
    /// For a `.site` ask, the website as people know it: "linkedin.com", not
    /// "www.linkedin.com:443".
    public var site: String?
    /// For a `.site` ask about files a page needs from other websites (kip#233): those websites.
    /// Empty when the ask is about opening `site`.
    public var pageSites: [String] = []
    /// It went away with the step or the request it belonged to, before its time was up. Nobody
    /// left it unanswered, so nothing is shown for it.
    public var ended = false
    /// When the agent wants to open a pull request on GitHub: what it would open.
    public var pullRequest: PullRequestProposal?
    /// For an `.install` ask: what kind of software, which packages and why.
    public var install: InstallAsk?
    /// A question's choices, shown as buttons (kip#154). Empty when it has none: then only the
    /// answer field.
    public var options: [String] = []
    /// What you're saying yes to, drawn as what it is, when Kip knows how (kip#158).
    public var thing: AskedThing?
    public var deed: Deed?
    /// A request held near its amount, asking whether to go on (kip#219).
    public var spend: SpendAsk?
    /// A command to run on your Mac (kip#226), with everything the card has to show.
    public var command: CommandAsk?

    public init(id: String, kind: Kind, title: String, target: String? = nil, tool: String? = nil, detail: String? = nil, conv: String? = nil, run: String? = nil, created: Date? = nil, state: String = "pending", timeoutSecs: Int? = nil, site: String? = nil, pullRequest: PullRequestProposal? = nil, install: InstallAsk? = nil, options: [String] = [], thing: AskedThing? = nil, deed: Deed? = nil, spend: SpendAsk? = nil, command: CommandAsk? = nil) {
        self.spend = spend
        self.command = command
        self.thing = thing
        self.deed = deed
        self.options = options
        self.id = id
        self.kind = kind
        self.title = title
        self.target = target
        self.tool = tool
        self.detail = detail
        self.conv = conv
        self.run = run
        self.created = created
        self.state = state
        self.timeoutSecs = timeoutSecs
        self.site = site
        self.pullRequest = pullRequest
        self.install = install
    }

    public var isPending: Bool { state == "pending" }

    /// Nobody answered in time, so it was not allowed.
    public var isExpired: Bool { state == "expired" }

    /// When planloop gives up waiting (it refuses then).
    public var expires: Date? {
        guard let created, let timeoutSecs else { return nil }
        return created.addingTimeInterval(TimeInterval(timeoutSecs))
    }
}

/// Software the agent asked to install in its workspace, as exeat describes it:
/// `{kind: "npm", what: "Node packages", packages: ["vite"], project?: ".", why: "…"}`.
public struct InstallAsk: Decodable, Hashable, Sendable {
    /// `npm`, `pip`, `cargo`, `go`, `apt`, `rust` or `golang`.
    public var kind: String
    /// The kind in plain words: "Node packages", "Rust".
    public var what: String
    public var packages: [String]
    /// The project folder whose own packages are installed, when that's what it is.
    public var project: String?
    /// Why, in the agent's words.
    public var why: String?
    /// It can be kept for every chat (exeat#85).
    public var every: Bool
    /// How many projects have needed the same thing so far, this one included.
    public var times: Int

    public init(kind: String, what: String, packages: [String] = [], project: String? = nil, why: String? = nil,
                every: Bool = false, times: Int = 0) {
        self.every = every
        self.times = times
        self.kind = kind
        self.what = what
        self.packages = packages
        self.project = project
        self.why = why
    }

    enum CodingKeys: String, CodingKey { case kind, what, packages, project, why, every, times }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        what = (try? c.decodeIfPresent(String.self, forKey: .what)) ?? ""
        packages = (try? c.decodeIfPresent([String].self, forKey: .packages)) ?? []
        project = try? c.decodeIfPresent(String.self, forKey: .project)
        why = try? c.decodeIfPresent(String.self, forKey: .why)
        every = (try? c.decodeIfPresent(Bool.self, forKey: .every)) ?? false
        times = (try? c.decodeIfPresent(Int.self, forKey: .times)) ?? 0
    }

    /// From the third time on: "This has happened 3 times. Include it from now on?"
    public var suggestion: String? {
        guard every, times >= 3 else { return nil }
        return String(localized: "This has happened \(times) times. Include it from now on?")
    }

    /// A toolchain (Rust, Go) rather than packages.
    var isToolchain: Bool { kind == "rust" || kind == "golang" }

    /// "Node packages", or "system packages" mid-sentence.
    var whatInSentence: String {
        let what = self.what.isEmpty ? String(localized: "software") : self.what
        return what.hasPrefix("System ") ? what.prefix(1).lowercased() + what.dropFirst() : what
    }

    /// The card's question: "Allow Kip to install vite and three?", "Allow Kip to install
    /// Rust?", "Allow Kip to install this project's Node packages?".
    public var question: String {
        if isToolchain {
            if let version = packages.first, !version.isEmpty {
                return String(localized: "Allow Kip to install \(whatInSentence) \(version)?")
            }
            return String(localized: "Allow Kip to install \(whatInSentence)?")
        }
        if packages.isEmpty {
            return String(localized: "Allow Kip to install this project\u{2019}s \(whatInSentence)?")
        }
        let shown = Array(packages.prefix(4))
        var names = ListFormatter.localizedString(byJoining: shown)
        if packages.count > shown.count {
            names = String(localized: "\(shown.joined(separator: ", ")) and \(packages.count - shown.count) more")
        }
        return String(localized: "Allow Kip to install \(names)?")
    }

    /// What Always Allow covers.
    public var alwaysNote: String {
        String(localized: "Always Allow lets Kip install \(whatInSentence) without asking again.")
    }

    /// Why, as a sentence: "To build the tugboat page."
    public var reason: String? {
        guard let why = why?.trimmingCharacters(in: .whitespacesAndNewlines), !why.isEmpty else { return nil }
        var text = why.prefix(1).uppercased() + why.dropFirst()
        if let last = text.last, !".!?".contains(last) { text += "." }
        return text
    }
}

/// A kind of software you always allow Kip to install: `{kind: "npm", what: "Node packages"}`. Or
/// one thing every chat has (exeat#85): `{id: "keep-…", name: "Rust", state: "ready"}`.
public struct AllowedSoftware: Decodable, Hashable, Sendable, Identifiable {
    public var kind: String
    public var what: String
    public var id: String { kind }
    /// For software in every chat: `ready`, `installing`, `failed` or `waiting`.
    public var state: String?

    /// It's in every chat's workspace, rather than a kind that's always allowed.
    public var isInEveryChat: Bool { state != nil }

    /// "Installing…", under its name. Nil once it's there.
    public var note: String? {
        switch state {
        case "installing": return String(localized: "Installing\u{2026}")
        case "waiting": return String(localized: "Comes with the next chat that needs software")
        case "failed": return String(localized: "Couldn\u{2019}t be installed. Kip tries again with the next chat.")
        default: return nil
        }
    }

    public init(kind: String, what: String, state: String? = nil) {
        self.kind = kind
        self.what = what
        self.state = state
    }

    enum CodingKeys: String, CodingKey { case kind, what }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(kind: try c.decode(String.self, forKey: .kind), what: try c.decode(String.self, forKey: .what))
    }

    /// A kind name fit to put in a path: lower-case letters, digits and `-`.
    static func isPlainKind(_ kind: String) -> Bool {
        !kind.isEmpty && kind.count <= 32 && kind.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-"
        }
    }
}

/// planloop's own record: `{id, kind: "tool"|"question", tool, label, args?, question?, conv,
/// run, created, state, timeout_secs}`.
struct PlanloopApproval: Decodable {
    var id: String
    var kind: String?
    var tool: String?
    var label: String?
    var question: String?
    var args: JSONValue?
    var conv: String?
    var run: String?
    var created: String?
    var state: String?
    var timeout_secs: Int?
    var options: Lenient<[String]>?
    var spend: Lenient<SpendAsk>?

    var approval: Approval {
        let isQuestion = kind == "question"
        var detail = args.map(\.summary)
        if detail == "" || detail == "null" { detail = nil }
        var plain = ToolLabel.approval(tool: tool, label: label)
        if !isQuestion, let ask = AppleConnectionAsk.make(tool: tool, args: args) {
            // A change to Contacts, Notes or Reminders: what it will do, from the exact request.
            plain = (ask.title, ask.target)
            detail = ask.details.isEmpty ? nil : ask.details.joined(separator: "\n")
        }
        let title = isQuestion ? (question ?? label ?? plain.title) : plain.title
        let thing = isQuestion ? nil : AskedThing.make(tool: tool, args: args)
        return Approval(
            id: id,
            kind: isQuestion ? .question : .tool,
            title: title,
            target: isQuestion ? nil : plain.target,
            tool: isQuestion ? nil : tool,
            detail: isQuestion ? nil : detail,
            conv: conv,
            run: run,
            created: Timestamp.date(created),
            state: state ?? "pending",
            timeoutSecs: timeout_secs,
            options: isQuestion
                ? (options?.value ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }.prefix(6).map { $0 }
                : [],
            thing: thing,
            deed: isQuestion ? nil : Deed(tool: tool, name: plain.target ?? thing?.title ?? Deed.name(in: label)),
            spend: isQuestion ? spend?.value : nil,
            command: isQuestion ? nil : CommandAsk(tool: tool, args: args)
        )
    }
}

/// exeat's record, as planloop forwards it: `{id, label, detail, state, created, host?,
/// site?, ...}`. `site` is set when the agent wants a website its rules don't list.
struct ExeatApproval: Decodable {
    var id: String
    var label: String?
    var detail: String?
    var state: String?
    var created: String?
    var host: String?
    var expires: String?
    var site: String?
    var sites: [String]? = nil
    var page: String? = nil
    var pull_request: PullRequestProposal?
    var install: InstallAsk?
    /// The conversation and request it's for, from an agent that knows (kip#239). Without them a
    /// card that was up before this device connected has no chat to stand in.
    var conv: String? = nil
    var run: String? = nil

    var approval: Approval {
        var approval = card
        approval.conv = conv
        approval.run = run
        return approval
    }

    private var card: Approval {
        let created = Timestamp.date(created)
        var timeout: Int?
        if let created, let end = Timestamp.date(expires) {
            timeout = max(0, Int(end.timeIntervalSince(created)))
        }
        if let install, !install.kind.isEmpty {
            // The card says what and why in plain words; the exact command is under Details.
            return Approval(
                id: id,
                kind: .install,
                title: install.question,
                target: install.reason,
                detail: detail,
                created: created,
                state: state ?? "pending",
                timeoutSecs: timeout,
                install: install
            )
        }
        if let site = Self.plainSite(site) {
            // The card asks the question itself; the connection's own detail (a CONNECT line,
            // a port) means nothing to people, so it isn't shown.
            return Approval(
                id: id,
                kind: .site,
                title: String(localized: "Allow Kip to open \(site)?"),
                created: created,
                state: state ?? "pending",
                timeoutSecs: timeout,
                site: site
            )
        }
        let pageSites = (sites ?? []).compactMap(Self.plainSite)
        if !pageSites.isEmpty, pageSites.count == sites?.count {
            // One question for everything a page needs from other websites. All of them are
            // named: a yes opens every one.
            let title = Self.plainSite(page).map { String(localized: "Let \($0) load files from other websites?") }
                ?? String(localized: "Let this page load files from other websites?")
            var ask = Approval(
                id: id,
                kind: .site,
                title: title,
                target: pageSites.formatted(.list(type: .and)),
                created: created,
                state: state ?? "pending",
                timeoutSecs: timeout
            )
            ask.pageSites = pageSites
            return ask
        }
        var plain = ToolLabel.approval(tool: nil, label: label ?? host.map { "connect \($0)" })
        if let pull_request {
            plain = (String(localized: "Opening a pull request"), pull_request.repo.isEmpty ? nil : pull_request.repo)
        }
        return Approval(
            id: id,
            kind: .sandbox,
            title: plain.title,
            target: plain.target,
            detail: detail,
            created: created,
            state: state ?? "pending",
            timeoutSecs: timeout,
            pullRequest: pull_request
        )
    }

    /// A site name fit to show: lower case, letters, digits, `-` and dots, with a dot in it.
    /// Anything else is treated as an ordinary sandbox ask.
    static func plainSite(_ site: String?) -> String? {
        guard let site = site?.trimmingCharacters(in: .whitespaces).lowercased(),
              !site.isEmpty, site.count <= 253, site.contains("."),
              !site.hasPrefix("."), !site.hasSuffix("."), !site.contains("..") else { return nil }
        let ok = site.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "."
        }
        return ok ? site : nil
    }
}

/// An approval on `/v1/events`. planloop sends its own approvals (`tc_` ids, with `kind`)
/// and forwards exeat's (`ap_` ids, with `detail` and `host`) as exeat wrote them; for those,
/// the event's own `conv` and `run` say which conversation is waiting.
struct EventApproval: Decodable {
    var id: String
    var kind: String?
    var tool: String?
    var label: String?
    var question: String?
    var args: JSONValue?
    var conv: String?
    var run: String?
    var created: String?
    var state: String?
    var timeout_secs: Int?
    var detail: String?
    var host: String?
    var expires: String?
    var site: String?
    var sites: [String]?
    var page: String?
    var ended: Lenient<Bool>?
    var pull_request: PullRequestProposal?
    var install: InstallAsk?
    var options: Lenient<[String]>?
    var spend: Lenient<SpendAsk>?

    var isExeat: Bool { id.hasPrefix("ap_") }

    func approval(conv eventConv: String?, run eventRun: String?) -> Approval {
        var a: Approval
        if isExeat {
            a = ExeatApproval(id: id, label: label, detail: detail, state: state, created: created, host: host, expires: expires, site: site, sites: sites, page: page, pull_request: pull_request, install: install).approval
        } else {
            a = PlanloopApproval(id: id, kind: kind, tool: tool, label: label, question: question, args: args, conv: conv, run: run, created: created, state: state, timeout_secs: timeout_secs, options: options, spend: spend).approval
        }
        if a.conv == nil { a.conv = eventConv }
        if a.run == nil { a.run = eventRun }
        a.ended = ended?.value == true
        return a
    }
}

/// `GET /v1/approvals`: `{approvals: [planloop's], exeat?: [exeat's], exeat_error?}`.
struct ApprovalList: Decodable {
    var approvals: [PlanloopApproval]
    var exeat: [ExeatApproval]?

    var all: [Approval] {
        approvals.map(\.approval) + (exeat ?? []).map(\.approval)
    }
}

import Foundation

/// What planloopd's `/v1/events` stream says, the parts Kip uses.
public enum AgentEvent: Sendable, Equatable {
    /// A run started, changed state or ended.
    case run(RunInfo)
    /// Part of an assistant reply segment (`delta`), or the finished text that closes one segment (`content`).
    /// `opening`: it only says what the agent is about to do, before long work.
    case message(conv: String, run: String, delta: String?, content: String?, segment: Int? = nil, opening: Bool = false)
    /// A user message written to the conversation trace when a run starts (including a queued run promoted to running).
    case userMessage(
        conv: String,
        run: String,
        content: String,
        attachments: [Attachment] = [],
        scheduled: String? = nil,
        clientMessageID: String? = nil,
        disposition: SendDisposition? = nil,
        steered: Bool = false,
        steerID: String? = nil,
        targetRun: String? = nil
    )
    /// A steer message was accepted into an active run.
    case steerAccepted(
        conv: String,
        run: String,
        targetRun: String,
        steerID: String,
        clientMessageID: String?,
        content: String
    )
    /// A steer message was applied to the active run's model loop.
    case steerApplied(
        conv: String,
        run: String,
        targetRun: String,
        steerID: String,
        clientMessageID: String?,
        at: String?,
        stage: String?
    )
    /// A steer message could not be applied to the active run (optionally promoted to a new run).
    case steerRejected(
        conv: String,
        run: String,
        targetRun: String,
        steerID: String,
        clientMessageID: String?,
        reason: String,
        promotedRun: String?
    )
    /// A tool started or finished. `tc` is the call's id, and `target` what it's about in a
    /// few words ("README.md"), from an agent that sends them. `agent` names the coding agent
    /// doing the work, the way people call it ("Grok Build"), when the tool hands a job to one.
    case tool(conv: String?, run: String?, tc: String? = nil, tool: String, target: String? = nil, state: String, ok: Bool?, summary: String?, agent: String? = nil)
    /// A step of what the agent is doing started or changed (the whole step).
    case step(conv: String, WorkStep)
    /// How long a reply took, once it's over.
    case runTime(conv: String, RunTime)
    /// Someone ticked a thing in a list in a reply, on any device.
    case tick(conv: String, Tick)
    /// Something waiting for you, or an update to it (approved, denied, expired).
    case approval(Approval)
    /// The agent sent you a picture, video or file, with a line about it.
    case file(conv: String, run: String?, tc: String?, text: String, attachments: [Attachment])
    /// The agent sent you a note mid-run.
    case notify(conv: String?, run: String?, message: String, opening: Bool = false)
    /// The steps the agent is working through changed.
    case plan(conv: String, run: String?, plan: AgentPlan)
    /// The agent put something it made in front of you: a page, a picture, a document.
    case preview(conv: String, AgentPreview)
    /// Kip filled a cart on a store's site for you to check out.
    case cart(conv: String, AgentCart)
    /// The stream dropped events; reload what is on screen.
    case lagged(Int)
    /// A conversation got a new name (yours, or the agent's suggestion), on this device or
    /// another one. `title` nil goes back to the first message.
    case conversationRenamed(conv: String, title: String?, renamed: Bool)
    /// The Mac picked a symbol for what the conversation is about. nil: nothing fits.
    case conversationSymbol(conv: String, symbol: String?)
    /// A conversation was deleted, here or on another device.
    case conversationDeleted(String)
    /// The list's order changed, top first.
    case conversationsReordered([String])
    /// Someone chose Not Now on a model Kip suggested, on any device.
    case modelDismissed(conv: String, id: String)
    /// The agent offers to move a conversation to another model; Kip shows Switch.
    case modelOffer(ModelOffer)
    /// Coding work started in a conversation and the Mac has no coding tool; Kip may offer one.
    case codingToolOffer(conv: String)
    /// A job in this reply would suit a plan, and this family member has none: the offer of one.
    case planOffer(conv: String, run: String)
    /// That offer was answered, on any device.
    case planOfferAnswered
    /// A plan's sign-in ended, and this reply came without the plan.
    case planSignInEnded(conv: String, run: String, plan: String)
    /// A plan reached its own limit in this reply.
    case planLimit(conv: String, PlanLimit)
    /// Kip offers to change some of its settings; Kip shows a card with Change.
    case settingsOffer(SettingsOffer)
    /// Change was tapped on a settings card, here or on another device: what changed, and why
    /// it stopped if it did.
    case settingsApplied(conv: String, id: String, result: SettingsOfferResult)
    /// Not Now was tapped on a settings card, here or on another device.
    case settingsDismissed(conv: String, id: String)
    /// A conversation's model changed, on this device or another. nil: it follows the default.
    case conversationModel(conv: String, alias: String?)
    /// Allow All in This Chat was chosen or taken back, on any device.
    case conversationCommands(conv: String, allowed: Bool)
    /// The app-wide default model changed, on this device or another.
    case defaultModel(String)
    case profile(UserProfile)
    /// Today's use or the daily limit changed, from any device.
    case usage(UsageSummary)
    /// A reminder or scheduled task was set, went off, finished or was cancelled (`change`:
    /// added, fired, skipped, done, cancelled), here or on another device. `run` is the run
    /// that set it, for `added`.
    case schedule(change: String, item: ScheduledItem, run: String?)
    /// A reminder went off: its words, in its conversation.
    case reminder(conv: String, run: String?, id: String, text: String, late: Bool)
    /// New media, files or links in a conversation, for the inspector (`assets.updated`).
    case assetsUpdated(conv: String, files: [ConversationAsset], links: [ConversationLink])
    /// Kip on the Mac checked its health again (`doctor`).
    case doctor(DoctorReport)
    /// Another device asked Kip on the Mac to run a fix from its Doctor (`doctor.fix`).
    case doctorFix(id: String, fix: String)
    /// Someone has the conversation on screen, on any device (`seen`).
    case seen(conv: String)

    struct Raw: Decodable {
        var type: String
        var conv: String?
        var run: AnyRun?
        // Lenient: in the events about someone's plans it's the plan's id.
        var plan: Lenient<AgentPlan>?
        var role: String?
        var delta: String?
        var content: String?
        var opening: Lenient<Bool>?
        var tool: String?
        var state: String?
        var ok: Bool?
        var summary: String?
        var agent_name: String?
        var target: String?
        var approval: EventApproval?
        var message: String?
        var missed: Int?
        var tc: String?
        var attachments: [Attachment]?
        var preview: Lenient<AgentPreview>?
        var change: String?
        var title: String?
        var renamed: Bool?
        var symbol: String?
        var order: [String]?
        var alias: String?
        var name: String?
        var suggested: Lenient<Bool>?
        var `default`: String?
        var profile: Lenient<UserProfile>?
        var usage: Lenient<UsageSummary>?
        // `settings.offer` and `settings.applied`.
        var changes: Lenient<[Lenient<SettingsChange>]>?
        var error: Lenient<String>?
        // Lenient, so another event's fields of the same name never stop it decoding.
        var item: Lenient<ScheduledItem>?
        var id: Lenient<String>?
        var text: Lenient<String>?
        var late: Lenient<Bool>?
        var segment: Lenient<Int>?
        var scheduled: Lenient<String>?
        var code: Lenient<String>?
        var agent: Lenient<String>?
        var client_message_id: Lenient<String>?
        var disposition: Lenient<SendDisposition>?
        var allowed: Lenient<Bool>?
        var steered: Lenient<Bool>?
        var steer_id: Lenient<String>?
        var target_run: Lenient<String>?
        var at: Lenient<String>?
        var stage: Lenient<String>?
        var reason: Lenient<String>?
        var promoted_run: Lenient<String>?
        // `assets.updated`; Lenient, so one item a newer Mac writes differently is left out.
        var conversation_id: Lenient<String>?
        var added_media_and_files: Lenient<[Lenient<ConversationAsset>]>?
        var added_links: Lenient<[Lenient<ConversationLink>]>?
        var doctor: Lenient<DoctorReport>?
        var fix: Lenient<String>?
    }

    /// `run` is a run id string on most events and the whole run record on `run` events.
    enum AnyRun: Decodable {
        case id(String)
        case record(RunInfo)

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) {
                self = .id(s)
            } else {
                self = .record(try c.decode(RunInfo.self))
            }
        }

        var id: String? {
            switch self {
            case .id(let s): return s
            case .record(let r): return r.id
            }
        }
    }

    /// Decodes one event's JSON. Unknown event types come back nil, so a newer planloop
    /// doesn't break an older Kip.
    public static func decode(_ data: String) -> AgentEvent? {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: Data(data.utf8)) else { return nil }
        switch raw.type {
        case "run":
            guard case .record(var r)? = raw.run else { return nil }
            if r.errorCode == nil { r.errorCode = raw.code?.value }
            if r.errorAgent == nil { r.errorAgent = raw.agent?.value }
            return .run(r)
        case "message":
            guard let conv = raw.conv, let run = raw.run?.id else { return nil }
            switch raw.role ?? "assistant" {
            case "assistant":
                return .message(conv: conv, run: run, delta: raw.delta, content: raw.content, segment: raw.segment?.value,
                                opening: raw.opening?.value ?? false)
            case "user":
                let clientMessageID = raw.client_message_id?.value.flatMap { $0.isEmpty ? nil : $0 }
                let steerID = raw.steer_id?.value.flatMap { $0.isEmpty ? nil : $0 }
                let targetRun = raw.target_run?.value.flatMap { $0.isEmpty ? nil : $0 }
                return .userMessage(
                    conv: conv,
                    run: run,
                    content: raw.content ?? "",
                    attachments: raw.attachments ?? [],
                    scheduled: raw.scheduled?.value,
                    clientMessageID: clientMessageID,
                    disposition: raw.disposition?.value,
                    steered: raw.steered?.value ?? false,
                    steerID: steerID,
                    targetRun: targetRun
                )
            default:
                return nil
            }
        case "steer.accepted":
            let rawRun = raw.run?.id.flatMap { $0.isEmpty ? nil : $0 }
            let rawTarget = raw.target_run?.value.flatMap { $0.isEmpty ? nil : $0 }
            guard let conv = raw.conv, !conv.isEmpty,
                  let steerID = raw.steer_id?.value, !steerID.isEmpty,
                  let fallback = rawRun ?? rawTarget else { return nil }
            let clientMessageID = raw.client_message_id?.value.flatMap { $0.isEmpty ? nil : $0 }
            return .steerAccepted(
                conv: conv,
                run: rawRun ?? fallback,
                targetRun: rawTarget ?? fallback,
                steerID: steerID,
                clientMessageID: clientMessageID,
                content: raw.content ?? ""
            )
        case "steer.applied":
            let rawRun = raw.run?.id.flatMap { $0.isEmpty ? nil : $0 }
            let rawTarget = raw.target_run?.value.flatMap { $0.isEmpty ? nil : $0 }
            guard let conv = raw.conv, !conv.isEmpty,
                  let steerID = raw.steer_id?.value, !steerID.isEmpty,
                  let fallback = rawRun ?? rawTarget else { return nil }
            let clientMessageID = raw.client_message_id?.value.flatMap { $0.isEmpty ? nil : $0 }
            return .steerApplied(
                conv: conv,
                run: rawRun ?? fallback,
                targetRun: rawTarget ?? fallback,
                steerID: steerID,
                clientMessageID: clientMessageID,
                at: raw.at?.value,
                stage: raw.stage?.value
            )
        case "steer.rejected":
            let rawRun = raw.run?.id.flatMap { $0.isEmpty ? nil : $0 }
            let rawTarget = raw.target_run?.value.flatMap { $0.isEmpty ? nil : $0 }
            guard let conv = raw.conv, !conv.isEmpty,
                  let steerID = raw.steer_id?.value, !steerID.isEmpty,
                  let fallback = rawRun ?? rawTarget else { return nil }
            let clientMessageID = raw.client_message_id?.value.flatMap { $0.isEmpty ? nil : $0 }
            let promotedRun = raw.promoted_run?.value.flatMap { $0.isEmpty ? nil : $0 }
            return .steerRejected(
                conv: conv,
                run: rawRun ?? fallback,
                targetRun: rawTarget ?? fallback,
                steerID: steerID,
                clientMessageID: clientMessageID,
                reason: raw.reason?.value ?? "unknown",
                promotedRun: promotedRun
            )
        case "tool":
            guard let tool = raw.tool else { return nil }
            let agent = raw.agent_name?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .tool(conv: raw.conv, run: raw.run?.id, tc: raw.tc, tool: tool, target: raw.target,
                         state: raw.state ?? "", ok: raw.ok, summary: raw.summary,
                         agent: agent?.isEmpty == false ? agent : nil)
        case "step":
            guard let conv = raw.conv,
                  let step = (try? JSONDecoder().decode(WorkStep.Row.self, from: Data(data.utf8)))?.step else { return nil }
            return .step(conv: conv, step)
        case "run.time":
            guard let conv = raw.conv,
                  let time = try? JSONDecoder().decode(RunTime.self, from: Data(data.utf8)) else { return nil }
            return .runTime(conv: conv, time)
        case "tick":
            guard let conv = raw.conv,
                  let tick = try? JSONDecoder().decode(Tick.self, from: Data(data.utf8)) else { return nil }
            return .tick(conv: conv, tick)
        case "approval":
            guard let a = raw.approval else { return nil }
            return .approval(a.approval(conv: raw.conv, run: raw.run?.id))
        case "file":
            guard let conv = raw.conv, let attachments = raw.attachments, !attachments.isEmpty else { return nil }
            return .file(conv: conv, run: raw.run?.id, tc: raw.tc, text: raw.content ?? "", attachments: attachments)
        case "notify":
            guard let m = raw.message else { return nil }
            return .notify(conv: raw.conv, run: raw.run?.id, message: m, opening: raw.opening?.value ?? false)
        case "preview":
            guard let conv = raw.conv, var p = raw.preview?.value else { return nil }
            if p.run == nil { p.run = raw.run?.id }
            return .preview(conv: conv, p)
        case "cart":
            guard let found = AgentCart.event(data) else { return nil }
            return .cart(conv: found.conv, found.cart)
        case "lagged":
            return .lagged(raw.missed ?? 0)
        case "plan":
            guard let conv = raw.conv, let plan = raw.plan?.value else { return nil }
            return .plan(conv: conv, run: raw.run?.id, plan: plan)
        case "conversation":
            guard let conv = raw.conv else { return nil }
            switch raw.change {
            case "renamed", "titled":
                return .conversationRenamed(conv: conv, title: raw.title, renamed: raw.renamed ?? false)
            case "symbol":
                return .conversationSymbol(conv: conv, symbol: raw.symbol)
            case "deleted":
                return .conversationDeleted(conv)
            default:
                return nil
            }
        case "conversations":
            guard raw.change == "reordered", let order = raw.order else { return nil }
            return .conversationsReordered(order)
        case "model.dismissed":
            guard let conv = raw.conv, let tc = raw.tc else { return nil }
            return .modelDismissed(conv: conv, id: tc)
        case "model.offer" where raw.suggested?.value == true:
            // One nobody asked for also says why.
            guard let offer = try? JSONDecoder().decode(ModelOffer.self, from: Data(data.utf8)) else { return nil }
            return .modelOffer(offer)
        case "model.offer":
            guard let conv = raw.conv, let alias = raw.alias else { return nil }
            return .modelOffer(ModelOffer(conv: conv, run: raw.run?.id, id: raw.tc ?? "\(conv)-\(alias)",
                                          alias: alias, name: raw.name ?? alias))
        case "coding_agents.offer":
            return raw.conv.map { .codingToolOffer(conv: $0) }
        case "plans.offer":
            guard let conv = raw.conv, let run = raw.run?.id else { return nil }
            return .planOffer(conv: conv, run: run)
        case "plans.offer_answered":
            return .planOfferAnswered
        case "plans.sign_in_ended", "plans.at_limit":
            // `plan` is a plan's name here, not the steps of a job.
            guard let conv = raw.conv, let run = raw.run?.id,
                  let limit = try? JSONDecoder().decode(PlanLimit.self, from: Data(data.utf8)) else { return nil }
            return raw.type == "plans.at_limit"
                ? .planLimit(conv: conv, limit)
                : .planSignInEnded(conv: conv, run: run, plan: limit.plan)
        case "settings.offer":
            guard let conv = raw.conv, let tc = raw.tc else { return nil }
            let changes = raw.changes?.value?.compactMap(\.value) ?? []
            guard !changes.isEmpty else { return nil }
            return .settingsOffer(SettingsOffer(conv: conv, run: raw.run?.id, id: tc, changes: changes))
        case "settings.applied":
            guard let conv = raw.conv, let tc = raw.tc else { return nil }
            let changes = raw.changes?.value?.compactMap(\.value) ?? []
            return .settingsApplied(conv: conv, id: tc, result: SettingsOfferResult(
                ok: raw.ok ?? false, changes: changes, error: raw.error?.value))
        case "settings.dismissed":
            guard let conv = raw.conv, let tc = raw.tc else { return nil }
            return .settingsDismissed(conv: conv, id: tc)
        case "conversation.model":
            guard let conv = raw.conv else { return nil }
            return .conversationModel(conv: conv, alias: raw.alias)
        case "conversation.commands":
            guard let conv = raw.conv, let allowed = raw.allowed?.value else { return nil }
            return .conversationCommands(conv: conv, allowed: allowed)
        case "models.default":
            guard let d = raw.default else { return nil }
            return .defaultModel(d)
        case "profile":
            guard let profile = raw.profile?.value,
                  !profile.userID.isEmpty || profile.displayName != nil || profile.switchable else { return nil }
            return .profile(profile)
        case "usage":
            guard let u = raw.usage?.value else { return nil }
            return .usage(u)
        case "schedule":
            guard let item = raw.item?.value, let change = raw.change else { return nil }
            let run = raw.run?.id
            return .schedule(change: change, item: item, run: run?.isEmpty == false ? run : nil)
        case "reminder":
            guard let conv = raw.conv, let id = raw.id?.value, let text = raw.text?.value else { return nil }
            let run = raw.run?.id
            return .reminder(conv: conv, run: run?.isEmpty == false ? run : nil, id: id, text: text, late: raw.late?.value ?? false)
        case "assets.updated":
            guard let conv = raw.conversation_id?.value ?? raw.conv, !conv.isEmpty else { return nil }
            return .assetsUpdated(conv: conv,
                                  files: raw.added_media_and_files?.value?.compactMap(\.value) ?? [],
                                  links: raw.added_links?.value?.compactMap(\.value) ?? [])
        case "doctor":
            guard let report = raw.doctor?.value else { return nil }
            return .doctor(report)
        case "doctor.fix":
            guard let id = raw.id?.value, let fix = raw.fix?.value, !id.isEmpty, !fix.isEmpty else { return nil }
            return .doctorFix(id: id, fix: fix)
        case "seen":
            guard let conv = raw.conv, !conv.isEmpty else { return nil }
            return .seen(conv: conv)
        default:
            return nil
        }
    }
}

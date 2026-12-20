import Foundation

/// A pretend agent with a few conversations, for SwiftUI previews and the screenshots CI takes
/// (`KIP_DEMO=1`). It answers every message with the same short reply.
public struct DemoAgent: AgentService {
    public static let address = AgentAddress(url: URL(string: "http://studio.tailnet.ts.net:7878")!, token: "demo")

    /// `KIP_DEMO_SCREEN` values that start with nothing paired: `pairing` opens Settings on
    /// "Pair with Your Mac", and `unpaired` shows the window a new device opens on.
    public static let unpairedScreens: Set<String> = ["pairing", "unpaired"]

    private actor ProfileState {
        var value = UserProfile(userID: "usr_owner", displayName: "Sam Rivera", deviceName: "Studio Mac")

        func rename(_ name: String?) -> UserProfile {
            value.displayName = name
            return value
        }
    }

    private let profileState = ProfileState()

    /// `KIP_DEMO_SCREEN=queued`: the weather conversation while Kip is still working, with a
    /// follow-up you sent meanwhile waiting as Queued.
    static var showsQueuedFollowUp: Bool {
        let environment = ProcessInfo.processInfo.environment
        return DemoScreen(environment: environment) == .queued
    }

    /// KIP_DEMO_SCREEN=skills: the weather conversation as it looks when you ask Kip to save a
    /// skill: it looked up your skills and asks your OK to save one (UI tests and screenshots).
    static var showsSkillSave: Bool {
        let environment = ProcessInfo.processInfo.environment
        return DemoScreen(environment: environment) == .skills
    }

    public init() {}

    public func profile() async throws -> UserProfile? { await profileState.value }

    public func setProfile(displayName: String?) async throws -> UserProfile {
        await profileState.rename(displayName)
    }

    private static func ago(_ minutes: Double) -> Date {
        Date().addingTimeInterval(-minutes * 60)
    }

    private static let weather = "conv_demo_weather"
    private static let trip = "conv_demo_camping"
    private static let brew = "conv_demo_brew"
    private static let dentist = "conv_demo_dentist"

    public func health() async throws -> AgentHealth {
        AgentHealth(name: "planloop", version: "0.1.0", apiVersion: 1, capabilities: ["history", "attachments", "model_choice", "usage_limit", "schedule"])
    }

    public func usage() async throws -> UsageSummary {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let midnightUTC = utc.nextDate(after: Date(), matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime)
        return UsageSummary(used: 1_240_000, limit: 2_000_000, dailyLimit: 2_000_000, standardLimit: 400_000,
                            resetsAt: midnightUTC, costUSD: 0.19, usdPerMillionTokens: 0.16,
                            models: [UsageModel(model: "claude-haiku-4-5", name: "Claude Haiku 4.5", tokens: 1_240_000, costUSD: 0.19)])
    }

    public func setDailyLimit(_ tokens: Int?) async throws -> UsageSummary {
        var u = try await usage()
        u.dailyLimit = tokens ?? u.standardLimit
        u.limit = u.dailyLimit
        return u
    }

    public func raiseDailyLimit(by tokens: Int) async throws -> UsageSummary {
        var u = try await usage()
        u.raisedToday = tokens
        u.limit = (u.dailyLimit ?? 0) + tokens
        return u
    }

    public func models() async throws -> ModelList {
        ModelList(
            models: [
                AgentModel(
                    alias: "agent/claude",
                    modelID: "claude",
                    name: "Claude",
                    provider: "Claude Subscription",
                    available: true,
                    kind: .subscription,
                    source: .subscription,
                    via: "exeat-agent",
                    agent: "claude",
                    auth: "subscription"
                ),
                AgentModel(
                    alias: "agent/codex",
                    modelID: "codex",
                    name: "Codex",
                    provider: "Codex Subscription",
                    available: false,
                    why: "Sign in on your Mac to use Codex.",
                    kind: .subscription,
                    source: .subscription,
                    via: "exeat-agent",
                    agent: "codex",
                    auth: "subscription"
                ),
                AgentModel(
                    alias: "haiku",
                    modelID: "claude-haiku-4-5",
                    name: "Claude Haiku 4.5",
                    provider: "Anthropic",
                    available: true,
                    kind: .api,
                    source: .config,
                    via: "exeat",
                    providerSlug: "anthropic"
                ),
                AgentModel(
                    alias: "opus",
                    modelID: "claude-opus-4-5",
                    name: "Claude Opus 4.5",
                    provider: "Anthropic",
                    available: true,
                    kind: .api,
                    source: .config,
                    via: "exeat",
                    providerSlug: "anthropic"
                ),
                AgentModel(
                    alias: "xai/grok-4",
                    modelID: "grok-4",
                    name: "Grok 4",
                    provider: "xAI",
                    available: true,
                    kind: .api,
                    source: .discovered,
                    via: "exeat",
                    providerSlug: "xai"
                ),
                AgentModel(
                    alias: "local",
                    modelID: "qwen3:14b",
                    name: "qwen3:14b",
                    provider: "On this Mac",
                    available: false,
                    why: "Start your local model server on your Mac to use this model.",
                    kind: .local,
                    source: .config,
                    baseURL: "http://127.0.0.1:11434/v1"
                ),
            ],
            defaultAlias: "haiku",
            configDefaultAlias: "haiku",
            egress: ModelEgress(
                providers: ["anthropic", "xai"],
                models: ["xai": ["grok-4"]]
            ),
            subscriptionAgents: [
                SubscriptionAgentSummary(
                    id: "claude",
                    name: "Claude",
                    providerName: "Claude Subscription",
                    available: true,
                    auth: "subscription",
                    alias: "agent/claude"
                ),
                SubscriptionAgentSummary(
                    id: "codex",
                    name: "Codex",
                    providerName: "Codex Subscription",
                    available: false,
                    auth: "none",
                    alias: "agent/codex",
                    why: "Sign in on your Mac to use Codex."
                ),
            ]
        )
    }

    public func setDefaultModel(_ alias: String?) async throws {}

    public func setModel(_ alias: String?, for conv: String) async throws {}

    public func conversations() async throws -> [ConversationSummary] {
        [
            ConversationSummary(id: Self.weather, title: "Will it rain on Saturday?", runs: 2, updated: Self.ago(4)),
            ConversationSummary(id: Self.brew, title: "Update everything on the Studio", runs: 1, updated: Self.ago(38), alias: "opus"),
            ConversationSummary(id: Self.dentist, title: "Find a time for the dentist next week", runs: 1, updated: Self.ago(60 * 5)),
            ConversationSummary(id: Self.trip, title: "Pack list for the camping trip", runs: 3, updated: Self.ago(60 * 26)),
        ]
    }

    public func createConversation() async throws -> String {
        await Self.delaySendIfAsked()
        return "conv_demo_\(UUID().uuidString.prefix(8).lowercased())"
    }

    public func history(_ conv: String) async throws -> ConversationHistory {
        let lines: [(ChatMessage.Role, String, String, Double)]
        switch conv {
        case Self.weather:
            lines = [
                (.user, "run_demo_0", "Will it rain on Saturday?", 9),
                (.assistant, "run_demo_0", "Let me check Saturday's forecast for you.", 8.7),
                (.assistant, "run_demo_0", "Saturday looks dry: **64° and sunny**, with a breeze picking up after 2 PM. Sunday has a 40% chance of showers in the afternoon.", 8.5),
                (.user, "run_demo_1", "Great. Remind me Friday to book the tennis court?", 5),
                (.assistant, "run_demo_1", "Done. I'll remind you Friday at 9 AM, with the club's booking page.", 4),
            ]
        case Self.brew:
            lines = [
                (.user, "run_demo_0", "Update everything on the Studio", 40),
                (.assistant, "run_demo_0", "I can run `brew upgrade` for you. It touches 14 packages, so I've asked before running it.", 38),
            ]
        case Self.dentist:
            lines = [
                (.user, "run_demo_0", "Find a time for the dentist next week", 60 * 5 + 2),
                (.assistant, "run_demo_0", "You're free Tuesday after 2 and Thursday morning. Which calendar should the appointment go on?", 60 * 5),
            ]
        default:
            lines = [
                (.user, "run_demo_0", "Pack list for the camping trip", 60 * 26 + 10),
                (.assistant, "run_demo_0", "Here's a start: tent, sleeping bags, headlamps, a water filter, the camp stove, and layers for the cold nights.", 60 * 26),
            ]
        }
        var messages = lines.enumerated().map { i, line in
            ChatMessage(id: "\(conv)#\(i)", role: line.0, text: line.2, run: line.1, date: Self.ago(line.3))
        }
        if conv == Self.weather {
            // Reminders and scheduled tasks, as planloop keeps them in a conversation: the card
            // where it was set, a reminder going off, and a request a scheduled task posted.
            let tennis = Self.demoSchedule[0]
            let forecast = Self.demoSchedule[2]
            messages += [
                ChatMessage(id: "\(conv)#card", role: .assistant, text: tennis.text, run: "run_demo_1",
                            date: Self.ago(4), kind: .schedule(tennis), about: tennis.id),
                ChatMessage(id: "\(conv)#stretch", role: .assistant, text: "Stand up and stretch.", run: "run_demo_4",
                            date: Self.ago(2), kind: .reminder(late: false), about: "sch_demo_stretch"),
                ChatMessage(id: "\(conv)#forecast", role: .user, text: forecast.text, run: "run_demo_5",
                            date: Self.ago(1), scheduled: forecast.id),
            ]
        }
        if conv == Self.trip {
            // A question you answered and something you allowed stay in the conversation.
            let run = "run_demo_9"
            messages += [
                ChatMessage(id: "\(conv)#q", role: .assistant, text: "How many nights are you staying?", run: run,
                            date: Self.ago(60 * 26 - 1), kind: .question, about: "tc_demo_nights"),
                ChatMessage(id: "\(conv)#a", role: .user, text: "Two nights", run: run,
                            date: Self.ago(60 * 26 - 2), kind: .answer, about: "tc_demo_nights"),
                ChatMessage(id: "\(conv)#r", role: .user, text: "", run: run, date: Self.ago(60 * 26 - 2),
                            kind: .record(Record(outcome: .allowed, title: "Saving to memory", target: "Camping pack list")),
                            about: "tc_demo_memory"),
                ChatMessage(id: "\(conv)#d", role: .assistant, text: "Saved. For two nights, add a second fuel canister and a warmer layer for Saturday.", run: run,
                            date: Self.ago(60 * 26 - 3)),
            ]
        }
        var history = ConversationHistory(id: conv, messages: messages)
        if conv == Self.weather, Self.showsQueuedFollowUp {
            messages.append(ChatMessage(id: "\(conv)#surf", role: .user, text: "Is it warm enough to surf Saturday morning?",
                                        run: "run_demo_surf", date: Self.ago(0.3)))
            history = ConversationHistory(
                id: conv,
                messages: messages,
                queued: [ChatMessage(id: "\(conv)#queued", role: .user, text: "Also check Sunday, in case Saturday is windy.",
                                     run: "run_demo_queued", date: Self.ago(0.1), status: .queued)],
                activeRun: "run_demo_surf"
            )
            history.work = [
                WorkStep(id: "tc_demo_s1", run: "run_demo_surf", tool: "web.get", target: "forecast.weather.gov", ok: true, finished: true),
                WorkStep(id: "tc_demo_s2", run: "run_demo_surf", tool: "web.get", target: "ndbc.noaa.gov", ok: nil, finished: false),
            ]
            return history
        }
        if conv == Self.weather, Self.showsSkillSave {
            let run = "run_demo_skill"
            messages.append(ChatMessage(id: "\(conv)#skill", role: .user,
                                        text: "Remember this as a skill so I can use my split check skill",
                                        run: run, date: Self.ago(0.5)))
            history = ConversationHistory(id: conv, messages: messages)
            history.work = [
                WorkStep(id: "tc_demo_k1", run: run, tool: "musterbook.skills.list", ok: true, finished: true),
            ]
            return history
        }
        if conv == Self.weather {
            // What Kip did for the first answer, for the line above it.
            history.work = [
                WorkStep(id: "tc_demo_w1", run: "run_demo_0", tool: "web.get", target: "weather.gov", ok: true, finished: true),
                WorkStep(id: "tc_demo_w2", run: "run_demo_0", tool: "web.get", target: "forecast.weather.gov", ok: true, finished: true),
                WorkStep(id: "tc_demo_w3", run: "run_demo_0", tool: "memory.search", target: "home town", ok: true, finished: true),
            ]
        }
        return history
    }

    public func renameConversation(_ conv: String, to title: String?) async throws -> ConversationSummary {
        let list = try await conversations()
        var summary = list.first { $0.id == conv } ?? ConversationSummary(id: conv, title: nil)
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !name.isEmpty {
            summary.title = name
            summary.renamed = true
        }
        return summary
    }

    public func deleteConversation(_ conv: String) async throws {}

    public func reorderConversations(_ ids: [String]) async throws -> [ConversationSummary] {
        try await conversations().sorted {
            (ids.firstIndex(of: $0.id) ?? -1) < (ids.firstIndex(of: $1.id) ?? -1)
        }
    }

    /// `KIP_DEMO_SEND_DELAY` (seconds), in demo mode only, holds back creating a conversation and
    /// sending a message, to act like a slow connection (UI tests).
    static func delaySendIfAsked() async {
        guard let d = ProcessInfo.processInfo.environment["KIP_DEMO_SEND_DELAY"], let secs = Double(d), secs > 0 else { return }
        try? await Task.sleep(for: .seconds(secs))
    }

    public func send(_ text: String, to conv: String) async throws -> String {
        await Self.delaySendIfAsked()
        return "run_demo_\(UUID().uuidString.prefix(8).lowercased())"
    }

    public func upload(_ attachment: OutgoingAttachment, to conv: String) async throws -> Attachment {
        Attachment(id: "att_demo_\(UUID().uuidString.prefix(8).lowercased())", name: attachment.name,
                   type: attachment.type, size: attachment.data.count, kind: attachment.kind)
    }

    public func send(_ text: String, attachments: [String], to conv: String) async throws -> String {
        try await send(text, to: conv)
    }

    public func cancel(run: String) async throws {}

    public func approvals() async throws -> [Approval] {
        var list = Self.demoApprovals
        if Self.showsSkillSave {
            // Built the way a real ask from planloop is, so the card shows what people see.
            let plain = ToolLabel.approval(tool: "musterbook.skills.write", label: "musterbook.skills.write: split-check")
            list.append(Approval(id: "tc_demo_skill", kind: .tool, title: plain.title, target: plain.target,
                                 tool: "musterbook.skills.write", detail: "name: split-check", conv: Self.weather,
                                 run: "run_demo_skill", created: Self.ago(0.2), timeoutSecs: 10 * 60))
        }
        return list
    }

    private static var demoApprovals: [Approval] {
        [
            Approval(id: "tc_demo_brew", kind: .tool, title: "Running a command", target: "brew upgrade", tool: "shell.exec",
                     detail: "command: \"brew upgrade\"", conv: Self.brew, run: "run_demo_0",
                     created: Self.ago(38), timeoutSecs: 60 * 60),
            Approval(id: "tc_demo_dentist", kind: .question, title: "Which calendar should the dentist go on?",
                     conv: Self.dentist, run: "run_demo_0", created: Self.ago(60 * 5)),
            Approval(id: "ap_demo_sandbox", kind: .sandbox, title: "Connecting to a website", target: "api.github.com",
                     detail: "GET requests only, for the next hour", created: Self.ago(2), timeoutSecs: 10 * 60),
            Approval(id: "ap_demo_site", kind: .site, title: "Allow Kip to open linkedin.com?",
                     created: Self.ago(3), site: "linkedin.com"),
        ]
    }

    public func approve(_ id: String) async throws {}
    public func deny(_ id: String) async throws {}
    public func answer(_ id: String, with text: String) async throws {}
    public func approve(_ id: String, always: Bool) async throws {}
    public func allowedSites() async throws -> [String] { ["github.com", "wikipedia.org"] }
    public func removeAllowedSite(_ site: String) async throws {}

    /// GitHub in demo mode, for UI tests of the Connect GitHub sheet: starts not connected,
    /// Connect asks for a code, and it stays waiting until Cancel.
    private actor GitHubState {
        var signingIn = false
        func status() -> GitHubConnection {
            if signingIn {
                return GitHubConnection(state: .signingIn, signIn: .init(code: "ABCD-1234", url: URL(string: "https://github.com/login/device")!))
            }
            return GitHubConnection(state: .notConnected)
        }
        func start() -> GitHubConnection {
            signingIn = true
            return status()
        }
        func cancel() -> GitHubConnection {
            signingIn = false
            return status()
        }
    }

    private static let gitHubState = GitHubState()

    public func gitHub() async throws -> GitHubConnection { await Self.gitHubState.status() }
    public func startGitHubSignIn() async throws -> GitHubConnection { await Self.gitHubState.start() }
    public func cancelGitHubSignIn() async throws -> GitHubConnection { await Self.gitHubState.cancel() }

    #if os(macOS)
    /// On the Mac, the demo is the Mac that runs the agent, so Settings shows its devices.
    public func devices() async throws -> [PairedDevice] {
        [
            PairedDevice(id: "dev_demo_mac", name: "Studio", admin: true, created: Self.ago(60 * 24 * 7), current: true),
            PairedDevice(id: "dev_demo_phone", name: "iPhone", created: Self.ago(60 * 24 * 6), current: false),
            PairedDevice(id: "dev_demo_ipad", name: "iPad", created: Self.ago(60 * 24 * 2), current: false),
        ]
    }

    public func newPairingCode() async throws -> PairingOffer {
        PairingOffer(
            code: "0123456789abcdef0123456789abcdef",
            expires: Date().addingTimeInterval(600),
            link: "kip://pair?url=http%3A%2F%2Fstudio.tailnet.ts.net%3A7878&code=0123456789abcdef0123456789abcdef"
        )
    }

    public func removeDevice(_ id: String) async throws {}
    #endif

    /// Demo reminders and scheduled tasks: one reminder once, one every weekday, and a task
    /// every morning.
    static var demoSchedule: [ScheduledItem] {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
        func at(_ hour: Int, _ minute: Int = 0, days: Int = 0) -> Date {
            calendar.date(byAdding: DateComponents(day: days, hour: hour, minute: minute), to: tomorrow) ?? tomorrow
        }
        let friday = calendar.nextDate(after: Date(), matching: DateComponents(hour: 9, weekday: 6), matchingPolicy: .nextTime) ?? at(9)
        return [
            ScheduledItem(id: "sch_demo_tennis", conv: weather, kind: .reminder, text: "Book the tennis court",
                          when: "Friday at 9:00 AM", next: friday, upcoming: [friday]),
            ScheduledItem(id: "sch_demo_stretch", conv: weather, kind: .reminder, text: "Stand up and stretch",
                          when: "Tomorrow at 8:30 AM", repeats: "Every weekday at 8:30 AM", next: at(8, 30),
                          upcoming: [at(8, 30), at(8, 30, days: 1), at(8, 30, days: 2)]),
            ScheduledItem(id: "sch_demo_forecast", conv: weather, kind: .task, text: "Check the weekend forecast",
                          when: "Tomorrow at 7:00 AM", repeats: "Every morning at 7:00 AM", next: at(7),
                          upcoming: [at(7), at(7, days: 1)]),
        ]
    }

    public func schedule() async throws -> [ScheduledItem] { Self.demoSchedule }

    public func cancelScheduled(_ id: String) async throws {}

    public func events() -> AsyncStream<AgentStreamUpdate> {
        AsyncStream { continuation in
            continuation.yield(.connected)
            // The Studio update is waiting for your OK partway through its steps.
            continuation.yield(.event(.plan(conv: Self.brew, run: "run_demo_0", plan: Self.brewSteps)))
        }
    }
}

extension DemoAgent {
    static let brewSteps = AgentPlan(title: "Update everything on the Studio", steps: [
        .init(id: "s2", text: "Check which apps and tools are out of date", state: .done),
        .init(id: "s3", text: "List what an update would change", state: .done),
        .init(id: "s4", text: "Update the 14 packages", state: .active),
        .init(id: "s5", text: "Check everything still opens", state: .pending),
    ], run: "run_demo_0")
}

extension ConversationHistory {
    /// For the demo agent and tests.
    public init(id: String, messages: [ChatMessage], queued: [ChatMessage] = [], activeRun: String? = nil, previews: [AgentPreview] = []) {
        self.id = id
        self.messages = messages
        self.queued = queued
        self.activeRun = activeRun
        self.previews = previews
    }
}

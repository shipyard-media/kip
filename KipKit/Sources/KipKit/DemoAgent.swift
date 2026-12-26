import Foundation

/// A pretend agent with a few conversations, for SwiftUI previews and the screenshots CI takes
/// (`KIP_DEMO=1`). It answers every message with the same short reply.
public struct DemoAgent: AgentService {
    public static let address = AgentAddress(url: URL(string: "http://studio.tailnet.ts.net:7878")!, token: "demo")

    /// `KIP_DEMO_SCREEN` values that start with nothing paired: `pairing` opens Settings on
    /// "Pair with Your Mac", and `unpaired` shows the window a new device opens on.
    public static let unpairedScreens: Set<String> = ["pairing", "unpaired", "pairingProblem", "unpairedProblem"]

    private actor ProfileState {
        var value = UserProfile(userID: "usr_owner", displayName: "Sam Rivera", deviceName: "Studio Mac")

        func rename(_ name: String?) -> UserProfile {
            value.displayName = name
            return value
        }
    }

    private let profileState = ProfileState()

    /// `KIP_DEMO_SCREEN=queued`: the weather conversation while Kip is still working, with a
    /// follow-up you sent meanwhile waiting as Up next.
    static var showsQueuedFollowUp: Bool {
        let environment = ProcessInfo.processInfo.environment
        return DemoScreen(environment: environment) == .queued
    }

    /// `KIP_DEMO_SCREEN=steer`: the weather conversation mid-run with a steered follow-up,
    /// a live work line, a queued follow-up, and a drafted message in the composer.
    static var showsMidRunSteer: Bool {
        let environment = ProcessInfo.processInfo.environment
        return DemoScreen(environment: environment) == .steer
    }

    /// KIP_DEMO_SCREEN=skills: the weather conversation as it looks when you ask Kip to save a
    /// skill: it looked up your skills and asks your OK to save one (UI tests and screenshots).
    static var showsSkillSave: Bool {
        let environment = ProcessInfo.processInfo.environment
        return DemoScreen(environment: environment) == .skills
    }

    /// KIP_DEMO_SCREEN=reauthPrompt: the weather conversation showing an inline subscription re-auth card.
    static var showsReauthPrompt: Bool {
        let environment = ProcessInfo.processInfo.environment
        return DemoScreen(environment: environment) == .reauthPrompt
    }

    /// KIP_DEMO_SCREEN=settingsCard: the weather conversation with the card Kip shows after you
    /// ask it to change settings (UI tests and screenshots).
    static var showsSettingsCard: Bool {
        let environment = ProcessInfo.processInfo.environment
        return DemoScreen(environment: environment) == .settingsCard
    }

    static let demoSettingsChanges = [
        SettingsChange(setting: "daily_limit", label: "Daily limit", from: "2M tokens", to: "3M tokens"),
        SettingsChange(setting: "default_model", label: "Default model", from: "Claude Haiku 5.5", to: "Claude Opus 5.5"),
    ]

    public func applySettingsOffer(_ id: String, in conv: String) async throws -> SettingsOfferResult {
        SettingsOfferResult(ok: true, changes: Self.demoSettingsChanges)
    }

    public func dismissSettingsOffer(_ id: String, in conv: String) async throws {}

    public func dismissModelOffer(_ id: String, in conv: String) async throws {}

    /// KIP_DEMO_SCREEN=subscriptionSignIn: Settings › Coding Agents with SignInSheet open in needs_code state.
    static var showsSubscriptionSignIn: Bool {
        let environment = ProcessInfo.processInfo.environment
        return DemoScreen(environment: environment) == .subscriptionSignIn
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
    private static let page = "conv_demo_page"
    private static let story = "conv_demo_story"

    public func health() async throws -> AgentHealth {
        AgentHealth(
            name: "planloop",
            version: "0.1.0",
            apiVersion: 1,
            capabilities: ["history", "attachments", "model_choice", "usage_limit", "schedule", "schedule_later", "fast_submit", "mid_run_steer", "create_and_send", "doctor", "ticks", "made", "looked", "skills"]
        )
    }

    /// Everything working, with one agent waiting for a sign-in, for screenshots.
    public func doctor() async throws -> DoctorSnapshot {
        DoctorSnapshot(report: KipDoctor.evaluate(DoctorInputs(
            services: .allRunning,
            engine: .running,
            workspaceImage: .present,
            network: .connected(devicesCanReach: true),
            agents: [
                .init(id: "grok", name: "Grok Build", state: .ready, isDefault: true),
                .init(id: "claude", name: "Claude", state: .ready),
                .init(id: "codex", name: "Codex", state: .needsSignIn),
            ]
        )))
    }

    public func publishDoctor(_ report: DoctorReport, handled: [String]) async throws -> DoctorSnapshot {
        DoctorSnapshot(report: report)
    }

    public func requestDoctorFix(_ fix: String) async throws {}

    public func usage() async throws -> UsageSummary {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let midnightUTC = utc.nextDate(after: Date(), matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime)
        return UsageSummary(used: 1_240_000, limit: 2_000_000, dailyLimit: 2_000_000, standardLimit: 400_000,
                            resetsAt: midnightUTC, costUSD: 0.19, usdPerMillionTokens: 0.16,
                            models: [UsageModel(model: "claude-haiku-4-5", name: "Claude Haiku 4.5", tokens: 1_240_000, costUSD: 0.19)],
                            requestLimit: RequestLimit())
    }

    public func setRequestLimit(_ usd: Double?) async throws -> UsageSummary {
        var u = try await usage()
        u.requestLimit?.usd = usd
        return u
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
        func subscription(_ agent: String, _ id: String, _ name: String, default isDefault: Bool = false) -> AgentModel {
            AgentModel(alias: "agent/\(agent)/\(id)", modelID: id, name: name, kind: .subscription,
                       source: .subscription, agent: agent, agentDefault: isDefault)
        }

        let claudeSubSignedIn = !(Self.showsSubscriptionSignIn || Self.showsReauthPrompt)
        let subscriptions = [
            subscription("claude", "claude-opus-5-5", "Claude Opus 5.5"),
            subscription("claude", "claude-sonnet-5-5", "Claude Sonnet 5.5", default: true),
            subscription("claude", "claude-haiku-5-5", "Claude Haiku 5.5"),
        ].map { model in
            var copy = model
            if !claudeSubSignedIn {
                copy.available = false
                copy.auth = "none"
                copy.why = "Sign in on your Mac to use this model."
            }
            return copy
        } + [
            AgentModel(alias: "agent/agy/gemini-2.5-pro", modelID: "gemini-2.5-pro", name: "Gemini 2.5 Pro",
                       available: false, why: "Sign in on your Mac to use this model.", kind: .subscription,
                       source: .subscription, agent: "agy", agentDefault: true),
            subscription("codex", "gpt-6.2-astra", "GPT-6.2-Astra", default: true),
            subscription("grok", "grok-5", "Grok 5", default: true),
        ]
        let summaries = [
            SubscriptionAgentSummary(id: "claude", name: "Claude Code", available: claudeSubSignedIn,
                                     auth: claudeSubSignedIn ? "subscription" : "none",
                                     why: claudeSubSignedIn ? nil : "Sign in on your Mac to use this model.",
                                     group: "Claude Code", models: subscriptions.filter { $0.agent == "claude" }.map {
                SubscriptionAgentModel(alias: $0.alias, modelID: $0.modelID ?? $0.alias, name: $0.name, agentDefault: $0.agentDefault)
            }),
            SubscriptionAgentSummary(id: "agy", name: "Antigravity", available: false, auth: "none",
                                     why: "Sign in on your Mac to use this model.",
                                     group: "Antigravity", models: subscriptions.filter { $0.agent == "agy" }.map {
                SubscriptionAgentModel(alias: $0.alias, modelID: $0.modelID ?? $0.alias, name: $0.name, agentDefault: $0.agentDefault)
            }),
            SubscriptionAgentSummary(id: "codex", name: "Codex", available: true, auth: "subscription",
                                     group: "Codex", models: subscriptions.filter { $0.agent == "codex" }.map {
                SubscriptionAgentModel(alias: $0.alias, modelID: $0.modelID ?? $0.alias, name: $0.name, agentDefault: $0.agentDefault)
            }),
            SubscriptionAgentSummary(id: "grok", name: "Grok Build", available: true, auth: "subscription",
                                     group: "Grok Build", models: subscriptions.filter { $0.agent == "grok" }.map {
                SubscriptionAgentModel(alias: $0.alias, modelID: $0.modelID ?? $0.alias, name: $0.name, agentDefault: $0.agentDefault)
            }),
        ]
        return ModelList(
            models: subscriptions + [
                AgentModel(alias: "opus", modelID: "claude-opus-5-5", name: "Claude Opus 5.5", provider: "Anthropic"),
                AgentModel(alias: "sonnet", modelID: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", provider: "Anthropic"),
                AgentModel(alias: "haiku", modelID: "claude-haiku-5-5", name: "Claude Haiku 5.5", provider: "Anthropic"),
                AgentModel(alias: "opus-4-5", modelID: "claude-opus-4-5", name: "Claude Opus 4.5", provider: "Anthropic"),
                AgentModel(alias: "sonnet:batch", modelID: "claude-sonnet-5.5:batch", name: "Claude Sonnet Batch", provider: "Anthropic"),
                AgentModel(alias: "openrouter/sonnet", modelID: "anthropic/claude-sonnet-5.5", name: "Claude Sonnet 5.5", provider: "OpenRouter"),
                AgentModel(alias: "openrouter/deepseek", modelID: "deepseek/deepseek-v4.1", name: "DeepSeek V4.1", provider: "OpenRouter"),
                AgentModel(alias: "openrouter/deepseek:tee", modelID: "deepseek-v4.1-flash-1214:tee", name: "DeepSeek Flash", provider: "OpenRouter"),
                AgentModel(alias: "xai/grok-4", modelID: "grok-4", name: "Grok 4", provider: "xAI"),
                AgentModel(alias: "local", modelID: "qwen3-coder:30b", name: "Qwen3 Coder 30B", available: false,
                           why: "Start your local model server on your Mac to use this model.", kind: .local),
            ],
            defaultAlias: "haiku",
            configDefaultAlias: "haiku",
            egress: ModelEgress(providers: ["anthropic", "openrouter", "xai"], models: ["xai": ["grok-4"]]),
            subscriptionAgents: summaries
        )
    }

    public func setDefaultModel(_ alias: String?) async throws {}

    public func setModel(_ alias: String?, for conv: String) async throws {}

    public func conversations() async throws -> [ConversationSummary] {
        var list = [
            ConversationSummary(id: Self.weather, title: "Will it rain on Saturday?", runs: 2, updated: Self.ago(4), symbol: "cloud.sun"),
            ConversationSummary(id: Self.brew, title: "Update everything on the Studio", runs: 1, updated: Self.ago(38), alias: "opus"),
            ConversationSummary(id: Self.page, title: "Green title for my page", runs: 4, updated: Self.ago(17)),
            ConversationSummary(id: Self.dentist, title: "Find a time for the dentist next week", runs: 1, updated: Self.ago(60 * 5), symbol: "stethoscope"),
            ConversationSummary(id: Self.story, title: "A bedtime story about a lighthouse", runs: 1, updated: Self.ago(60 * 22)),
            ConversationSummary(id: Self.trip, title: "Pack list for the camping trip", runs: 3, updated: Self.ago(60 * 26), symbol: "tent"),
        ]
        if let requests = Self.longChatRequests {
            list.append(ConversationSummary(id: Self.long, title: "Sort out the kitchen", runs: requests, updated: Self.ago(2)))
        }
        return list
    }

    public func createConversation() async throws -> String {
        await Self.delaySendIfAsked()
        return "conv_demo_\(UUID().uuidString.prefix(8).lowercased())"
    }

    public func createConversation(
        title: String? = nil,
        alias: String? = nil,
        message: CreateConversationMessage?
    ) async throws -> CreatedConversation {
        await Self.delaySendIfAsked()
        let id = "conv_demo_\(UUID().uuidString.prefix(8).lowercased())"
        guard let message else {
            return CreatedConversation(id: id, alias: alias)
        }
        let runID = "run_demo_\(UUID().uuidString.prefix(8).lowercased())"
        let receipt = SendReceipt(
            run: runID,
            queued: false,
            disposition: .started,
            clientMessageID: message.clientMessageID
        )
        return CreatedConversation(id: id, alias: alias, run: runID, disposition: .started, receipt: receipt)
    }

    public func history(_ conv: String) async throws -> ConversationHistory {
        if conv == Self.long, let requests = Self.longChatRequests {
            try await Task.sleep(for: .milliseconds(400))
            return Self.longHistory(requests: requests)
        }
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
        case Self.page:
            lines = [
                (.user, "run_demo_first", "Make a page with my prices.", 24),
                (.assistant, "run_demo_first", "Here's your page. Each item has its price beside it, and the total is at the bottom.\n\nThe list is in the order you gave me. The table is as wide as the window, so it reads well on a large screen too.\n\n- Prices are in dollars, without tax.\n- To add an item, tell me its name and its price.", 23),
                (.user, "run_demo_page", "Make the title on my page green, and check it on a phone size too.", 21),
                (.assistant, "run_demo_page", "The title is green now, and the page still fits on a phone.", 20),
                (.user, "run_demo_quick", "Which green did you use?", 19),
                (.assistant, "run_demo_quick", "A deep one, #1F7A3D. It reads well on white.", 18.9),
                (.user, "run_demo_think", "Would a serif font suit it better?", 17),
                (.assistant, "run_demo_think", "I'd keep it as it is. The page is mostly numbers, and those line up better in the font it has.", 16.8),
            ]
        case Self.story:
            lines = [
                (.user, "run_demo_song", "What's a good song to wake up to?", 60 * 22 + 3),
                (.assistant, "run_demo_song", "**Here Comes the Sun** by the Beatles. It's on [Spotify](https://open.spotify.com/track/6dGnYIeXmHdcikdzNNDMm2) and [Apple Music](https://music.apple.com/us/song/here-comes-the-sun-2019-mix/1474815898).", 60 * 22 + 2),
                (.user, "run_demo_story", "A bedtime story about a lighthouse", 60 * 22 + 1),
                (.assistant, "run_demo_story", """
                # \u{1F4D6} The lighthouse that was afraid of the dark

                On a small rock in a wide sea stood a lighthouse named Pip. Every evening the sun went down, and every evening Pip held its breath.

                ---

                "It's very big, the dark," Pip told the gulls. "And I'm only one light."

                The gulls tucked in their heads. They had heard this before.

                ---

                Then a little red boat came by, turning this way and that. "There you are," it called. "I've been looking for you all night."

                Pip shone a little brighter. The dark, it turned out, was where a light was most welcome.
                """, 60 * 22),
            ]
        default:
            lines = [
                (.user, "run_demo_stars", "Where can we learn the stars before we go?", 60 * 26 + 12),
                (.assistant, "run_demo_stars", "The planetarium at the **California Academy of Sciences**, 55 Music Concourse Drive, San Francisco, CA 94118.", 60 * 26 + 11),
                (.user, "run_demo_gift", "A present for Mom and Dad, around $150?", 60 * 27),
                (.assistant, "run_demo_gift", """
                I'd take the pottery class: it's something to do together, and it's within ~$150.

                ### Together
                - \u{1F3A8} **[Pottery class](https://example.com/pottery)** \u{00B7} ~$140 \u{00B7} an evening for two
                - \u{1F37D}\u{FE0F} **Dinner on the pier** \u{00B7} ~$120 \u{00B7} if they'd rather go out

                ### One each
                - \u{1F4DA} **A book and a scarf** \u{00B7} ~$90 \u{00B7} something to unwrap
                """, 60 * 27 - 1),
                (.user, "run_demo_0", "Pack list for the camping trip", 60 * 26 + 10),
                (.assistant, "run_demo_0", """
                Here's a start.

                ## Camping trip

                ### Sleep
                - [x] Tent
                - [ ] Sleeping bags
                - [ ] Headlamps

                ### Kitchen
                - [ ] Water filter
                - [ ] Camp stove
                - [ ] Layers for the cold nights
                """, 60 * 26),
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
        if conv == Self.weather, Self.showsQueuedFollowUp || Self.showsMidRunSteer {
            messages.append(ChatMessage(id: "\(conv)#surf", role: .user, text: "Is it warm enough to surf Saturday morning?",
                                        run: "run_demo_surf", date: Self.ago(0.3)))
            if Self.showsMidRunSteer {
                messages.append(ChatMessage(
                    id: "\(conv)#steer",
                    role: .user,
                    text: "Check water temp and swell period too",
                    run: "run_demo_surf",
                    date: Self.ago(0.2),
                    status: .sent,
                    disposition: .steered,
                    steerID: "str_demo_1",
                    targetRun: "run_demo_surf",
                    steerState: .applied(at: "after_tools")
                ))
            }
            history = ConversationHistory(
                id: conv,
                messages: messages,
                queued: [ChatMessage(id: "\(conv)#queued", role: .user, text: "Also check Sunday, in case Saturday is windy.",
                                     run: "run_demo_queued", date: Self.ago(0.1), status: .queued, disposition: .queued)],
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
        if conv == Self.weather, Self.showsReauthPrompt {
            messages.append(ChatMessage(id: "\(conv)#reauth", role: .user,
                                        text: "Can you check the radar map again?",
                                        run: "run_demo_reauth", date: Self.ago(0.2)))
            history = ConversationHistory(id: conv, messages: messages)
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
        if conv == Self.page {
            // A bigger job by its stages, a quick answer with no line, and one it thought about.
            history.work = Self.pageSteps
            history.previews = ["run_demo_first", "run_demo_page"].map { run in
                AgentPreview(id: "prev_\(run)", run: run, path: "prices/index.html", conv: conv, title: "Prices", kind: .page, checked: true, loaded: true)
            }
            history.runTimes = [
                RunTime(run: "run_demo_first", state: "success", seconds: 3),
                RunTime(run: "run_demo_page", state: "success", seconds: 41),
                RunTime(run: "run_demo_quick", state: "success", seconds: 2),
                RunTime(run: "run_demo_think", state: "success", seconds: 12),
            ]
        }
        return history
    }

    /// `KIP_DEMO_WORK=1`: a coding job goes by its stages in "Green title for my page", to see the
    /// line at the end of the chat without a real job.
    /// `KIP_DEMO_WORK=quick`: a short question there is answered in 2 seconds instead.
    private static var demoWork: String? { ProcessInfo.processInfo.environment["KIP_DEMO_WORK"] }
    private static var showsWork: Bool { demoWork == "1" || demoWork == "quick" }

    private static var workedExample: [(Double, AgentEvent)] {
        let run = "run_demo_work"
        var events: [(Double, AgentEvent)] = [(4, .run(RunInfo(id: run, conv: page, state: "running")))]
        if demoWork == "quick" {
            events.append((2, .message(conv: page, run: run, delta: "The title is ", content: nil)))
            events.append((0.1, .message(conv: page, run: run, delta: nil, content: "The title is deep green.")))
            events.append((0.1, .runTime(conv: page, RunTime(run: run, state: "success", seconds: 2))))
            events.append((0.1, .run(RunInfo(id: run, conv: page, state: "done"))))
            return events
        }
        for (i, stage) in [WorkStage.plan, .code, .verify, .review].enumerated() {
            var step = WorkStep(id: "st_work_\(i)", run: run, tool: "", role: .stage(stage))
            events.append((i == 0 ? 2 : 0.2, .step(conv: page, step)))
            step.finished = true
            step.ok = true
            events.append((4, .step(conv: page, step)))
        }
        events.append((0.5, .message(conv: page, run: run, delta: nil, content: "Done. The title is a deeper green now.")))
        events.append((0.1, .runTime(conv: page, RunTime(run: run, state: "success", seconds: 19))))
        events.append((0.1, .run(RunInfo(id: run, conv: page, state: "done"))))
        return events
    }

    private static var pageSteps: [WorkStep] {
        let run = "run_demo_page"
        func stage(_ id: String, _ stage: WorkStage) -> WorkStep {
            WorkStep(id: id, run: run, tool: "", ok: true, finished: true, role: .stage(stage))
        }
        func tool(_ id: String, _ tool: String, _ target: String, in parent: String) -> WorkStep {
            WorkStep(id: id, run: run, tool: tool, target: target, ok: true, finished: true, parent: parent)
        }
        return [
            stage("st_plan", .plan),
            WorkStep(id: "st_plan_note", run: run, tool: "", finished: true, role: .note, parent: "st_plan", hasText: true),
            stage("st_code", .code),
            tool("st_code_1", "files.read", "index.html", in: "st_code"),
            tool("st_code_2", "files.edit", "index.html", in: "st_code"),
            stage("st_verify", .verify),
            tool("st_verify_1", "exeat.exec", "npm test", in: "st_verify"),
            stage("st_review", .review),
            WorkStep(id: "st_think", run: "run_demo_think", tool: "", finished: true, role: .thought, hasText: true),
        ]
    }

    public func stepTexts(run: String) async throws -> [String: String] {
        switch run {
        case "run_demo_page":
            return ["st_plan_note": "Change the color of the title in index.html to a deep green.\n\nLeave the rest of the page alone. Check that the title is green and that the page fits a phone."]
        case "run_demo_think":
            return ["st_think": "The page is a table of prices. Most serif fonts use old-style figures, which don't line up in columns. The current font has figures of equal width."]
        default:
            return [:]
        }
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

    public func sendMessage(
        _ text: String,
        attachments: [String],
        clientMessageID: String?,
        mode: SendMode?,
        to conv: String
    ) async throws -> SendReceipt {
        let run = try await send(text, attachments: attachments, to: conv)
        return SendReceipt(run: run, queued: false, disposition: .started, clientMessageID: clientMessageID)
    }

    public func assets(_ conv: String, kind: AssetQueryKind?, query: String?) async throws -> ConversationAssets {
        var assets = conv == Self.weather ? Self.weatherAssets : ConversationAssets(conversationID: conv)
        switch kind {
        case .link?:
            assets.mediaAndFiles = []
        case let kind?:
            assets.links = []
            assets.mediaAndFiles.removeAll { $0.kind.rawValue != kind.rawValue }
        case nil:
            break
        }
        if let query { assets = InspectorSearch.filter(assets, query: query) }
        return assets
    }

    public func attachmentData(_ id: String, in conv: String) async throws -> Data {
        // Only the inspector's demo files; anything else as before.
        guard let data = Self.demoFile(id) else { throw AgentError.attachmentsUnsupported }
        return data
    }

    public func projectFile(_ path: String, in conv: String?, range: String?) async throws -> ProjectFile {
        let text = path == "forecast/weekend-forecast.html" ? Self.demoPage
            : path == "prices/index.html" ? DemoPageEnd.chosen?.html ?? Self.demoProjectFiles[path]
            : Self.demoProjectFiles[path]
        guard let text else {
            return ProjectFile(data: Data(#"{"code":"not_found"}"#.utf8), status: 404, headers: [:])
        }
        let data = Data(text.utf8)
        let type = path.hasSuffix(".html") ? "text/html; charset=utf-8" : "text/plain; charset=utf-8"
        return ProjectFile(data: data, status: 200, headers: ["Content-Type": type, "Content-Length": "\(data.count)"])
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
            Approval(id: "tc_demo_campsite", kind: .tool, title: "Add a reminder to Apple Reminders", target: "Book the campsite",
                     tool: "reminders.create", detail: "List: Camping", conv: Self.trip, run: "run_demo_campsite",
                     created: Self.ago(1), timeoutSecs: 10 * 60,
                     thing: AskedThing(shape: .reminder, title: "Book the campsite", facts: ["Monday at 9:00 AM", "Camping"]),
                     deed: Deed(kind: .addReminder, name: "Book the campsite")),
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

    /// Connectors in demo mode: two to start with; adding and removing change the list.
    private actor ConnectorState {
        private var servers = [
            Connector(name: "notion", host: "mcp.notion.com", hasToken: true, signedIn: true),
            Connector(name: "stripe", host: "mcp.stripe.com", hasToken: true, needsSignIn: true),
            Connector(name: "field_notes", host: "notes.example.com", hasToken: false),
        ]
        private let services = [
            ConnectorService(id: "airtable", title: "Airtable", about: "Bases, tables and records"),
            ConnectorService(id: "clickup", title: "ClickUp", about: "Tasks, lists and docs"),
            ConnectorService(id: "granola", title: "Granola", about: "Meeting notes"),
            ConnectorService(id: "linear", title: "Linear", about: "Issues and projects"),
            ConnectorService(id: "notion", title: "Notion", about: "Pages and databases"),
            ConnectorService(id: "stripe", title: "Stripe", about: "Payments, customers and invoices"),
            ConnectorService(id: "todoist", title: "Todoist", about: "Tasks and projects"),
        ]
        var list: ConnectorList { ConnectorList(servers: servers, services: services) }

        func save(_ entry: Connector) -> ConnectorList {
            if let i = servers.firstIndex(where: { $0.name == entry.name }) { servers[i] = entry } else { servers.append(entry) }
            return list
        }
        func remove(_ name: String) -> ConnectorList {
            servers.removeAll { $0.name == name }
            return list
        }
    }

    private static let connectorState = ConnectorState()

    /// The skills Settings shows in demo mode. Switches and removing work until Kip quits.
    private actor SkillState {
        var list = SkillList(skills: [
            KipSkill(name: "split-the-check", title: "Split the Check",
                     summary: "Turns a photo of a receipt into a page where you tick what you had and see what you owe, with tax and tip.",
                     source: .builtIn, isOn: true),
            KipSkill(name: "plan-dinners", title: "Plan Dinners",
                     summary: "Plans dinners for the week around who\u{2019}s eating and what you have, with one grocery list to tick off.",
                     source: .changed, isOn: true),
            KipSkill(name: "plan-my-week", title: "Plan My Week",
                     summary: "Looks at your calendar and reminders and tells you what matters, what clashes and where there\u{2019}s time.",
                     source: .builtIn, isOn: true),
            KipSkill(name: "read-this-for-me", title: "Read This for Me",
                     summary: "Explains a letter, bill, form or school note in plain words, with what to do and by when.",
                     source: .builtIn, isOn: true),
            KipSkill(name: "write-a-reply", title: "Write a Reply",
                     summary: "Drafts a text, email or card that sounds like you, ready to copy or send.",
                     source: .builtIn, isOn: true),
            KipSkill(name: "compare-before-buying", title: "Compare Before Buying",
                     summary: "Checks current prices and honest reviews, then gives you one pick and says why.",
                     source: .builtIn, isOn: false),
            KipSkill(name: "surf-check", title: "Surf check",
                     summary: "Looks up swell, wind and tide for Saturday morning and says whether it\u{2019}s worth getting up.",
                     source: .yours, isOn: true),
        ])
        func turn(_ name: String, on: Bool) -> SkillList {
            list = list.turning(name, on: on)
            return list
        }
        func remove(_ name: String) -> SkillList {
            list.skills.removeAll { $0.name == name && $0.source == .yours }
            for i in list.skills.indices where list.skills[i].name == name { list.skills[i].source = .builtIn }
            return list
        }
    }
    private static let skillState = SkillState()

    public func skills() async throws -> SkillList { await Self.skillState.list }
    public func setSkill(_ name: String, on: Bool) async throws -> SkillList {
        await Self.skillState.turn(name, on: on)
    }
    public func removeSkill(_ name: String) async throws -> SkillList {
        await Self.skillState.remove(name)
    }

    public func connectors() async throws -> ConnectorList { await Self.connectorState.list }
    public func saveConnector(name: String, url: String, token: String?) async throws -> ConnectorList {
        await Self.connectorState.save(Connector(name: name, host: URL(string: url)?.host ?? url, hasToken: token != nil))
    }
    public func removeConnector(_ name: String) async throws -> ConnectorList {
        await Self.connectorState.remove(name)
    }
    /// No page to open in demo mode: the service is ready at once.
    public func startConnectorSignIn(_ name: String, returningTo address: URL) async throws -> ConnectorList {
        await Self.connectorState.save(Connector(name: name, host: "mcp.\(name).example", hasToken: true, signedIn: true))
    }

    /// Contacts, Notes and Reminders in demo mode: Reminders is on, the others are off.
    private actor AppleState {
        var on: Set<AppleConnections.Kind> = [.reminders]
        func status() -> AppleConnections {
            AppleConnections(available: true, connections: AppleConnections.Kind.allCases.map {
                .init(kind: $0, enabled: on.contains($0), access: on.contains($0) ? .granted : .notDetermined)
            })
        }
        func set(_ kind: AppleConnections.Kind, _ enabled: Bool) -> AppleConnections {
            if enabled { on.insert(kind) } else { on.remove(kind) }
            return status()
        }
    }

    private static let appleState = AppleState()

    public func appleConnections() async throws -> AppleConnections { await Self.appleState.status() }
    public func setAppleConnection(_ kind: AppleConnections.Kind, enabled: Bool) async throws -> AppleConnections {
        await Self.appleState.set(kind, enabled)
    }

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
                          upcoming: [at(8, 30), at(8, 30, days: 1), at(8, 30, days: 2)],
                          created: ago(60 * 24), lastFired: ago(2), rang: ago(2)),
            ScheduledItem(id: "sch_demo_forecast", conv: weather, kind: .task, text: "Check the weekend forecast",
                          when: "Tomorrow at 7:00 AM", repeats: "Every morning at 7:00 AM", next: at(7),
                          upcoming: [at(7), at(7, days: 1)]),
        ]
    }

    public func schedule() async throws -> [ScheduledItem] { Self.demoSchedule }

    public func cancelScheduled(_ id: String) async throws {}
    public func tick(_ tick: Tick, in conv: String) async throws {}
    public func lastLooked() async throws -> Date? { nil }
    public func look() async throws {}
    public func made(before: String?) async throws -> MadePage {
        MadePage(items: [
            MadeThing(conv: Self.page, conversationTitle: "Green title for my page", date: Self.ago(17), content: .preview(
                AgentPreview(id: "prev_run_demo_page", run: "run_demo_page", path: "prices/index.html", conv: Self.page, title: "Prices", kind: .page, checked: true, loaded: true))),
        ])
    }

    public func finishReminder(_ id: String) async throws {}
    public func moveReminder(_ id: String, minutes: Int) async throws {}

    public func codingAgents() async throws -> CodingAgentList {
        let claudeSubSignedIn = !(Self.showsSubscriptionSignIn || Self.showsReauthPrompt)
        return CodingAgentList(
            agents: [
                CodingAgent(id: "grok", name: "Grok Build", summary: "xAI's coding agent.",
                            kind: .builtIn, checked: true, added: true, signedIn: true,
                            subscriptionSignedIn: nil, isDefault: true, state: .added),
                CodingAgent(id: "claude", name: "Claude Code", summary: "Anthropic's coding agent.",
                            kind: .builtIn, checked: true, added: true, signedIn: true,
                            subscriptionSignedIn: claudeSubSignedIn, isDefault: false, state: .added),
                CodingAgent(id: "agy", name: "Antigravity", summary: "Google's coding agent.",
                            kind: .builtIn, checked: true, added: true, signedIn: false,
                            subscriptionSignedIn: false, isDefault: false, state: .added),
                CodingAgent(id: "codex", name: "Codex", summary: "OpenAI's coding agent.",
                            kind: .builtIn, checked: true, added: true, signedIn: false,
                            subscriptionSignedIn: true, isDefault: false, state: .added),
            ],
            defaultID: "grok"
        )
    }

    public func signInStatus(_ id: String) async throws -> SignInStatus {
        let name = SubscriptionSignInRequirement.agentDisplayName(for: id)
        let subMethodID = SubscriptionSignInRequirement.preferredMethodID(for: id)
        if id == "claude" {
            let waiting = Self.showsSubscriptionSignIn
            let claudeSubSignedIn = !(Self.showsSubscriptionSignIn || Self.showsReauthPrompt)
            return SignInStatus(
                agent: id,
                signedIn: true,
                subscriptionSignedIn: claudeSubSignedIn,
                methods: [
                    SignInMethod(id: "claude-subscription", kind: .subscription, title: "Claude subscription",
                                 help: "Sign in with your Claude plan.", signedIn: claudeSubSignedIn),
                    SignInMethod(id: "anthropic", kind: .key, title: "Anthropic API key",
                                 help: "Create one at console.anthropic.com.", prefix: "sk-ant-", signedIn: true),
                ],
                account: waiting ? AccountSignIn(
                    state: .needsCode,
                    url: URL(string: "https://claude.ai/oauth/authorize?demo=1"),
                    code: "ABCD-1234",
                    needsCode: true
                ) : nil
            )
        }
        return SignInStatus(
            agent: id,
            signedIn: id == "grok",
            subscriptionSignedIn: id == "codex",
            methods: [
                SignInMethod(id: subMethodID, kind: id == "grok" ? .account : .subscription,
                             title: "\(name) subscription", signedIn: id == "codex" || id == "grok"),
            ]
        )
    }

    public func modelKeys() async throws -> [ModelKey] {
        [
            ModelKey(id: "openrouter", title: "OpenRouter", help: "Create one at openrouter.ai.", prefix: "sk-or-", saved: true),
            ModelKey(id: "anthropic", title: "Anthropic", help: "Create one at console.anthropic.com.", prefix: "sk-ant-api", saved: true),
            ModelKey(id: "openai", title: "OpenAI", help: "Create one at platform.openai.com.", prefix: "sk-"),
            ModelKey(id: "xai", title: "xAI", help: "Create one at console.x.ai.", prefix: "xai-", saved: true),
            ModelKey(id: "gemini", title: "Google Gemini", help: "Create one at aistudio.google.com.", prefix: "AIza"),
            ModelKey(id: "groq", title: "Groq", help: "Create one at console.groq.com.", prefix: "gsk_"),
            ModelKey(id: "tavily", title: "Tavily", help: "Create one at app.tavily.com.", prefix: "tvly-", usedFor: .search),
            ModelKey(id: "exa", title: "Exa", help: "Create one at dashboard.exa.ai.", usedFor: .search),
            ModelKey(id: "brave", title: "Brave Search", help: "Create one at api-dashboard.search.brave.com.", usedFor: .search),
        ]
    }

    public func saveModelKey(_ id: String, value: String) async throws -> ModelKeyChange {
        ModelKeyChange(keys: try await modelKeys().map { key in
            var key = key
            if key.id == id { key.saved = true; key.usable = true }
            return key
        })
    }

    public func removeModelKey(_ id: String) async throws -> ModelKeyChange {
        ModelKeyChange(note: "Removed. The key keeps working until you delete it where you made it.",
                       keys: try await modelKeys().map { key in
            var key = key
            if key.id == id { key.saved = false; key.usable = false }
            return key
        })
    }

    public func webSearch() async throws -> WebSearchChoice { WebSearchChoice(provider: "tavily") }

    public func siteAccess() async throws -> SiteAccess { SiteAccess(newSites: .ask) }

    public func setNewSites(_ choice: NewSitesChoice) async throws -> SiteAccess { SiteAccess(newSites: choice) }

    public func setWebSearch(_ provider: String) async throws -> WebSearchChoice { WebSearchChoice(provider: provider) }

    public func startAccountSignIn(_ id: String, method: String) async throws -> SignInStatus {
        let url: URL? = switch id {
        case "claude": URL(string: "https://claude.ai/oauth/authorize?demo=1")
        case "agy": URL(string: "https://accounts.google.com/o/oauth2/v2/auth?demo=1")
        case "codex": URL(string: "https://auth.openai.com/authorize?demo=1")
        default: URL(string: "https://accounts.x.ai/device?demo=1")
        }
        return SignInStatus(
            agent: id,
            signedIn: false,
            subscriptionSignedIn: false,
            methods: [
                SignInMethod(id: method, kind: id == "grok" ? .account : .subscription,
                             title: "\(SubscriptionSignInRequirement.agentDisplayName(for: id)) subscription",
                             signedIn: false),
            ],
            account: AccountSignIn(state: id == "claude" ? .needsCode : .waiting, url: url,
                                   code: "ABCD-1234", needsCode: id == "claude")
        )
    }

    public func submitSignInCode(_ id: String, method: String, code: String) async throws -> SignInStatus {
        SignInStatus(
            agent: id,
            signedIn: false,
            subscriptionSignedIn: true,
            methods: [
                SignInMethod(id: method, kind: .subscription,
                             title: "\(SubscriptionSignInRequirement.agentDisplayName(for: id)) subscription",
                             signedIn: true),
            ],
            account: AccountSignIn(state: .signedIn)
        )
    }

    public func signOut(_ id: String, method: String) async throws -> SignInChange {
        try await signOut(id, method: method, cancelOnly: false)
    }

    public func signOut(_ id: String, method: String, cancelOnly: Bool) async throws -> SignInChange {
        let status = try await signInStatus(id)
        return SignInChange(note: cancelOnly ? "Sign-in cancelled." : "Signed out.", status: status)
    }

    public func events() -> AsyncStream<AgentStreamUpdate> {
        AsyncStream { continuation in
            continuation.yield(.connected)
            // The Studio update is waiting for your OK partway through its steps.
            continuation.yield(.event(.plan(conv: Self.brew, run: "run_demo_0", plan: Self.brewSteps)))
            if Self.showsSettingsCard {
                continuation.yield(.event(.settingsOffer(SettingsOffer(
                    conv: Self.weather, run: "run_demo_settings", id: "tc_demo_settings",
                    changes: Self.demoSettingsChanges))))
            }
            if Self.showsWork {
                let work = Task {
                    for (wait, event) in Self.workedExample {
                        try await Task.sleep(for: .seconds(wait))
                        continuation.yield(.event(event))
                    }
                }
                continuation.onTermination = { _ in work.cancel() }
            }
            if Self.showsReauthPrompt {
                continuation.yield(.event(.run(RunInfo(
                    id: "run_demo_reauth",
                    conv: Self.weather,
                    state: "error",
                    alias: "agent/claude/claude-sonnet-5-5",
                    error: "Claude Code subscription is not signed in.",
                    errorCode: "subscription_sign_in_required",
                    errorAgent: "claude"
                ))))
            }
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

// MARK: The inspector's media, files and links

extension DemoAgent {
    /// What the weather conversation shared: a radar picture and the club's rules you sent, a
    /// forecast page and a wind clip Kip made, files from the project, and links both ways.
    static var weatherAssets: ConversationAssets {
        func attachment(_ id: String) -> String { "/v1/conversations/\(weather)/attachments/\(id)" }
        let project = "/Users/sam/Projects/Weekend"
        return ConversationAssets(
            conversationID: weather,
            mediaAndFiles: [
                ConversationAsset(id: "asset_demo_rules", kind: .pdf, source: .upload, name: "Court booking rules.pdf",
                                  mimeType: "application/pdf", sizeBytes: 214_528,
                                  relativePath: ".kip/uploads/Court booking rules.pdf",
                                  absolutePath: "\(project)/.kip/uploads/Court booking rules.pdf",
                                  url: attachment("att_demo_rules"), messageID: "\(weather)#3", runID: "run_demo_1",
                                  createdAt: ago(5)),
                ConversationAsset(id: "asset_demo_wind", kind: .file, source: .generated, name: "Saturday wind.mp4",
                                  mimeType: "video/mp4", sizeBytes: 6_291_456, relativePath: "forecast/saturday-wind.mp4",
                                  absolutePath: "\(project)/forecast/saturday-wind.mp4", url: attachment("att_demo_wind"),
                                  runID: "run_demo_0", createdAt: ago(8.4)),
                ConversationAsset(id: "asset_demo_page", kind: .file, source: .generated, name: "weekend-forecast.html",
                                  mimeType: "text/html", sizeBytes: 18_204, relativePath: "forecast/weekend-forecast.html",
                                  absolutePath: "\(project)/forecast/weekend-forecast.html", url: attachment("att_demo_page"),
                                  messageID: "\(weather)#2", runID: "run_demo_0", createdAt: ago(8.5)),
                ConversationAsset(id: "asset_demo_csv", kind: .file, source: .workspace, name: "saturday-hourly.csv",
                                  mimeType: "text/csv", sizeBytes: 3_412, relativePath: "forecast/saturday-hourly.csv",
                                  absolutePath: "\(project)/forecast/saturday-hourly.csv",
                                  url: "/v1/files/forecast/saturday-hourly.csv", runID: "run_demo_0", createdAt: ago(8.6)),
                ConversationAsset(id: "asset_demo_script", kind: .file, source: .workspace, name: "fetch_forecast.py",
                                  mimeType: "text/x-python", sizeBytes: 2_048, relativePath: "forecast/fetch_forecast.py",
                                  absolutePath: "\(project)/forecast/fetch_forecast.py",
                                  url: "/v1/files/forecast/fetch_forecast.py", runID: "run_demo_0", createdAt: ago(8.65)),
                ConversationAsset(id: "asset_demo_radar", kind: .image, source: .upload, name: "Radar screenshot.png",
                                  mimeType: "image/png", sizeBytes: 482_133, relativePath: ".kip/uploads/Radar screenshot.png",
                                  absolutePath: "\(project)/.kip/uploads/Radar screenshot.png", url: attachment("att_demo_radar"),
                                  messageID: "\(weather)#0", runID: "run_demo_0", createdAt: ago(9)),
            ],
            links: [
                ConversationLink(id: "link_demo_surf", url: "https://www.surfline.com/surf-report/ocean-beach-overview",
                                 sender: .user, messageID: "\(weather)#surf", createdAt: ago(1.5)),
                ConversationLink(id: "link_demo_court", url: "https://booking.example.com/golden-gate-tennis/courts",
                                 title: "Book a court at Golden Gate Tennis", sender: .assistant,
                                 messageID: "\(weather)#4", runID: "run_demo_1", createdAt: ago(4)),
                ConversationLink(id: "link_demo_forecast", url: "https://forecast.weather.gov/MapClick.php?lat=37.77&lon=-122.42",
                                 title: "7-Day Forecast for San Francisco", sender: .assistant,
                                 messageID: "\(weather)#2", runID: "run_demo_0", createdAt: ago(8.5)),
                ConversationLink(id: "link_demo_buoy", url: "https://www.ndbc.noaa.gov/station_page.php?station=46026",
                                 sender: .tool, runID: "run_demo_0", createdAt: ago(8.6)),
                ConversationLink(id: "link_demo_office", url: "https://www.weather.gov/mtr/",
                                 title: "San Francisco Bay Area Weather Service", sender: .assistant,
                                 messageID: "\(weather)#1", runID: "run_demo_0", createdAt: ago(8.7)),
                ConversationLink(id: "link_demo_windy", url: "https://www.windy.com/?37.77,-122.42,10",
                                 sender: .user, messageID: "\(weather)#0", runID: "run_demo_0", createdAt: ago(9)),
            ]
        )
    }

    /// Text files in the demo project folder.
    static let demoProjectFiles: [String: String] = [
        "prices/index.html": """
            <!doctype html><meta name="viewport" content="width=device-width"><title>Prices</title>
            <style>body{font:18px system-ui;margin:32px;max-width:32em}h1{color:#1f7a3d}
            div{display:flex;justify-content:space-between;padding:10px 0;border-top:1px solid #ddd}</style>
            <h1>Prices</h1><div>Coffee <b>$4</b></div><div>Tea <b>$3</b></div><div>Total <b>$7</b></div>
            """,
        "forecast/saturday-hourly.csv": """
            time,temp_f,rain_chance,wind_mph
            08:00,56,0,6
            10:00,60,0,8
            12:00,63,0,10
            14:00,64,5,15
            16:00,62,5,17
            """,
        "forecast/fetch_forecast.py": """
            import json
            import urllib.request

            URL = "https://api.weather.gov/gridpoints/MTR/85,105/forecast/hourly"

            def saturday():
                with urllib.request.urlopen(URL) as response:
                    periods = json.load(response)["properties"]["periods"]
                return [p for p in periods if p["startTime"].startswith("2026-12-26")]
            """,
    ]

    /// What the demo's photos and files hold.
    static func demoFile(_ id: String) -> Data? {
        switch id {
        case "att_demo_page":
            return Data(demoPage.utf8)
        #if canImport(CoreGraphics) && canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        case "att_demo_radar":
            return DemoPictures.radar()
        #endif
        #if canImport(CoreGraphics) && canImport(CoreText)
        case "att_demo_rules":
            return DemoPictures.rules()
        #endif
        default:
            return nil
        }
    }

    static let demoPage = """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>Weekend Forecast</title>
        <style>
          :root { color-scheme: light dark; font-family: -apple-system, system-ui, sans-serif; }
          body { margin: 0; padding: 32px; background: Canvas; color: CanvasText; }
          h1 { font-size: 28px; margin: 0 0 4px; }
          p { color: GrayText; margin: 0 0 24px; }
          .days { display: grid; grid-template-columns: repeat(auto-fit, minmax(160px, 1fr)); gap: 16px; }
          .day { padding: 20px; border-radius: 16px; background: color-mix(in srgb, CanvasText 6%, Canvas); }
          .temp { font-size: 40px; font-weight: 600; }
        </style>
        </head>
        <body>
          <h1>Weekend Forecast</h1>
          <p>San Francisco, from the National Weather Service</p>
          <div class="days">
            <div class="day"><div>Saturday</div><div class="temp">64°</div><div>Sunny, breezy after 2 PM</div></div>
            <div class="day"><div>Sunday</div><div class="temp">59°</div><div>40% chance of afternoon showers</div></div>
          </div>
        </body>
        </html>
        """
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

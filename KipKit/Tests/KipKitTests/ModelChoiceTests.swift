import XCTest
@testable import KipKit

final class ModelChoiceTests: XCTestCase {
    func testModelListNamesModelsAndTheDefault() throws {
        let json = #"{"aliases":[{"alias":"f/claude","model":"claude-opus-4-5","name":"Claude Opus 4.5","provider_name":"Anthropic","default":false,"available":true},{"alias":"local/coder","model":"qwen3:14b","default":true,"available":false}],"default":"f/claude","config_default":"local/coder"}"#
        let list = try JSONDecoder().decode(ModelList.self, from: Data(json.utf8))
        XCTAssertEqual(list.defaultAlias, "f/claude")
        XCTAssertEqual(list.configDefaultAlias, "local/coder")
        XCTAssertEqual(list.defaultModel?.name, "Claude Opus 4.5")
        XCTAssertEqual(list.defaultModel?.provider, "Anthropic")
        XCTAssertEqual(list.defaultModel?.kind, .api)
        // An agent too old to name a model: its id stands in, and kind is inferred.
        XCTAssertEqual(list.model("local/coder")?.name, "qwen3:14b")
        XCTAssertEqual(list.model("local/coder")?.available, false)
        XCTAssertEqual(list.model("local/coder")?.kind, .local)
        XCTAssertEqual(list.model("local/coder")?.unavailableReason, "Not available right now.")
    }

    func testFullPlanloopModelsPayloadDecodesAndGroups() throws {
        let json = #"""
        {
          "default": "xai/grok-4",
          "config_default": "frontier/my-claude",
          "egress": {
            "providers": {
              "anthropic": { "models": ["claude-opus-4-5"] },
              "xai": { "models": ["grok-4"] }
            }
          },
          "subscription_agents": [
            {
              "id": "claude",
              "name": "Claude",
              "provider_name": "Claude Subscription",
              "available": true,
              "auth": "subscription",
              "alias": "agent/claude"
            },
            {
              "id": "codex",
              "name": "Codex",
              "provider_name": "Codex Subscription",
              "available": false,
              "auth": "none",
              "alias": "agent/codex",
              "why": "subscription agent agent/codex is not signed in or available in exeat right now. Sign in on the Mac (exeat login codex)."
            }
          ],
          "aliases": [
            {
              "alias": "local/qwen",
              "model": "qwen3:14b",
              "name": "qwen3:14b",
              "provider_name": "On this Mac",
              "default": false,
              "available": false,
              "why": "Start Ollama on your Mac to use this model.",
              "kind": "local",
              "source": "config",
              "base_url": "http://127.0.0.1:11434/v1"
            },
            {
              "alias": "frontier/my-claude",
              "model": "claude-opus-4-5",
              "name": "Claude Opus 4.5",
              "provider_name": "Anthropic",
              "default": false,
              "available": true,
              "kind": "api",
              "source": "config",
              "via": "exeat",
              "provider": "anthropic"
            },
            {
              "alias": "xai/grok-4",
              "model": "grok-4",
              "name": "Grok 4",
              "provider_name": "xAI",
              "default": true,
              "available": true,
              "kind": "api",
              "source": "discovered",
              "via": "exeat",
              "provider": "xai"
            },
            {
              "alias": "agent/claude",
              "model": "claude",
              "name": "Claude",
              "provider_name": "Claude Subscription",
              "default": false,
              "available": true,
              "kind": "subscription",
              "source": "subscription",
              "via": "exeat-agent",
              "agent": "claude",
              "auth": "subscription"
            },
            {
              "alias": "agent/codex",
              "model": "codex",
              "name": "Codex",
              "provider_name": "Codex Subscription",
              "default": false,
              "available": false,
              "why": "subscription agent agent/codex is not signed in or available in exeat right now. Sign in on the Mac (exeat login codex).",
              "kind": "subscription",
              "source": "subscription",
              "via": "exeat-agent",
              "agent": "codex",
              "auth": "subscription"
            }
          ]
        }
        """#
        let list = try JSONDecoder().decode(ModelList.self, from: Data(json.utf8))
        XCTAssertEqual(list.defaultAlias, "xai/grok-4")
        XCTAssertEqual(list.configDefaultAlias, "frontier/my-claude")
        XCTAssertEqual(list.egress?.providers, ["anthropic", "xai"])
        XCTAssertEqual(list.egress?.models["xai"], ["grok-4"])
        XCTAssertEqual(list.subscriptionAgents.map(\.id), ["claude", "codex"])

        // Groups always appear in display order: Subscriptions, API Models, On This Mac.
        XCTAssertEqual(list.groups.map(\.kind), [.subscription, .api, .local])
        XCTAssertEqual(list.groups[0].title, "Subscriptions")
        XCTAssertEqual(list.groups[0].models.map(\.alias), ["agent/claude", "agent/codex"])
        XCTAssertEqual(list.groups[1].title, "API Models")
        XCTAssertEqual(list.groups[1].models.map(\.alias), ["frontier/my-claude", "xai/grok-4"])
        XCTAssertEqual(list.groups[2].title, "On This Mac")
        XCTAssertEqual(list.groups[2].models.map(\.alias), ["local/qwen"])

        // Rich metadata decodes cleanly.
        let grok = try XCTUnwrap(list.model("xai/grok-4"))
        XCTAssertEqual(grok.modelID, "grok-4")
        XCTAssertEqual(grok.provider, "xAI")
        XCTAssertEqual(grok.providerSlug, "xai")
        XCTAssertEqual(grok.via, "exeat")
        XCTAssertEqual(grok.source, .discovered)
        XCTAssertNil(grok.unavailableReason)

        let claudeSub = try XCTUnwrap(list.model("agent/claude"))
        XCTAssertEqual(claudeSub.agent, "claude")
        XCTAssertEqual(claudeSub.auth, "subscription")
        XCTAssertEqual(claudeSub.via, "exeat-agent")
        XCTAssertEqual(claudeSub.source, .subscription)

        // Unavailable items surface plain-words reasons without leaking internal plumbing.
        let codexSub = try XCTUnwrap(list.model("agent/codex"))
        let codexReason = try XCTUnwrap(codexSub.unavailableReason)
        XCTAssertFalse(codexReason.lowercased().contains("exeat"))
        XCTAssertFalse(codexReason.lowercased().contains("planloop"))
        XCTAssertEqual(codexReason, "Sign in on your Mac to use this model.")

        // Already plain reasons are preserved verbatim.
        let local = try XCTUnwrap(list.model("local/qwen"))
        XCTAssertEqual(local.baseURL, "http://127.0.0.1:11434/v1")
        XCTAssertEqual(local.unavailableReason, "Start Ollama on your Mac to use this model.")
    }

    func testBackwardCompatibilityOmitsNewFieldsAndEmptyGroups() throws {
        let json = #"{"aliases":[{"alias":"a","model":"m1","default":false},{"alias":"b","model":"m2","default":true,"source":"future_source","kind":"future_kind"}]}"#
        let list = try JSONDecoder().decode(ModelList.self, from: Data(json.utf8))
        XCTAssertEqual(list.defaultAlias, "b")
        XCTAssertNil(list.configDefaultAlias)
        XCTAssertNil(list.egress)
        XCTAssertTrue(list.subscriptionAgents.isEmpty)
        // Unknown kind/source never fail decoding; empty groups are omitted.
        XCTAssertEqual(list.groups.map(\.kind), [.api])
        XCTAssertNil(list.model("b")?.source)
    }

    func testAnOlderAgentMarksTheDefaultOnItsRow() throws {
        let json = #"{"aliases":[{"alias":"a","model":"m1","default":false},{"alias":"b","model":"m2","default":true}]}"#
        let list = try JSONDecoder().decode(ModelList.self, from: Data(json.utf8))
        XCTAssertEqual(list.defaultAlias, "b")
    }

    func testModelEventsDecode() {
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"model.offer","conv":"conv_1","run":"run_1","tc":"tc_1","alias":"opus","name":"Claude Opus 4.5","provider":"Anthropic"}"#),
            .modelOffer(ModelOffer(conv: "conv_1", run: "run_1", id: "tc_1", alias: "opus", name: "Claude Opus 4.5"))
        )
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"conversation.model","conv":"conv_1","alias":"opus"}"#),
            .conversationModel(conv: "conv_1", alias: "opus")
        )
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"conversation.model","conv":"conv_1","alias":null}"#),
            .conversationModel(conv: "conv_1", alias: nil)
        )
        XCTAssertEqual(AgentEvent.decode(#"{"type":"models.default","default":"opus"}"#), .defaultModel("opus"))
    }

    func testConversationRowsCarryTheirModel() throws {
        struct List: Decodable { var conversations: [ConversationSummary] }
        let list = try JSONDecoder().decode(List.self, from: Data(#"{"conversations":[{"id":"conv_1","runs":1,"alias":"opus"},{"id":"conv_2","runs":0}]}"#.utf8))
        XCTAssertEqual(list.conversations.map(\.alias), ["opus", nil])
    }

    func testAgentClientSendsAliasesVerbatimOnAllEndpoints() async throws {
        final class CaptureProtocol: URLProtocol {
            static let lock = NSLock()
            nonisolated(unsafe) static var captured: [(method: String, path: String, body: [String: Any])] = []

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                let data: Data
                if let body = request.httpBody {
                    data = body
                } else if let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var buf = Data()
                    let chunk = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
                    defer { chunk.deallocate() }
                    while stream.hasBytesAvailable {
                        let n = stream.read(chunk, maxLength: 4096)
                        if n > 0 { buf.append(chunk, count: n) } else { break }
                    }
                    data = buf
                } else {
                    data = Data()
                }

                let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                let method = request.httpMethod ?? ""
                let path = request.url?.path ?? ""
                Self.lock.withLock {
                    Self.captured.append((method, path, json))
                }

                let responseBody = path.hasSuffix("/messages") ? #"{"run":"run_1"}"# : "{}"
                let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(responseBody.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }

            override func stopLoading() {}
        }

        CaptureProtocol.lock.withLock { CaptureProtocol.captured.removeAll() }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CaptureProtocol.self]
        let session = URLSession(configuration: config)
        let client = AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:9999")!, token: "tok"), session: session)

        try await client.setDefaultModel("agent/claude")
        try await client.setModel("xai/grok-4", for: "conv_1")
        _ = try await client.send("Hello", alias: "frontier/my-claude", to: "conv_1")
        _ = try await client.send("Plain", to: "conv_1")
        _ = try await client.send("With a file", attachments: ["att_1"], to: "conv_1")

        let calls = CaptureProtocol.lock.withLock { CaptureProtocol.captured }
        XCTAssertEqual(calls.count, 5)

        XCTAssertEqual(calls[0].method, "PUT")
        XCTAssertEqual(calls[0].path, "/v1/models/default")
        XCTAssertEqual(calls[0].body["alias"] as? String, "agent/claude")

        XCTAssertEqual(calls[1].method, "PUT")
        XCTAssertEqual(calls[1].path, "/v1/conversations/conv_1/model")
        XCTAssertEqual(calls[1].body["alias"] as? String, "xai/grok-4")

        XCTAssertEqual(calls[2].method, "POST")
        XCTAssertEqual(calls[2].path, "/v1/conversations/conv_1/messages")
        XCTAssertEqual(calls[2].body["alias"] as? String, "frontier/my-claude")
        XCTAssertEqual(calls[2].body["content"] as? String, "Hello")

        // Every message, with or without a model or attachments, carries this device's time zone
        // so reminders are set in it.
        for i in 2..<5 {
            XCTAssertEqual(calls[i].path, "/v1/conversations/conv_1/messages")
            XCTAssertEqual(calls[i].body["time_zone"] as? String, TimeZone.current.identifier)
            XCTAssertEqual(calls[i].body["client"] as? String, "kip")
        }
        XCTAssertNil(calls[3].body["alias"])
        XCTAssertEqual(calls[4].body["attachments"] as? [String], ["att_1"])
    }
}

@MainActor
final class ChatStoreModelTests: XCTestCase {
    private func demoStore() async -> ChatStore {
        let store = ChatStore.live(environment: ["KIP_DEMO": "1"])
        await store.refresh()
        return store
    }

    func testAConversationKeepsItsModelOrFollowsTheDefault() async {
        let store = await demoStore()
        XCTAssertTrue(store.canChooseModels)
        XCTAssertEqual(store.modelList.groups.map(\.kind), [.subscription, .api, .local])
        XCTAssertEqual(store.defaultModel?.name, "Claude Haiku 5.5")
        // The demo's "brew" conversation keeps Opus; the weather one follows the default.
        XCTAssertEqual(store.model(for: "conv_demo_brew")?.name, "Claude Opus 5.5")
        XCTAssertNil(store.ownModel(of: "conv_demo_weather"))
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.name, "Claude Haiku 5.5")

        await store.setModel("xai/grok-4", for: "conv_demo_weather")
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.name, "Grok 4")
        await store.setModel("agent/claude/claude-sonnet-5-5", for: "conv_demo_weather")
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.name, "Claude Sonnet 5.5")
        await store.setModel(nil, for: "conv_demo_weather")
        XCTAssertNil(store.ownModel(of: "conv_demo_weather"))

        await store.setDefaultModel("opus")
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.name, "Claude Opus 5.5")
        XCTAssertNil(store.alert)
    }

    func testUnavailableModelsCannotBeSelected() async {
        let store = await demoStore()
        await store.setDefaultModel("local")
        XCTAssertEqual(store.defaultModel?.alias, "haiku")

        await store.setModel("local", for: "conv_demo_weather")
        XCTAssertNil(store.ownModel(of: "conv_demo_weather"))

        await store.setModel("local", for: nil)
        XCTAssertNil(store.newMessageModel)
    }

    func testAnotherDevicesChangesArrive() async {
        let store = await demoStore()
        store.apply(.conversationModel(conv: "conv_demo_weather", alias: "opus"))
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.alias, "opus")
        store.apply(.defaultModel("xai/grok-4"))
        XCTAssertEqual(store.defaultModel?.alias, "xai/grok-4")
        XCTAssertEqual(store.model(for: "conv_demo_dentist")?.alias, "xai/grok-4")
    }

    func testSwitchCardComesOnceAndGoesWhenTapped() async {
        let store = await demoStore()
        let offer = ModelOffer(conv: "conv_demo_weather", run: "r", id: "tc_1", alias: "opus", name: "Claude Opus 5.5")
        store.apply(.modelOffer(offer))
        store.apply(.modelOffer(offer))
        XCTAssertEqual(store.modelOffers(in: "conv_demo_weather").map(\.id), ["tc_1"])
        // A model the Mac doesn't have isn't offered.
        store.apply(.modelOffer(ModelOffer(conv: "conv_demo_weather", run: "r", id: "tc_2", alias: "nope", name: "Nope")))
        XCTAssertEqual(store.modelOffers(in: "conv_demo_weather").count, 1)

        await store.accept(offer)
        XCTAssertTrue(store.modelOffers(in: "conv_demo_weather").isEmpty)
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.alias, "opus")

        store.apply(.modelOffer(ModelOffer(conv: "conv_demo_weather", run: "r", id: "tc_3", alias: "xai/grok-4", name: "Grok 4")))
        store.dismiss(store.modelOffers(in: "conv_demo_weather")[0])
        XCTAssertTrue(store.modelOffers(in: "conv_demo_weather").isEmpty)
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.alias, "opus", "Not Now changes nothing")
    }

    private let suggested = #"{"type":"model.offer","conv":"conv_demo_weather","run":"r1","tc":"tc_9","alias":"opus","name":"Claude Opus 5.5","provider":"Anthropic","suggested":true,"why":"hard","on_plan":false,"costs_more":true,"goes_online":false}"#

    func testASuggestedModelSaysWhyAndWhatItCosts() throws {
        guard case .modelOffer(let offer)? = AgentEvent.decode(suggested) else { return XCTFail("not an offer") }
        XCTAssertEqual(offer.suggestion, .init(need: .hard, costsMore: true))
        XCTAssertEqual(offer.suggestion?.words, "It\u{2019}s better at hard questions like this one. It costs more per message. It would answer from your next message.")
        XCTAssertEqual(ModelOffer.Suggestion(need: .code, isOnPlan: true, goesOnline: true).words,
                       "It\u{2019}s better at code, and it\u{2019}s on your plan. It doesn\u{2019}t run on your Mac, so this conversation would go online. It would answer from your next message.")
        // A reason from a newer Mac still reads.
        XCTAssertEqual(ModelOffer.Suggestion(need: nil).words, "It suits this better. It would answer from your next message.")
        // One you asked for has no reason.
        guard case .modelOffer(let asked)? = AgentEvent.decode(#"{"type":"model.offer","conv":"c","run":"r","tc":"t","alias":"opus","name":"Opus"}"#) else { return XCTFail("not an offer") }
        XCTAssertNil(asked.suggestion)
    }

    func testNotNowPutsASuggestionAwayForGood() async throws {
        let store = await demoStore()
        let event = try XCTUnwrap(AgentEvent.decode(suggested))
        store.apply(event)
        let offer = try XCTUnwrap(store.modelOffers(in: "conv_demo_weather").first)
        store.dismiss(offer)
        store.apply(event)
        XCTAssertTrue(store.modelOffers(in: "conv_demo_weather").isEmpty)
    }

    func testASuggestionGoesWhenYouWriteOnOrPutItAwayElsewhere() async throws {
        let store = await demoStore()
        store.apply(try XCTUnwrap(AgentEvent.decode(suggested)))
        store.apply(.run(RunInfo(id: "r2", conv: "conv_demo_weather", state: "running")))
        XCTAssertTrue(store.modelOffers(in: "conv_demo_weather").isEmpty)

        store.apply(try XCTUnwrap(AgentEvent.decode(suggested)))
        XCTAssertEqual(store.modelOffers(in: "conv_demo_weather").count, 1)
        store.apply(try XCTUnwrap(AgentEvent.decode(#"{"type":"model.dismissed","conv":"conv_demo_weather","tc":"tc_9"}"#)))
        XCTAssertTrue(store.modelOffers(in: "conv_demo_weather").isEmpty)
    }

    func testAnOpenedConversationBringsItsSuggestion() throws {
        let json = #"{"id":"conv_1","messages":[],"model_offer":{"type":"model.offer","conv":"conv_1","run":"r1","tc":"tc_9","alias":"opus","name":"Opus","suggested":true,"why":"pictures","on_plan":true}}"#
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.modelOffer?.suggestion, .init(need: .pictures, isOnPlan: true))
    }

    func testAModelPickedForANewMessageGoesWithIt() async {
        let store = await demoStore()
        await store.setModel("xai/grok-4", for: nil)
        XCTAssertEqual(store.model(for: nil)?.alias, "xai/grok-4")
        let conv = await store.send("Hello", in: nil)
        XCTAssertNotNil(conv)
        XCTAssertEqual(store.ownModel(of: conv)?.alias, "xai/grok-4")
        XCTAssertNil(store.newMessageModel)
    }
}

extension ModelChoiceTests {
    func testSubscriptionModelsAndLegacyGroupFallback() throws {
        let json = #"""
        {
          "subscription_agents": [
            {"id":"claude","group":"Claude Code","description":"Your subscription","models":[
              {"alias":"agent/claude/opus","model":"opus","name":"Claude Opus"},
              {"alias":"agent/claude/sonnet","model":"sonnet","name":"Claude Sonnet","agent_default":true}
            ]},
            {"agent":"codex"}
          ],
          "aliases":[
            {"alias":"agent/claude/sonnet","model":"sonnet","name":"Claude Sonnet","group":" Claude Code ","agent_default":true},
            {"alias":"agent/codex"}, {"alias":"agent/grok"}, {"alias":"agent/agy"},
            {"alias":"agent/antigravity"}, {"alias":"agent/claude","group":" "},
            {"alias":"local/model","group":"On this Mac"}
          ]
        }
        """#
        let list = try JSONDecoder().decode(ModelList.self, from: Data(json.utf8))
        XCTAssertEqual(list.models.map(\.groupLabel), ["Claude Code", "Codex", "Grok Build", "Antigravity", "Antigravity", "Claude Code", "On This Mac"])
        XCTAssertEqual(list.models.filter(\.agentDefault).map(\.alias), ["agent/claude/sonnet"])
        XCTAssertEqual(list.model("agent/codex")?.displayName, "Codex")
        let summary = try XCTUnwrap(list.subscriptionAgents.first)
        XCTAssertEqual(summary.group, "Claude Code")
        XCTAssertEqual(summary.description, "Your subscription")
        XCTAssertEqual(summary.models.map(\.modelID), ["opus", "sonnet"])
        XCTAssertEqual(summary.models.map(\.agentDefault), [false, true])
        XCTAssertEqual(summary.models.last?.id, "agent/claude/sonnet")
        XCTAssertEqual(list.subscriptionAgents.last?.models, [])
    }

    func testVariantFilteringUsesEveryFieldAndPreservesLookup() {
        let models = [
            AgentModel(alias: "one:BATCH", name: "One"),
            AgentModel(alias: "two", modelID: "deepseek-v4.1-flash-1214:Tee", name: "Two"),
            AgentModel(alias: "three", name: "Grok 4.7:Batch"),
            AgentModel(alias: "four", name: "Four"),
        ]
        let list = ModelList(models: models, defaultAlias: "one:BATCH")
        let catalog = ModelPickerCatalog(models: models, selectedAlias: list.defaultAlias)
        XCTAssertEqual(list.defaultModel, models.first)
        XCTAssertEqual(catalog.primarySections.flatMap(\.models), [models[3]])
        XCTAssertTrue(catalog.olderSections.isEmpty)
        XCTAssertTrue(catalog.matching("batch").isEmpty)
    }

    func testDuplicatesByNameOrIDAcrossAPIProviders() {
        let models = [
            AgentModel(alias: "agent/claude/opus", name: "Claude Opus 5.5"),
            AgentModel(alias: "anthropic/opus", modelID: "claude-opus-5-5", name: "Claude Opus 5.5"),
            AgentModel(alias: "openai/astra", name: "GPT Astra"),
            AgentModel(alias: "xai/grok", modelID: "grok-5", name: "Grok 5"),
            AgentModel(alias: "openrouter/opus", modelID: "anthropic/claude-opus-5.5", name: "Opus"),
            AgentModel(alias: "openrouter/astra", name: "gpt-astra"),
            AgentModel(alias: "openrouter/grok", modelID: "x-ai/grok-5", name: "Grok"),
            AgentModel(alias: "openrouter/unique", name: "Unique"),
        ]
        let catalog = ModelPickerCatalog(models: models)
        XCTAssertEqual(catalog.primarySections.flatMap(\.models), Array(models.prefix(4)) + [models[7]])
        let selected = ModelPickerCatalog(models: models, selectedAlias: "openrouter/astra")
        XCTAssertEqual(selected.matching("astra").flatMap(\.models), [models[2], models[5]])
    }

    func testLegacyAndSnapshotBucketingWithSelectionAndAllOlderSafeguards() {
        let legacyVersions = ["4.5", "4-5", "4.6", "4-6", "4.7", "4-7", "4.8", "4-8", "3.5", "3-5", "3.7", "3-7", "2.5", "2.0"]
        let older = legacyVersions.map { AgentModel(alias: "version-" + $0, name: "Model " + $0) } + [
            AgentModel(alias: "a", modelID: "opus-20250514", name: "Snapshot"),
            AgentModel(alias: "b-2025-10-01", name: "Snapshot"),
            AgentModel(alias: "c", name: "Flash-1214"),
            AgentModel(alias: "d-0919", name: "Flash"),
        ]
        let primary = ["Claude 5.5", "Claude 5-5", "GPT 6.2", "Grok 4", "Gemini 4 Neon"].map { AgentModel(alias: $0, name: $0) }
        let catalog = ModelPickerCatalog(models: older + primary)
        XCTAssertEqual(catalog.primarySections.flatMap(\.models), primary)
        XCTAssertEqual(catalog.olderSections.flatMap(\.models), older)
        XCTAssertEqual(catalog.matching("2025").flatMap(\.models).map(\.alias), ["a", "b-2025-10-01"])
        let selected = ModelPickerCatalog(models: older + primary, selectedAlias: "a")
        XCTAssertEqual(selected.primarySections.flatMap(\.models).count, primary.count + 1)
        XCTAssertFalse(selected.olderSections.flatMap(\.models).contains { $0.alias == "a" })
        let allOlder = ModelPickerCatalog(models: older)
        XCTAssertEqual(allOlder.primarySections.flatMap(\.models), older)
        XCTAssertTrue(allOlder.olderSections.isEmpty)
    }

    func testProviderOrderingAndMultiFieldSearch() {
        let subscriptions = ["Other", "Antigravity", "Grok Build", "Codex", "Claude Code"].map {
            AgentModel(alias: "agent/" + $0, name: $0, group: $0)
        }
        let providers = ["Other API", "groq", "google", "xai", "openai", "anthropic", "openrouter"].map {
            AgentModel(alias: $0, name: $0, provider: $0)
        }
        let older = AgentModel(alias: "personal", modelID: "special-20250514", name: "Long Name 4.5", provider: "My account", group: "Anthropic")
        let catalog = ModelPickerCatalog(models: [older, AgentModel(alias: "local", name: "Coder")] + providers + subscriptions)
        XCTAssertEqual(catalog.primarySections.map(\.title), [
            "Claude Code", "Codex", "Grok Build", "Antigravity", "Other", "Anthropic", "OpenAI", "xAI",
            "Gemini", "Groq", "Other API", "OpenRouter", "On This Mac",
        ])
        XCTAssertEqual(catalog.matching(" NAME   PeRs SPEC anthro ACCOUNT 4.5 ").flatMap(\.models), [older])
        XCTAssertTrue(catalog.matching("special codex").isEmpty)
    }

    func testUnavailableDirectCopyKeepsTheUsableOpenRouterCopy() {
        let direct = AgentModel(alias: "anthropic/sonnet", modelID: "claude-sonnet-5-5", name: "Claude Sonnet 5.5",
                                provider: "Anthropic", available: false, why: "Add an Anthropic key on your Mac.")
        let router = AgentModel(alias: "openrouter/anthropic/claude-sonnet-5.5", modelID: "anthropic/claude-sonnet-5.5",
                                name: "Claude Sonnet 5.5", provider: "OpenRouter")
        let catalog = ModelPickerCatalog(models: [direct, router])
        let shown = catalog.primarySections.flatMap(\.models)
        XCTAssertTrue(shown.contains(router), "the usable OpenRouter copy stays when the direct provider is inactive")
        XCTAssertTrue(shown.contains(direct), "the inactive direct copy stays, dimmed")
        XCTAssertEqual(catalog.matching("sonnet").flatMap(\.models), [direct, router])

        // With the direct copy usable, the OpenRouter duplicate is still hidden.
        let activeDirect = AgentModel(alias: "anthropic/sonnet", modelID: "claude-sonnet-5-5", name: "Claude Sonnet 5.5",
                                      provider: "Anthropic")
        XCTAssertEqual(ModelPickerCatalog(models: [activeDirect, router]).primarySections.flatMap(\.models), [activeDirect])
    }

    func testAllOlderSafeguardCountsOnlyAvailableModels() {
        let olderUsable = AgentModel(alias: "anthropic/opus-4-5", modelID: "claude-opus-4-5", name: "Claude Opus 4.5",
                                     provider: "Anthropic")
        let newerUnavailable = AgentModel(alias: "anthropic/opus-5-5", modelID: "claude-opus-5-5", name: "Claude Opus 5.5",
                                          provider: "Anthropic", available: false)
        let catalog = ModelPickerCatalog(models: [olderUsable, newerUnavailable])
        XCTAssertTrue(catalog.primarySections.flatMap(\.models).contains(olderUsable),
                      "a usable older model stays up front when the only newer model is unavailable")
        XCTAssertFalse(catalog.olderSections.flatMap(\.models).contains(olderUsable))

        // A usable newer model still tucks the older one away.
        let newerUsable = AgentModel(alias: "anthropic/opus-5-5", modelID: "claude-opus-5-5", name: "Claude Opus 5.5",
                                     provider: "Anthropic")
        let tucked = ModelPickerCatalog(models: [olderUsable, newerUsable])
        XCTAssertEqual(tucked.primarySections.flatMap(\.models), [newerUsable])
        XCTAssertEqual(tucked.olderSections.flatMap(\.models), [olderUsable])
    }

    func testMalformedNestedSubscriptionModelDoesNotDropTheAgents() throws {
        let json = #"""
        {
          "subscription_agents": [
            {"id":"claude","group":"Claude Code","models":[
              {"alias":"agent/claude/opus","model":"opus","name":"Claude Opus 5.5"},
              {"name":"No alias or model"},
              "not an object",
              {"model":"claude-sonnet-5-5","agent_default":true},
              {"alias":"agent/claude/haiku"}
            ]},
            {"id":"codex","models":{"unexpected":"shape"}}
          ],
          "aliases":[]
        }
        """#
        let list = try JSONDecoder().decode(ModelList.self, from: Data(json.utf8))
        XCTAssertEqual(list.subscriptionAgents.map(\.id), ["claude", "codex"])
        let claude = try XCTUnwrap(list.subscriptionAgents.first)
        XCTAssertEqual(claude.models.map(\.alias), ["agent/claude/opus", "claude-sonnet-5-5", "agent/claude/haiku"])
        XCTAssertEqual(claude.models[1].name, "claude-sonnet-5-5")
        XCTAssertTrue(claude.models[1].agentDefault)
        XCTAssertEqual(claude.models[2].modelID, "agent/claude/haiku")
        XCTAssertEqual(list.subscriptionAgents.last?.models, [])
    }

    func testSubscriptionModelsNeverMarkedAvailableByAPIKeyAlone() throws {
        XCTAssertEqual(ModelKind.subscription.badgeTitle, "Subscription")
        XCTAssertEqual(ModelKind.api.badgeTitle, "API")
        XCTAssertEqual(ModelKind.local.badgeTitle, "On This Mac")

        let apiKeyMasquerade = AgentModel(
            alias: "agent/claude/opus",
            modelID: "claude-opus-5-5",
            name: "Claude Opus 5.5",
            available: true,
            kind: .subscription,
            source: .subscription,
            agent: "claude",
            auth: "api_key"
        )
        XCTAssertFalse(apiKeyMasquerade.isSubscriptionAuthActive)
        XCTAssertFalse(apiKeyMasquerade.effectiveAvailable)
        XCTAssertEqual(apiKeyMasquerade.unavailableReason, "Sign in on your Mac to use this model.")

        let agyModel = AgentModel(
            alias: "agent/agy/gemini-2.5-pro",
            modelID: "gemini-2.5-pro",
            name: "Gemini 2.5 Pro",
            available: true,
            kind: .subscription,
            source: .subscription,
            agent: "agy",
            auth: "subscription"
        )
        let rawList = ModelList(
            models: [
                apiKeyMasquerade,
                agyModel,
                AgentModel(alias: "sonnet", modelID: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", provider: "Anthropic"),
            ],
            defaultAlias: "sonnet",
            subscriptionAgents: [
                SubscriptionAgentSummary(id: "agy", name: "Antigravity", available: true, auth: "subscription", group: "Antigravity")
            ]
        )
        let codingAgents = CodingAgentList(agents: [
            CodingAgent(id: "claude", name: "Claude Code", added: true, signedIn: true, subscriptionSignedIn: false, state: .added),
            CodingAgent(id: "agy", name: "Antigravity", added: true, signedIn: false, subscriptionSignedIn: true, state: .added),
        ])
        let reconciled = rawList.reconciling(codingAgents: codingAgents)
        XCTAssertFalse(reconciled.models[0].effectiveAvailable)
        XCTAssertTrue(reconciled.models[1].effectiveAvailable)
        XCTAssertTrue(reconciled.models[2].effectiveAvailable)
        XCTAssertEqual(reconciled.models[1].groupLabel, "Antigravity")

        // When codingAgents reports subscriptionSignedIn == false for agy, reconciling marks agy unavailable too.
        let unauthedAgents = CodingAgentList(agents: [
            CodingAgent(id: "agy", name: "Antigravity", added: true, signedIn: true, subscriptionSignedIn: false, state: .added),
        ])
        let reconciledAgyOff = rawList.reconciling(codingAgents: unauthedAgents)
        XCTAssertFalse(reconciledAgyOff.models[1].effectiveAvailable)
        XCTAssertEqual(reconciledAgyOff.models[1].unavailableReason, "Sign in on your Mac to use this model.")
    }

    func testReconcilingHandlesDuplicateAgentIDsWithoutCrashing() {
        let agyModel = AgentModel(
            alias: "agent/agy/gemini-2.5-pro",
            modelID: "gemini-2.5-pro",
            name: "Gemini 2.5 Pro",
            available: true,
            kind: .subscription,
            source: .subscription,
            agent: "agy",
            auth: "subscription"
        )
        let list = ModelList(
            models: [agyModel],
            defaultAlias: "agent/agy/gemini-2.5-pro",
            subscriptionAgents: [
                SubscriptionAgentSummary(id: "agy", name: "Antigravity", available: true, auth: "subscription"),
                SubscriptionAgentSummary(id: "agy", name: "Antigravity", available: true, auth: "subscription"),
            ]
        )
        let duplicateAgents = CodingAgentList(agents: [
            CodingAgent(id: "agy", name: "Antigravity", added: true, signedIn: false, subscriptionSignedIn: false, state: .added),
            CodingAgent(id: "agy", name: "Antigravity", added: true, signedIn: false, subscriptionSignedIn: true, state: .added),
        ])
        let reconciled = list.reconciling(codingAgents: duplicateAgents)
        XCTAssertEqual(reconciled.models.count, 1)
        XCTAssertTrue(reconciled.models[0].effectiveAvailable, "latest duplicate entry wins without crashing")
    }

    func testADefaultModelSaysWhichSignInItNeeds() throws {
        let json = #"""
        {"default":"agent/claude/claude-sonnet-5-5","aliases":[
          {"alias":"agent/claude/claude-sonnet-5-5","name":"Claude Sonnet 5.5","kind":"subscription","agent":"claude","available":false,"needs":"sign_in","why":"Sign in to Claude Code in Kip on your Mac to use it."},
          {"alias":"agent/codex","name":"Codex","kind":"subscription","available":false,"needs":"add","why":"Codex isn't added on your Mac yet."},
          {"alias":"agent/grok/grok-build","name":"Grok Build","kind":"subscription","available":true,"auth":"subscription"},
          {"alias":"local/qwen","name":"Qwen","kind":"local","available":false}
        ]}
        """#
        let list = try JSONDecoder().decode(ModelList.self, from: Data(json.utf8))
        let claude = try XCTUnwrap(list.defaultModel)
        XCTAssertEqual(claude.signInAgentID, "claude")
        XCTAssertEqual(claude.unavailableReason, "Sign in to Claude Code in Kip on your Mac to use it.")
        XCTAssertNil(list.model("agent/codex")?.signInAgentID, "it has to be added first")
        XCTAssertNil(list.model("agent/grok/grok-build")?.signInAgentID)
        XCTAssertNil(list.model("local/qwen")?.signInAgentID)
    }

    // MARK: New models without an app update

    /// The Mac lists a few and keeps the rest for a search.
    private func catalogWithMore() throws -> ModelList {
        let json = #"""
        {"default":"openrouter/anthropic/claude-opus-5.6","aliases":[
          {"alias":"openrouter/anthropic/claude-opus-5.6","model":"anthropic/claude-opus-5.6","name":"Claude Opus 5.6","kind":"api","provider":"openrouter","provider_name":"OpenRouter","available":true,"legacy":false},
          {"alias":"openrouter/maker/line-4.5","model":"maker/line-4.5","name":"Line 4.5","kind":"api","provider":"openrouter","provider_name":"OpenRouter","available":true,"legacy":false},
          {"alias":"openrouter/maker/line-9","model":"maker/line-9","name":"Line 9","kind":"api","provider":"openrouter","provider_name":"OpenRouter","available":true,"legacy":true}
        ],"more":[
          {"alias":"openrouter/anthropic/claude-opus-5.6","model":"anthropic/claude-opus-5.6","name":"Claude Opus 5.6","kind":"api","provider":"openrouter","provider_name":"OpenRouter","available":true},
          {"name":"a row with no alias"},
          {"alias":"openrouter/zorblax/quux-9","model":"zorblax/quux-9","name":"Quux 9","kind":"api","provider":"openrouter","provider_name":"OpenRouter","available":true,"legacy":false}
        ]}
        """#
        return try JSONDecoder().decode(ModelList.self, from: Data(json.utf8))
    }

    func testModelsOnlyASearchFindsAreFoundAndCanBePicked() throws {
        let list = try catalogWithMore()
        XCTAssertEqual(list.models.count, 4, "each once, and a row that can't be read is skipped")
        let quux = "openrouter/zorblax/quux-9"
        XCTAssertEqual(list.model(quux)?.effectiveAvailable, true)

        let catalog = ModelPickerCatalog(models: list.models)
        let listed = (catalog.primarySections + catalog.olderSections).flatMap(\.models).map(\.alias)
        XCTAssertFalse(listed.contains(quux), "the list stays short")
        XCTAssertEqual(catalog.matching("quux").flatMap(\.models).map(\.alias), [quux])

        let picked = ModelPickerCatalog(models: list.models, selectedAlias: quux)
        XCTAssertTrue(picked.primarySections.flatMap(\.models).contains { $0.alias == quux })
    }

    func testTheMacsWordOnWhatIsOlderComesBeforeTheName() throws {
        let catalog = ModelPickerCatalog(models: try catalogWithMore().models)
        let primary = catalog.primarySections.flatMap(\.models).map(\.alias)
        XCTAssertTrue(primary.contains("openrouter/maker/line-4.5"), "looks old by its number, but isn't")
        XCTAssertEqual(catalog.olderSections.flatMap(\.models).map(\.alias), ["openrouter/maker/line-9"])
    }

    func testAnEarlierMacStillGivesItsList() throws {
        let json = #"{"aliases":[{"alias":"local/qwen","name":"Qwen","kind":"local","available":true}],"more":"?"}"#
        let list = try JSONDecoder().decode(ModelList.self, from: Data(json.utf8))
        XCTAssertEqual(list.models.map(\.alias), ["local/qwen"])
        XCTAssertNil(list.models[0].isOlder)
    }
}

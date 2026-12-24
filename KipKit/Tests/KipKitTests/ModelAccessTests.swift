import Foundation
import XCTest
@testable import KipKit

/// Settings › Models: keys by service, plans by name, and when a chat names its model (kip#195).
final class ModelAccessTests: XCTestCase {
    func testKeysDecodeAndOpenRouterComesFirst() throws {
        let json = #"""
        {"keys":[
          {"id":"anthropic","title":"Anthropic","help":"Create one at console.anthropic.com.","prefix":"sk-ant-api","saved":true,"usable":false,"detail":"no longer accepted"},
          {"id":"newcomer","title":"Newcomer","prefix":"","saved":false},
          {"id":"groq","title":"Groq","saved":false,"usable":false},
          {"id":"openrouter","title":"OpenRouter","prefix":"sk-or-","saved":true}
        ]}
        """#
        let keys = ModelKey.ordered(try JSONDecoder().decode(ModelKeyList.self, from: Data(json.utf8)).keys)
        XCTAssertEqual(keys.map(\.id), ["openrouter", "anthropic", "groq", "newcomer"])
        XCTAssertTrue(keys[0].usable, "an answer that doesn't say counts as working")
        XCTAssertTrue(keys[1].saved)
        XCTAssertFalse(keys[1].usable)
        XCTAssertNil(keys[3].prefix)
    }

    func testAPlanIsReadyOnlyOnItsOwnSignIn() {
        let none = ModelList(models: [], defaultAlias: nil)
        func state(_ id: String, _ agent: CodingAgent?, _ models: ModelList? = nil) -> ModelPlan.State {
            ModelPlan.plan(id)!.state(agents: agent.map { CodingAgentList(agents: [$0]) }, models: models ?? none)
        }
        XCTAssertEqual(state("claude", nil), .notSignedIn)
        XCTAssertEqual(state("claude", CodingAgent(id: "claude", name: "Claude Code", added: true, signedIn: true,
                                                   subscriptionSignedIn: false, state: .added)), .notSignedIn, "a key isn't the plan")
        XCTAssertEqual(state("claude", CodingAgent(id: "claude", name: "Claude Code", added: true,
                                                   subscriptionSignedIn: true, state: .added)), .ready)
        XCTAssertEqual(state("claude", CodingAgent(id: "claude", name: "Claude Code",
                                                   subscriptionSignedIn: true, state: .notAdded)), .needsSetUp)
        XCTAssertEqual(state("claude", CodingAgent(id: "claude", name: "Claude Code", state: .adding)), .gettingReady)
        XCTAssertEqual(state("claude", CodingAgent(id: "claude", name: "Claude Code", state: .failed)), .failed)
        // Grok Build doesn't say whether the account is signed in; its models do.
        let grok = CodingAgent(id: "grok", name: "Grok Build", added: true, signedIn: true, state: .added)
        XCTAssertEqual(state("grok", grok), .notSignedIn)
        let account = ModelList(models: [], defaultAlias: nil, subscriptionAgents: [
            SubscriptionAgentSummary(id: "grok", name: "Grok Build", available: true, auth: "subscription", group: "Grok Build", models: []),
        ])
        XCTAssertEqual(state("grok", grok, account), .ready)
    }

    func testAChatNamesItsModelOnlyWhenItMatters() {
        let haiku = AgentModel(alias: "haiku", name: "Haiku")
        let opus = AgentModel(alias: "opus", name: "Opus")
        let gone = AgentModel(alias: "gone", name: "Gone", available: false)
        let list = ModelList(models: [haiku, opus, gone], defaultAlias: "haiku")
        XCTAssertNil(list.modelWorthShowing(own: nil), "the default says nothing")
        XCTAssertNil(list.modelWorthShowing(own: haiku), "picked, but the same as the default")
        XCTAssertEqual(list.modelWorthShowing(own: opus)?.alias, "opus")
        XCTAssertEqual(list.modelWorthShowing(own: gone)?.alias, "gone")
        XCTAssertEqual(ModelList(models: [gone], defaultAlias: "gone").modelWorthShowing(own: nil)?.alias, "gone",
                       "the default can't be reached")
        XCTAssertNil(ModelList(models: [], defaultAlias: nil).modelWorthShowing(own: nil))
    }

    @MainActor
    func testTheCodingToolOfferComesFromTheMacAndGoesWhenAnswered() async throws {
        let event = AgentEvent.decode(#"{"type":"coding_agents.offer","conv":"c1","run":"r1"}"#)
        XCTAssertEqual(event, .codingToolOffer(conv: "c1"))
        let store = ChatStore.live(environment: ["KIP_DEMO": "1"])
        store.apply(try XCTUnwrap(event))
        store.apply(.codingToolOffer(conv: "c2"))
        XCTAssertEqual(store.codingToolOffers, ["c1", "c2"])
        store.dismissCodingToolOffers()
        XCTAssertTrue(store.codingToolOffers.isEmpty, "answered once, gone everywhere")
    }

    func testTheModelsAKeyBrings() {
        let list = ModelList(models: [
            AgentModel(alias: "openrouter/anthropic/claude-x", name: "Claude X", kind: .api, providerSlug: "openrouter"),
            AgentModel(alias: "openrouter/qwen/q", name: "Q", kind: .api),
            AgentModel(alias: "anthropic/claude-x", name: "Claude X", kind: .api, providerSlug: "anthropic"),
            AgentModel(alias: "agent/claude/x", name: "X", kind: .subscription, agent: "claude"),
        ], defaultAlias: nil)
        XCTAssertEqual(list.models(fromKey: "openrouter").map(\.alias), ["openrouter/anthropic/claude-x", "openrouter/qwen/q"])
        XCTAssertEqual(list.models(fromKey: "anthropic").map(\.alias), ["anthropic/claude-x"])
        XCTAssertEqual(list.models(fromPlan: "claude").map(\.alias), ["agent/claude/x"])
    }

    func testAKeySaysWhatItIsFor() throws {
        let json = #"""
        {"keys":[
          {"id":"openrouter","title":"OpenRouter","used_for":"model","saved":false},
          {"id":"groq","title":"Groq","saved":false},
          {"id":"tavily","title":"Tavily","used_for":"search","saved":true},
          {"id":"later","title":"Later","used_for":"pictures","saved":true}
        ]}
        """#
        let keys = try JSONDecoder().decode(ModelKeyList.self, from: Data(json.utf8)).keys
        XCTAssertEqual(keys.map(\.usedFor), [.models, .models, .search, .other])
    }

    /// A search key is not something to answer with, and never shows among the models' keys.
    @MainActor
    func testSearchServicesStayApartFromModels() async throws {
        let store = ChatStore.live(environment: ["KIP_DEMO": "1"])
        await store.refresh()
        await store.loadWebSearch()
        XCTAssertEqual(store.searchKeys?.map(\.id), ["tavily", "exa", "brave"])
        XCTAssertEqual(store.searchKey?.id, "tavily")
        XCTAssertFalse(try XCTUnwrap(store.modelKeys).contains { $0.usedFor != .models })
    }
}

import XCTest
@testable import KipKit

final class ModelChoiceTests: XCTestCase {
    func testModelListNamesModelsAndTheDefault() throws {
        let json = #"{"aliases":[{"alias":"f/claude","model":"claude-opus-4-5","name":"Claude Opus 4.5","provider_name":"Anthropic","default":false,"available":true},{"alias":"local/coder","model":"qwen3:14b","default":true,"available":false}],"default":"f/claude","config_default":"local/coder"}"#
        let list = try JSONDecoder().decode(ModelList.self, from: Data(json.utf8))
        XCTAssertEqual(list.defaultAlias, "f/claude")
        XCTAssertEqual(list.defaultModel?.name, "Claude Opus 4.5")
        XCTAssertEqual(list.defaultModel?.provider, "Anthropic")
        // An agent too old to name a model: its id stands in.
        XCTAssertEqual(list.model("local/coder")?.name, "qwen3:14b")
        XCTAssertEqual(list.model("local/coder")?.available, false)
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
        XCTAssertEqual(store.defaultModel?.name, "Claude Haiku 4.5")
        // The demo's "brew" conversation keeps Opus; the weather one follows the default.
        XCTAssertEqual(store.model(for: "conv_demo_brew")?.name, "Claude Opus 4.5")
        XCTAssertNil(store.ownModel(of: "conv_demo_weather"))
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.name, "Claude Haiku 4.5")

        await store.setModel("grok", for: "conv_demo_weather")
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.name, "Grok 4")
        await store.setModel(nil, for: "conv_demo_weather")
        XCTAssertNil(store.ownModel(of: "conv_demo_weather"))

        await store.setDefaultModel("opus")
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.name, "Claude Opus 4.5")
        XCTAssertNil(store.alert)
    }

    func testAnotherDevicesChangesArrive() async {
        let store = await demoStore()
        store.apply(.conversationModel(conv: "conv_demo_weather", alias: "opus"))
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.alias, "opus")
        store.apply(.defaultModel("grok"))
        XCTAssertEqual(store.defaultModel?.alias, "grok")
        XCTAssertEqual(store.model(for: "conv_demo_dentist")?.alias, "grok")
    }

    func testSwitchCardComesOnceAndGoesWhenTapped() async {
        let store = await demoStore()
        let offer = ModelOffer(conv: "conv_demo_weather", run: "r", id: "tc_1", alias: "opus", name: "Claude Opus 4.5")
        store.apply(.modelOffer(offer))
        store.apply(.modelOffer(offer))
        XCTAssertEqual(store.modelOffers(in: "conv_demo_weather").map(\.id), ["tc_1"])
        // A model the Mac doesn't have isn't offered.
        store.apply(.modelOffer(ModelOffer(conv: "conv_demo_weather", run: "r", id: "tc_2", alias: "nope", name: "Nope")))
        XCTAssertEqual(store.modelOffers(in: "conv_demo_weather").count, 1)

        await store.accept(offer)
        XCTAssertTrue(store.modelOffers(in: "conv_demo_weather").isEmpty)
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.alias, "opus")

        store.apply(.modelOffer(ModelOffer(conv: "conv_demo_weather", run: "r", id: "tc_3", alias: "grok", name: "Grok 4")))
        store.dismiss(store.modelOffers(in: "conv_demo_weather")[0])
        XCTAssertTrue(store.modelOffers(in: "conv_demo_weather").isEmpty)
        XCTAssertEqual(store.model(for: "conv_demo_weather")?.alias, "opus", "Not Now changes nothing")
    }

    func testAModelPickedForANewMessageGoesWithIt() async {
        let store = await demoStore()
        await store.setModel("grok", for: nil)
        XCTAssertEqual(store.model(for: nil)?.alias, "grok")
        let conv = await store.send("Hello", in: nil)
        XCTAssertNotNil(conv)
        XCTAssertEqual(store.ownModel(of: conv)?.alias, "grok")
        XCTAssertNil(store.newMessageModel)
    }
}

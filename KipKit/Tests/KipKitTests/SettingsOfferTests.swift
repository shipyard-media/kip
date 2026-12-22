import XCTest
@testable import KipKit

/// Kip changing its own settings from a conversation (kip#99): the card, Change, Not Now, and
/// what another device's tap does here.
@MainActor
final class SettingsOfferTests: XCTestCase {
    private let limit = SettingsChange(setting: "daily_limit", label: "Daily limit", from: "2M tokens", to: "3M tokens")
    private let agent = SettingsChange(setting: "default_coding_agent", label: "Default coding agent", from: "Grok Build", to: "Claude Code")

    private func makeStore(_ agent: FakeAgent) async -> ChatStore {
        let store = ChatStore(service: agent, address: DemoAgent.address)
        await store.refresh()
        return store
    }

    func testTheMacsEventsDecode() {
        let offer = AgentEvent.decode(#"{"type":"settings.offer","conv":"a","run":"run_1","tc":"tc_1","changes":[{"setting":"daily_limit","label":"Daily limit","value":3000000,"from":"2M tokens","to":"3M tokens"}]}"#)
        XCTAssertEqual(offer, .settingsOffer(SettingsOffer(conv: "a", run: "run_1", id: "tc_1", changes: [limit])))

        let applied = AgentEvent.decode(#"{"type":"settings.applied","conv":"a","run":"","tc":"tc_1","ok":true,"changes":[{"setting":"daily_limit","label":"Daily limit","value":3000000,"from":"2M tokens","to":"3M tokens"}]}"#)
        XCTAssertEqual(applied, .settingsApplied(conv: "a", id: "tc_1", result: SettingsOfferResult(ok: true, changes: [limit])))

        let failed = AgentEvent.decode(#"{"type":"settings.applied","conv":"a","tc":"tc_1","ok":false,"changes":[],"error":"Choose an amount between 10K and 1B tokens."}"#)
        XCTAssertEqual(failed, .settingsApplied(conv: "a", id: "tc_1", result: SettingsOfferResult(
            ok: false, changes: [], error: "Choose an amount between 10K and 1B tokens.")))

        XCTAssertEqual(AgentEvent.decode(#"{"type":"settings.dismissed","conv":"a","tc":"tc_1"}"#),
                       .settingsDismissed(conv: "a", id: "tc_1"))
        // A card with nothing on it isn't shown.
        XCTAssertNil(AgentEvent.decode(#"{"type":"settings.offer","conv":"a","tc":"tc_2","changes":[]}"#))
    }

    func testTheCardComesOnceAndChangeAppliesWhatTheMacOffered() async {
        let fake = FakeAgent()
        fake.settingsResult = SettingsOfferResult(ok: true, changes: [limit, agent])
        let store = await makeStore(fake)
        let offer = SettingsOffer(conv: "a", run: "r", id: "tc_1", changes: [limit, agent])
        store.apply(.settingsOffer(offer))
        store.apply(.settingsOffer(offer))
        XCTAssertEqual(store.settingsOffers(in: "a").map(\.id), ["tc_1"])
        XCTAssertEqual(store.settingsOffers(in: "a").first?.state, .waiting)

        let revision = store.codingAgentsRevision
        await store.accept(store.settingsOffers(in: "a")[0])
        XCTAssertTrue(fake.calls.contains("applySettings a tc_1"))
        XCTAssertEqual(store.settingsOffers(in: "a").first?.state, .changed)
        XCTAssertEqual(store.codingAgentsRevision, revision + 1, "Settings reads the agents again")

        // Done puts a changed card away without asking the Mac to dismiss it.
        await store.dismiss(store.settingsOffers(in: "a")[0])
        XCTAssertTrue(store.settingsOffers(in: "a").isEmpty)
        XCTAssertFalse(fake.calls.contains { $0.hasPrefix("dismissSettings") })
    }

    func testAFailureSaysWhyAndChangeCanBeTriedAgain() async {
        let fake = FakeAgent()
        fake.settingsError = AgentError.server(409, "That model isn't set up on this Mac.")
        let store = await makeStore(fake)
        store.apply(.settingsOffer(SettingsOffer(conv: "a", run: "r", id: "tc_1", changes: [limit, agent])))
        await store.accept(store.settingsOffers(in: "a")[0])
        guard case .failed(let why)? = store.settingsOffers(in: "a").first?.state else {
            return XCTFail("the card should say why")
        }
        XCTAssertFalse(why.isEmpty)

        fake.settingsError = nil
        // One setting changed and the next didn't: the card keeps both for Try Again.
        fake.settingsResult = SettingsOfferResult(ok: false, changes: [limit], error: "Choose an amount between 10K and 1B tokens.")
        await store.accept(store.settingsOffers(in: "a")[0])
        XCTAssertEqual(store.settingsOffers(in: "a").first?.state, .failed("Choose an amount between 10K and 1B tokens."))
        XCTAssertEqual(store.settingsOffers(in: "a").first?.changes, [limit, agent])

        fake.settingsResult = SettingsOfferResult(ok: true, changes: [limit])
        await store.accept(store.settingsOffers(in: "a")[0])
        XCTAssertEqual(store.settingsOffers(in: "a").first?.state, .changed)
    }

    func testNotNowTellsTheMacAndChangesNothing() async {
        let fake = FakeAgent()
        let store = await makeStore(fake)
        store.apply(.settingsOffer(SettingsOffer(conv: "a", run: "r", id: "tc_1", changes: [limit])))
        await store.dismiss(store.settingsOffers(in: "a")[0])
        XCTAssertTrue(store.settingsOffers(in: "a").isEmpty)
        XCTAssertTrue(fake.calls.contains("dismissSettings a tc_1"))
        XCTAssertFalse(fake.calls.contains { $0.hasPrefix("applySettings") })
    }

    func testAnotherDevicesTapArrivesHere() async {
        let store = await makeStore(FakeAgent())
        store.apply(.settingsOffer(SettingsOffer(conv: "a", run: "r", id: "tc_1", changes: [limit])))
        store.apply(.settingsOffer(SettingsOffer(conv: "a", run: "r", id: "tc_2", changes: [agent])))

        store.apply(.settingsApplied(conv: "a", id: "tc_1", result: SettingsOfferResult(ok: true, changes: [limit])))
        XCTAssertEqual(store.settingsOffers(in: "a").first { $0.id == "tc_1" }?.state, .changed)

        // Not Now elsewhere takes a waiting card away; a changed one stays until Done.
        store.apply(.settingsDismissed(conv: "a", id: "tc_2"))
        store.apply(.settingsDismissed(conv: "a", id: "tc_1"))
        XCTAssertEqual(store.settingsOffers(in: "a").map(\.id), ["tc_1"])
    }
}

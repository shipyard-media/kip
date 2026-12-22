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
    func testTheMacsRefusalDecidesWhatTheCardShows() async {
        let fake = FakeAgent()
        let store = await makeStore(fake)
        for (id, error, want) in [
            ("tc_1", AgentError.server(409, "These settings were changed already."), SettingsOffer.State.changed),
            ("tc_2", AgentError.server(410, "This card was put away. Ask Kip again."), .unavailable("This card was put away. Ask Kip again.")),
            ("tc_3", AgentError.server(404, "unknown settings card"), .unavailable("unknown settings card")),
            ("tc_4", AgentError.server(409, "This card stopped part way. Ask Kip again."), .unavailable("This card stopped part way. Ask Kip again.")),
            ("tc_5", AgentError.server(409, "That model isn't set up on this Mac."), .failed("That model isn't set up on this Mac.")),
        ] {
            store.apply(.settingsOffer(SettingsOffer(conv: "a", run: "r", id: id, changes: [limit])))
            fake.settingsError = error
            await store.accept(store.settingsOffers(in: "a").first { $0.id == id }!)
            let card = store.settingsOffers(in: "a").first { $0.id == id }
            if case .unavailable = want {
                guard case .unavailable? = card?.state else { return XCTFail("\(id): \(String(describing: card?.state))") }
            } else if case .failed = want {
                guard case .failed? = card?.state else { return XCTFail("\(id): \(String(describing: card?.state))") }
            } else {
                XCTAssertEqual(card?.state, want, id)
            }
        }
        // A finished card isn't tapped again, and goes away without asking the Mac.
        let calls = fake.calls.filter { $0.hasPrefix("applySettings") }.count
        await store.accept(store.settingsOffers(in: "a").first { $0.id == "tc_2" }!)
        XCTAssertEqual(fake.calls.filter { $0.hasPrefix("applySettings") }.count, calls)
        await store.dismiss(store.settingsOffers(in: "a").first { $0.id == "tc_2" }!)
        XCTAssertFalse(fake.calls.contains("dismissSettings a tc_2"))
    }

    func testALateErrorNeverUndoesAChange() async {
        let fake = FakeAgent()
        let store = await makeStore(fake)
        store.apply(.settingsOffer(SettingsOffer(conv: "a", run: "r", id: "tc_1", changes: [limit])))
        // Another device's Change lands first; this device's call then fails.
        store.apply(.settingsApplied(conv: "a", id: "tc_1", result: SettingsOfferResult(ok: true, changes: [limit])))
        fake.settingsError = AgentError.server(500, "No.")
        await store.accept(store.settingsOffers(in: "a")[0])
        XCTAssertEqual(store.settingsOffers(in: "a").first?.state, .changed)
        store.apply(.settingsApplied(conv: "a", id: "tc_1", result: SettingsOfferResult(ok: false, changes: [], error: "No.")))
        XCTAssertEqual(store.settingsOffers(in: "a").first?.state, .changed)
    }

    func testAPartChangeIsMarkedAndTryAgainFinishesIt() async {
        let fake = FakeAgent()
        let store = await makeStore(fake)
        store.apply(.settingsOffer(SettingsOffer(conv: "a", run: "r", id: "tc_1", changes: [limit, agent])))
        fake.settingsResult = SettingsOfferResult(ok: false, changes: [limit], error: "Coding agents can't be read right now.")
        await store.accept(store.settingsOffers(in: "a")[0])
        XCTAssertEqual(store.settingsOffers(in: "a").first?.landed, ["daily_limit"])
        XCTAssertEqual(store.settingsOffers(in: "a").first?.changes.count, 2)

        let revision = store.codingAgentsRevision
        fake.settingsResult = SettingsOfferResult(ok: true, changes: [agent])
        await store.accept(store.settingsOffers(in: "a")[0])
        XCTAssertEqual(store.settingsOffers(in: "a").first?.state, .changed)
        XCTAssertEqual(store.settingsOffers(in: "a").first?.landed, ["daily_limit", "default_coding_agent"])
        XCTAssertEqual(store.settingsOffers(in: "a").first?.changes, [limit, agent], "the card keeps every setting")
        XCTAssertEqual(store.codingAgentsRevision, revision + 1)
    }

    func testNotNowElsewhereLeavesACardThatIsChangingHere() async {
        let store = await makeStore(FakeAgent())
        store.apply(.settingsOffer(SettingsOffer(conv: "a", run: "r", id: "tc_1", changes: [limit], state: .changing)))
        store.apply(.settingsDismissed(conv: "a", id: "tc_1"))
        XCTAssertEqual(store.settingsOffers(in: "a").map(\.id), ["tc_1"])
    }
}

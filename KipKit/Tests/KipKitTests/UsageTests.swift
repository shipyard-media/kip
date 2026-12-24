import XCTest
@testable import KipKit

@MainActor
final class UsageTests: XCTestCase {
    private let sample = #"""
    {"available":true,"used":1240000,"limit":2400000,"daily_limit":2000000,"standard_limit":400000,
     "raised_today":400000,"resets_at":"2026-12-19T00:00:00Z","min_tokens":10000,"max_tokens":1000000000,
     "cost_usd":0.19,"cost_complete":false,"usd_per_million_tokens":0.16,
     "models":[{"model":"claude-haiku-5-5","name":"Claude Haiku 5.5","tokens":1240000,"cost_usd":0.19},{"model":7}]}
    """#

    func testUsageDecodesAndSkipsAModelItCantRead() throws {
        let u = try JSONDecoder().decode(UsageSummary.self, from: Data(sample.utf8))
        XCTAssertTrue(u.available)
        XCTAssertEqual(u.used, 1_240_000)
        XCTAssertEqual(u.limit, 2_400_000)
        XCTAssertEqual(u.dailyLimit, 2_000_000)
        XCTAssertEqual(u.standardLimit, 400_000)
        XCTAssertEqual(u.raisedToday, 400_000)
        XCTAssertEqual(u.resetsAt, Timestamp.date("2026-12-19T00:00:00Z"))
        XCTAssertFalse(u.costComplete)
        XCTAssertEqual(u.models.map(\.name), ["Claude Haiku 5.5"])
        XCTAssertEqual(u.fraction, 1_240_000.0 / 2_400_000.0, accuracy: 0.0001)
        XCTAssertFalse(u.isAtLimit)
        XCTAssertEqual(u.dollars(for: 1_000_000) ?? 0, 0.16, accuracy: 0.0001)
    }

    func testAMacThatDoesntCountUseSaysSo() throws {
        let u = try JSONDecoder().decode(UsageSummary.self, from: Data(#"{"available":false}"#.utf8))
        XCTAssertFalse(u.available)
        XCTAssertNil(u.limit)
        XCTAssertEqual(u.fraction, 0)
    }

    func testChoicesIncludeTheStandardAndCurrentLimitsWithinRange() {
        let u = UsageSummary(limit: 3_000_000, dailyLimit: 3_000_000, standardLimit: 400_000, minTokens: 300_000, maxTokens: 10_000_000)
        XCTAssertEqual(u.choices, [400_000, 500_000, 1_000_000, 2_000_000, 3_000_000, 5_000_000, 10_000_000])
        XCTAssertEqual(u.raiseAmount, 3_000_000)
        XCTAssertEqual(UsageSummary(limit: 5_000, dailyLimit: 5_000).raiseAmount, 10_000)
    }

    func testTheUsageEventCarriesTheNewSummary() {
        let event = AgentEvent.decode(#"{"type":"usage","usage":\#(sample)}"#)
        guard case .usage(let u)? = event else { return XCTFail("\(String(describing: event))") }
        XCTAssertEqual(u.limit, 2_400_000)
        XCTAssertNil(AgentEvent.decode(#"{"type":"usage"}"#))
    }

    func testARunStoppedByTheLimitShowsTheLimitCardNotAnError() throws {
        let json = #"{"type":"run","run":{"id":"r","conv":"c","state":"error","error":"Model error: the daily_tokens cap is reached","limit":{"kind":"tokens","limit":400000.0,"used":400512.0,"resets_at":"2026-12-19T00:00:00Z"}}}"#
        guard case .run(let run)? = AgentEvent.decode(json) else { return XCTFail() }
        XCTAssertEqual(run.limit?.kind, .tokens)
        XCTAssertEqual(run.limit?.limit, 400_000)

        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.run(run))
        XCTAssertEqual(store.limitHits["c"]?.limit, 400_000)
        XCTAssertNil(store.runErrors["c"])
        // A new run clears it.
        store.apply(.run(RunInfo(id: "r2", conv: "c", state: "running")))
        XCTAssertNil(store.limitHits["c"])
    }

    private func storeWithOneRequest() async -> (ChatStore, FakeAgent) {
        let agent = FakeAgent()
        agent.sendReceipts = [SendReceipt(run: "run_1", queued: false)]
        let store = ChatStore(service: agent, address: DemoAgent.address)
        await store.refresh()
        await store.open("a")
        await store.send("Read all of it", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        return (store, agent)
    }

    func testARunThatStoppedEarlyShowsItsOwnCardNotAnError() async throws {
        let (store, _) = await storeWithOneRequest()
        let json = #"{"type":"run","run":{"id":"run_1","conv":"a","state":"error","error":"x","early_stop":{"why":"repeating"}}}"#
        guard case .run(let run)? = AgentEvent.decode(json) else { return XCTFail() }
        store.apply(.run(run))
        XCTAssertEqual(store.earlyStop(in: "a")?.stop.why, .repeating)
        XCTAssertNil(store.runErrors["a"])
        // Sending something moves on from it.
        await store.send("Never mind", in: "a")
        XCTAssertNil(store.earlyStop(in: "a"))
    }

    func testTheEarlyStopCardIsThereWhenTheChatIsOpenedLater() async throws {
        let (store, _) = await storeWithOneRequest()
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "cancelled")))
        let json = #"{"type":"run.time","conv":"a","run":"run_1","state":"error","ms":5,"waited_ms":0,"early_stop":{"why":"usage"},"limit":{"kind":"tokens","limit":400000}}"#
        let event = try XCTUnwrap(AgentEvent.decode(json))
        store.apply(event)
        XCTAssertEqual(store.earlyStop(in: "a")?.limit?.limit, 400_000)
    }

    func testAReasonThisKipDoesNotKnowStillReads() throws {
        let stop = try JSONDecoder().decode(EarlyStop.self, from: Data(#"{"why":"steps"}"#.utf8))
        XCTAssertEqual(stop.why, .other)
    }

    func testTheCardsWordsNameNoPartsAndNoStepCounts() {
        for why in [EarlyStop.Why.usage, .spend, .memory, .repeating, .other] {
            for owner in [true, false] {
                let words = (EarlyStopWords.title(why) + EarlyStopWords.detail(why, isOwner: owner)).lowercased()
                XCTAssertFalse(AgentWords.leaks(words), words)
                XCTAssertFalse(words.contains("config") || words.contains("token"), words)
            }
        }
        let seed = EarlyStopWords.newChat(asked: "Read it", answer: "Half done")
        XCTAssertTrue(seed.contains("Read it") && seed.contains("Half done"))
    }

    func testALimitWithAnUnknownKindIsStillTokens() throws {
        let hit = try JSONDecoder().decode(UsageLimitHit.self, from: Data(#"{"kind":"minutes","limit":"x"}"#.utf8))
        XCTAssertEqual(hit.kind, .tokens)
        XCTAssertNil(hit.limit)
    }

    func testOlderWordingForTheLimitIsPlain() {
        XCTAssertEqual(
            AgentWords.error("Model error: exeat's daily_tokens cap is reached (used 400512 of 400000)"),
            "Kip reached today's usage limit. You can raise it in Settings."
        )
    }
}

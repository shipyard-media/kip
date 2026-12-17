import XCTest
@testable import KipKit

@MainActor
final class ChatStoreTests: XCTestCase {
    func testDeltasBuildOneReplyThatTheFinalContentSettles() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        XCTAssertTrue(store.isThinking(in: "c"))
        store.apply(.message(conv: "c", run: "r", delta: "Low", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: " tide", content: nil))
        XCTAssertFalse(store.isThinking(in: "c"))
        XCTAssertEqual(store.messages["c"]?.map(\.text), ["Low tide"])
        XCTAssertEqual(store.messages["c"]?.first?.status, .streaming)
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Low tide."))
        XCTAssertEqual(store.messages["c"]?.map(\.text), ["Low tide."])
        XCTAssertEqual(store.messages["c"]?.first?.status, .sent)
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))
        XCTAssertFalse(store.isWorking(in: "c"))
        XCTAssertEqual(store.conversations.first?.id, "c")
    }

    func testASecondTurnInTheSameRunIsASecondMessage() {
        let store = ChatStore()
        store.apply(.message(conv: "c", run: "r", delta: "Checking.", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Checking."))
        store.apply(.message(conv: "c", run: "r", delta: "Done", content: nil))
        XCTAssertEqual(store.messages["c"]?.map(\.text), ["Checking.", "Done"])
    }

    func testAFailedRunLeavesItsError() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "Half", content: nil))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "error", error: "model unreachable")))
        XCTAssertEqual(store.runErrors["c"], "model unreachable")
        XCTAssertEqual(store.messages["c"]?.first?.status, .sent)
    }

    func testDemoScreensCanStartWithNothingPaired() {
        for screen in ["pairing", "unpaired"] {
            let store = ChatStore.live(environment: ["KIP_DEMO": "1", "KIP_DEMO_SCREEN": screen])
            XCTAssertFalse(store.isSetUp, screen)
            XCTAssertEqual(store.connection, .notSetUp, screen)
        }
        let paired = ChatStore.live(environment: ["KIP_DEMO": "1", "KIP_DEMO_SCREEN": "settings"])
        XCTAssertTrue(paired.isSetUp)
    }

    func testApprovalsComeAndGo() {
        let store = ChatStore()
        let pending = Approval(id: "tc_1", kind: .tool, title: "Run", conv: "c")
        store.apply(.approval(pending))
        XCTAssertEqual(store.approvals(in: "c").map(\.id), ["tc_1"])
        var done = pending
        done.state = "approved"
        store.apply(.approval(done))
        XCTAssertTrue(store.pendingApprovals.isEmpty)
    }

    func testAnApprovalThatRunsOutOfTimeStaysWithTryAgainUntilYouMoveOn() {
        let store = ChatStore()
        let pending = Approval(id: "ap_1", kind: .sandbox, title: "Connecting to a website",
                               target: "example.com", conv: "c", run: "r")
        store.apply(.approval(pending))
        // planloop's end event carries only the id and state.
        store.apply(.approval(Approval(id: "ap_1", kind: .sandbox, title: "Allowing access", conv: "c", state: "expired")))
        XCTAssertTrue(store.pendingApprovals.isEmpty)
        XCTAssertEqual(store.timedOut(in: "c").map(\.title), ["Connecting to a website"])
        XCTAssertEqual(store.timedOut(in: "c").first?.target, "example.com")
        // The same end again, or one you never saw waiting, adds nothing.
        store.apply(.approval(Approval(id: "ap_1", kind: .sandbox, title: "x", conv: "c", state: "expired")))
        store.apply(.approval(Approval(id: "ap_2", kind: .sandbox, title: "x", conv: "c", state: "expired")))
        XCTAssertEqual(store.timedOut(in: "c").count, 1)
        // An answer is not a time-out.
        store.apply(.approval(Approval(id: "tc_3", kind: .tool, title: "Run", conv: "c")))
        store.apply(.approval(Approval(id: "tc_3", kind: .tool, title: "Run", conv: "c", state: "denied")))
        XCTAssertEqual(store.timedOut(in: "c").count, 1)
    }

    func testTryAgainAsksTheAgentAgainAndClearsTheCard() async {
        let store = ChatStore(service: DemoAgent(), address: DemoAgent.address)
        store.apply(.approval(Approval(id: "ap_1", kind: .sandbox, title: "Connecting to a website", conv: "c")))
        store.apply(.approval(Approval(id: "ap_1", kind: .sandbox, title: "x", conv: "c", state: "expired")))
        let card = store.timedOut(in: "c")[0]
        await store.tryAgain(card)
        XCTAssertTrue(store.timedOut(in: "c").isEmpty)
        XCTAssertEqual(store.messages["c"]?.last?.text, "Try that again.")
        XCTAssertEqual(store.messages["c"]?.last?.role, .user)
    }

    func testTryAgainWaitsForTheRunToEnd() async {
        let store = ChatStore(service: DemoAgent(), address: DemoAgent.address)
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.approval(Approval(id: "ap_1", kind: .sandbox, title: "Connecting to a website", conv: "c", run: "r")))
        store.apply(.approval(Approval(id: "ap_1", kind: .sandbox, title: "x", conv: "c", state: "expired")))
        let card = store.timedOut(in: "c")[0]
        XCTAssertFalse(store.canTryAgain(card))
        await store.tryAgain(card)
        // Nothing sent and the card stays while the run is still going.
        XCTAssertEqual(store.timedOut(in: "c").count, 1)
        XCTAssertFalse(store.messages["c"]?.contains { $0.text == "Try that again." } ?? false)
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))
        XCTAssertTrue(store.canTryAgain(card))
        await store.tryAgain(card)
        XCTAssertTrue(store.timedOut(in: "c").isEmpty)
        XCTAssertEqual(store.messages["c"]?.last?.text, "Try that again.")
    }

    func testToolActivityShowsWhileItRuns() {
        let store = ChatStore()
        store.apply(.tool(conv: "c", run: "r", tool: "web.fetch", state: "started", ok: nil, summary: nil))
        XCTAssertEqual(store.activity["c"], "web.fetch")
        store.apply(.tool(conv: "c", run: "r", tool: "web.fetch", state: "finished", ok: true, summary: "200"))
        XCTAssertNil(store.activity["c"])
    }

    func testTheDemoAgentLoads() async {
        let store = ChatStore.live(environment: ["KIP_DEMO": "1"])
        await store.refresh()
        XCTAssertEqual(store.conversations.count, 4)
        XCTAssertEqual(store.pendingApprovals.count, 3)
        let first = store.conversations[0].id
        await store.open(first)
        XCTAssertEqual(store.messages[first]?.count, 4)
        let sentTo = await store.send("Thanks!", in: first)
        XCTAssertEqual(sentTo, first)
        XCTAssertEqual(store.messages[first]?.last?.status, .sent)
    }

    func testThePairingDemoStartsUnpaired() {
        let store = ChatStore.live(environment: ["KIP_DEMO": "1", "KIP_DEMO_SCREEN": "pairing"])
        XCTAssertFalse(store.isSetUp)
        XCTAssertEqual(store.connection, .notSetUp)
    }
}

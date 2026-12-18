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
        XCTAssertEqual(store.pendingApprovals.count, 4)
        let first = store.conversations[0].id
        await store.open(first)
        XCTAssertEqual(store.messages[first]?.count, 4)
        let sentTo = await store.send("Thanks!", in: first)
        XCTAssertEqual(sentTo, first)
        XCTAssertEqual(store.messages[first]?.last?.status, .sent)
    }

    func testAlwaysAllowTellsTheMacAndTakesTheCardDown() async {
        let agent = RecordingAgent()
        let store = ChatStore(service: agent)
        let site = Approval(id: "ap_1", kind: .site, title: "Allow Kip to open linkedin.com?", conv: "c", site: "linkedin.com")
        let other = Approval(id: "ap_2", kind: .site, title: "Allow Kip to open x.com?", conv: "c", site: "x.com")
        store.apply(.approval(site))
        store.apply(.approval(other))
        await store.alwaysAllow(site)
        await store.approve(other)
        XCTAssertTrue(store.pendingApprovals.isEmpty)
        // Both stay in the conversation as one "Allowed" line, in the history's own words.
        let kept = (store.messages["c"] ?? []).map(\.kind)
        XCTAssertEqual(kept, [
            .record(Record(outcome: .allowed, title: "Opening a website", target: "linkedin.com")),
            .record(Record(outcome: .allowed, title: "Opening a website", target: "x.com")),
        ])
        try? await store.removeAllowedSite("linkedin.com")
        let calls = await agent.calls
        XCTAssertEqual(calls, ["approve ap_1 always", "approve ap_2", "remove linkedin.com"])
    }

    func testThePairingDemoStartsUnpaired() {
        let store = ChatStore.live(environment: ["KIP_DEMO": "1", "KIP_DEMO_SCREEN": "pairing"])
        XCTAssertFalse(store.isSetUp)
        XCTAssertEqual(store.connection, .notSetUp)
    }

    func testAnAnsweredQuestionStaysInTheConversation() async {
        let store = ChatStore.live(environment: ["KIP_DEMO": "1"])
        await store.refresh()
        let question = store.pendingApprovals.first { $0.kind == .question }!
        let conv = question.conv!
        await store.open(conv)
        let before = store.messages[conv]?.count ?? 0
        await store.answer(question, with: "The family one")
        XCTAssertTrue(store.approvals(in: conv).isEmpty)
        let added = Array(store.messages[conv]!.dropFirst(before))
        XCTAssertEqual(added.map(\.kind), [.question, .answer])
        XCTAssertEqual(added.map(\.role), [.assistant, .user])
        XCTAssertEqual(added.map(\.text), [question.title, "The family one"])
    }

    func testADecisionStaysAsOneLine() async {
        let store = ChatStore.live(environment: ["KIP_DEMO": "1"])
        await store.refresh()
        let ask = store.pendingApprovals.first { $0.kind == .tool }!
        let conv = ask.conv!
        await store.open(conv)
        await store.deny(ask)
        await store.deny(ask)
        let records = store.messages[conv]!.filter { !$0.isBubble }
        XCTAssertEqual(records.map(\.kind), [.record(Record(outcome: .denied, title: ask.title, target: ask.target))],
                       "kept once, even if the decision arrives twice")
    }

    func testAnAnswerFromAnotherDeviceTakesTheCardDown() {
        let store = ChatStore()
        var asked = Approval(id: "tc_1", kind: .question, title: "Which beach?", conv: "c")
        store.apply(.approval(asked))
        XCTAssertEqual(store.approvals(in: "c").count, 1)
        asked.state = "answered"
        store.apply(.approval(asked))
        XCTAssertTrue(store.approvals(in: "c").isEmpty)
    }

    func testAPictureTheAgentMadeShowsOnItsCard() async {
        let agent = RecordingAgent()
        let store = ChatStore(service: agent)
        let shot = AgentPreview(id: "pv_1", path: "shots/example.png", title: "example.png", kind: .image)
        let data = await store.picture(for: shot)
        XCTAssertEqual(data?.isEmpty, false)
        // Kept once loaded, and fetched from the project folder, not as a checked page's picture.
        _ = await store.picture(for: shot)
        let calls = await agent.calls
        XCTAssertEqual(calls, ["file shots/example.png"])
        // A page nobody checked has no picture to show.
        let page = AgentPreview(id: "pv_2", path: "demo/index.html", title: "Demo", kind: .page)
        let none = await store.picture(for: page)
        XCTAssertNil(none)
    }
}

/// Records what Kip asks of the Mac.
private actor RecordingAgent: AgentService {
    var calls: [String] = []

    func health() async throws -> AgentHealth { throw AgentError.notConnected }
    func conversations() async throws -> [ConversationSummary] { [] }
    func createConversation() async throws -> String { throw AgentError.notConnected }
    func history(_ conv: String) async throws -> ConversationHistory { throw AgentError.notConnected }
    func send(_ text: String, to conv: String) async throws -> String { throw AgentError.notConnected }
    func cancel(run: String) async throws {}
    func approvals() async throws -> [Approval] { [] }
    func approve(_ id: String) async throws { calls.append("approve \(id)") }
    func approve(_ id: String, always: Bool) async throws {
        calls.append(always ? "approve \(id) always" : "approve \(id)")
    }
    func deny(_ id: String) async throws { calls.append("deny \(id)") }
    func answer(_ id: String, with text: String) async throws {}
    func removeAllowedSite(_ site: String) async throws { calls.append("remove \(site)") }
    func projectFile(_ path: String, range: String?) async throws -> ProjectFile {
        calls.append("file \(path)")
        return ProjectFile(data: Data([0x89, 0x50, 0x4E, 0x47]), status: 200, headers: ["Content-Type": "image/png"])
    }
    func previewPicture(_ id: String) async throws -> Data {
        calls.append("picture \(id)")
        throw AgentError.notConnected
    }
    nonisolated func events() -> AsyncStream<AgentStreamUpdate> { AsyncStream { $0.finish() } }
}

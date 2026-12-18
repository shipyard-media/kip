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

    // MARK: Renaming, deleting and arranging

    private func storeWithThree(_ agent: FakeAgent) async -> ChatStore {
        let store = ChatStore(service: agent, address: DemoAgent.address)
        await store.refresh()
        return store
    }

    func testTheListKeepsTheAgentsOrderAndARunNeverMovesARow() async {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        XCTAssertEqual(store.conversations.map(\.id), ["a", "b", "c"])
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        XCTAssertEqual(store.conversations.map(\.id), ["a", "b", "c"], "like channels: activity doesn't reorder")
        store.apply(.run(RunInfo(id: "r2", conv: "new", state: "running")))
        XCTAssertEqual(store.conversations.first?.id, "new", "one the list doesn't have goes on top")
    }

    func testRenameShowsAtOnceAndKeepsWhatTheMacSays() async {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        await store.rename("b", to: "  Dog\ndemo ")
        XCTAssertEqual(agent.calls, ["rename b Dog demo"])
        XCTAssertEqual(store.title(of: "b"), "Dog demo")
        XCTAssertTrue(store.conversations[1].renamed)
        await store.rename("b", to: "Dog demo")
        XCTAssertEqual(agent.calls.count, 1, "no change, no call")
        await store.rename("b", to: "   ")
        XCTAssertEqual(agent.calls.last, "rename b nil")
        XCTAssertEqual(store.title(of: "b"), "Second", "a blank name goes back to the agent's")
        XCTAssertFalse(store.conversations[1].renamed)
    }

    func testAFailedRenameGoesBack() async {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        agent.fail = true
        await store.rename("a", to: "Nope")
        XCTAssertEqual(store.title(of: "a"), "First")
        XCTAssertNotNil(store.alert)
    }

    func testDeleteRemovesEverythingAndComesBackIfRefused() async {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        store.apply(.message(conv: "b", run: "r", delta: "Hi", content: nil))
        store.apply(.approval(Approval(id: "tc_1", kind: .tool, title: "Run", conv: "b")))
        await store.delete("b")
        XCTAssertEqual(agent.calls, ["delete b"])
        XCTAssertEqual(store.conversations.map(\.id), ["a", "c"])
        XCTAssertNil(store.messages["b"])
        XCTAssertTrue(store.approvals(in: "b").isEmpty)

        agent.fail = true
        await store.delete("c")
        XCTAssertEqual(store.conversations.map(\.id), ["a", "c"])
        XCTAssertNotNil(store.alert)

        agent.fail = false
        agent.missing = true
        store.alert = nil
        await store.delete("a")
        XCTAssertEqual(store.conversations.map(\.id), ["c"], "already deleted elsewhere is fine")
        XCTAssertNil(store.alert)
    }

    func testMovingSavesTheOrder() async {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        await store.move(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        XCTAssertEqual(store.conversations.map(\.id), ["c", "a", "b"])
        XCTAssertEqual(agent.calls, ["reorder c,a,b"])
        agent.fail = true
        await store.move(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        XCTAssertEqual(store.conversations.map(\.id), ["c", "a", "b"], "a refused move goes back")
    }

    func testMovingMatchesSwiftUIsMove() {
        let list = ["a", "b", "c", "d"]
        XCTAssertEqual(ChatStore.moving(list, fromOffsets: [3], toOffset: 0), ["d", "a", "b", "c"])
        XCTAssertEqual(ChatStore.moving(list, fromOffsets: [0], toOffset: 4), ["b", "c", "d", "a"])
        XCTAssertEqual(ChatStore.moving(list, fromOffsets: [0], toOffset: 2), ["b", "a", "c", "d"])
        XCTAssertEqual(ChatStore.moving(list, fromOffsets: [1, 3], toOffset: 1), ["a", "b", "d", "c"])
        XCTAssertEqual(ChatStore.moving(list, fromOffsets: [1], toOffset: 1), list)
    }

    func testOtherDevicesChangesArrive() async {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        store.apply(.conversationRenamed(conv: "a", title: "Three.js dog demo", renamed: false))
        XCTAssertEqual(store.title(of: "a"), "Three.js dog demo")
        store.apply(.conversationsReordered(["c", "b"]))
        XCTAssertEqual(store.conversations.map(\.id), ["a", "c", "b"])
        store.apply(.conversationDeleted("c"))
        XCTAssertEqual(store.conversations.map(\.id), ["a", "b"])
    }
}

/// An agent that records what Kip asked of it.
private final class FakeAgent: AgentService, @unchecked Sendable {
    var calls: [String] = []
    var fail = false
    var missing = false
    private var rows: [ConversationSummary] = [
        ConversationSummary(id: "a", title: "First"),
        ConversationSummary(id: "b", title: "Second"),
        ConversationSummary(id: "c", title: "Third"),
    ]
    private let original = ["a": "First", "b": "Second", "c": "Third"]

    private func check() throws {
        if fail { throw AgentError.server(500, "No.") }
        if missing { throw AgentError.server(404, "unknown conversation") }
    }

    func health() async throws -> AgentHealth { AgentHealth(name: "planloop", version: "0", apiVersion: 1, capabilities: []) }
    func conversations() async throws -> [ConversationSummary] { rows }
    func createConversation() async throws -> String { "new" }
    func history(_ conv: String) async throws -> ConversationHistory { ConversationHistory(id: conv, messages: []) }
    func send(_ text: String, to conv: String) async throws -> String { "r" }
    func cancel(run: String) async throws {}
    func approvals() async throws -> [Approval] { [] }
    func approve(_ id: String) async throws {}
    func deny(_ id: String) async throws {}
    func answer(_ id: String, with text: String) async throws {}
    func events() -> AsyncStream<AgentStreamUpdate> { AsyncStream { $0.finish() } }

    func renameConversation(_ conv: String, to title: String?) async throws -> ConversationSummary {
        calls.append("rename \(conv) \(title ?? "nil")")
        try check()
        let i = rows.firstIndex { $0.id == conv }!
        rows[i].title = title ?? original[conv]
        rows[i].renamed = title != nil
        return rows[i]
    }

    func deleteConversation(_ conv: String) async throws {
        calls.append("delete \(conv)")
        try check()
        rows.removeAll { $0.id == conv }
    }

    func reorderConversations(_ ids: [String]) async throws -> [ConversationSummary] {
        calls.append("reorder \(ids.joined(separator: ","))")
        try check()
        rows.sort { (ids.firstIndex(of: $0.id) ?? -1) < (ids.firstIndex(of: $1.id) ?? -1) }
        return rows
    }
}

import XCTest
@testable import KipKit

/// A Mac that keeps ticks and lists what was made, and can be out of reach.
private actor ShelfAgent: AgentService {
    var offline = false
    var refuses = false
    private(set) var told: [Tick] = []
    var historyTicks: [Tick] = []
    var pages: [String?: MadePage] = [:]
    private(set) var asked: [String?] = []

    func set(offline: Bool) { self.offline = offline }
    func set(refuses: Bool) { self.refuses = refuses }
    func set(historyTicks: [Tick]) { self.historyTicks = historyTicks }
    func set(_ page: MadePage, for before: String?) { pages[before] = page }

    func health() async throws -> AgentHealth { AgentHealth(name: "planloop", version: "0", apiVersion: 1, capabilities: ["ticks", "made"]) }
    func conversations() async throws -> [ConversationSummary] { [ConversationSummary(id: "c", title: "C")] }
    func createConversation() async throws -> String { "c" }
    func history(_ conv: String) async throws -> ConversationHistory {
        var history = ConversationHistory(id: conv, messages: [
            ChatMessage(id: "1", role: .assistant, text: "- [ ] A\n- [ ] B", run: "r"),
            ChatMessage(id: "2", role: .assistant, text: "- [ ] C", run: "r"),
        ])
        history.ticks = historyTicks
        return history
    }
    func send(_ text: String, to conv: String) async throws -> String { "r" }
    func cancel(run: String) async throws {}
    func approvals() async throws -> [Approval] { [] }
    func approve(_ id: String) async throws {}
    func deny(_ id: String) async throws {}
    func answer(_ id: String, with text: String) async throws {}
    nonisolated func events() -> AsyncStream<AgentStreamUpdate> { AsyncStream { $0.finish() } }

    func tick(_ tick: Tick, in conv: String) async throws {
        if offline { throw AgentError.unreachable("offline") }
        if refuses { throw AgentError.server(404, "gone") }
        told.append(tick)
    }

    func made(before: String?) async throws -> MadePage {
        asked.append(before)
        return pages[before] ?? MadePage(items: [])
    }
}

@MainActor
final class TicksAndMadeTests: XCTestCase {
    private func ready(_ agent: ShelfAgent) async -> ChatStore {
        let store = ChatStore(service: agent)
        await store.refresh()
        await store.open("c")
        return store
    }

    func testATickShowsAtOnceAndReachesTheMac() async {
        let agent = ShelfAgent()
        let store = await ready(agent)
        await store.tick(1, run: "r", done: true, in: "c")
        XCTAssertEqual(store.ticks(run: "r", in: "c"), [1: true])
        let told = await agent.told
        XCTAssertEqual(told, [Tick(run: "r", item: 1, done: true)])
    }

    func testOfflineTicksAreKeptAndSentLater() async {
        let agent = ShelfAgent()
        let store = await ready(agent)
        await agent.set(offline: true)
        await store.tick(0, run: "r", done: true, in: "c")
        await store.tick(0, run: "r", done: false, in: "c")
        await store.tick(2, run: "r", done: true, in: "c")
        await agent.set(offline: false)
        await agent.set(historyTicks: [Tick(run: "r", item: 0, done: true), Tick(run: "r", item: 1, done: true)])
        await store.refresh()
        XCTAssertEqual(store.ticks(run: "r", in: "c"), [0: false, 1: true, 2: true], "yours are newer")
        let told = await agent.told
        XCTAssertEqual(told, [Tick(run: "r", item: 0, done: false), Tick(run: "r", item: 2, done: true)], "only the last word on each")
    }

    func testATickForAListThatsGoneIsLetGo() async {
        let agent = ShelfAgent()
        let store = await ready(agent)
        await agent.set(refuses: true)
        await store.tick(0, run: "r", done: true, in: "c")
        XCTAssertEqual(store.ticks(run: "r", in: "c"), [:])
    }

    func testAnotherDevicesTickShows() async throws {
        let store = await ready(ShelfAgent())
        let event = AgentEvent.decode(#"{"type":"tick","conv":"c","run":"r","item":2,"done":true}"#)
        store.apply(try XCTUnwrap(event))
        XCTAssertEqual(store.ticks(run: "r", in: "c"), [2: true])
    }

    func testThingsAreNumberedOverAllOfARequestsReplies() async throws {
        let store = await ready(ShelfAgent())
        let second = try XCTUnwrap(store.messages["c"]?.last)
        XCTAssertEqual(store.firstItem(of: second, in: "c"), 2)
    }

    private func page(_ path: String, _ minutes: Double, conv: String = "c", id: String = UUID().uuidString) -> MadeThing {
        MadeThing(conv: conv, date: Date(timeIntervalSince1970: 1_800_000_000 - minutes * 60),
                  content: .preview(AgentPreview(id: id, path: path, conv: conv, title: path, kind: .page)))
    }

    func testTheShelfReadsOnAndKeepsAChangedPageOnce() async {
        let agent = ShelfAgent()
        await agent.set(MadePage(items: [page("a", 1), page("b", 2)], next: "n"), for: nil)
        await agent.set(MadePage(items: [page("c", 3), page("d", 4, conv: "gone")]), for: "n")
        let store = await ready(agent)
        XCTAssertEqual(store.made.map(\.title), ["a", "b"])
        await store.loadMoreMade()
        XCTAssertEqual(store.made.map(\.title), ["a", "b", "c", "d"])
        await store.loadMoreMade()
        let asked = await agent.asked
        XCTAssertEqual(asked.filter { $0 != nil }.count, 1, "nothing after the last page")

        // "c" is changed: it's first now, and still there once. Older things stay.
        await agent.set(MadePage(items: [page("c", 0), page("a", 1)], next: "m"), for: nil)
        await store.refreshMade()
        XCTAssertEqual(store.made.map(\.title), ["c", "a", "b", "d"])

        store.apply(.conversationDeleted("gone"))
        XCTAssertEqual(store.made.map(\.title), ["c", "a", "b"])
    }

    func testTheMacsListIsRead() throws {
        let json = #"{"items":[{"conv":"c","title":"Prices","run":"r","ts":"2026-12-22T10:00:00.000-08:00","preview":{"id":"pv_1","path":"x/index.html","title":"Prices","kind":"page","url":"/v1/conversations/conv_1/files/x/index.html"}},{"conv":"c","run":"r","ts":"2026-12-22T09:00:00Z","attachment":{"id":"att_1","name":"Chart.png","type":"image/png","size":10,"kind":"image"}},{"conv":"c"}],"next":"t|c|3"}"#
        let page = try JSONDecoder().decode(MadePage.self, from: Data(json.utf8))
        XCTAssertEqual(page.items.map(\.title), ["Prices", "Chart.png"], "one it can't read is left out")
        XCTAssertEqual(page.next, "t|c|3")
        XCTAssertNotNil(page.items[0].date)
        XCTAssertTrue(page.items[0].matches("pric"))
    }

    func testAnOlderMacKeepsNoTicks() {
        XCTAssertFalse(ChatStore().canTick)
        XCTAssertFalse(ChatStore().canListMade)
    }
}

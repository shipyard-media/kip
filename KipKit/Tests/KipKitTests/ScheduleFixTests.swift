
import XCTest
@testable import KipKit

private func item(_ id: String, _ state: ScheduledItem.State = .active, minutes: Double = 60, text: String = "Reminder") -> ScheduledItem {
    let date = Date().addingTimeInterval(minutes * 60)
    return ScheduledItem(id: id, conv: "c", kind: .reminder, text: text, state: state,
                         when: "Soon", next: state == .active ? date : nil, upcoming: state == .active ? [date] : [])
}

/// An agent whose schedule calls the test can hold open and finish in any order.
private actor ScheduleAgent: AgentService {
    var capabilities = ["schedule"]
    var list: [ScheduledItem] = []
    var listFails = false
    var cancelFails = false
    /// When set, schedule() and cancelScheduled() wait until the test lets them go.
    var holdReads = false
    var holdCancels = false
    private var reads: [CheckedContinuation<Void, Never>] = []
    private var cancels: [CheckedContinuation<Void, Never>] = []
    private(set) var cancelCalls: [String] = []
    private(set) var readCalls = 0
    var historyMessages: [ChatMessage] = []
    var holdHistory = false
    private var histories: [CheckedContinuation<Void, Never>] = []

    func set(list: [ScheduledItem]) { self.list = list }
    func set(capabilities: [String]) { self.capabilities = capabilities }
    func set(listFails: Bool) { self.listFails = listFails }
    func set(cancelFails: Bool) { self.cancelFails = cancelFails }
    func set(holdReads: Bool) { self.holdReads = holdReads }
    func set(holdCancels: Bool) { self.holdCancels = holdCancels }
    func set(holdHistory: Bool) { self.holdHistory = holdHistory }
    func set(history: [ChatMessage]) { historyMessages = history }
    var heldReads: Int { reads.count }
    var heldCancels: Int { cancels.count }
    var heldHistories: Int { histories.count }

    /// Lets the oldest held read go, answering with the list as it is now.
    func releaseRead() { if !reads.isEmpty { reads.removeFirst().resume() } }
    func releaseCancel() { if !cancels.isEmpty { cancels.removeFirst().resume() } }
    func releaseHistory() { if !histories.isEmpty { histories.removeFirst().resume() } }

    func health() async throws -> AgentHealth { AgentHealth(name: "planloop", version: "0", apiVersion: 1, capabilities: capabilities) }
    func conversations() async throws -> [ConversationSummary] { [ConversationSummary(id: "c", title: "C")] }
    func createConversation() async throws -> String { "c" }
    func history(_ conv: String) async throws -> ConversationHistory {
        if holdHistory { await withCheckedContinuation { histories.append($0) } }
        return ConversationHistory(id: conv, messages: historyMessages)
    }
    func send(_ text: String, to conv: String) async throws -> String { "r" }
    func cancel(run: String) async throws {}
    func approvals() async throws -> [Approval] { [] }
    func approve(_ id: String) async throws {}
    func deny(_ id: String) async throws {}
    func answer(_ id: String, with text: String) async throws {}
    nonisolated func events() -> AsyncStream<AgentStreamUpdate> { AsyncStream { $0.finish() } }

    func schedule() async throws -> [ScheduledItem] {
        readCalls += 1
        let answer = list
        if holdReads { await withCheckedContinuation { reads.append($0) } }
        if listFails { throw AgentError.unreachable("offline") }
        return answer
    }

    func cancelScheduled(_ id: String) async throws {
        cancelCalls.append(id)
        if holdCancels { await withCheckedContinuation { cancels.append($0) } }
        if cancelFails { throw AgentError.unreachable("offline") }
        if let i = list.firstIndex(where: { $0.id == id }), list[i].isActive {
            list[i].state = .cancelled
            list[i].next = nil
            list[i].upcoming = []
        }
    }
}

/// Waits until a condition holds, for work that runs in its own task.
@MainActor
private func waitUntil(_ what: String, _ condition: () async -> Bool) async {
    for _ in 0..<400 {
        if await condition() { return }
        try? await Task.sleep(for: .milliseconds(5))
    }
    XCTFail("timed out waiting for \(what)")
}

@MainActor
final class ScheduleFixTests: XCTestCase {
    // MARK: Store

    func testAFailedReadKeepsTheScheduleUnknownAndASuccessfulOneLoadsIt() async {
        let agent = ScheduleAgent()
        await agent.set(list: [item("a")])
        await agent.set(listFails: true)
        let store = ChatStore(service: agent)
        await store.refresh()
        XCTAssertFalse(store.scheduleLoaded, "offline: not read, so not 'nothing scheduled'")
        await agent.set(listFails: false)
        await store.refreshSchedule()
        XCTAssertTrue(store.scheduleLoaded)
        XCTAssertEqual(store.scheduled.map(\.id), ["a"])
    }

    func testAMacWithoutRemindersCountsAsLoadedAndEmpty() async {
        let agent = ScheduleAgent()
        await agent.set(capabilities: ["history"])
        await agent.set(list: [item("a")])
        let store = ChatStore(service: agent)
        await store.refresh()
        XCTAssertTrue(store.scheduleLoaded)
        XCTAssertTrue(store.scheduled.isEmpty)
        let reads = await agent.readCalls
        XCTAssertEqual(reads, 0, "a Mac without schedule isn't asked")
    }

    func testAnOldReadDoesNotPutBackWhatAnEventChanged() async throws {
        let agent = ScheduleAgent()
        let a = item("a")
        await agent.set(list: [a])
        let store = ChatStore(service: agent)
        await store.refresh()
        XCTAssertEqual(store.upcoming.map(\.id), ["a"])

        // A read starts and waits; meanwhile another device cancels it and the event arrives.
        await agent.set(holdReads: true)
        let reading = Task { await store.refreshSchedule() }
        await waitUntil("the read to start") { await agent.heldReads == 1 }
        var cancelled = a
        cancelled.state = .cancelled
        cancelled.upcoming = []
        store.apply(.schedule(change: "cancelled", item: cancelled, run: nil))
        await agent.releaseRead()
        await reading.value
        XCTAssertTrue(store.upcoming.isEmpty, "the older read doesn't put the cancelled reminder back")
        XCTAssertEqual(store.scheduledItem("a")?.state, .cancelled)
    }

    func testCancelRollsBackOnlyItsOwnItem() async {
        let agent = ScheduleAgent()
        let a = item("a", minutes: 30)
        let b = item("b", minutes: 60)
        await agent.set(list: [a, b])
        let store = ChatStore(service: agent)
        await store.refresh()

        await agent.set(holdCancels: true)
        await agent.set(cancelFails: true)
        let cancelling = Task { await store.cancel(a) }
        await waitUntil("the cancel to start") { await agent.heldCancels == 1 }
        XCTAssertEqual(store.scheduledItem("a")?.state, .cancelled, "shows cancelled at once")
        // Meanwhile b is cancelled elsewhere.
        var bGone = b
        bGone.state = .cancelled
        bGone.upcoming = []
        store.apply(.schedule(change: "cancelled", item: bGone, run: nil))
        // And the read-back after the failure fails too (still offline).
        await agent.set(listFails: true)
        await agent.releaseCancel()
        await cancelling.value
        XCTAssertEqual(store.scheduledItem("a")?.state, .active, "its own item comes back")
        XCTAssertEqual(store.scheduledItem("b")?.state, .cancelled, "the other change stays")
    }

    func testCancelReadsBackAnItemThatHadAlreadyFinished() async {
        let agent = ScheduleAgent()
        var done = item("a", .done)
        done.upcoming = []
        await agent.set(list: [item("a")])
        let store = ChatStore(service: agent)
        await store.refresh()
        // It finished on the Mac just before Cancel; planloop answers 200 with it as it is.
        await agent.set(list: [done])
        await store.cancel(item("a"))
        XCTAssertEqual(store.scheduledItem("a")?.state, .done, "not shown as Cancelled")
    }

    func testCancelThatWorkedShowsCancelled() async {
        let agent = ScheduleAgent()
        await agent.set(list: [item("a")])
        let store = ChatStore(service: agent)
        await store.refresh()
        await store.cancel(item("a"))
        XCTAssertEqual(store.scheduledItem("a")?.state, .cancelled)
        let calls = await agent.cancelCalls
        XCTAssertEqual(calls, ["a"])
    }

    func testDisconnectForgetsTheSchedule() async {
        let agent = ScheduleAgent()
        await agent.set(list: [item("a")])
        let store = ChatStore(service: agent)
        await store.refresh()
        XCTAssertTrue(store.scheduleLoaded)
        store.disconnect()
        XCTAssertTrue(store.scheduled.isEmpty)
        XCTAssertFalse(store.scheduleLoaded)
    }

    func testAHistoryLoadKeepsAReminderThatArrivedMeanwhile() async {
        let agent = ScheduleAgent()
        let store = ChatStore(service: agent)
        await store.refresh()
        await store.open("c")
        await agent.set(holdHistory: true)
        let loading = Task { await store.refresh() }
        await waitUntil("the history read to start") { await agent.heldHistories == 1 }
        store.apply(.reminder(conv: "c", run: "r", id: "a", text: "Stretch", late: false))
        XCTAssertEqual(store.messages["c"]?.filter(\.isReminder).count, 1)
        await agent.releaseHistory()
        await loading.value
        XCTAssertEqual(store.messages["c"]?.filter(\.isReminder).count, 1, "kept")

        // Once the history has it, it shows once.
        await agent.set(holdHistory: false)
        await agent.set(history: [ChatMessage(id: "c#3", role: .assistant, text: "Stretch", kind: .reminder(late: false), about: "a")])
        await store.refresh()
        XCTAssertEqual(store.messages["c"]?.filter(\.isReminder).count, 1, "once")
    }

    func testPairingWithAnotherMacForgetsTheOldMacsReminders() async throws {
        let agent = ScheduleAgent()
        await agent.set(list: [item("a")])
        let store = ChatStore(service: agent)
        await store.refresh()
        XCTAssertEqual(store.scheduled.map(\.id), ["a"])
        XCTAssertTrue(store.scheduleLoaded)

        // Pair with a Mac that keeps no reminders. Its health check answers; anything else is refused.
        ScheduleHTTPStub.reset(capabilities: [])
        store.connectSession = ScheduleHTTPStub.session()
        do { try await store.connect(to: AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: "other")) } catch { print("SEEN", ScheduleHTTPStub.seen()); throw error }
        XCTAssertTrue(store.scheduled.isEmpty, "the previous Mac's reminders are gone")
        await waitUntil("the new Mac's schedule state") { store.scheduleLoaded }
        XCTAssertTrue(store.scheduled.isEmpty)
        XCTAssertFalse(store.canSchedule)
        store.stop()
    }

    func testAnEventDuringTheFirstReadDoesNotLoadAPartialList() async {
        let agent = ScheduleAgent()
        let a = item("a", minutes: 30)
        await agent.set(list: [a, item("b", minutes: 60), item("c", minutes: 90)])
        let store = ChatStore(service: agent)
        await agent.set(listFails: true) // the first read fails, so nothing is loaded yet
        await store.refresh() // learns the Mac keeps reminders
        XCTAssertFalse(store.scheduleLoaded)
        await agent.set(listFails: false)

        await agent.set(holdReads: true)
        let reading = Task { await store.refreshSchedule() }
        await waitUntil("the first read to start") { await agent.heldReads == 1 }
        // A schedule event for one of the three arrives while the first read waits.
        store.apply(.schedule(change: "added", item: item("b", minutes: 60), run: nil))
        XCTAssertFalse(store.scheduleLoaded)
        // The held read is dropped; the re-read answers at once with the full list.
        await agent.set(holdReads: false)
        await agent.releaseRead()
        await reading.value
        XCTAssertTrue(store.scheduleLoaded)
        XCTAssertEqual(Set(store.scheduled.map(\.id)), ["a", "b", "c"], "the full list, not just the event's item")
        let reads = await agent.readCalls
        XCTAssertGreaterThanOrEqual(reads, 3, "the dropped first read was read again")
    }

    // MARK: HTTP

    func testScheduleCallsOverHTTP() async throws {
        ScheduleHTTPStub.reset()
        let client = ScheduleHTTPStub.client()
        let list = try await client.schedule()
        XCTAssertEqual(list.map(\.id), ["sch_1"])
        try await client.cancelScheduled("sch_1")
        try await client.cancelScheduled("sch_gone")
        let seen = ScheduleHTTPStub.seen()
        XCTAssertEqual(seen.map { "\($0.method) \($0.path)" },
                       ["GET /v1/schedule?finished=1", "DELETE /v1/schedule/sch_1", "DELETE /v1/schedule/sch_gone"])
        XCTAssertTrue(seen.allSatisfy { $0.token == "Bearer test" })
    }

    // MARK: Notification sync

    func testSyncsRunOneAtATimeAndEndOnTheNewestList() async {
        let center = FakeCenter()
        let sync = NotificationSync(center: center)
        let a = item("a", minutes: 10)
        var repeating = item("b", minutes: 20)
        repeating.upcoming = [20, 30, 40, 50].map { Date().addingTimeInterval($0 * 60) }
        await center.set(addDelay: .milliseconds(20))
        let first = Task { await sync.sync([a, repeating]) }
        try? await Task.sleep(for: .milliseconds(10))
        // b is cancelled while the first sync is still adding its times.
        let second = Task { await sync.sync([a]) }
        await first.value
        await second.value
        let pending = await center.pending()
        XCTAssertEqual(pending.sorted(), ["kip.schedule.a.0"], "the cancelled reminder isn't added back")
    }

    func testAFailedAddIsTriedAgainNextTime() async {
        let center = FakeCenter()
        let sync = NotificationSync(center: center)
        let a = item("a")
        await center.set(failAdds: true)
        await sync.sync([a])
        var pending = await center.pending()
        XCTAssertTrue(pending.isEmpty)
        await center.set(failAdds: false)
        await sync.sync([a])
        pending = await center.pending()
        XCTAssertEqual(pending, ["kip.schedule.a.0"], "the same list is written again after a failure")
        let adds = await center.adds
        XCTAssertEqual(adds, 2)
        await sync.sync([a])
        let again = await center.adds
        XCTAssertEqual(again, 2, "once written, the same list isn't written again")
    }

    func testAPartialFailureThenAnEmptyListRemovesWhatWasAdded() async {
        let center = FakeCenter()
        let sync = NotificationSync(center: center)
        // Nothing scheduled: synced as an empty list.
        await sync.sync([])
        var pending = await center.pending()
        XCTAssertTrue(pending.isEmpty)

        // A and B are set; A is added, B fails.
        let a = item("a", minutes: 10)
        let b = item("b", minutes: 20)
        await center.set(failItems: ["b"])
        await sync.sync([a, b])
        pending = await center.pending()
        XCTAssertEqual(pending, ["kip.schedule.a.0"])

        // A is cancelled: the empty list must still remove A.
        await center.set(failItems: [])
        await sync.sync([])
        pending = await center.pending()
        XCTAssertTrue(pending.isEmpty, "A was cancelled, so its notification goes")
    }

    func testSyncLeavesOtherNotificationsAlone() async {
        let center = FakeCenter()
        await center.seed(["other.app", "kip.schedule.old.0"])
        let sync = NotificationSync(center: center)
        await sync.sync([item("a")])
        let pending = await center.pending()
        XCTAssertEqual(pending.sorted(), ["kip.schedule.a.0", "other.app"])
    }
}

private actor FakeCenter: LocalNotificationCenter {
    private var ids: Set<String> = []
    private(set) var adds = 0
    private var failAdds = false
    private var failItems: Set<String> = []
    func set(failItems: Set<String>) { self.failItems = failItems }
    private var addDelay: Duration?

    func set(failAdds: Bool) { self.failAdds = failAdds }
    func set(addDelay: Duration) { self.addDelay = addDelay }
    func seed(_ list: [String]) { ids.formUnion(list) }
    func pending() -> [String] { Array(ids) }

    func pendingIdentifiers() async -> [String] { Array(ids) }
    func removePending(identifiers: [String]) async { ids.subtract(identifiers) }
    func add(identifier: String, item: ScheduledItem, at date: Date) async throws {
        adds += 1
        if let addDelay { try? await Task.sleep(for: addDelay) }
        if failAdds { throw AgentError.notAllowed }
        if failItems.contains(item.id) { throw AgentError.notAllowed }
        ids.insert(identifier)
    }
}

final class ScheduleHTTPStub: URLProtocol {
    struct Seen { var method: String; var path: String; var token: String }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [Seen] = []

    nonisolated(unsafe) private static var capabilities: [String] = ["schedule"]
    static func reset(capabilities: [String] = ["schedule"]) { lock.lock(); log = []; self.capabilities = capabilities; lock.unlock() }
    static func seen() -> [Seen] { lock.lock(); defer { lock.unlock() }; return log }

    static func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ScheduleHTTPStub.self]
        return URLSession(configuration: config)
    }

    static func client() -> AgentClient {
        return AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: "test"),
                           session: session())
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let path = url.path + (url.query.map { "?\($0)" } ?? "")
        Self.lock.lock()
        Self.log.append(Seen(method: request.httpMethod ?? "", path: path, token: request.value(forHTTPHeaderField: "Authorization") ?? ""))
        Self.lock.unlock()
        var status = path.contains("sch_gone") ? 404 : 200
        var body = request.httpMethod == "GET"
            ? #"{"items":[{"id":"sch_1","conv":"c","kind":"reminder","text":"Laundry","state":"active","upcoming":[]}]}"#
            : "{}"
        if url.path == "/v1/health" {
            Self.lock.lock(); let caps = Self.capabilities; Self.lock.unlock()
            let quoted = caps.map { "\"\($0)\"" }.joined(separator: ",")
            body = "{\"name\":\"planloop\",\"version\":\"0\",\"api_version\":1,\"capabilities\":[\(quoted)]}"
        } else if url.path == "/v1/conversations" {
            body = #"{"conversations":[]}"#
        } else if url.path == "/v1/approvals" {
            body = #"{"approvals":[]}"#
        } else if request.httpMethod == "GET", url.path != "/v1/schedule" {
            status = 404
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

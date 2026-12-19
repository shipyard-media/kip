import XCTest
@testable import KipKit

@MainActor
final class ChatStoreTests: XCTestCase {
    func testProfile404ClearsPreviousProfile() async throws {
        let client = ScheduleHTTPStub.client() // Unknown GET routes return 404.
        let response = try await client.profile()
        XCTAssertNil(response)
        let store = ChatStore(service: client)
        store.apply(.profile(UserProfile(displayName: "Old name")))
        await store.refreshProfile()
        XCTAssertNil(store.profile)
        XCTAssertNil(store.alert)
    }

    func testProfileEventKeepsThisDevice() async throws {
        let store = ChatStore(service: DemoAgent())
        await store.refreshProfile()
        let device = try XCTUnwrap(store.profile?.deviceName)
        store.handle(.event(.profile(UserProfile(userID: "usr_owner", displayName: "Updated"))))
        XCTAssertEqual(store.profile?.displayName, "Updated")
        XCTAssertEqual(store.profile?.deviceName, device)
    }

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

    func testMultiSegmentStreamingWithContentEvents() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        // Segment 1 deltas arrive, then tool starts before content arrives (exercising closeSegment).
        store.apply(.message(conv: "c", run: "r", delta: "Checking ", content: nil, segment: 1))
        store.apply(.message(conv: "c", run: "r", delta: "that now.", content: nil, segment: 1))
        XCTAssertEqual(store.messages["c"]?.last?.status, .streaming)
        store.apply(.tool(conv: "c", run: "r", tool: "shell.exec", state: "started", ok: nil, summary: nil))
        XCTAssertEqual(store.messages["c"]?.last?.status, .sent)
        // Intermediate content for segment 1 reconciles idempotently without duplicating.
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Checking that now.", segment: 1))
        store.apply(.tool(conv: "c", run: "r", tool: "shell.exec", state: "finished", ok: true, summary: nil))
        // Segment 2 starts after tool.
        store.apply(.message(conv: "c", run: "r", delta: "Here's ", content: nil, segment: 2))
        store.apply(.message(conv: "c", run: "r", delta: "what I found.", content: nil, segment: 2))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Here's what I found.", segment: 2))
        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.count, 2)
        XCTAssertEqual(msgs.map(\.text), ["Checking that now.", "Here's what I found."])
        XCTAssertEqual(msgs.map(\.status), [.sent, .sent])
        XCTAssertEqual(msgs.map(\.segment), [1, 2])
    }

    func testMultiSegmentWithSegmentMismatchSplit() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "First ", content: nil, segment: 1))
        // Delta with different segment closes segment 1 and starts a new streaming message.
        store.apply(.message(conv: "c", run: "r", delta: "Second ", content: nil, segment: 2))
        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.count, 2)
        XCTAssertEqual(msgs[0].text, "First ")
        XCTAssertEqual(msgs[1].text, "Second ")
        XCTAssertEqual(msgs[0].status, .sent)
        XCTAssertEqual(msgs[1].status, .streaming)
        XCTAssertEqual(msgs[0].segment, 1)
        XCTAssertEqual(msgs[1].segment, 2)
    }

    func testLateContentForEarlierSegmentDoesNotSplitNewerStreamingSegment() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "First", content: nil, segment: 1))
        store.apply(.message(conv: "c", run: "r", delta: "Second ", content: nil, segment: 2))
        // Late content for segment 1 must update segment 1 without closing streaming segment 2.
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "First final", segment: 1))
        store.apply(.message(conv: "c", run: "r", delta: "part", content: nil, segment: 2))
        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.count, 2)
        XCTAssertEqual(msgs.map(\.text), ["First final", "Second part"])
        XCTAssertEqual(msgs.map(\.status), [.sent, .streaming])
    }

    func testWhitespaceOnlyStreamingRemovedOnToolAndFinish() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "  ", content: nil, segment: 1))
        // Tool removes the whitespace-only streaming message.
        store.apply(.tool(conv: "c", run: "r", tool: "shell.exec", state: "started", ok: nil, summary: nil))
        XCTAssertTrue((store.messages["c"] ?? []).isEmpty, "Whitespace-only segment should be removed on tool")
        // Whitespace-only trailing streaming message is also removed on run completion.
        store.apply(.message(conv: "c", run: "r", delta: "Real reply", content: nil, segment: 2))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Real reply", segment: 2))
        store.apply(.message(conv: "c", run: "r", delta: "\n  ", content: nil, segment: 3))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "completed")))
        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["Real reply"])
        XCTAssertEqual(msgs.map(\.status), [.sent])
    }

    func testRepeatedTextInDifferentSegmentsKept() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "Done", content: nil, segment: 1))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Done", segment: 1))
        store.apply(.message(conv: "c", run: "r", delta: "Done", content: nil, segment: 2))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Done", segment: 2))
        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.count, 2)
        XCTAssertEqual(msgs.map(\.text), ["Done", "Done"])
        XCTAssertNotEqual(msgs[0].id, msgs[1].id)
    }

    func testOldPlanloopNoSegmentsWithToolFallback() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        // Exact old-planloopd sequence: deltas -> tool started/finished -> deltas -> final content,
        // with NO segment field and NO intermediate content event.
        store.apply(.message(conv: "c", run: "r", delta: "Checking ", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: "that now.", content: nil))
        XCTAssertEqual(store.messages["c"]?.last?.status, .streaming)
        store.apply(.tool(conv: "c", run: "r", tool: "shell.exec", state: "started", ok: nil, summary: nil))
        store.apply(.tool(conv: "c", run: "r", tool: "shell.exec", state: "finished", ok: true, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: "Here's ", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: "what I found.", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Here's what I found."))
        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["Checking that now.", "Here's what I found."])
        XCTAssertEqual(msgs.map(\.status), [.sent, .sent])
        XCTAssertNotEqual(msgs[0].id, msgs[1].id)
    }

    func testContentWithSegmentHistoryAndIdempotencyBranches() async {
        let agent = FakeAgent()
        agent.stubbedHistory["a"] = ConversationHistory(id: "a", messages: [
            ChatMessage(id: "a#1", role: .assistant, text: "From history", run: "r", status: .sent, segment: nil),
        ])
        let store = await storeWithThree(agent)
        await store.open("a")
        // Add an existing segmented row (segment == 2) while nothing is streaming.
        store.apply(.message(conv: "a", run: "r", delta: nil, content: "Old seg 2", segment: 2))
        XCTAssertEqual(store.messages["a"]?.count, 2)

        // 1. History row has the same text and segment == nil -> expect no append.
        store.apply(.message(conv: "a", run: "r", delta: nil, content: "From history", segment: 1))
        XCTAssertEqual(store.messages["a"]?.count, 2)

        // 2. Existing row with the same segment -> expect idempotent replace.
        store.apply(.message(conv: "a", run: "r", delta: nil, content: "Updated seg 2", segment: 2))
        XCTAssertEqual(store.messages["a"]?.count, 2)
        XCTAssertEqual(store.messages["a"]?[1].text, "Updated seg 2")
        XCTAssertEqual(store.messages["a"]?[1].status, .sent)

        // 3. Neither exists -> expect append carrying the segment.
        store.apply(.message(conv: "a", run: "r", delta: nil, content: "Brand new seg 3", segment: 3))
        let msgs = store.messages["a"] ?? []
        XCTAssertEqual(msgs.count, 3)
        XCTAssertEqual(msgs[2].text, "Brand new seg 3")
        XCTAssertEqual(msgs[2].segment, 3)
        XCTAssertEqual(msgs[2].status, .sent)
    }

    func testLoadAfterCompletionDoesNotDuplicateMultiSegmentHistory() async {
        let agent = FakeAgent()
        agent.stubbedHistory["a"] = ConversationHistory(id: "a", messages: [
            ChatMessage(id: "a#1", role: .user, text: "Check it", run: "r1"),
            ChatMessage(id: "a#2", role: .assistant, text: "Checking that now.", run: "r1"),
            ChatMessage(id: "a#3", role: .assistant, text: "Here's what I found.", run: "r1"),
        ])
        let store = await storeWithThree(agent)
        await store.open("a")
        XCTAssertEqual(store.messages["a"]?.filter { $0.role == .assistant }.map(\.text), ["Checking that now.", "Here's what I found."])

        // Late content events (both with and without segment) must not duplicate history rows.
        store.apply(.message(conv: "a", run: "r1", delta: nil, content: "Here's what I found.", segment: 2))
        store.apply(.message(conv: "a", run: "r1", delta: nil, content: "Checking that now.", segment: nil))
        XCTAssertEqual(store.messages["a"]?.filter { $0.role == .assistant }.map(\.text), ["Checking that now.", "Here's what I found."])
    }

    func testAFailedRunLeavesItsError() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "Half", content: nil))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "error", error: "model unreachable")))
        XCTAssertEqual(store.runErrors["c"], "model unreachable")
        XCTAssertEqual(store.messages["c"]?.first?.status, .sent)
    }

    func testHeaderTitlesInTheDemoStore() async throws {
        let unpaired = ChatStore.live(environment: ["KIP_DEMO": "1", "KIP_DEMO_SCREEN": "unpaired"])
        XCTAssertEqual(HeaderTitle.list(isSetUp: unpaired.isSetUp, agentName: nil), .none)

        let store = ChatStore.live(environment: ["KIP_DEMO": "1"])
        await store.refresh()
        let id = try XCTUnwrap(store.conversations.first?.id)
        XCTAssertEqual(HeaderTitle.list(isSetUp: store.isSetUp, agentName: nil), .conversations)

        store.apply(.conversationRenamed(conv: id, title: "Updated forecast", renamed: true))
        XCTAssertEqual(store.title(of: id), "Updated forecast")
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

    func testTheCodingAgentIsNamedWhileItWorks() {
        let store = ChatStore()
        store.apply(.tool(conv: "c", run: "r", tool: "exeat.run", state: "started", ok: nil, summary: nil))
        XCTAssertNil(store.activityAgent["c"])
        store.apply(.tool(conv: "c", run: "r", tool: "exeat.run", state: "running", ok: nil, summary: nil, agent: "Grok Build"))
        XCTAssertEqual(store.activity["c"], "exeat.run")
        XCTAssertEqual(store.activityAgent["c"], "Grok Build")
        store.apply(.tool(conv: "c", run: "r", tool: "exeat.run", state: "finished", ok: true, summary: "done"))
        XCTAssertNil(store.activity["c"])
        XCTAssertNil(store.activityAgent["c"])
    }

    func testTheDemoAgentLoads() async {
        let store = ChatStore.live(environment: ["KIP_DEMO": "1"])
        await store.refresh()
        XCTAssertEqual(store.conversations.count, 4)
        XCTAssertEqual(store.pendingApprovals.count, 4)
        let first = store.conversations[0].id
        await store.open(first)
        XCTAssertEqual(store.messages[first]?.count, 8, "five messages (including a two-segment reply), a reminder card, a reminder and a scheduled request")
        XCTAssertEqual(store.messages[first]?.filter(\.isScheduleCard).count, 1)
        XCTAssertEqual(store.upcoming.count, 3, "demo mode lists its reminders")
        XCTAssertTrue(store.scheduleLoaded)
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
    var stubbedHistory: [String: ConversationHistory] = [:]
    func history(_ conv: String) async throws -> ConversationHistory { stubbedHistory[conv] ?? ConversationHistory(id: conv, messages: []) }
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

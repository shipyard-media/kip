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

    // kip#149: a reply you stopped says so where it ended, and keeps what had arrived.
    func testAStoppedReplySaysStoppedAndKeepsItsText() throws {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "Once upon", content: nil))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "cancelled")))
        let list = try XCTUnwrap(store.messages["c"])
        XCTAssertEqual(list.map(\.text), ["Once upon", ""])
        XCTAssertEqual(list.first?.status, .sent)
        XCTAssertEqual(list.last?.kind, .stopped)
        XCTAssertEqual(list.last?.run, "r")
        // Once only, however often the end is heard.
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "cancelled")))
        XCTAssertEqual(store.messages["c"]?.filter { $0.kind == .stopped }.count, 1)
        // A finished reply doesn't say it.
        store.apply(.run(RunInfo(id: "r2", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r2", delta: nil, content: "Done."))
        store.apply(.run(RunInfo(id: "r2", conv: "c", state: "success")))
        XCTAssertEqual(store.messages["c"]?.filter { $0.kind == .stopped }.count, 1)
        // Nor a run stopped before anything showed for it.
        store.apply(.run(RunInfo(id: "r3", conv: "c", state: "running")))
        store.apply(.run(RunInfo(id: "r3", conv: "c", state: "cancelled")))
        XCTAssertFalse(store.messages["c"]?.contains { $0.run == "r3" } ?? false)
    }

    func testTheHistoryKeepsAStoppedReplyStopped() throws {
        let json = #"{"id":"c","messages":[{"seq":1,"run":"r","role":"user","content":"Tell me a story"},{"seq":2,"run":"r","role":"assistant","content":"Once upon"},{"seq":3,"run":"r","role":"assistant","content":"","kind":"stopped"}]}"#
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.messages.map(\.kind), [.message, .message, .stopped])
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

    func testARequestThatFailedWhileAwayShowsWhyWhenTheChatOpens() async {
        let agent = FakeAgent()
        var failed = ConversationHistory(id: "a", messages: [
            ChatMessage(id: "a#1", role: .user, text: "Look around", run: "r1", status: .sent, segment: nil),
        ])
        failed.runTimes = [RunTime(run: "r1", state: "error", seconds: 120, error: "model unreachable")]
        agent.stubbedHistory["a"] = failed
        var answered = ConversationHistory(id: "b", messages: [
            ChatMessage(id: "b#1", role: .user, text: "Hi", run: "r2", status: .sent, segment: nil),
            ChatMessage(id: "b#2", role: .assistant, text: "Hello", run: "r2", status: .sent, segment: nil),
        ])
        answered.runTimes = [RunTime(run: "r2", state: "error", seconds: 3, error: "model unreachable")]
        agent.stubbedHistory["b"] = answered
        let store = await storeWithThree(agent)
        await store.open("a")
        XCTAssertEqual(store.runErrors["a"], "model unreachable", "no answer: the error card says why")
        await store.open("b")
        XCTAssertNil(store.runErrors["b"], "it answered: nothing to say")
    }

    func testAnEarlyStopFromHistoryNeverShowsCouldntFinish() async {
        let agent = FakeAgent()
        var stopped = ConversationHistory(id: "a", messages: [
            ChatMessage(id: "a#1", role: .user, text: "Read it all", run: "r1", status: .sent, segment: nil),
        ])
        stopped.runTimes = [RunTime(run: "r1", state: "error", seconds: 300, error: "stopped early",
                                    earlyStop: EarlyStop(why: .other))]
        agent.stubbedHistory["a"] = stopped
        let store = await storeWithThree(agent)
        await store.open("a")
        XCTAssertNil(store.runErrors["a"], "the early-stop card says it; no second card")
    }

    func testARunsErrorFromHistoryIsReadAndAnEmptyOneIsNone() throws {
        let rows = try JSONDecoder().decode([RunTime].self, from: Data(#"[{"run":"r","state":"error","ms":5000,"waited_ms":0,"error":"stopped"},{"run":"s","state":"error","error":"  "}]"#.utf8))
        XCTAssertEqual(rows[0].error, "stopped")
        XCTAssertNil(rows[1].error)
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

    func testAgentAgyTurnDoesNotDuplicateStreamedReplyOnFinalContent() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "running", ok: nil, summary: nil, agent: "Antigravity"))
        XCTAssertEqual(store.activity["c"], "agent.agy")
        XCTAssertEqual(store.activityAgent["c"], "Antigravity")

        store.apply(.message(conv: "c", run: "r", delta: "All tests ", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: "passed.\n", content: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "done", ok: true, summary: "ok", agent: "Antigravity"))
        XCTAssertNil(store.activity["c"])
        XCTAssertNil(store.activityAgent["c"])
        let steps = store.work(in: "c", run: "r")
        XCTAssertEqual(steps.count, 1)
        XCTAssertTrue(steps.allSatisfy(\.finished))
        XCTAssertEqual(steps.first?.ok, true)

        store.apply(.message(conv: "c", run: "r", delta: nil, content: "All tests passed."))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))

        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["All tests passed."])
        XCTAssertEqual(msgs.map(\.status), [.sent])
    }

    func testMultiChunkDeltasWithWhitespaceAndCRLFDoNotDuplicateAfterToolDone() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "running", ok: nil, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: "  Line one\r\n", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: "Line two\r\n  ", content: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "done", ok: true, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Line one\nLine two"))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))

        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["Line one\nLine two"])
        XCTAssertEqual(msgs.map(\.status), [.sent])
    }

    func testAgentAgyTurnWithAppendedNoteLinesReplacesStreamedReply() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "running", ok: nil, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: "I'll check back on the deploy.\n", content: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "done", ok: true, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "I'll check back on the deploy.\n\nReminder set for 3:00 PM."))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))

        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["I'll check back on the deploy.\n\nReminder set for 3:00 PM."])
        XCTAssertEqual(msgs.map(\.status), [.sent])
    }

    func testToolClosedStreamedReplyReplacedByTrimmedAndAppendedFinalContent() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "running", ok: nil, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: "  Line one\r\nLine two\r\n", content: nil))
        // A mid-stream non-terminal tool event closes the streaming row into .sent.
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "running", ok: nil, summary: nil))
        XCTAssertEqual(store.messages["c"]?.last?.status, .sent)
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "done", ok: true, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Line one\nLine two\n\nReminder set for 3:00 PM."))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))

        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["Line one\nLine two\n\nReminder set for 3:00 PM."])
        XCTAssertEqual(msgs.map(\.status), [.sent])
    }

    /// kip#215: one line before long work is a message of its own. It stays above the answer, is
    /// never one of the steps, and nothing shows twice.
    func testTheLineBeforeTheWorkStaysAMessageAboveTheAnswer() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "I'll read through ", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: "this codebase.", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "I'll read through this codebase.", opening: true))
        XCTAssertEqual(store.messages["c"]?.map(\.status), [.sent], "the line is done while the work goes on")
        store.apply(.step(conv: "c", WorkStep(id: "t1", run: "r", tool: "files.read", target: "README.md")))
        store.apply(.message(conv: "c", run: "r", delta: "It's a small ", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: "web app.", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "It's a small web app."))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))

        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["I'll read through this codebase.", "It's a small web app."])
        XCTAssertEqual(msgs.map(\.isOpening), [true, false])
        XCTAssertEqual(msgs.map(\.status), [.sent, .sent])
        XCTAssertEqual(store.work(in: "c", run: "r").map(\.role), [.tool])
    }

    /// The step's event can come before the rest of the line does.
    func testALineCutInHalfByAStepIsOneMessage() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "I'll look through ", content: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "web.search", state: "started", ok: nil, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: "your notes.", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "I'll look through your notes."))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "web.search", state: "finished", ok: true, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: "Three spots.", content: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Three spots."))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))

        XCTAssertEqual(store.messages["c"]?.map(\.text), ["I'll look through your notes.", "Three spots."])
    }

    func testPreToolCommentaryAndDistinctPostToolFinalContentWithoutPostDeltasKept() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "Let me check the files.", content: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.read", state: "started", ok: nil, summary: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.read", state: "finished", ok: true, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "The config looks good."))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))

        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["Let me check the files.", "The config looks good."])
        XCTAssertEqual(msgs.map(\.status), [.sent, .sent])
    }

    func testPreToolWordPrefixAndDistinctPostToolFinalContentBothKept() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.message(conv: "c", run: "r", delta: "Checking", content: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.exec", state: "started", ok: nil, summary: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.exec", state: "finished", ok: true, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Checking the logs showed no errors."))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))

        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["Checking", "Checking the logs showed no errors."])
        XCTAssertEqual(msgs.map(\.status), [.sent, .sent])
    }

    func testFinalContentWithSegmentAfterToolDoneDeduplicatesUnsegmentedStream() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "running", ok: nil, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: "Build succeeded.\n", content: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "running", ok: nil, summary: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "agent.agy", state: "done", ok: true, summary: nil))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Build succeeded.", segment: 1))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))

        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["Build succeeded."])
        XCTAssertEqual(msgs.map(\.segment), [1])
        XCTAssertEqual(msgs.map(\.status), [.sent])
    }

    func testContentDoesNotMatchNotifyOrFileAttachmentRows() {
        let store = ChatStore()
        let attachment = Attachment(id: "att_1", name: "shot.png", type: "image/png", size: 512, kind: .image)
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.notify(conv: "c", run: "r", message: "Done"))
        store.apply(.file(conv: "c", run: "r", tc: "tc_file", text: "Summary", attachments: [attachment]))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Done"))
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Summary", segment: 1))

        let msgs = store.messages["c"] ?? []
        XCTAssertEqual(msgs.count, 4)
        XCTAssertEqual(msgs.filter(ReplySegments.isReplyText).map(\.text), ["Done", "Summary"])
    }

    func testAgentAgyReplyIsNotDuplicatedWhenAScheduleCardFollowsIt() async {
        let agent = FakeAgent()
        agent.stubbedHistory["a"] = ConversationHistory(id: "a", messages: [])
        let store = await storeWithThree(agent)
        await store.open("a")
        store.apply(.run(RunInfo(id: "r", conv: "a", state: "running")))
        store.apply(.tool(conv: "a", run: "r", tc: "tc_1", tool: "agent.agy", state: "running", ok: nil, summary: nil))
        store.apply(.message(conv: "a", run: "r", delta: "I'll remind you.\n", content: nil))
        store.apply(.tool(conv: "a", run: "r", tc: "tc_2", tool: "schedule.add", state: "started", ok: nil, summary: nil))
        store.apply(.schedule(change: "added", item: ScheduledItem(id: "s1", conv: "a", kind: .reminder, text: "Reminder set for 9 AM."), run: "r"))
        store.apply(.tool(conv: "a", run: "r", tc: "tc_2", tool: "schedule.add", state: "finished", ok: true, summary: nil))
        store.apply(.tool(conv: "a", run: "r", tc: "tc_1", tool: "agent.agy", state: "done", ok: true, summary: nil))
        store.apply(.message(conv: "a", run: "r", delta: nil, content: "I'll remind you.\n\nReminder set for 9 AM."))
        store.apply(.run(RunInfo(id: "r", conv: "a", state: "success")))
        let list = store.messages["a"] ?? []
        XCTAssertEqual(list.filter(\.isScheduleCard).count, 1)
        XCTAssertEqual(list.filter(ReplySegments.isReplyText).map(\.text), ["I'll remind you.\n\nReminder set for 9 AM."])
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

    func testACardThatGoesWithItsStepIsNotTimedOut() throws {
        let store = ChatStore()
        store.apply(.approval(Approval(id: "ap_1", kind: .site, title: "Allow Kip to open example.com?", conv: "c", run: "r")))
        let gone = #"{"type":"approval","conv":"c","run":"r","approval":{"id":"ap_1","state":"expired","ended":true}}"#
        store.apply(try XCTUnwrap(AgentEvent.decode(gone)))
        XCTAssertTrue(store.pendingApprovals.isEmpty)
        XCTAssertTrue(store.timedOut(in: "c").isEmpty)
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
        XCTAssertEqual(store.conversations.count, 6)
        XCTAssertEqual(store.pendingApprovals.count, 5)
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

    // MARK: Sending while busy (queued follow-ups)

    func testSendingWhileBusyMarksFollowUpQueuedAndPreservesActiveRun() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")

        await store.send("First question", in: "a")
        XCTAssertEqual(store.activeRuns["a"], "run_1")
        XCTAssertEqual(store.messages["a"]?.last?.status, .sent)
        XCTAssertEqual(store.messages["a"]?.last?.run, "run_1")

        // Send a follow-up while run_1 is active.
        await store.send("Follow-up question", in: "a")
        XCTAssertEqual(store.activeRuns["a"], "run_1", "active run must stay on run_1 so Stop stops the active run")
        let followUp = store.messages["a"]?.last
        XCTAssertEqual(followUp?.text, "Follow-up question")
        XCTAssertEqual(followUp?.run, "run_2")
        XCTAssertEqual(followUp?.status, .queued)

        // Queued SSE event for run_2 must not disturb activeRuns or status.
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "queued")))
        XCTAssertEqual(store.activeRuns["a"], "run_1")
        XCTAssertEqual(store.messages["a"]?.last?.status, .queued)

        // Stop still targets the active run (run_1).
        await store.stopRun(in: "a")
        XCTAssertEqual(agent.calls, ["cancel run_1"])
    }

    func testStreamingForFirstRunStaysCleanWhileFollowUpIsQueued() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")

        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        // Start streaming segment 1 before the follow-up is sent.
        store.apply(.message(conv: "a", run: "run_1", delta: "Working on ", content: nil, segment: 1))

        // Queue follow-up while run_1 is mid-stream.
        await store.send("Follow up", in: "a")
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Working on ", "Follow up"])
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .streaming, .queued])

        // More deltas for run_1 update run_1's streaming bubble in place.
        store.apply(.message(conv: "a", run: "run_1", delta: "it now.", content: nil, segment: 1))
        store.apply(.message(conv: "a", run: "run_1", delta: nil, content: "Working on it now.", segment: 1))
        // A second segment for run_1 (after a tool) also inserts ahead of the queued follow-up.
        store.apply(.tool(conv: "a", run: "run_1", tool: "web.get", state: "started", ok: nil, summary: nil))
        store.apply(.tool(conv: "a", run: "run_1", tool: "web.get", state: "finished", ok: true, summary: nil))
        store.apply(.message(conv: "a", run: "run_1", delta: "All ", content: nil, segment: 2))
        store.apply(.message(conv: "a", run: "run_1", delta: "done.", content: nil, segment: 2))
        store.apply(.message(conv: "a", run: "run_1", delta: nil, content: "All done.", segment: 2))

        let msgs = store.messages["a"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["First", "Working on it now.", "All done.", "Follow up"])
        XCTAssertEqual(msgs.map(\.role), [.user, .assistant, .assistant, .user])
        XCTAssertEqual(msgs.map(\.status), [.sent, .sent, .sent, .queued])
    }

    func testFirstRunStartingToStreamAfterFollowUpIsQueuedOrdersBeforeQueuedMessage() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")

        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        // Queue follow-up while run_1 hasn't produced any assistant text yet.
        await store.send("Follow up", in: "a")
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Follow up"])

        // Now run_1 begins streaming its reply.
        store.apply(.message(conv: "a", run: "run_1", delta: "Answer 1", content: nil))
        let msgs = store.messages["a"] ?? []
        XCTAssertEqual(msgs.map(\.text), ["First", "Answer 1", "Follow up"])
        XCTAssertEqual(msgs.map(\.status), [.sent, .streaming, .queued])
    }

    func testQueuedRunPromotesToSentWithoutDuplicateBubble() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
            SendReceipt(run: "run_3", queued: true, position: 2),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")

        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        store.apply(.message(conv: "a", run: "run_1", delta: nil, content: "Reply 1"))
        await store.send("Second", in: "a")
        await store.send("Third", in: "a")
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .sent, .queued, .queued])

        // run_1 finishes, planloopd promotes run_2 to running and emits user message SSE event.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "done")))
        XCTAssertNil(store.activeRuns["a"])
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        XCTAssertEqual(store.activeRuns["a"], "run_2")
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .sent, .sent, .queued])

        // Trace user message SSE event for run_2 must deduplicate, not append a duplicate bubble.
        store.apply(.userMessage(conv: "a", run: "run_2", content: "Second"))
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Reply 1", "Second", "Third"])
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .sent, .sent, .queued])

        // run_2's reply inserts ahead of still-queued run_3.
        store.apply(.message(conv: "a", run: "run_2", delta: "Reply 2", content: nil))
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Reply 1", "Second", "Reply 2", "Third"])
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .sent, .sent, .streaming, .queued])

        // Also verify userMessage arriving before run(running) transitions .queued -> .sent without duplicating.
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "done")))
        store.apply(.userMessage(conv: "a", run: "run_3", content: "Third"))
        store.apply(.run(RunInfo(id: "run_3", conv: "a", state: "running")))
        XCTAssertEqual(store.activeRuns["a"], "run_3")
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Reply 1", "Second", "Reply 2", "Third"])
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .sent, .sent, .sent, .sent])
    }

    func testOpeningAndReloadingHistoryShowsAndDeduplicatesQueuedMessages() async {
        let agent = FakeAgent()
        agent.stubbedHistory["a"] = ConversationHistory(
            id: "a",
            messages: [
                ChatMessage(id: "a#1", role: .user, text: "First", run: "run_1", status: .sent),
            ],
            queued: [
                ChatMessage(id: "a#queued-run_2", role: .user, text: "Queued follow up", run: "run_2", status: .queued),
            ],
            activeRun: "run_1"
        )
        let store = await storeWithThree(agent)
        await store.open("a")

        XCTAssertEqual(store.activeRuns["a"], "run_1")
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Queued follow up"])
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .queued])

        // While run_1 is streaming locally, reloading history keeps streaming ahead of queued and doesn't duplicate run_2.
        store.apply(.message(conv: "a", run: "run_1", delta: "Streaming reply", content: nil))
        await store.refresh()
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Streaming reply", "Queued follow up"])
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .streaming, .queued])

        // Once run_2 starts and appears in history.messages, reloading replaces the queued copy with sent.
        agent.stubbedHistory["a"] = ConversationHistory(
            id: "a",
            messages: [
                ChatMessage(id: "a#1", role: .user, text: "First", run: "run_1", status: .sent),
                ChatMessage(id: "a#2", role: .assistant, text: "Streaming reply", run: "run_1", status: .sent),
                ChatMessage(id: "a#3", role: .user, text: "Queued follow up", run: "run_2", status: .sent),
            ],
            queued: [],
            activeRun: "run_2"
        )
        await store.refresh()
        XCTAssertEqual(store.activeRuns["a"], "run_2")
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Streaming reply", "Queued follow up"])
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .sent, .sent])
    }

    /// Waits until the held send has reached the agent.
    private func waitForHeldSend(_ agent: FakeAgent) async {
        for _ in 0..<200 where agent.heldCount == 0 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(agent.heldCount, 1)
    }

    func testEventsBeforeNormalSendResponseStayBelowYourMessage() async {
        let agent = FakeAgent()
        agent.sendReceipts = [SendReceipt(run: "run_1", queued: false)]
        agent.holdSends = true
        let store = await storeWithThree(agent)
        await store.open("a")

        // A normal send: nothing is running when you press Send.
        let sending = Task { await store.send("What's the weather?", in: "a") }
        await waitForHeldSend(agent)
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sending])

        // planloopd starts the run and streams before it answers the POST.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        store.apply(.notify(conv: "a", run: "run_1", message: "Checking the forecast."))
        store.apply(.message(conv: "a", run: "run_1", delta: "It will be ", content: nil))
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["What's the weather?", "Checking the forecast.", "It will be "])
        XCTAssertEqual(store.messages["a"]?.map(\.role), [.user, .assistant, .assistant])

        agent.holdSends = false
        agent.releaseSends()
        await sending.value
        store.apply(.message(conv: "a", run: "run_1", delta: nil, content: "It will be sunny."))
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["What's the weather?", "Checking the forecast.", "It will be sunny."])
        XCTAssertEqual(store.messages["a"]?.first?.status, .sent)
    }

    func testFollowUpStillSendingWhileBusyStaysBelowTheActiveRunsStream() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        agent.holdSends = true
        let sending = Task { await store.send("Follow up", in: "a") }
        await waitForHeldSend(agent)
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .sending])

        // The active run keeps streaming while the follow-up is still on its way.
        store.apply(.notify(conv: "a", run: "run_1", message: "Still working."))
        store.apply(.message(conv: "a", run: "run_1", delta: "Working on it", content: nil))
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Still working.", "Working on it", "Follow up"])

        agent.holdSends = false
        agent.releaseSends()
        await sending.value
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Still working.", "Working on it", "Follow up"])
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .sent, .streaming, .queued])
    }

    func testLateQueuedReceiptAfterRunAlreadyStartedShowsSent() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        agent.holdSends = true
        let sending = Task { await store.send("Follow up", in: "a") }
        await waitForHeldSend(agent)

        // run_1 finishes and run_2 starts before the follow-up's response arrives.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "done")))
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        XCTAssertEqual(store.activeRuns["a"], "run_2")

        agent.holdSends = false
        agent.releaseSends()
        await sending.value
        let followUp = store.messages["a"]?.last
        XCTAssertEqual(followUp?.text, "Follow up")
        XCTAssertEqual(followUp?.run, "run_2")
        XCTAssertEqual(followUp?.status, .sent, "a run already running is not waiting")
        XCTAssertEqual(store.activeRuns["a"], "run_2")

        // A stale queued event for the running run doesn't put it back to Queued.
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "queued")))
        XCTAssertEqual(store.messages["a"]?.last?.status, .sent)
    }

    func testLateQueuedReceiptAfterRunAlreadyFinishedShowsSent() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        agent.holdSends = true
        let sending = Task { await store.send("Follow up", in: "a") }
        await waitForHeldSend(agent)

        // run_2 starts and finishes before the follow-up's response arrives.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "done")))
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        store.apply(.message(conv: "a", run: "run_2", delta: nil, content: "Done."))
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "done")))
        XCTAssertNil(store.activeRuns["a"])

        agent.holdSends = false
        agent.releaseSends()
        await sending.value
        let followUp = store.messages["a"]?.first { $0.role == .user && $0.text == "Follow up" }
        XCTAssertEqual(followUp?.run, "run_2")
        XCTAssertEqual(followUp?.status, .sent, "a run that already finished is not waiting")
        XCTAssertFalse(store.messages["a"]?.contains { $0.status == .queued || $0.status == .sending } ?? true)
    }

    func testErrorCardStaysWhenQueuedFollowUpStartsAfterError() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Follow up", in: "a")
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "queued")))

        // run_1 fails, and your Mac starts the queued follow-up right away.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "error", error: "model unreachable")))
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        XCTAssertEqual(store.activeRuns["a"], "run_2")
        XCTAssertEqual(store.runErrors["a"], "model unreachable", "the failed run's error card stays visible")
        XCTAssertEqual(store.messages["a"]?.last?.status, .sent)

        // Sending again clears it, as before.
        await store.send("Again", in: "a")
        XCTAssertNil(store.runErrors["a"])
    }

    func testLimitCardStaysWhenQueuedFollowUpStartsAfterLimit() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Follow up", in: "a")

        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "limit", limit: UsageLimitHit(kind: .tokens))))
        XCTAssertNotNil(store.limitHits["a"])
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        XCTAssertEqual(store.activeRuns["a"], "run_2")
        XCTAssertNotNil(store.limitHits["a"], "the usage-limit card stays visible")
    }

    func testErrorCardStaysWhenFollowUpStartsBeforeItsReceipt() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        agent.holdSends = true
        let sending = Task { await store.send("Follow up", in: "a") }
        await waitForHeldSend(agent)
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "error", error: "model unreachable")))
        // Your follow-up is echoed back and its run starts before its receipt arrives.
        store.apply(.userMessage(conv: "a", run: "run_2", content: "Follow up"))
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        XCTAssertEqual(store.runErrors["a"], "model unreachable")

        agent.holdSends = false
        agent.releaseSends()
        await sending.value
        XCTAssertEqual(store.runErrors["a"], "model unreachable")
        XCTAssertEqual(store.messages["a"]?.last?.status, .sent)
    }

    func testNewRunThatWasNotQueuedStillClearsTheErrorCard() async {
        let agent = FakeAgent()
        agent.sendReceipts = [SendReceipt(run: "run_1", queued: false)]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "error", error: "model unreachable")))
        XCTAssertEqual(store.runErrors["a"], "model unreachable")
        // A new request from another device starts a run that was never queued.
        store.apply(.userMessage(conv: "a", run: "run_9", content: "From my phone"))
        store.apply(.run(RunInfo(id: "run_9", conv: "a", state: "running")))
        XCTAssertNil(store.runErrors["a"])
    }

    func testReloadDropsQueuedFollowUpCancelledOnAnotherDevice() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Follow up", in: "a")
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .queued])

        // The follow-up is cancelled on another device while this one misses the event.
        // History no longer lists run_2 anywhere, and run_1 has finished.
        agent.stubbedHistory["a"] = ConversationHistory(
            id: "a",
            messages: [
                ChatMessage(id: "a#1", role: .user, text: "First", run: "run_1", status: .sent),
                ChatMessage(id: "a#2", role: .assistant, text: "Reply 1", run: "run_1", status: .sent),
            ],
            queued: [],
            activeRun: nil
        )
        await store.refresh()
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Reply 1"])
        XCTAssertFalse(store.messages["a"]?.contains { $0.status == .queued } ?? true)

        // Later replies land at the end, not above a stuck Queued bubble.
        store.apply(.run(RunInfo(id: "run_3", conv: "a", state: "running")))
        store.apply(.notify(conv: "a", run: "run_3", message: "On it."))
        store.apply(.message(conv: "a", run: "run_3", delta: nil, content: "Reply 3"))
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Reply 1", "On it.", "Reply 3"])

        // And a new message sent now isn't treated as waiting behind a run.
        await store.send("Next", in: "a")
        XCTAssertEqual(store.messages["a"]?.last?.sentWhileBusy, false)
    }

    func testReloadKeepsQueuedFollowUpThatHistoryStillLists() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Follow up", in: "a")
        agent.stubbedHistory["a"] = ConversationHistory(
            id: "a",
            messages: [ChatMessage(id: "a#1", role: .user, text: "First", run: "run_1", status: .sent)],
            queued: [ChatMessage(id: "a#queued-run_2", role: .user, text: "Follow up", run: "run_2", status: .queued)],
            activeRun: "run_1"
        )
        await store.refresh()
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Follow up"])
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .queued])
    }

    func testCancellingQueuedFollowUpThatAlreadyStartedDoesNotStopIt() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Follow up", in: "a")
        // The menu was opened while run_2 was queued, but it starts before Cancel is tapped.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "done")))
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        await store.cancelQueued(run: "run_2", in: "a")
        XCTAssertFalse(agent.calls.contains("cancel run_2"))
        XCTAssertEqual(store.activeRuns["a"], "run_2")
    }

    func testCancellingQueuedRunDoesNotDisturbActiveRun() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
            SendReceipt(run: "run_3", queued: true, position: 2),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")

        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        store.apply(.tool(conv: "a", run: "run_1", tool: "exeat.run", state: "running", ok: nil, summary: nil, agent: "Claude Code"))
        await store.send("Queued 1", in: "a")
        await store.send("Queued 2", in: "a")

        // SSE cancelled event for queued run_2 removes it without touching active run_1 or its activity.
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "cancelled")))
        XCTAssertEqual(store.activeRuns["a"], "run_1")
        XCTAssertEqual(store.activity["a"], "exeat.run")
        XCTAssertEqual(store.activityAgent["a"], "Claude Code")
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Queued 2"])
        XCTAssertEqual(store.messages["a"]?.map(\.status), [.sent, .queued])

        // Calling store.cancelQueued(run:in:) cancels run_3 without disturbing active run_1.
        await store.cancelQueued(run: "run_3", in: "a")
        XCTAssertEqual(agent.calls, ["cancel run_3"])
        XCTAssertEqual(store.activeRuns["a"], "run_1")
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First"])
    }

    func testAgentClientSendMessageDecodesQueuedAndImmediateResponses() async throws {
        final class AcceptedProtocol: URLProtocol {
            nonisolated(unsafe) static var body = "{}"
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                let response = HTTPURLResponse(url: request.url!, statusCode: 202, httpVersion: nil,
                                               headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AcceptedProtocol.self]
        let client = AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:9999")!, token: "tok"),
                                 session: URLSession(configuration: config))

        AcceptedProtocol.body = #"{"run":"run_2","conv":"c_1","alias":"fast","trace":"t","queued":true,"position":1}"#
        let queued = try await client.sendMessage("follow up", attachments: [], to: "c_1")
        XCTAssertEqual(queued, SendReceipt(run: "run_2", queued: true, position: 1))

        AcceptedProtocol.body = #"{"run":"run_1","conv":"c_1","queued":false}"#
        let immediate = try await client.sendMessage("hello", attachments: [], to: "c_1")
        XCTAssertEqual(immediate, SendReceipt(run: "run_1", queued: false, position: nil))

        AcceptedProtocol.body = #"{"run":"run_0"}"#
        let legacy = try await client.sendMessage("legacy", attachments: [], to: "c_1")
        XCTAssertEqual(legacy, SendReceipt(run: "run_0", queued: false, position: nil))
    }

    // MARK: client_message_id reconciliation, steer lifecycle, cancelling & Send now

    func testSSEUserMessageReconcilesByClientMessageIDWithIdenticalDuplicateText() async {
        let agent = FakeAgent()
        agent.holdSends = true
        let store = await storeWithThree(agent)
        await store.open("a")

        let s1 = store.stage("Same text", in: "a")!
        let s2 = store.stage("Same text", in: "a")!
        let cid1 = store.messages["a"]?.first { $0.id == s1 }?.clientMessageID
        let cid2 = store.messages["a"]?.first { $0.id == s2 }?.clientMessageID
        XCTAssertNotNil(cid1)
        XCTAssertNotNil(cid2)
        XCTAssertNotEqual(cid1, cid2)

        // Echo for the second message arrives first via SSE with its client_message_id.
        store.apply(.userMessage(conv: "a", run: "run_2", content: "Same text", clientMessageID: cid2, disposition: .queued))
        let m1 = store.messages["a"]?.first { $0.id == s1 }
        let m2 = store.messages["a"]?.first { $0.id == s2 }
        XCTAssertEqual(m1?.status, .sending)
        XCTAssertNil(m1?.run)
        XCTAssertEqual(m2?.status, .queued)
        XCTAssertEqual(m2?.run, "run_2")

        // Echo for the first message arrives via SSE.
        store.apply(.userMessage(conv: "a", run: "run_1", content: "Same text", clientMessageID: cid1, disposition: .started))
        let m1After = store.messages["a"]?.first { $0.id == s1 }
        XCTAssertEqual(m1After?.status, .sent)
        XCTAssertEqual(m1After?.run, "run_1")
        XCTAssertEqual(store.messages["a"]?.filter { $0.text == "Same text" }.count, 2)
    }

    func testHistoryReloadMatchesByClientMessageIDAndPreservesSteerState() async {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        await store.open("a")

        let staged = store.stage("Keep steering", in: "a")!
        let cid = store.messages["a"]?.first { $0.id == staged }?.clientMessageID
        XCTAssertNotNil(cid)

        // Simulate active run + steered message with applied timestamp.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_1", clientMessageID: cid, content: "Keep steering"))
        store.apply(.steerApplied(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_1", clientMessageID: cid, at: "after_tools", stage: nil))

        // History returns the saved message with client_message_id and steer_id while run_1 is still active.
        agent.stubbedHistory["a"] = ConversationHistory(
            id: "a",
            messages: [
                ChatMessage(id: "a#1", role: .user, text: "Initial", run: "run_1"),
                ChatMessage(id: "a#2", role: .user, text: "Keep steering", run: "run_1", clientMessageID: cid, disposition: .steered, steerID: "str_1", targetRun: "run_1"),
            ],
            activeRun: "run_1"
        )
        await store.refresh()
        let steeredRows = store.messages["a"]?.filter { $0.text == "Keep steering" } ?? []
        XCTAssertEqual(steeredRows.count, 1)
        XCTAssertEqual(steeredRows.first?.steerState, .applied(at: "after_tools"))
    }

    func testSteerEchoNeverCollidesWithOriginalPromptOfTargetRun() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_1", queued: false, disposition: .steered, targetRun: "run_1", steerID: "str_1"),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")

        await store.send("Original prompt", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        // Steered echo from another device sharing run == "run_1".
        store.apply(.userMessage(conv: "a", run: "run_1", content: "Steer from iPad", disposition: .steered, steered: true, steerID: "str_other", targetRun: "run_1"))
        // Stopped echo sharing run == "run_1".
        store.apply(.userMessage(conv: "a", run: "run_1", content: "Stop now", disposition: .stopped, targetRun: "run_1"))

        let users = store.messages["a"]?.filter { $0.role == .user } ?? []
        XCTAssertEqual(users.map(\.text), ["Original prompt", "Steer from iPad", "Stop now"])
        XCTAssertEqual(users[0].disposition, .started)
        XCTAssertEqual(users[1].disposition, .steered)
        XCTAssertEqual(users[2].disposition, .stopped)
    }

    func testSteerLifecycleAndOutOfOrderAppliedBeforeReceipt() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("Start", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        // Hold the steer HTTP receipt while SSE steer.accepted + steer.applied arrive first.
        let staged = store.stage("Adjust course", in: "a")!
        let cid = store.messages["a"]?.first { $0.id == staged }?.clientMessageID
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .steered, targetRun: "run_1", clientMessageID: cid, steerID: "str_1"),
        ]
        agent.holdSends = true
        let sending = Task { _ = await store.send("Adjust course", in: "a", staged: staged) }
        await waitForHeldSend(agent)

        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_1", clientMessageID: cid, content: "Adjust course"))
        XCTAssertEqual(store.messages["a"]?.last?.steerState, .pending)
        store.apply(.steerApplied(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_1", clientMessageID: cid, at: "before_model", stage: nil))
        XCTAssertEqual(store.messages["a"]?.last?.steerState, .applied(at: "before_model"))

        // Late HTTP receipt arrives; must NOT downgrade .applied back to .pending.
        agent.holdSends = false
        agent.releaseSends()
        _ = await sending.value
        XCTAssertEqual(store.messages["a"]?.last?.steerState, .applied(at: "before_model"))
        XCTAssertEqual(store.messages["a"]?.last?.disposition, .steered)
    }

    func testSteerRejectedWithPromotedRunAndLateReceipt() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("Start", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        let staged = store.stage("Follow up", in: "a")!
        let cid = store.messages["a"]?.first { $0.id == staged }?.clientMessageID
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .steered, targetRun: "run_1", clientMessageID: cid, steerID: "str_2"),
        ]
        agent.holdSends = true
        let sending = Task { _ = await store.send("Follow up", in: "a", staged: staged) }
        await waitForHeldSend(agent)

        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_2", clientMessageID: cid, content: "Follow up"))
        store.apply(.steerRejected(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_2", clientMessageID: cid, reason: "run_ended", promotedRun: "run_2"))

        let promoted = store.messages["a"]?.last
        XCTAssertEqual(promoted?.run, "run_2")
        XCTAssertNil(promoted?.steerState)
        XCTAssertEqual(promoted?.status, .queued)
        XCTAssertEqual(promoted?.disposition, .queued)

        // Late HTTP receipt for old steer_1 must not revert run_2 back to run_1/.steered.
        agent.holdSends = false
        agent.releaseSends()
        _ = await sending.value
        let afterReceipt = store.messages["a"]?.last
        XCTAssertEqual(afterReceipt?.run, "run_2")
        XCTAssertNil(afterReceipt?.steerState)

        // Promoted run starts running -> transitions to .sent/.started without duplication.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "done")))
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        XCTAssertEqual(store.messages["a"]?.filter { $0.text == "Follow up" }.count, 1)
        XCTAssertEqual(store.messages["a"]?.last?.status, .sent)
        XCTAssertEqual(store.messages["a"]?.last?.disposition, .started)
    }

    func testSteerRejectedWithoutPromotedRunAndSteerAheadOfQueued() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_queued", queued: true, position: 1, disposition: .queued),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Queued item", in: "a")

        // Steer from another device arrives while run_queued is trailing.
        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_3", clientMessageID: nil, content: "Mid-run steer"))
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Mid-run steer", "Queued item"], "steered message stays chronologically ahead of trailing queued bubble")

        store.apply(.steerRejected(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_3", clientMessageID: nil, reason: "run_cancelled", promotedRun: nil))
        let rejected = store.messages["a"]?[1]
        XCTAssertEqual(rejected?.steerState, .rejected(reason: "run_cancelled"))
        XCTAssertEqual(rejected?.steerState?.caption, "Not added \u{2014} stopped before it reached Kip")
    }

    // MARK: An old status (kip#239)

    func testStopWithNoKnownRunAsksTheMac() async {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        await store.open("a")
        XCTAssertNil(store.activeRuns["a"])
        // It runs on the Mac, and this device never heard.
        agent.stubbedHistory["a"] = {
            var h = ConversationHistory(id: "a", messages: [])
            h.activeRun = "run_9"
            return h
        }()
        await store.stopRun(in: "a")
        XCTAssertEqual(agent.calls, ["cancel run_9"])
    }

    func testStoppingWhatHadEndedClearsTheStatus() async {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        await store.open("a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        agent.missing = true
        await store.stopRun(in: "a")
        XCTAssertFalse(store.isWorking(in: "a"))
        XCTAssertNil(store.alert)
    }

    func testStopBeforeItStartedStopsItOnceItHas() async {
        let agent = FakeAgent()
        agent.sendReceipts = [SendReceipt(run: "run_1", queued: false, disposition: .started)]
        let store = await storeWithThree(agent)
        await store.open("a")
        agent.holdSends = true
        let sending = Task { await store.send("Go", in: "a") }
        for _ in 0..<200 where agent.heldCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        await store.stopRun(in: "a")
        XCTAssertTrue(store.isCancelling(in: "a"))
        XCTAssertEqual(agent.calls, [])
        agent.releaseSends()
        await sending.value
        for _ in 0..<200 where agent.calls.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(agent.calls, ["cancel run_1"])
    }

    func testComingBackToTheFrontPutsTheStatusRight() async {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        store.handle(.connected)
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        store.apply(.run(RunInfo(id: "run_2", conv: "b", state: "running")))
        agent.setActiveRun("run_2", in: "b")
        agent.stubbedApprovals = [Approval(id: "ap_1", kind: .site, title: "Allow Kip to open x.com?", conv: "b")]
        await store.catchUp()
        XCTAssertFalse(store.isWorking(in: "a"), "it ended while nobody was listening")
        XCTAssertTrue(store.isWorking(in: "b"))
        XCTAssertEqual(store.liveLine(in: "b")?.words, "Waiting for you")
        XCTAssertEqual(store.liveLine(in: "b")?.state, .needsYou)
    }

    func testASandboxCardKnowsItsConversation() throws {
        let json = #"{"id":"ap_1","label":"x","state":"pending","site":"x.com:443","conv":"c_1","run":"r_1"}"#
        let approval = try JSONDecoder().decode(ExeatApproval.self, from: Data(json.utf8)).approval
        XCTAssertEqual(approval.conv, "c_1")
        XCTAssertEqual(approval.run, "r_1")
    }

    func testAnInstallThatKeepsComingBackIsSuggestedForEveryChat() throws {
        func ask(_ rest: String) throws -> InstallAsk {
            try JSONDecoder().decode(InstallAsk.self, from: Data(#"{"kind":"rust","what":"Rust","packages":[]\#(rest)}"#.utf8))
        }
        XCTAssertNil(try ask("").suggestion)
        XCTAssertNil(try ask(#","every":true,"times":2"#).suggestion)
        XCTAssertNil(try ask(#","times":5"#).suggestion, "a project's own list can't be kept")
        XCTAssertEqual(try ask(#","every":true,"times":3"#).suggestion, "This has happened 3 times. Include it from now on?")
    }

    func testTypedAlwaysAllowStartsNoRequest() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_1", queued: false, disposition: .allowed, targetRun: "run_1"),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("Build it", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("always allow", in: "a")
        XCTAssertEqual(store.messages["a"]?.last?.disposition, .allowed)
        XCTAssertEqual(store.messages["a"]?.last?.status, .sent)
        XCTAssertEqual(store.request(for: "run_1", in: "a")?.text, "Build it")
    }

    func testOptimisticStopCancellingStateAndErrorRevert() async {
        let agent = FakeAgent()
        agent.sendReceipts = [SendReceipt(run: "run_1", queued: false, disposition: .started)]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("Go", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        agent.holdCancels = true
        let stopping = Task { await store.stopRun(in: "a") }
        for _ in 0..<200 where agent.heldCancelCount == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(store.isCancelling(in: "a"))
        XCTAssertTrue(store.isWorking(in: "a"))

        // Error on cancel reverts cancellingRuns.
        agent.fail = true
        agent.holdCancels = false
        agent.releaseCancels()
        await stopping.value
        XCTAssertFalse(store.isCancelling(in: "a"))
        XCTAssertNotNil(store.alert)

        // Server-pushed state: "cancelling" keeps activeRuns and isCancelling until "cancelled".
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "cancelling")))
        XCTAssertEqual(store.activeRuns["a"], "run_1")
        XCTAssertTrue(store.isCancelling(in: "a"))
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "cancelled")))
        XCTAssertNil(store.activeRuns["a"])
        XCTAssertFalse(store.isCancelling(in: "a"))
    }

    func testInterruptedAndStoppedDispositionsMarkTargetCancelling() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_2", queued: false, disposition: .interrupted, targetRun: "run_1"),
            SendReceipt(run: "run_2", queued: false, disposition: .stopped, targetRun: "run_2"),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        await store.send("Interrupt!", in: "a")
        XCTAssertTrue(store.cancellingRuns.contains("run_1"))
        XCTAssertEqual(store.messages["a"]?.last?.disposition, .interrupted)

        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "cancelled")))
        XCTAssertFalse(store.cancellingRuns.contains("run_1"))
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        XCTAssertEqual(store.activeRuns["a"], "run_2")

        await store.send("stop", in: "a")
        XCTAssertTrue(store.cancellingRuns.contains("run_2"))
        XCTAssertEqual(store.messages["a"]?.last?.disposition, .stopped)
    }

    func testSendQueuedNowReusesAttachmentsAndAvoidsDuplication() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["mid_run_steer"]
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_2", queued: true, position: 1, disposition: .queued),
            SendReceipt(run: "run_3", queued: false, disposition: .interrupted, targetRun: "run_1"),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        let file = OutgoingAttachment(name: "doc.txt", type: "text/plain", kind: .file, data: Data("hi".utf8))
        await store.send("Queued with attachment", attachments: [file], in: "a")
        let queuedMsg = try XCTUnwrap(store.messages["a"]?.last)
        XCTAssertEqual(queuedMsg.status, .queued)
        XCTAssertEqual(queuedMsg.attachments.map(\.id), ["uploaded_doc.txt"])
        let oldCID = queuedMsg.clientMessageID

        // Tapping "Send now" cancels run_2, sets active run_1 cancelling, reuses uploaded_doc.txt, sends with mode: .interrupt.
        await store.sendQueuedNow(queuedMsg, in: "a")
        XCTAssertEqual(agent.calls, ["cancel run_2"])
        XCTAssertEqual(agent.uploadedNames, ["doc.txt"], "attachment must not be re-uploaded on Send now")
        let lastSent = try XCTUnwrap(agent.sentMessages.last)
        XCTAssertEqual(lastSent.mode, .interrupt)
        XCTAssertEqual(lastSent.attachments, ["uploaded_doc.txt"])
        XCTAssertNotEqual(lastSent.clientMessageID, oldCID)
        XCTAssertTrue(store.cancellingRuns.contains("run_1"))

        // Late SSE cancelled event for old run_2 + userMessage echo for run_3 must neither delete nor duplicate the bubble.
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "cancelled")))
        store.apply(.userMessage(conv: "a", run: "run_3", content: "Queued with attachment", clientMessageID: lastSent.clientMessageID, disposition: .interrupted, targetRun: "run_1"))
        let matches = store.messages["a"]?.filter { $0.text == "Queued with attachment" } ?? []
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.run, "run_3")
        XCTAssertEqual(matches.first?.status, .sent)
        XCTAssertEqual(matches.first?.disposition, .interrupted)
    }

    func testSendQueuedNowLegacyFallbackCancelsActiveRunAndNoOpsIfAlreadyActive() async throws {
        let agent = FakeAgent()
        agent.capabilities = [] // no mid_run_steer
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_2", queued: true, position: 1, disposition: .queued),
            SendReceipt(run: "run_3", queued: false, disposition: .started),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Second", in: "a")
        let queued = try XCTUnwrap(store.messages["a"]?.last)

        await store.sendQueuedNow(queued, in: "a")
        XCTAssertEqual(agent.calls, ["cancel run_2", "cancel run_1"])

        // No-op if message's run is already active.
        agent.calls.removeAll()
        let activeMsg = ChatMessage(id: "m_active", role: .user, text: "Active", run: "run_3", status: .queued)
        store.apply(.run(RunInfo(id: "run_3", conv: "a", state: "running")))
        await store.sendQueuedNow(activeMsg, in: "a")
        XCTAssertTrue(agent.calls.isEmpty)
    }

    func testAgentClientHTTPEncodesClientMessageIDModeAndCreateAndSendAndMaps409() async throws {
        final class InspectProtocol: URLProtocol {
            nonisolated(unsafe) static var lastBody: [String: Any]?
            nonisolated(unsafe) static var statusCode = 202
            nonisolated(unsafe) static var responseBody = "{}"
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                if let stream = request.httpBodyStream {
                    stream.open()
                    var data = Data()
                    let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
                    defer { buf.deallocate(); stream.close() }
                    while stream.hasBytesAvailable {
                        let n = stream.read(buf, maxLength: 4096)
                        if n > 0 { data.append(buf, count: n) } else { break }
                    }
                    Self.lastBody = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                } else if let data = request.httpBody {
                    Self.lastBody = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                }
                let response = HTTPURLResponse(url: request.url!, statusCode: Self.statusCode, httpVersion: nil,
                                               headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: Data(Self.responseBody.utf8))
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InspectProtocol.self]
        let client = AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:9999")!, token: "tok"),
                                 session: URLSession(configuration: config))

        InspectProtocol.statusCode = 202
        InspectProtocol.responseBody = #"{"run":"run_7","disposition":"steered","target_run":"run_1","client_message_id":"cid_7","steer_id":"str_7"}"#
        let receipt = try await client.sendMessage("steer this", attachments: [], clientMessageID: "cid_7", mode: .steer, to: "c_1")
        XCTAssertEqual(receipt.effectiveDisposition, .steered)
        XCTAssertEqual(receipt.steerID, "str_7")
        XCTAssertEqual(InspectProtocol.lastBody?["client_message_id"] as? String, "cid_7")
        XCTAssertEqual(InspectProtocol.lastBody?["mode"] as? String, "steer")

        InspectProtocol.statusCode = 201
        InspectProtocol.responseBody = #"{"id":"c_new","alias":"opus","run":"run_1","disposition":"started"}"#
        let created = try await client.createConversation(
            title: nil,
            alias: "opus",
            message: CreateConversationMessage(content: "Hello", clientMessageID: "cid_new", mode: .auto)
        )
        XCTAssertEqual(created.id, "c_new")
        XCTAssertEqual(created.effectiveReceipt?.run, "run_1")
        XCTAssertEqual(InspectProtocol.lastBody?["alias"] as? String, "opus")
        let nested = InspectProtocol.lastBody?["message"] as? [String: Any]
        XCTAssertEqual(nested?["content"] as? String, "Hello")
        XCTAssertEqual(nested?["client_message_id"] as? String, "cid_new")
        XCTAssertEqual(nested?["mode"] as? String, "auto")

        InspectProtocol.statusCode = 409
        InspectProtocol.responseBody = #"{"code":"client_message_id_conflict","error":"mismatch"}"#
        do {
            _ = try await client.sendMessage("different", attachments: [], clientMessageID: "cid_7", mode: .auto, to: "c_1")
            XCTFail("Expected clientMessageIDConflict")
        } catch let error as AgentError {
            XCTAssertEqual(error, .clientMessageIDConflict)
        }
    }

    func testSteerRejectedWithPromotedRunOutOfOrderBeforeReceiptAcceptedAndUserEcho() async throws {
        let agent = FakeAgent()
        agent.holdSends = true
        let store = await storeWithThree(agent)
        await store.open("a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        // 1. steer.rejected(promoted_run:) arrives WITHOUT client_message_id BEFORE SendReceipt.
        let staged1 = try XCTUnwrap(store.stage("Promote me", in: "a"))
        let send1 = Task { _ = await store.send("Promote me", in: "a", staged: staged1) }
        for _ in 0..<200 where agent.heldCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        store.apply(.steerRejected(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_early", clientMessageID: nil, reason: "run_ended", promotedRun: "run_2"))
        agent.sendReceipts = [SendReceipt(run: "run_1", queued: false, disposition: .steered, targetRun: "run_1", steerID: "str_early")]
        agent.holdSends = false
        agent.releaseSends()
        await send1.value

        let promoted = try XCTUnwrap(store.messages["a"]?.first { $0.id == staged1 })
        XCTAssertEqual(promoted.run, "run_2", "receipt must apply early promotion instead of leaving bubble in .sending")
        XCTAssertEqual(promoted.status, .queued)
        XCTAssertEqual(promoted.disposition, .queued)
        XCTAssertNil(promoted.steerState)

        // 2. Out-of-order steer.accepted and old steered userMessage echo MUST NOT clobber the promoted run.
        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_early", clientMessageID: promoted.clientMessageID, content: "Promote me"))
        store.apply(.userMessage(conv: "a", run: "run_1", content: "Promote me", clientMessageID: promoted.clientMessageID, disposition: .steered, steered: true, steerID: "str_early", targetRun: "run_1"))
        let afterLateEvents = try XCTUnwrap(store.messages["a"]?.first { $0.id == staged1 })
        XCTAssertEqual(afterLateEvents.run, "run_2")
        XCTAssertEqual(afterLateEvents.status, .queued)
        XCTAssertEqual(afterLateEvents.disposition, .queued)
        XCTAssertNil(afterLateEvents.steerState)

        // 3. steer.applied(at: nil) arriving before steer.accepted and receipt stays applied and repositions ahead of queued follow-up.
        agent.holdSends = true
        let staged2 = try XCTUnwrap(store.stage("Steer nil at", in: "a"))
        let cid2 = try XCTUnwrap(store.messages["a"]?.first { $0.id == staged2 }?.clientMessageID)
        let send2 = Task { _ = await store.send("Steer nil at", in: "a", staged: staged2) }
        for _ in 0..<200 where agent.heldCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        store.apply(.steerApplied(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_nil_at", clientMessageID: cid2, at: nil, stage: nil))
        let steeredIdx = try XCTUnwrap(store.messages["a"]?.firstIndex { $0.id == staged2 })
        let queuedIdx = try XCTUnwrap(store.messages["a"]?.firstIndex { $0.id == staged1 })
        XCTAssertLessThan(steeredIdx, queuedIdx, "out-of-order steer.applied must reposition ahead of queued follow-up")
        XCTAssertEqual(store.messages["a"]?[steeredIdx].steerState, .applied(at: nil))

        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_nil_at", clientMessageID: cid2, content: "Steer nil at"))
        agent.sendReceipts = [SendReceipt(run: "run_1", queued: false, disposition: .steered, targetRun: "run_1", steerID: "str_nil_at")]
        agent.holdSends = false
        agent.releaseSends()
        await send2.value
        XCTAssertEqual(store.messages["a"]?.first { $0.id == staged2 }?.steerState, .applied(at: nil))
    }

    func testOutOfOrderRunningEventDoesNotClearCancellingAndServerCancellingSurvivesCancelError() async throws {
        let agent = FakeAgent()
        agent.holdCancels = true
        agent.sendReceipts = [SendReceipt(run: "run_1", queued: false, disposition: .started)]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("Start", in: "a")
        XCTAssertEqual(store.activeRuns["a"], "run_1")

        // User taps Stop before SSE .run(running) arrives.
        let stopTask = Task { await store.stopRun(in: "a") }
        for _ in 0..<200 where agent.heldCancelCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(store.isCancelling(in: "a"))

        // Delayed SSE .run(running) must NOT clear optimistic cancelling state.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        XCTAssertTrue(store.isCancelling(in: "a"))

        // Server-confirmed SSE .run(cancelling) arrives before client cancel HTTP call fails with a timeout/error.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "cancelling")))
        agent.fail = true
        agent.holdCancels = false
        agent.releaseCancels()
        await stopTask.value
        XCTAssertTrue(store.isCancelling(in: "a"), "server-confirmed cancelling must survive client cancel error")

        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "cancelled")))
        XCTAssertFalse(store.isCancelling(in: "a"))
    }

    func testSendQueuedNowRevertsCancellingOnDeliverFailureAndHandlesAlreadyStartedOnCancelFailure() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["mid_run_steer"]
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_2", queued: true, position: 1, disposition: .queued),
            SendReceipt(run: "run_3", queued: true, position: 2, disposition: .queued),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Second", in: "a")
        await store.send("Third", in: "a")
        let queued2 = try XCTUnwrap(store.messages["a"]?.first { $0.run == "run_2" })

        // 1. deliver fails after cancelling queued2 -> active run_1 must NOT stay stuck in cancellingRuns.
        agent.failSends = true
        await store.sendQueuedNow(queued2, in: "a")
        XCTAssertFalse(store.cancellingRuns.contains("run_1"), "failed interrupt delivery must revert optimistic cancellingRuns")
        if case .failed = store.messages["a"]?.first(where: { $0.id == queued2.id })?.status {} else {
            XCTFail("expected failed status")
        }

        // 2. cancel(run_3) fails while run_3 actually started -> must restore .sent, not .queued.
        agent.failSends = false
        agent.holdCancels = true
        let queued3 = try XCTUnwrap(store.messages["a"]?.first { $0.run == "run_3" })
        let sendNowTask = Task { await store.sendQueuedNow(queued3, in: "a") }
        for _ in 0..<200 where agent.heldCancelCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "done")))
        store.apply(.run(RunInfo(id: "run_3", conv: "a", state: "running")))
        agent.fail = true
        agent.holdCancels = false
        agent.releaseCancels()
        await sendNowTask.value

        let restored3 = try XCTUnwrap(store.messages["a"]?.first { $0.id == queued3.id })
        XCTAssertEqual(restored3.status, .sent)
        XCTAssertEqual(restored3.run, "run_3")
    }

    func testHistoryReloadClearsSlowSendingPreservesRejectedSteerAndDoesNotCollideSteerWithPrompt() async throws {
        let agent = FakeAgent()
        agent.holdSends = true
        let store = await storeWithThree(agent)
        store.slowSendThreshold = .milliseconds(250)
        await store.open("a")

        // 1. Staged message enters slowSendingIDs; history reload reconciles it and must clear slowSendingIDs.
        let staged = try XCTUnwrap(store.stage("Slow reload", in: "a"))
        let cid = try XCTUnwrap(store.messages["a"]?.first { $0.id == staged }?.clientMessageID)
        XCTAssertFalse(store.isSlowSending(staged), "must not show Sending... immediately")
        // Poll instead of a fixed sleep: on loaded CI runners the indicator's timer can fire late.
        let deadline = ContinuousClock.now + .seconds(5)
        while !store.isSlowSending(staged), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(store.isSlowSending(staged))

        agent.stubbedHistory["a"] = ConversationHistory(
            id: "a",
            messages: [
                ChatMessage(id: "a#1", role: .user, text: "Slow reload", run: "run_1", clientMessageID: cid, disposition: .started),
            ],
            activeRun: nil
        )
        await store.refresh()
        XCTAssertFalse(store.isSlowSending(staged), "reconciled message must clear slowSendingIDs")
        XCTAssertFalse(store.optimisticWorkingConversations.contains("a"))

        // 2. Rejected steer with identical text to the original prompt (and nil clientMessageID on history row)
        // must neither collide with the prompt nor vanish when history reloads after the run ends.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_dup", clientMessageID: nil, content: "Slow reload"))
        store.apply(.steerRejected(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_dup", clientMessageID: nil, reason: "run_ended", promotedRun: nil))
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "done")))

        agent.stubbedHistory["a"] = ConversationHistory(
            id: "a",
            messages: [
                ChatMessage(id: "a#1", role: .user, text: "Slow reload", run: "run_1"),
            ],
            activeRun: nil
        )
        await store.refresh()
        let matching = store.messages["a"]?.filter { $0.text == "Slow reload" } ?? []
        XCTAssertEqual(matching.count, 2, "rejected steer with same text as prompt must stay distinct and visible")
        XCTAssertTrue(matching.contains { $0.steerState == .rejected(reason: "run_ended") })
    }

    func testRepositionInRunNeverMovesSteerDownPastNewerReplies() async throws {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_queued", queued: true, position: 1, disposition: .queued),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Queued item", in: "a")

        // Steer S1 starts, steer.accepted places it ahead of Queued item.
        let s1 = try XCTUnwrap(store.stage("Steer one", in: "a"))
        let cid1 = try XCTUnwrap(store.messages["a"]?.first { $0.id == s1 }?.clientMessageID)
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .steered, targetRun: "run_1", clientMessageID: cid1, steerID: "str_1"),
        ]
        agent.holdSends = true
        let sending1 = Task { _ = await store.send("Steer one", in: "a", staged: s1) }
        await waitForHeldSend(agent)

        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_1", clientMessageID: cid1, content: "Steer one"))
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Steer one", "Queued item"])

        // Reply and second steer arrive after S1.
        store.apply(.message(conv: "a", run: "run_1", delta: nil, content: "Reply 1", segment: 1))
        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_2", clientMessageID: nil, content: "Steer two"))
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Steer one", "Reply 1", "Steer two", "Queued item"])

        // Late HTTP receipt and late steer.applied for S1 must NOT move S1 down past Reply 1 / Steer two.
        agent.holdSends = false
        agent.releaseSends()
        await sending1.value
        store.apply(.steerApplied(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_1", clientMessageID: cid1, at: "after_tools", stage: nil))
        XCTAssertEqual(store.messages["a"]?.map(\.text), ["First", "Steer one", "Reply 1", "Steer two", "Queued item"])
    }

    func testHistoryReloadDoesNotDowngradeEndedSteerDropsStalePendingAndPlacesRejectedNearRun() async throws {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        await store.open("a")

        // 1. Live .pending steer is NOT downgraded when history returns .applied after run ended.
        let s1 = try XCTUnwrap(store.stage("Steer ended", in: "a"))
        let cid1 = try XCTUnwrap(store.messages["a"]?.first { $0.id == s1 }?.clientMessageID)
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_1", clientMessageID: cid1, content: "Steer ended"))

        // 2. Another unpersisted .pending steer on run_1 that was never saved in history.
        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_unpersisted", clientMessageID: nil, content: "Ghost pending"))

        // 3. A .rejected steer on run_1, followed by a newer run_2 in history.
        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_rej", clientMessageID: nil, content: "Rejected steer"))
        store.apply(.steerRejected(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_rej", clientMessageID: nil, reason: "run_ended", promotedRun: nil))
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "done")))

        // History decoded with run_1 ended and run_2 newer; str_1 was applied in history.
        agent.stubbedHistory["a"] = ConversationHistory(
            id: "a",
            messages: [
                ChatMessage(id: "a#1", role: .user, text: "Prompt 1", run: "run_1"),
                ChatMessage(id: "a#2", role: .user, text: "Steer ended", run: "run_1", clientMessageID: cid1, disposition: .steered, steerID: "str_1", targetRun: "run_1", steerState: .applied(at: nil)),
                ChatMessage(id: "a#3", role: .assistant, text: "Reply 1", run: "run_1"),
                ChatMessage(id: "a#4", role: .user, text: "Prompt 2", run: "run_2"),
                ChatMessage(id: "a#5", role: .assistant, text: "Reply 2", run: "run_2"),
            ],
            activeRun: nil
        )
        await store.refresh()

        let msgs = store.messages["a"] ?? []
        let endedSteer = try XCTUnwrap(msgs.first { $0.text == "Steer ended" })
        XCTAssertEqual(endedSteer.steerState, .applied(at: nil), "ended run steer in history must not be downgraded back to .pending")
        XCTAssertFalse(msgs.contains { $0.text == "Ghost pending" }, "unpersisted .pending steer of ended run must not stay forever")

        let rejectedIndex = try XCTUnwrap(msgs.firstIndex { $0.text == "Rejected steer" })
        let prompt2Index = try XCTUnwrap(msgs.firstIndex { $0.text == "Prompt 2" })
        XCTAssertLessThan(rejectedIndex, prompt2Index, "retained rejected steer for run_1 must stay near run_1 before run_2")
    }

    func testApplyReceiptMatchesReconciledHistoryRowByClientMessageIDAndSteerID() async throws {
        let agent = FakeAgent()
        agent.holdSends = true
        let store = await storeWithThree(agent)
        await store.open("a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        let staged = try XCTUnwrap(store.stage("Reconcile me", in: "a"))
        let cid = try XCTUnwrap(store.messages["a"]?.first { $0.id == staged }?.clientMessageID)
        let sending = Task { _ = await store.send("Reconcile me", in: "a", staged: staged) }
        await waitForHeldSend(agent)

        // While POST /messages is in flight, history reload replaces the local staged ID with server ID "a#9".
        agent.stubbedHistory["a"] = ConversationHistory(
            id: "a",
            messages: [
                ChatMessage(id: "a#9", role: .user, text: "Reconcile me", run: "run_1", clientMessageID: cid),
            ],
            activeRun: "run_1"
        )
        await store.refresh()
        XCTAssertNil(store.messages["a"]?.first { $0.id == staged })
        XCTAssertNotNil(store.messages["a"]?.first { $0.id == "a#9" })

        // POST /messages returns a steer receipt -> must update "a#9" via clientMessageID fallback.
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .steered, targetRun: "run_1", clientMessageID: cid, steerID: "str_reconciled"),
        ]
        agent.holdSends = false
        agent.releaseSends()
        await sending.value

        let row = try XCTUnwrap(store.messages["a"]?.first { $0.id == "a#9" })
        XCTAssertEqual(row.disposition, .steered)
        XCTAssertEqual(row.steerID, "str_reconciled")
        XCTAssertEqual(row.steerState, .pending)
    }

    func testSendQueuedNowDoesNotDuplicateDuringCancelHistoryReloadOrEcho() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["mid_run_steer"]
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_2", queued: true, position: 1, disposition: .queued),
            SendReceipt(run: "run_3", queued: false, disposition: .interrupted, targetRun: "run_1"),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Promote via send now", in: "a")
        let queued = try XCTUnwrap(store.messages["a"]?.last)
        let oldCID = try XCTUnwrap(queued.clientMessageID)

        agent.holdCancels = true
        let sendNowTask = Task { await store.sendQueuedNow(queued, in: "a") }
        for _ in 0..<200 where agent.heldCancelCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        // History reload while cancel(run_2) is in flight still sees run_2 queued with oldCID -> must not duplicate.
        agent.stubbedHistory["a"] = ConversationHistory(
            id: "a",
            messages: [ChatMessage(id: "a#1", role: .user, text: "First", run: "run_1")],
            queued: [ChatMessage(id: "a#queued-run_2", role: .user, text: "Promote via send now", run: "run_2", status: .queued, clientMessageID: oldCID, disposition: .queued)],
            activeRun: "run_1"
        )
        await store.refresh()
        XCTAssertEqual(store.messages["a"]?.filter { $0.text == "Promote via send now" }.count, 1)

        // SSE cancelled for old run_2 arrives while cancel HTTP is still returning -> must not delete the row.
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "cancelled")))
        XCTAssertEqual(store.messages["a"]?.filter { $0.text == "Promote via send now" }.count, 1)

        agent.holdCancels = false
        agent.releaseCancels()
        await sendNowTask.value

        let rows = store.messages["a"]?.filter { $0.text == "Promote via send now" } ?? []
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.run, "run_3")
        XCTAssertEqual(rows.first?.disposition, .interrupted)
        XCTAssertEqual(rows.first?.status, .sent)
    }

    func testApplyPromotedSteerMovesBubbleWhenPromotedRunAlreadyStarted() async throws {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        await store.open("a")

        store.apply(.userMessage(conv: "a", run: "run_1", content: "Prompt 1", disposition: .started))
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        // Steer S1 accepted inside run_1 before Reply 1 arrives.
        let staged = try XCTUnwrap(store.stage("Promoted late", in: "a"))
        let cid = try XCTUnwrap(store.messages["a"]?.first { $0.id == staged }?.clientMessageID)
        store.apply(.steerAccepted(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_promo", clientMessageID: cid, content: "Promoted late"))
        store.apply(.message(conv: "a", run: "run_1", delta: nil, content: "Reply 1", segment: 1))
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "done")))

        // Promoted run_2 already started and began streaming Reply 2 before steer.rejected arrives.
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        store.apply(.message(conv: "a", run: "run_2", delta: "Reply 2", content: nil, segment: 1))
        store.apply(.steerRejected(conv: "a", run: "run_1", targetRun: "run_1", steerID: "str_promo", clientMessageID: cid, reason: "run_ended", promotedRun: "run_2"))

        XCTAssertEqual(store.messages["a"]?.map(\.text), ["Prompt 1", "Reply 1", "Promoted late", "Reply 2"])
        let promoted = try XCTUnwrap(store.messages["a"]?.first { $0.text == "Promoted late" })
        XCTAssertEqual(promoted.run, "run_2")
        XCTAssertEqual(promoted.status, .sent)
        XCTAssertEqual(promoted.disposition, .started)
        XCTAssertNil(promoted.steerState)

        // Also when promoted run started without reply rows yet while a trailing .sending follow-up waits.
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "done")))
        store.apply(.userMessage(conv: "a", run: "run_3", content: "Prompt 3", disposition: .started))
        store.apply(.run(RunInfo(id: "run_3", conv: "a", state: "running")))
        let s2 = try XCTUnwrap(store.stage("Promoted before sending", in: "a"))
        let cid2 = try XCTUnwrap(store.messages["a"]?.first { $0.id == s2 }?.clientMessageID)
        store.apply(.steerAccepted(conv: "a", run: "run_3", targetRun: "run_3", steerID: "str_promo2", clientMessageID: cid2, content: "Promoted before sending"))
        store.apply(.message(conv: "a", run: "run_3", delta: nil, content: "Reply 3", segment: 1))
        _ = store.stage("Trailing sending", in: "a")
        store.apply(.run(RunInfo(id: "run_3", conv: "a", state: "done")))
        store.apply(.run(RunInfo(id: "run_4", conv: "a", state: "running")))
        store.apply(.steerRejected(conv: "a", run: "run_3", targetRun: "run_3", steerID: "str_promo2", clientMessageID: cid2, reason: "run_ended", promotedRun: "run_4"))
        let suffix = Array((store.messages["a"] ?? []).suffix(3).map(\.text))
        XCTAssertEqual(suffix, ["Reply 3", "Promoted before sending", "Trailing sending"])
    }

    func testQueuedRunEventDoesNotFlipInterruptedSteeredOrStoppedToQueued() async throws {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_2", queued: false, disposition: .interrupted, targetRun: "run_1"),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        await store.send("Interrupting", in: "a")
        // run_2 emits queued while run_1 is cancelling: must NOT flip .interrupted message to .queued.
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "queued")))
        let interrupted = try XCTUnwrap(store.messages["a"]?.last)
        XCTAssertEqual(interrupted.disposition, .interrupted)
        XCTAssertEqual(interrupted.status, .sent)

        // Started, steered and stopped messages must also stay .sent if a queued event arrives for their run.
        store.apply(.userMessage(conv: "a", run: "run_3", content: "Steered", disposition: .steered, steered: true, steerID: "str_x", targetRun: "run_3"))
        store.apply(.userMessage(conv: "a", run: "run_4", content: "Stopped", disposition: .stopped, targetRun: "run_4"))
        store.apply(.userMessage(conv: "a", run: "run_5", content: "Started", disposition: .started))
        store.apply(.run(RunInfo(id: "run_3", conv: "a", state: "queued")))
        store.apply(.run(RunInfo(id: "run_4", conv: "a", state: "queued")))
        store.apply(.run(RunInfo(id: "run_5", conv: "a", state: "queued")))
        XCTAssertEqual(store.messages["a"]?.first { $0.text == "Steered" }?.status, .sent)
        XCTAssertEqual(store.messages["a"]?.first { $0.text == "Stopped" }?.status, .sent)
        XCTAssertEqual(store.messages["a"]?.first { $0.text == "Started" }?.status, .sent)
    }

    func testInterruptInProgressClearsAfterRunFinishesAndHistoryReload() async throws {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_2", queued: false, disposition: .interrupted, targetRun: "run_1"),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))

        await store.send("Stop and replace", in: "a")
        let interrupted = try XCTUnwrap(store.messages["a"]?.last)
        XCTAssertTrue(store.isInterruptInProgress(for: interrupted, in: "a"))

        // Target run finishes cancelling; new run_2 hasn't started yet -> still in progress.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "cancelled")))
        XCTAssertTrue(store.isInterruptInProgress(for: interrupted, in: "a"))

        // New run_2 runs and finishes -> no longer in progress.
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))
        XCTAssertTrue(store.isInterruptInProgress(for: interrupted, in: "a"))
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "done")))
        XCTAssertFalse(store.isInterruptInProgress(for: interrupted, in: "a"))

        // Reloading historical .interrupted message from an idle conversation is NOT in progress.
        agent.stubbedHistory["b"] = ConversationHistory(
            id: "b",
            messages: [
                ChatMessage(id: "b#1", role: .user, text: "Old", run: "run_old_1"),
                ChatMessage(id: "b#2", role: .user, text: "Old interrupt", run: "run_old_2", disposition: .interrupted, targetRun: "run_old_1"),
                ChatMessage(id: "b#3", role: .assistant, text: "Old reply", run: "run_old_2"),
            ],
            activeRun: nil
        )
        await store.open("b")
        let historical = try XCTUnwrap(store.messages["b"]?.first { $0.id == "b#2" })
        XCTAssertFalse(store.isInterruptInProgress(for: historical, in: "b"))
    }

    // MARK: Bosun review races on PR #105

    func testDeliverTimeoutAfterSSEConfirmedKeepsSentOrQueued() async throws {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        await store.open("a")

        // The POST is still in flight when the SSE echo confirms the message as sent.
        agent.holdSends = true
        let sending = Task { await store.send("Confirmed by echo", in: "a") }
        await waitForHeldSend(agent)
        let cid = try XCTUnwrap(store.messages["a"]?.last?.clientMessageID)
        store.apply(.userMessage(conv: "a", run: "run_1", content: "Confirmed by echo", clientMessageID: cid))
        XCTAssertEqual(store.messages["a"]?.last?.status, .sent)

        // Then the HTTP request times out: the message must stay sent.
        agent.sendError = AgentError.notConnected
        agent.holdSends = false
        agent.releaseSends()
        _ = await sending.value
        let rows = store.messages["a"]?.filter { $0.text == "Confirmed by echo" } ?? []
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.status, .sent)
        XCTAssertEqual(rows.first?.clientMessageID, cid)

        // Same for a follow-up the echo confirmed as queued.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        agent.sendError = nil
        agent.holdSends = true
        let sendingQueued = Task { await store.send("Queued follow up", in: "a") }
        await waitForHeldSend(agent)
        let qcid = try XCTUnwrap(store.messages["a"]?.last?.clientMessageID)
        store.apply(.userMessage(conv: "a", run: "run_2", content: "Queued follow up", clientMessageID: qcid, disposition: .queued))
        XCTAssertEqual(store.messages["a"]?.last?.status, .queued)

        agent.sendError = AgentError.notConnected
        agent.holdSends = false
        agent.releaseSends()
        _ = await sendingQueued.value
        let queuedRows = store.messages["a"]?.filter { $0.text == "Queued follow up" } ?? []
        XCTAssertEqual(queuedRows.count, 1)
        XCTAssertEqual(queuedRows.first?.status, .queued)
    }

    func testDeliverFailureStillMarksUnconfirmedMessageFailed() async throws {
        let agent = FakeAgent()
        agent.failSends = true
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("Never arrived", in: "a")
        guard case .failed = store.messages["a"]?.last?.status else {
            return XCTFail("an unconfirmed send that fails is marked failed")
        }
    }

    func testRetryIgnoresMessagesThatAreNotFailed() async throws {
        let agent = FakeAgent()
        agent.failSends = true
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("Retry me twice", in: "a")
        let failed = try XCTUnwrap(store.messages["a"]?.last)
        guard case .failed = failed.status else { return XCTFail("setup: message should be failed") }

        // Double tap: both retries see the failed snapshot, but only the first may deliver.
        agent.failSends = false
        agent.holdSends = true
        let first = Task { await store.retry(failed, in: "a") }
        await waitForHeldSend(agent)
        let second = Task { await store.retry(failed, in: "a") }
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(agent.sentMessages.filter { $0.text == "Retry me twice" }.count, 2, "one failed send plus one retry")

        agent.holdSends = false
        agent.releaseSends()
        _ = await first.value
        _ = await second.value
        XCTAssertEqual(agent.sentMessages.filter { $0.text == "Retry me twice" }.count, 2)
        let rows = store.messages["a"]?.filter { $0.text == "Retry me twice" } ?? []
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.status, .sent)

        // Retrying a message that is already sent does nothing.
        let sent = try XCTUnwrap(rows.first)
        await store.retry(sent, in: "a")
        XCTAssertEqual(agent.sentMessages.filter { $0.text == "Retry me twice" }.count, 2)
        XCTAssertEqual(store.messages["a"]?.filter { $0.text == "Retry me twice" }.count, 1)
    }

    func testSendQueuedNowDoesNotResendWhenQueuedRunStartedDuringCancel() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["mid_run_steer"]
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false, disposition: .started),
            SendReceipt(run: "run_2", queued: true, position: 1, disposition: .queued),
            SendReceipt(run: "run_3", queued: false, disposition: .interrupted, targetRun: "run_1"),
        ]
        let store = await storeWithThree(agent)
        await store.open("a")
        await store.send("First", in: "a")
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        await store.send("Promote via send now", in: "a")
        let queued = try XCTUnwrap(store.messages["a"]?.last)
        XCTAssertEqual(queued.status, .queued)
        let oldCID = try XCTUnwrap(queued.clientMessageID)
        let sendsBefore = agent.sentMessages.count

        agent.holdCancels = true
        let sendNowTask = Task { await store.sendQueuedNow(queued, in: "a") }
        for _ in 0..<200 where agent.heldCancelCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        // run_1 finishes and the queued run_2 starts while cancel(run_2) is in flight; the cancel still returns 200.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "done")))
        store.apply(.run(RunInfo(id: "run_2", conv: "a", state: "running")))

        agent.holdCancels = false
        agent.releaseCancels()
        await sendNowTask.value

        XCTAssertEqual(agent.sentMessages.count, sendsBefore, "a run that already started must not be re-submitted")
        let rows = store.messages["a"]?.filter { $0.text == "Promote via send now" } ?? []
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.run, "run_2")
        XCTAssertEqual(rows.first?.clientMessageID, oldCID)
        XCTAssertEqual(rows.first?.status, .sent)
        XCTAssertNotEqual(rows.first?.disposition, .interrupted)
    }

    // MARK: Chats that start somewhere else

    func testAChatStartedElsewhereGetsItsName() async throws {
        let agent = FakeAgent()
        let store = await storeWithThree(agent)
        agent.add(ConversationSummary(id: "script", title: "Weekly numbers", renamed: true, symbol: "chart.bar"))
        store.apply(.run(RunInfo(id: "r9", conv: "script", state: "running")))
        XCTAssertEqual(store.title(of: "script"), "New Conversation", "until the Mac says")
        for _ in 0..<200 where store.conversations.first(where: { $0.id == "script" })?.title == nil {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(store.title(of: "script"), "Weekly numbers")
        XCTAssertEqual(store.conversations.first?.symbol, "chart.bar")
        XCTAssertEqual(store.conversations.filter { $0.id == "script" }.count, 1)
    }
}

/// An agent that records what Kip asked of it.
final class FakeAgent: AgentService, @unchecked Sendable {
    private let lock = NSLock()
    var calls: [String] = []
    var fail = false
    var failSends = false
    var sendError: Error?
    var createError: Error?
    var missing = false
    var capabilities: [String] = []
    private var rows: [ConversationSummary] = [
        ConversationSummary(id: "a", title: "First"),
        ConversationSummary(id: "b", title: "Second"),
        ConversationSummary(id: "c", title: "Third"),
    ]
    private let original = ["a": "First", "b": "Second", "c": "Third"]
    func add(_ row: ConversationSummary) { rows.append(row) }

    private func check() throws {
        if fail { throw AgentError.server(500, "No.") }
        if missing { throw AgentError.server(404, "unknown conversation") }
    }

    func health() async throws -> AgentHealth { AgentHealth(name: "planloop", version: "0", apiVersion: 1, capabilities: capabilities) }
    func conversations() async throws -> [ConversationSummary] { rows }
    var createdConversationID = "new"
    var failCreate = false
    var holdCreates = false
    private var heldCreates: [CheckedContinuation<Void, Never>] = []
    var heldCreateCount: Int { heldCreates.count }
    func releaseCreates() {
        let waiting = heldCreates
        heldCreates = []
        waiting.forEach { $0.resume() }
    }
    var createConversationCalls: [(title: String?, alias: String?, message: CreateConversationMessage?)] = []
    var createdConversationResponse: CreatedConversation?

    func createConversation() async throws -> String {
        calls.append("createConversation")
        if holdCreates { await withCheckedContinuation { heldCreates.append($0) } }
        if failCreate { throw AgentError.notConnected }
        return createdConversationID
    }

    func createConversation(
        title: String?,
        alias: String?,
        message: CreateConversationMessage?
    ) async throws -> CreatedConversation {
        createConversationCalls.append((title, alias, message))
        if holdCreates { await withCheckedContinuation { heldCreates.append($0) } }
        if let createError { throw createError }
        if failCreate { throw AgentError.notConnected }
        if let createdConversationResponse { return createdConversationResponse }
        return CreatedConversation(
            id: createdConversationID,
            alias: alias,
            run: "run_created",
            disposition: .started,
            receipt: SendReceipt(run: "run_created", queued: false, disposition: .started, clientMessageID: message?.clientMessageID)
        )
    }

    var stubbedHistory: [String: ConversationHistory] = [:]
    var sendReceipts: [SendReceipt] = []
    var sentMessages: [(text: String, attachments: [String], clientMessageID: String?, mode: SendMode?, conv: String)] = []
    /// When set, `sendMessage` waits here until the test lets the response through, so the test
    /// can deliver events that arrive before `POST /messages` returns.
    var holdSends = false
    private var held: [CheckedContinuation<Void, Never>] = []
    var heldCount: Int { held.count }
    func releaseSends() {
        let waiting = held
        held = []
        waiting.forEach { $0.resume() }
    }
    var holdCancels = false
    private var heldCancels: [CheckedContinuation<Void, Never>] = []
    var heldCancelCount: Int { heldCancels.count }
    func releaseCancels() {
        let waiting = heldCancels
        heldCancels = []
        waiting.forEach { $0.resume() }
    }
    var uploadedNames: [String] = []
    var activeUploads = 0
    var maxConcurrentUploads = 0
    var uploadDelay: Duration?
    /// Uploads named in failUploadNames fail without waiting for uploadDelay.
    var failUploadsImmediately = false
    var failUploadNames: Set<String> = []
    func upload(_ attachment: OutgoingAttachment, to conv: String) async throws -> Attachment {
        let shouldFail: Bool = lock.withLock {
            uploadedNames.append(attachment.name)
            activeUploads += 1
            maxConcurrentUploads = max(maxConcurrentUploads, activeUploads)
            return failUploadNames.contains(attachment.name)
        }
        if let uploadDelay, !(shouldFail && failUploadsImmediately) { try? await Task.sleep(for: uploadDelay) }
        lock.withLock {
            activeUploads -= 1
        }
        if shouldFail { throw AgentError.server(500, "upload failed") }
        return Attachment(id: "uploaded_\(attachment.name)", name: attachment.name, type: attachment.type, size: attachment.data.count, kind: attachment.kind)
    }
    var stubbedAssets: [String: ConversationAssets] = [:]
    var assetCalls: [String] = []
    func assets(_ conv: String, kind: AssetQueryKind?, query: String?) async throws -> ConversationAssets {
        lock.withLock { assetCalls.append(conv) }
        return stubbedAssets[conv] ?? ConversationAssets(conversationID: conv)
    }
    func history(_ conv: String) async throws -> ConversationHistory { stubbedHistory[conv] ?? ConversationHistory(id: conv, messages: []) }
    func send(_ text: String, to conv: String) async throws -> String { "r" }
    func sendMessage(_ text: String, attachments: [String], to conv: String) async throws -> SendReceipt {
        try await sendMessage(text, attachments: attachments, clientMessageID: nil, mode: nil, to: conv)
    }
    func sendMessage(
        _ text: String,
        attachments: [String],
        clientMessageID: String?,
        mode: SendMode?,
        to conv: String
    ) async throws -> SendReceipt {
        lock.withLock {
            sentMessages.append((text, attachments, clientMessageID, mode, conv))
        }
        if holdSends { await withCheckedContinuation { held.append($0) } }
        if let sendError { throw sendError }
        if failSends { throw AgentError.notConnected }
        if let nextReceipt: SendReceipt = lock.withLock({
            guard !sendReceipts.isEmpty else { return nil }
            var next = sendReceipts.removeFirst()
            if next.clientMessageID == nil { next.clientMessageID = clientMessageID }
            return next
        }) {
            return nextReceipt
        }
        return SendReceipt(run: try await send(text, to: conv), queued: false, disposition: .started, clientMessageID: clientMessageID)
    }
    func cancel(run: String) async throws {
        lock.withLock { calls.append("cancel \(run)") }
        if holdCancels { await withCheckedContinuation { heldCancels.append($0) } }
        try check()
    }
    func setModel(_ alias: String?, for conv: String) async throws {
        lock.withLock { calls.append("setModel \(alias ?? "nil") \(conv)") }
    }
    func raiseDailyLimit(by tokens: Int) async throws -> UsageSummary {
        UsageSummary(used: 0, limit: tokens, dailyLimit: tokens)
    }
    var stubbedApprovals: [Approval] = []
    func approvals() async throws -> [Approval] { stubbedApprovals }
    func setActiveRun(_ run: String?, in conv: String) {
        for i in rows.indices where rows[i].id == conv { rows[i].activeRun = run }
    }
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

    var settingsResult = SettingsOfferResult(ok: true, changes: [])
    var settingsError: Error?
    func applySettingsOffer(_ id: String, in conv: String) async throws -> SettingsOfferResult {
        calls.append("applySettings \(conv) \(id)")
        if let settingsError { throw settingsError }
        return settingsResult
    }
    func dismissSettingsOffer(_ id: String, in conv: String) async throws {
        calls.append("dismissSettings \(conv) \(id)")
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
    func projectFile(_ path: String, in conv: String?, range: String?) async throws -> ProjectFile {
        calls.append("file \(path)")
        return ProjectFile(data: Data([0x89, 0x50, 0x4E, 0x47]), status: 200, headers: ["Content-Type": "image/png"])
    }
    func previewPicture(_ id: String) async throws -> Data {
        calls.append("picture \(id)")
        throw AgentError.notConnected
    }
    nonisolated func events() -> AsyncStream<AgentStreamUpdate> { AsyncStream { $0.finish() } }
}


// MARK: Media, files and links (the inspector)

@MainActor
final class ChatStoreAssetsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func file(_ id: String, at seconds: TimeInterval) -> ConversationAsset {
        ConversationAsset(id: id, kind: .file, source: .generated, name: "\(id).txt", createdAt: t0.addingTimeInterval(seconds))
    }

    private func link(_ id: String, _ url: String, at seconds: TimeInterval, title: String? = nil) -> ConversationLink {
        ConversationLink(id: id, url: url, title: title, sender: .assistant, createdAt: t0.addingTimeInterval(seconds))
    }

    /// Waits for work the store started on its own (a reload after `lagged`).
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func testLoadsWhatYourMacLists() async {
        let agent = AssetsAgent(reply: .success(ConversationAssets(conversationID: "c", mediaAndFiles: [file("a", at: 10)],
                                                                   links: [link("l", "https://kip.example", at: 5)])))
        let store = ChatStore(service: agent)
        XCTAssertFalse(store.hasLoadedAssets("c"))
        XCTAssertTrue(store.assets(in: "c").isEmpty)
        await store.loadAssets("c")
        XCTAssertTrue(store.hasLoadedAssets("c"))
        XCTAssertFalse(store.derivedAssets.contains("c"))
        XCTAssertTrue(store.loadingAssets.isEmpty)
        XCTAssertEqual(store.assets["c"]?.mediaAndFiles.map(\.id), ["a"])
        XCTAssertEqual(store.assets(in: "c").links.map(\.id), ["l"])
        let calls = await agent.calls
        XCTAssertEqual(calls, ["assets c"])
    }

    func testAssetsUpdatedMergesLiveNewestFirst() async {
        let agent = AssetsAgent(reply: .success(ConversationAssets(
            conversationID: "c",
            mediaAndFiles: [file("b", at: 20), file("a", at: 10)],
            links: [link("l1", "https://github.com/kip", at: 10, title: "Kip")]
        )))
        let store = ChatStore(service: agent)
        await store.loadAssets("c")
        store.apply(.assetsUpdated(conv: "c", files: [file("c", at: 30), file("a", at: 10)], links: [
            link("l2", "HTTPS://GITHUB.com/kip/#readme", at: 40),
            link("l3", "https://example.com/new", at: 35),
        ]))
        XCTAssertEqual(store.assets(in: "c").mediaAndFiles.map(\.id), ["c", "b", "a"])
        XCTAssertEqual(store.assets(in: "c").links.map(\.id), ["l2", "l3"])
        XCTAssertEqual(store.assets(in: "c").links.first?.title, "Kip")
        // The same event again changes nothing.
        let before = store.assets(in: "c")
        store.apply(.assetsUpdated(conv: "c", files: [file("c", at: 30)], links: [link("l3", "https://example.com/new", at: 35)]))
        XCTAssertEqual(store.assets(in: "c"), before)
        // The same address written another way, under another id, takes the old one's place.
        store.apply(.assetsUpdated(conv: "c", files: [], links: [link("l4", "https://Example.com/new/#top", at: 36)]))
        XCTAssertEqual(store.assets(in: "c").links.map(\.id), ["l2", "l4"])
    }

    func testAssetsUpdatedForAConversationNotReadYetWaitsForTheFullList() {
        let store = ChatStore(service: AssetsAgent(reply: .success(ConversationAssets())))
        store.apply(.assetsUpdated(conv: "c", files: [file("a", at: 1)], links: []))
        XCTAssertNil(store.assets["c"])
        XCTAssertFalse(store.hasLoadedAssets("c"))
    }

    func testAssetsUpdatedWhileReadingIsKept() async {
        let agent = AssetsAgent(reply: .success(ConversationAssets(conversationID: "c", mediaAndFiles: [file("a", at: 10)])),
                                delay: .milliseconds(200))
        let store = ChatStore(service: agent)
        let load = Task { await store.loadAssets("c") }
        await waitUntil { store.loadingAssets.contains("c") }
        XCTAssertTrue(store.loadingAssets.contains("c"))
        // A second read while one is on its way doesn't ask again.
        await store.loadAssets("c")
        store.apply(.assetsUpdated(conv: "c", files: [file("new", at: 20)], links: [link("l", "https://kip.example", at: 20)]))
        await load.value
        XCTAssertEqual(store.assets(in: "c").mediaAndFiles.map(\.id), ["new", "a"])
        XCTAssertEqual(store.assets(in: "c").links.map(\.id), ["l"])
        let calls = await agent.calls
        XCTAssertEqual(calls, ["assets c"])
    }

    func testAnOlderMacFallsBackToTheConversation() async {
        for error in [AgentError.server(404, "Not Found"), .server(405, "Method Not Allowed"), .needsUpdate] {
            let store = ChatStore(service: AssetsAgent(reply: .failure(error)))
            let photo = Attachment(id: "att_1", name: "Photo.jpg", type: "image/jpeg", size: 10, kind: .image)
            store.apply(.userMessage(conv: "c", run: "r1", content: "Look: https://example.com/a.", attachments: [photo]))
            await store.loadAssets("c")
            XCTAssertTrue(store.derivedAssets.contains("c"), "\(error)")
            XCTAssertNil(store.assets["c"])
            XCTAssertTrue(store.hasLoadedAssets("c"))
            XCTAssertEqual(store.assets(in: "c").mediaAndFiles.map(\.id), ["att_1"])
            XCTAssertEqual(store.assets(in: "c").mediaAndFiles.first?.source, .upload)
            XCTAssertEqual(store.assets(in: "c").links.map(\.url), ["https://example.com/a"])

            // Kept up to date as the conversation goes on: a reply, a file and a card.
            store.apply(.message(conv: "c", run: "r1", delta: nil, content: "See [the docs](https://docs.example.com)"))
            store.apply(.file(conv: "c", run: "r1", tc: "tc_1", text: "Here it is",
                              attachments: [Attachment(id: "att_2", name: "report.pdf", type: "application/pdf", size: 5, kind: .file)]))
            store.apply(.preview(conv: "c", AgentPreview(id: "p1", run: "r1", path: "site/index.html", title: "Site", kind: .page)))
            let assets = store.assets(in: "c")
            XCTAssertEqual(Set(assets.mediaAndFiles.map(\.id)), ["att_1", "att_2", "preview-p1"])
            XCTAssertEqual(assets.mediaAndFiles.first { $0.id == "att_2" }?.source, .generated)
            XCTAssertEqual(Set(assets.links.map(\.url)), ["https://example.com/a", "https://docs.example.com"])
            XCTAssertEqual(assets.links.first { $0.url == "https://docs.example.com" }?.title, "the docs")
        }
    }

    func testAnOlderMacOverHTTPFallsBack() async {
        for status in [404, 405] {
            AssetsHTTPStub.reset(status: status, body: #"{"error":"nope"}"#)
            let store = ChatStore(service: AssetsHTTPStub.client())
            store.apply(.userMessage(conv: "c", run: "r1", content: "https://kip.example"))
            await store.loadAssets("c")
            XCTAssertTrue(store.derivedAssets.contains("c"))
            XCTAssertEqual(store.assets(in: "c").links.map(\.url), ["https://kip.example"])
            XCTAssertEqual(AssetsHTTPStub.seen().last?.path, "/v1/conversations/c/assets")
        }
    }

    func testANewerMacReplacesTheFallback() async {
        let agent = AssetsAgent(reply: .failure(.server(404, "Not Found")))
        let store = ChatStore(service: agent)
        await store.loadAssets("c")
        XCTAssertTrue(store.derivedAssets.contains("c"))
        await agent.setReply(.success(ConversationAssets(conversationID: "c", mediaAndFiles: [file("a", at: 1)])))
        await store.loadAssets("c")
        XCTAssertFalse(store.derivedAssets.contains("c"))
        XCTAssertEqual(store.assets(in: "c").mediaAndFiles.map(\.id), ["a"])
    }

    func testOtherFailuresKeepWhatWasKnown() async {
        let agent = AssetsAgent(reply: .success(ConversationAssets(conversationID: "c", mediaAndFiles: [file("a", at: 1)])))
        let store = ChatStore(service: agent)
        await store.loadAssets("c")
        await agent.setReply(.failure(.unreachable("offline")))
        await store.loadAssets("c")
        XCTAssertEqual(store.assets(in: "c").mediaAndFiles.map(\.id), ["a"])
        XCTAssertFalse(store.derivedAssets.contains("c"))
        // With nothing known yet, what's in the conversation shows meanwhile.
        await store.loadAssets("other")
        XCTAssertTrue(store.derivedAssets.contains("other"))
    }

    func testDeletingAConversationForgetsItsAssets() async {
        let agent = AssetsAgent(reply: .success(ConversationAssets(conversationID: "c", mediaAndFiles: [file("a", at: 1)])))
        let store = ChatStore(service: agent)
        await store.loadAssets("c")
        store.apply(.conversationDeleted("c"))
        XCTAssertNil(store.assets["c"])
        XCTAssertFalse(store.hasLoadedAssets("c"))
        XCTAssertTrue(store.assets(in: "c").isEmpty)
        // Live updates for it no longer land.
        store.apply(.assetsUpdated(conv: "c", files: [file("b", at: 2)], links: []))
        XCTAssertNil(store.assets["c"])

        // Nor does a read that was on its way when it was deleted.
        await agent.setDelay(.milliseconds(200))
        let load = Task { await store.loadAssets("d") }
        await waitUntil { store.loadingAssets.contains("d") }
        store.apply(.conversationDeleted("d"))
        XCTAssertFalse(store.loadingAssets.contains("d"))
        await load.value
        XCTAssertNil(store.assets["d"])
        XCTAssertFalse(store.derivedAssets.contains("d"))
    }

    func testDeletingAFallbackConversationForgetsIt() async {
        let store = ChatStore(service: AssetsAgent(reply: .failure(.server(404, "Not Found"))))
        await store.loadAssets("c")
        XCTAssertTrue(store.derivedAssets.contains("c"))
        store.apply(.conversationDeleted("c"))
        XCTAssertFalse(store.derivedAssets.contains("c"))
    }

    func testLaggedReadsTheInspectorsListsAgain() async {
        let agent = AssetsAgent(reply: .success(ConversationAssets(conversationID: "c", mediaAndFiles: [file("a", at: 1)])))
        let store = ChatStore(service: agent)
        await store.loadAssets("c")
        // Missed while lagging: only a full read finds it.
        await agent.setReply(.success(ConversationAssets(conversationID: "c", mediaAndFiles: [file("missed", at: 2), file("a", at: 1)])))
        store.apply(.lagged(12))
        await waitUntil { store.assets["c"]?.mediaAndFiles.count == 2 }
        XCTAssertEqual(store.assets(in: "c").mediaAndFiles.map(\.id), ["missed", "a"])
        let calls = await agent.calls
        XCTAssertEqual(calls.filter { $0 == "assets c" }.count, 2)
    }

    func testDisconnectClearsAssets() async {
        let store = ChatStore(service: AssetsAgent(reply: .success(ConversationAssets(conversationID: "c", mediaAndFiles: [file("a", at: 1)]))))
        await store.loadAssets("c")
        store.disconnect()
        XCTAssertTrue(store.assets.isEmpty)
        XCTAssertTrue(store.derivedAssets.isEmpty)
    }

    func testNoAgentFindsThemInTheConversation() async {
        let store = ChatStore()
        await store.loadAssets("c")
        XCTAssertTrue(store.derivedAssets.contains("c"))
    }

    func testFilesAndThumbnailsForAssets() async throws {
        let agent = AssetsAgent(reply: .success(ConversationAssets()))
        let store = ChatStore(service: agent)
        let attached = ConversationAsset(id: "asset_1", kind: .file, source: .upload, name: "notes.txt", mimeType: "text/plain",
                                         url: "/v1/conversations/c/attachments/att_1")
        let url = try await store.file(for: attached, in: "c")
        XCTAssertEqual(url.lastPathComponent, "notes.txt")
        XCTAssertEqual(try Data(contentsOf: url), Data("attachment att_1".utf8))

        let workspace = ConversationAsset(id: "asset_2", kind: .file, source: .workspace, name: "data.csv", relativePath: "out/data.csv")
        let copy = try await store.file(for: workspace, in: "c")
        XCTAssertEqual(copy.lastPathComponent, "data.csv")
        XCTAssertEqual(try Data(contentsOf: copy), Data("project out/data.csv".utf8))
        // Read again each time: the agent may have changed it.
        _ = try await store.file(for: workspace, in: "c")
        var calls = await agent.calls
        XCTAssertEqual(calls.filter { $0 == "file out/data.csv" }.count, 2)

        let unreachable = ConversationAsset(id: "asset_3", kind: .file, source: .upload, name: "x", relativePath: ".kip/uploads/x")
        do {
            _ = try await store.file(for: unreachable, in: "c")
            XCTFail("Expected an error")
        } catch {
            XCTAssertNotNil((error as? LocalizedError)?.errorDescription)
        }

        let missing = ConversationAsset(id: "asset_4", kind: .file, source: .workspace, name: "gone.txt", relativePath: "gone.txt")
        do {
            _ = try await store.file(for: missing, in: "c")
            XCTFail("Expected an error")
        } catch {
            XCTAssertEqual((error as? LocalizedError)?.errorDescription,
                           "This file isn't in the project anymore. It may have been moved or deleted.")
        }

        let picture = ConversationAsset(id: "asset_5", kind: .image, source: .workspace, name: "chart.png", mimeType: "image/png",
                                        relativePath: "out/chart.png")
        XCTAssertNil(store.thumbnail(for: picture, in: "c"))
        await store.loadThumbnail(of: picture, in: "c")
        XCTAssertNotNil(store.thumbnail(for: picture, in: "c"))
        calls = await agent.calls
        XCTAssertTrue(calls.contains("file out/chart.png"))

        let photo = ConversationAsset(id: "asset_6", kind: .image, source: .upload, name: "p.png", mimeType: "image/png",
                                      url: "/v1/conversations/c/attachments/att_photo")
        await store.loadThumbnail(of: photo, in: "c")
        XCTAssertNotNil(store.thumbnail(for: photo, in: "c"))
        XCTAssertNotNil(store.thumbnails["att_photo"])
    }
}

/// A Mac that lists media, files and links (or can't), for the inspector's tests.
private actor AssetsAgent: AgentService {
    var calls: [String] = []
    private var reply: Result<ConversationAssets, AgentError>
    private var delay: Duration?

    init(reply: Result<ConversationAssets, AgentError>, delay: Duration? = nil) {
        self.reply = reply
        self.delay = delay
    }

    func setReply(_ reply: Result<ConversationAssets, AgentError>) { self.reply = reply }
    func setDelay(_ delay: Duration?) { self.delay = delay }

    func assets(_ conv: String, kind: AssetQueryKind?, query: String?) async throws -> ConversationAssets {
        calls.append("assets \(conv)")
        if let delay { try? await Task.sleep(for: delay) }
        return try reply.get()
    }

    func attachmentData(_ id: String, in conv: String) async throws -> Data {
        calls.append("attachment \(id)")
        if id == "att_photo" { return Data([0x89, 0x50, 0x4E, 0x47]) }
        return Data("attachment \(id)".utf8)
    }

    func projectFile(_ path: String, in conv: String?, range: String?) async throws -> ProjectFile {
        calls.append("file \(path)")
        if path == "gone.txt" { return ProjectFile(data: Data(), status: 404, headers: [:]) }
        return ProjectFile(data: Data("project \(path)".utf8), status: 200, headers: [:])
    }

    func health() async throws -> AgentHealth { AgentHealth(name: "planloop", version: "0", apiVersion: 1, capabilities: []) }
    func conversations() async throws -> [ConversationSummary] { [] }
    func createConversation() async throws -> String { throw AgentError.notConnected }
    func history(_ conv: String) async throws -> ConversationHistory { ConversationHistory(id: conv, messages: []) }
    func send(_ text: String, to conv: String) async throws -> String { throw AgentError.notConnected }
    func cancel(run: String) async throws {}
    func approvals() async throws -> [Approval] { [] }
    func approve(_ id: String) async throws {}
    func deny(_ id: String) async throws {}
    func answer(_ id: String, with text: String) async throws {}
    nonisolated func events() -> AsyncStream<AgentStreamUpdate> { AsyncStream { $0.finish() } }
}

final class SubscriptionReauthStoreTests: XCTestCase {
    private actor ReauthAgent: AgentService {
        var sendError: AgentError?
        var sendCalls: [(text: String, attachments: [String])] = []
        var uploadedNames: [String] = []
        var modelCalls = 0
        var setModelCalls: [(alias: String?, conv: String)] = []
        var codingAgentsSignedIn = false
        var modelsDelayNanos: UInt64 = 0
        var runCounter = 0
        var clientMessageIDs: [String?] = []
        /// An older Mac: the same clientMessageID gets its first run back, whatever became of it.
        var replaysRuns = false
        var runsByClientMessageID: [String: String] = [:]

        func setSendError(_ error: AgentError?) { sendError = error }
        func setReplaysRuns(_ replays: Bool) { replaysRuns = replays }

        func sendMessage(_ text: String, attachments: [String], clientMessageID: String?, mode: SendMode?, to conv: String) async throws -> SendReceipt {
            clientMessageIDs.append(clientMessageID)
            let run = try await send(text, attachments: attachments, to: conv)
            guard let clientMessageID else { return SendReceipt(run: run) }
            if replaysRuns, let first = runsByClientMessageID[clientMessageID] { return SendReceipt(run: first, disposition: .started) }
            runsByClientMessageID[clientMessageID] = run
            return SendReceipt(run: run, disposition: .started)
        }
        func setCodingAgentsSignedIn(_ signedIn: Bool) { codingAgentsSignedIn = signedIn }
        func setModelsDelay(_ nanoseconds: UInt64) { modelsDelayNanos = nanoseconds }

        func health() async throws -> AgentHealth {
            AgentHealth(name: "planloop", version: "1", apiVersion: 1, capabilities: ["attachments", "model_choice"])
        }

        func codingAgents() async throws -> CodingAgentList {
            CodingAgentList(agents: [
                CodingAgent(id: "claude", name: "Claude Code", added: true, signedIn: true,
                            subscriptionSignedIn: codingAgentsSignedIn, state: .added)
            ])
        }

        func models() async throws -> ModelList {
            if modelsDelayNanos > 0 {
                try? await Task.sleep(nanoseconds: modelsDelayNanos)
            }
            modelCalls += 1
            return ModelList(models: [
                AgentModel(alias: "agent/claude/sonnet", modelID: "claude-sonnet-5-5", name: "Claude Sonnet",
                           available: codingAgentsSignedIn || sendError == nil, kind: .subscription, source: .subscription, agent: "claude"),
                AgentModel(alias: "sonnet", modelID: "claude-sonnet-5-5", name: "Claude Sonnet 5.5", provider: "Anthropic"),
                AgentModel(alias: "agent/claude/api-masquerade", modelID: "claude-opus-5-5", name: "Claude Opus",
                           available: true, kind: .subscription, source: .subscription, agent: "claude", auth: "api_key"),
            ], defaultAlias: "agent/claude/sonnet")
        }

        func setModel(_ alias: String?, for conv: String) async throws {
            setModelCalls.append((alias, conv))
        }

        func conversations() async throws -> [ConversationSummary] {
            [ConversationSummary(id: "c1", title: "Test", runs: 1)]
        }

        func createConversation() async throws -> String { "c1" }

        func history(_ conv: String) async throws -> ConversationHistory {
            ConversationHistory(id: conv, messages: [])
        }

        func upload(_ attachment: OutgoingAttachment, to conv: String) async throws -> Attachment {
            uploadedNames.append(attachment.name)
            return Attachment(id: "att_\(uploadedNames.count)", name: attachment.name, type: attachment.type,
                              size: attachment.data.count, kind: attachment.kind)
        }

        func send(_ text: String, to conv: String) async throws -> String {
            try await send(text, attachments: [], to: conv)
        }

        func send(_ text: String, attachments: [String], to conv: String) async throws -> String {
            sendCalls.append((text, attachments))
            if let sendError { throw sendError }
            runCounter += 1
            return "run_ok_\(runCounter)"
        }

        func cancel(run: String) async throws {}
        func deleteConversation(_ conv: String) async throws {}
        func approvals() async throws -> [Approval] { [] }
        func approve(_ id: String) async throws {}
        func deny(_ id: String) async throws {}
        func answer(_ id: String, with text: String) async throws {}
        nonisolated func events() -> AsyncStream<AgentStreamUpdate> { AsyncStream { $0.finish() } }
    }

    @MainActor
    func testSync409SubscriptionSignInRequiredSetsReauthAndRetriesWithAttachments() async throws {
        let agent = ReauthAgent()
        await agent.setSendError(.subscriptionSignInRequired(agent: "claude", message: "Run exeat login claude"))
        let store = ChatStore(service: agent)
        await store.refreshHealth()

        let attachment = OutgoingAttachment(name: "notes.txt", type: "text/plain", kind: .file, data: Data("hello".utf8))
        let staged = store.stage("Check this", attachments: [attachment], in: "c1")
        _ = await store.send("Check this", attachments: [attachment], in: "c1", staged: staged)

        let req = try XCTUnwrap(store.reauthNeeded["c1"])
        XCTAssertEqual(req.agent, "claude")
        XCTAssertEqual(req.messageID, staged)
        XCTAssertEqual(req.preferredMethodID, "claude-subscription")
        let failed = try XCTUnwrap(store.messages["c1"]?.first(where: { $0.id == staged }))
        guard case .failed(let failedText) = failed.status else {
            return XCTFail("expected failed message")
        }
        XCTAssertEqual(failedText, "Sign in to Claude Code to use this model.")
        XCTAssertFalse(failedText.lowercased().contains("exeat"))

        // Complete sign-in and trigger retryAfterReauth: preserves attachments and retries in place.
        await agent.setSendError(nil)
        await store.retryAfterReauth(in: "c1")
        XCTAssertNil(store.reauthNeeded["c1"])
        let sendCalls = await agent.sendCalls
        XCTAssertEqual(sendCalls.count, 2)
        XCTAssertEqual(sendCalls[1].text, "Check this")
        XCTAssertEqual(sendCalls[1].attachments.count, 1)
        let modelCalls = await agent.modelCalls
        XCTAssertGreaterThanOrEqual(modelCalls, 1)
        let retried = try XCTUnwrap(store.messages["c1"]?.last(where: { $0.role == .user }))
        XCTAssertEqual(retried.status, .sent)
        XCTAssertEqual(retried.attachments.map(\.name), ["notes.txt"])
    }

    @MainActor
    func testAsyncSSERunErrorSubscriptionSignInRequiredSetsReauthAndRetriesWithoutDuplicateBubble() async throws {
        let agent = ReauthAgent()
        let store = ChatStore(service: agent)
        await store.refreshHealth()

        let staged = store.stage("Deploy check", in: "c1")
        _ = await store.send("Deploy check", in: "c1", staged: staged)
        XCTAssertEqual(store.messages["c1"]?.filter { $0.role == .user }.count, 1)
        let initialRun = try XCTUnwrap(store.messages["c1"]?.first?.run)

        // Simulate SSE error event from planloopd for that run.
        store.apply(.run(RunInfo(
            id: initialRun,
            conv: "c1",
            state: "error",
            alias: "agent/agy/gemini-2.5-pro",
            error: "Antigravity not signed in",
            errorCode: "subscription_sign_in_required",
            errorAgent: "agy"
        )))

        let req = try XCTUnwrap(store.reauthNeeded["c1"])
        XCTAssertEqual(req.agent, "agy")
        XCTAssertEqual(req.run, initialRun)
        XCTAssertNil(store.runErrors["c1"], "subscription_sign_in_required uses inline re-auth card, not generic RunErrorCard")

        await store.retryAfterReauth(in: "c1")
        XCTAssertNil(store.reauthNeeded["c1"])
        XCTAssertEqual(store.messages["c1"]?.filter { $0.role == .user }.count, 1, "must not duplicate user bubble on retry")
        let sendCalls = await agent.sendCalls
        XCTAssertEqual(sendCalls.map(\.text), ["Deploy check", "Deploy check"], "the waiting message goes out by itself, once")
        let ids = await agent.clientMessageIDs
        XCTAssertEqual(ids[0], ids[1], "the same id, so your Mac shows it as one message")
        let turn = try XCTUnwrap(store.messages["c1"]?.first(where: { $0.role == .user }))
        XCTAssertEqual(turn.status, .sent)
        XCTAssertNotEqual(turn.run, initialRun)
        XCTAssertEqual(store.activeRuns["c1"], turn.run, "a reply is on its way")

        // Signing in once more doesn't send it a third time.
        await store.retryAfterReauth(in: "c1")
        let afterwards = await agent.sendCalls
        XCTAssertEqual(afterwards.count, 2)
    }

    /// kip#142: the first message of a brand new conversation, sent before signing in.
    @MainActor
    func testFirstMessageOfANewConversationIsSentAfterSignIn() async throws {
        let agent = ReauthAgent()
        let store = ChatStore(service: agent)
        await store.refreshHealth()

        let started = try XCTUnwrap(store.startConversation("Hello, is this thing on?"))
        let created = await store.finishStartingConversation(started.convID, stagedMessageID: started.stagedID)
        let conv = try XCTUnwrap(created)
        let refused = try XCTUnwrap(store.messages[conv]?.first?.run)
        store.apply(.run(RunInfo(
            id: refused,
            conv: conv,
            state: "error",
            error: "subscription agent `agent/claude` is not signed in, or its sign-in expired."
        )))
        XCTAssertNotNil(store.reauthNeeded[conv])

        // The card may still hold the id the conversation had on this device.
        await store.retryAfterReauth(in: started.convID)
        let sendCalls = await agent.sendCalls
        XCTAssertEqual(sendCalls.count, 2)
        XCTAssertNil(store.reauthNeeded[conv])
        let turn = try XCTUnwrap(store.messages[conv]?.first(where: { $0.role == .user }))
        XCTAssertEqual(turn.status, .sent)
        XCTAssertNotEqual(turn.run, refused)
        XCTAssertEqual(store.activeRuns[conv], turn.run)
    }

    /// kip#142: a Mac that hands back the run it refused would leave the message unanswered.
    @MainActor
    func testRefusedRunHandedBackIsSentAsANewMessage() async throws {
        let agent = ReauthAgent()
        await agent.setReplaysRuns(true)
        let store = ChatStore(service: agent)
        await store.refreshHealth()

        let staged = store.stage("Hello", in: "c1")
        _ = await store.send("Hello", in: "c1", staged: staged)
        let refused = try XCTUnwrap(store.messages["c1"]?.first?.run)
        store.apply(.run(RunInfo(
            id: refused,
            conv: "c1",
            state: "error",
            error: "Sign in",
            errorCode: "subscription_sign_in_required",
            errorAgent: "claude"
        )))

        await store.retryAfterReauth(in: "c1")
        let ids = await agent.clientMessageIDs
        XCTAssertEqual(ids.count, 3)
        XCTAssertEqual(ids[0], ids[1])
        XCTAssertNotEqual(ids[1], ids[2])
        let turn = try XCTUnwrap(store.messages["c1"]?.first(where: { $0.role == .user }))
        XCTAssertNotEqual(turn.run, refused)
        XCTAssertEqual(turn.clientMessageID, ids[2])
        XCTAssertEqual(store.activeRuns["c1"], turn.run)
        XCTAssertEqual(store.messages["c1"]?.filter { $0.role == .user }.count, 1)
    }

    @MainActor
    func testRetryAfterReauthWithoutIdentifiableTurnDoesNotResendLastUserMessage() async throws {
        let agent = ReauthAgent()
        let store = ChatStore(service: agent)
        await store.refreshHealth()

        let staged = store.stage("Already answered", in: "c1")
        _ = await store.send("Already answered", in: "c1", staged: staged)
        XCTAssertEqual(store.messages["c1"]?.first?.status, .sent)

        // SSE error for a run whose user message isn't in this conversation.
        store.apply(.run(RunInfo(
            id: "run_unknown",
            conv: "c1",
            state: "error",
            error: "Sign in",
            errorCode: "subscription_sign_in_required",
            errorAgent: "claude"
        )))
        XCTAssertNotNil(store.reauthNeeded["c1"])

        await store.retryAfterReauth(in: "c1")
        let sendCalls = await agent.sendCalls
        XCTAssertEqual(sendCalls.count, 1, "must not resend an unrelated earlier user message")
        XCTAssertEqual(store.messages["c1"]?.map(\.text), ["Already answered"])
        XCTAssertEqual(store.messages["c1"]?.first?.status, .sent)
        XCTAssertNotNil(store.reauthNeeded["c1"], "keep the re-auth card when the blocked turn can't be identified")
    }

    @MainActor
    func testRetryAfterReauthKeepsCardWhenAbortedByNewMessageDuringRefresh() async throws {
        let agent = ReauthAgent()
        await agent.setSendError(.subscriptionSignInRequired(agent: "claude", message: "Not signed in"))
        let store = ChatStore(service: agent)
        await store.refreshHealth()

        let staged = store.stage("Blocked question", in: "c1")
        _ = await store.send("Blocked question", in: "c1", staged: staged)
        XCTAssertNotNil(store.reauthNeeded["c1"])

        // A newer message arrives while refreshModels() is awaiting, but it fails too, so the
        // newer send doesn't itself settle the sign-in requirement.
        await agent.setModelsDelay(80_000_000)
        let retryTask = Task { await store.retryAfterReauth(in: "c1") }
        try await Task.sleep(nanoseconds: 20_000_000)
        let second = store.stage("Second question", in: "c1")
        _ = second
        await retryTask.value

        let sendCalls = await agent.sendCalls
        XCTAssertEqual(sendCalls.count, 1, "aborted retry must not resend")
    }

    @MainActor
    func testReauthNeededClearsOnNewSendAndForget() async throws {
        let agent = ReauthAgent()
        let store = ChatStore(service: agent)
        await store.refreshHealth()

        store.apply(.run(RunInfo(
            id: "run_1",
            conv: "c1",
            state: "error",
            error: "Sign in",
            errorCode: "subscription_sign_in_required",
            errorAgent: "codex"
        )))
        XCTAssertNotNil(store.reauthNeeded["c1"])

        _ = store.stage("New prompt", in: "c1")
        XCTAssertNil(store.reauthNeeded["c1"])

        store.apply(.run(RunInfo(
            id: "run_2",
            conv: "c2",
            state: "error",
            error: "Sign in",
            errorCode: "subscription_sign_in_required",
            errorAgent: "codex"
        )))
        XCTAssertNotNil(store.reauthNeeded["c2"])
        await store.delete("c2")
        XCTAssertNil(store.reauthNeeded["c2"])
    }

    @MainActor
    func testRefreshModelsUpdatesStaleCodingAgentsCacheAfterSignIn() async throws {
        let agent = ReauthAgent()
        await agent.setSendError(.subscriptionSignInRequired(agent: "claude", message: "Not signed in"))
        await agent.setCodingAgentsSignedIn(false)
        let store = ChatStore(service: agent)
        await store.refreshHealth()

        // Populate codingAgentsCache while subscription is signed out.
        _ = try await store.codingAgents()
        await store.refreshModels()
        XCTAssertEqual(store.modelList.model("agent/claude/sonnet")?.effectiveAvailable, false)

        // Sign-in completes on the Mac -> refreshModels() refreshes codingAgentsCache too.
        await agent.setCodingAgentsSignedIn(true)
        await agent.setSendError(nil)
        await store.refreshModels()
        XCTAssertEqual(store.codingAgentsCache?.agents.first?.subscriptionSignedIn, true)
        XCTAssertEqual(store.modelList.model("agent/claude/sonnet")?.effectiveAvailable, true)
    }

    @MainActor
    func testSetModelClearsReauthNeededAndRejectsEffectiveUnavailableModels() async throws {
        let agent = ReauthAgent()
        await agent.setCodingAgentsSignedIn(true)
        let store = ChatStore(service: agent)
        await store.refreshHealth()
        await store.refreshModels()
        await store.refresh()

        store.apply(.run(RunInfo(
            id: "run_1",
            conv: "c1",
            state: "error",
            error: "Sign in",
            errorCode: "subscription_sign_in_required",
            errorAgent: "claude"
        )))
        XCTAssertNotNil(store.reauthNeeded["c1"])

        // API-key masquerading subscription model must not be selectable (effectiveAvailable == false).
        await store.setModel("agent/claude/api-masquerade", for: "c1")
        let callsBefore = await agent.setModelCalls
        XCTAssertTrue(callsBefore.isEmpty)
        XCTAssertNotNil(store.reauthNeeded["c1"])

        // Switching to a valid API model succeeds and clears reauthNeeded[conv].
        await store.setModel("sonnet", for: "c1")
        let callsAfter = await agent.setModelCalls
        XCTAssertEqual(callsAfter.count, 1)
        XCTAssertEqual(callsAfter[0].alias, "sonnet")
        XCTAssertNil(store.reauthNeeded["c1"])
    }

    @MainActor
    func testRetryAfterReauthBailsIfNewMessageStagedDuringRefresh() async throws {
        let agent = ReauthAgent()
        await agent.setCodingAgentsSignedIn(true)
        let store = ChatStore(service: agent)
        await store.refreshHealth()

        let staged = store.stage("First question", in: "c1")
        _ = await store.send("First question", in: "c1", staged: staged)
        let initialRun = try XCTUnwrap(store.messages["c1"]?.first?.run)
        store.apply(.run(RunInfo(
            id: initialRun,
            conv: "c1",
            state: "error",
            error: "Sign in",
            errorCode: "subscription_sign_in_required",
            errorAgent: "claude"
        )))

        // Slow down models() so a newer user message is staged while refreshModels() is awaiting.
        await agent.setModelsDelay(80_000_000)
        let retryTask = Task { await store.retryAfterReauth(in: "c1") }
        try await Task.sleep(nanoseconds: 20_000_000)
        _ = store.stage("Second question", in: "c1")
        await retryTask.value

        let sendCalls = await agent.sendCalls
        XCTAssertEqual(sendCalls.count, 1, "retryAfterReauth must bail out when messages changed during refreshModels()")
        XCTAssertEqual(store.messages["c1"]?.map(\.text), ["First question", "Second question"])
    }
}

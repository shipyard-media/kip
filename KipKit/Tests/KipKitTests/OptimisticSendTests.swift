import XCTest
@testable import KipKit

@MainActor
final class OptimisticSendTests: XCTestCase {
    private func store(_ agent: FakeAgent) async -> ChatStore {
        let store = ChatStore(service: agent)
        await store.refresh()
        return store
    }

    func testSendClearsTheFieldAtOnceAndKeepsItClear() {
        let drafts = ComposerDrafts()
        drafts.setText("In two minutes, remind me to wash my dishes", for: "a")
        let taken = drafts.take(for: "a", hasAttachments: false)
        XCTAssertEqual(taken, "In two minutes, remind me to wash my dishes")
        XCTAssertEqual(drafts.text(for: "a"), "")
    }

    func testReenteringTheSameTextRightAfterSendIsKept() {
        let drafts = ComposerDrafts()
        let sent = "In two minutes, remind me to wash my dishes"
        drafts.setText(sent, for: "a")
        _ = drafts.take(for: "a", hasAttachments: false)
        XCTAssertEqual(drafts.text(for: "a"), "")
        // Pasting, a QuickType suggestion, text replacement or dictation of the same words.
        drafts.setText(sent, for: "a")
        XCTAssertEqual(drafts.text(for: "a"), sent)
        XCTAssertEqual(drafts.take(for: "a", hasAttachments: false), sent, "Send sends it again")
    }

    func testEachSendGetsAFreshTextViewIdentity() {
        let drafts = ComposerDrafts()
        let before = drafts.sendCount(for: "a")
        drafts.setText("hello", for: "a")
        _ = drafts.take(for: "a", hasAttachments: false)
        XCTAssertEqual(drafts.sendCount(for: "a"), before + 1)
        drafts.setText("   ", for: "a")
        XCTAssertNil(drafts.take(for: "a", hasAttachments: false))
        XCTAssertEqual(drafts.sendCount(for: "a"), before + 1, "nothing sent, so the field isn't replaced")
        // Sending the first message of a new conversation also replaces the field.
        drafts.setText("first", for: ComposerDrafts.newMessage)
        _ = drafts.take(for: ComposerDrafts.newMessage, hasAttachments: false)
        XCTAssertEqual(drafts.sendCount(for: "a"), before + 1, "sending elsewhere doesn't replace this field")
        XCTAssertEqual(drafts.sendCount(for: ComposerDrafts.newMessage), 1)
    }

    func testNewConversationKeyStartsEmptyAfterSending() {
        let drafts = ComposerDrafts()
        drafts.setText("first message", for: ComposerDrafts.newMessage)
        _ = drafts.take(for: ComposerDrafts.newMessage, hasAttachments: false)
        // The view moves to the created conversation, which has no draft.
        XCTAssertEqual(drafts.text(for: "conv_created"), "")
        XCTAssertEqual(drafts.text(for: ComposerDrafts.newMessage), "")
    }

    func testDraftsAreKeptPerConversationAndDroppedOnSend() {
        let drafts = ComposerDrafts()
        drafts.setText("draft for a", for: "a")
        drafts.setText("draft for b", for: "b")
        _ = drafts.take(for: "a", hasAttachments: false)
        XCTAssertEqual(drafts.text(for: "a"), "", "reloading or switching back doesn't bring the sent text back")
        XCTAssertEqual(drafts.text(for: "b"), "draft for b")
    }

    func testAnUnsentDraftComesBackWhenYouSwitchBack() {
        let drafts = ComposerDrafts()
        drafts.setText("still writing", for: "a")
        XCTAssertEqual(drafts.text(for: "a"), "still writing")
    }

    func testRestoreOnlyWhenTheFieldIsStillEmpty() {
        let drafts = ComposerDrafts()
        drafts.restore("could not start", for: ComposerDrafts.newMessage)
        XCTAssertEqual(drafts.text(for: ComposerDrafts.newMessage), "could not start")
        drafts.setText("something new", for: ComposerDrafts.newMessage)
        drafts.restore("old", for: ComposerDrafts.newMessage)
        XCTAssertEqual(drafts.text(for: ComposerDrafts.newMessage), "something new")
    }

    func testNothingToSendLeavesTheFieldAlone() {
        let drafts = ComposerDrafts()
        drafts.setText("   ", for: "a")
        XCTAssertNil(drafts.take(for: "a", hasAttachments: false))
        XCTAssertEqual(drafts.take(for: "a", hasAttachments: true), "")
    }

    func testStagedMessageIsInTheChatBeforeTheSlowSendReturns() async {
        let agent = FakeAgent()
        agent.holdSends = true
        let store = await store(agent)
        await store.open("a")
        let before = store.messages["a"]?.count ?? 0

        let drafts = ComposerDrafts()
        drafts.setText("slow message", for: "a")
        let text = drafts.take(for: "a", hasAttachments: false)!
        let staged = store.stage(text, in: "a")
        XCTAssertNotNil(staged)
        // Before any network response: in the chat once, and not in the field.
        XCTAssertEqual(store.messages["a"]?.count, before + 1)
        XCTAssertEqual(store.messages["a"]?.last?.text, "slow message")
        XCTAssertEqual(store.messages["a"]?.last?.status, .sending)
        XCTAssertEqual(drafts.text(for: "a"), "")

        let sending = Task { await store.send(text, in: "a", staged: staged) }
        for _ in 0..<200 where agent.heldCount == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(agent.heldCount, 1)
        XCTAssertEqual(store.messages["a"]?.filter { $0.role == .user && $0.text == "slow message" }.count, 1)
        XCTAssertEqual(drafts.text(for: "a"), "")

        agent.holdSends = false
        agent.releaseSends()
        await sending.value
        let mine = store.messages["a"]?.filter { $0.role == .user && $0.text == "slow message" } ?? []
        XCTAssertEqual(mine.count, 1, "the server's answer doesn't duplicate the optimistic message")
        XCTAssertEqual(mine.first?.status, .sent)
        XCTAssertEqual(drafts.text(for: "a"), "")
    }

    func testAFailedSendStaysInTheChatAsFailedAndNotInTheField() async {
        let agent = FakeAgent()
        let store = await store(agent)
        await store.open("a")
        let drafts = ComposerDrafts()
        drafts.setText("will fail", for: "a")
        let text = drafts.take(for: "a", hasAttachments: false)!
        let staged = store.stage(text, in: "a")
        agent.failSends = true
        await store.send(text, in: "a", staged: staged)
        let mine = store.messages["a"]?.filter { $0.role == .user && $0.text == "will fail" } ?? []
        XCTAssertEqual(mine.count, 1)
        if case .failed = mine.first?.status {} else { XCTFail("expected the message to show as failed, got \(String(describing: mine.first?.status))") }
        XCTAssertEqual(drafts.text(for: "a"), "", "a failed message stays in the chat with Try Again, never back in the field")
    }

    func testFollowUpSentWhileBusyIsStagedOnceAndQueued() async {
        let agent = FakeAgent()
        agent.sendReceipts = [
            SendReceipt(run: "run_1", queued: false),
            SendReceipt(run: "run_2", queued: true, position: 1),
        ]
        let store = await store(agent)
        await store.open("a")
        await store.send("First question", in: "a")
        let staged = store.stage("Follow-up", in: "a")
        XCTAssertEqual(store.messages["a"]?.last?.sentWhileBusy, true)
        await store.send("Follow-up", in: "a", staged: staged)
        let followUps = store.messages["a"]?.filter { $0.role == .user && $0.text == "Follow-up" } ?? []
        XCTAssertEqual(followUps.count, 1)
        XCTAssertEqual(followUps.first?.status, .queued)
    }

    func testStagedMessageGeneratesClientMessageIDAndOptimisticWorking() async {
        let agent = FakeAgent()
        let store = await store(agent)
        await store.open("a")

        XCTAssertFalse(store.isWorking(in: "a"))
        XCTAssertFalse(store.isThinking(in: "a"))

        let staged = store.stage("Hello", in: "a")
        XCTAssertNotNil(staged)
        let msg = store.messages["a"]?.last
        XCTAssertEqual(msg?.id, staged)
        XCTAssertNotNil(msg?.clientMessageID)
        XCTAssertFalse(msg?.clientMessageID?.isEmpty ?? true)
        XCTAssertTrue(store.optimisticWorkingConversations.contains("a"))
        XCTAssertTrue(store.isWorking(in: "a"))
        XCTAssertTrue(store.isThinking(in: "a"))

        // Busy conversation should not insert optimisticWorkingConversations.
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "running")))
        XCTAssertFalse(store.optimisticWorkingConversations.contains("a"))
        _ = store.stage("Follow up", in: "a")
        XCTAssertFalse(store.optimisticWorkingConversations.contains("a"))
        XCTAssertEqual(store.messages["a"]?.last?.sentWhileBusy, true)
    }

    /// Polls until the message shows the slow-sending indicator, up to the timeout. Returns the
    /// time it was first observed, or nil if it never appeared. Polling avoids racing a fixed
    /// sleep against timer scheduling on slow CI runners.
    private func waitForSlowSending(_ store: ChatStore, _ id: String, timeout: Duration = .seconds(5)) async -> ContinuousClock.Instant? {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if store.isSlowSending(id) { return .now }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return store.isSlowSending(id) ? .now : nil
    }

    func testSlowSendingIndicatorThresholdAndClearing() async {
        let agent = FakeAgent()
        agent.holdSends = true
        let store = await store(agent)
        // Long enough that the time between staging and the timestamp taken right after it is
        // negligible, so the lower-bound check below stays reliable on a loaded runner.
        let threshold = Duration.milliseconds(500)
        store.slowSendThreshold = threshold
        await store.open("a")

        let staged = store.stage("Slow one", in: "a")!
        let stagedAt = ContinuousClock.now
        XCTAssertFalse(store.isSlowSending(staged), "must not show Sending... immediately")

        let sending = Task { _ = await store.send("Slow one", in: "a", staged: staged) }
        for _ in 0..<400 where agent.heldCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        guard let shownAt = await waitForSlowSending(store, staged) else {
            XCTFail("should show Sending... once held past threshold")
            agent.releaseSends(); _ = await sending.value
            return
        }
        XCTAssertGreaterThanOrEqual(shownAt - stagedAt, threshold, "Sending... appeared before the threshold")

        agent.holdSends = false
        agent.releaseSends()
        _ = await sending.value
        XCTAssertFalse(store.isSlowSending(staged), "receipt clears slow sending")

        // SSE echo before receipt also clears slow sending.
        agent.holdSends = true
        let staged2 = store.stage("Slow two", in: "a")!
        let staged2At = ContinuousClock.now
        let cid2 = store.messages["a"]?.last?.clientMessageID
        let sending2 = Task { _ = await store.send("Slow two", in: "a", staged: staged2) }
        for _ in 0..<400 where agent.heldCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        if let shown2At = await waitForSlowSending(store, staged2) {
            XCTAssertGreaterThanOrEqual(shown2At - staged2At, threshold, "Sending... appeared before the threshold")
        } else {
            XCTFail("should show Sending... once held past threshold")
        }
        store.apply(.userMessage(conv: "a", run: "run_2", content: "Slow two", clientMessageID: cid2, disposition: .started))
        XCTAssertFalse(store.isSlowSending(staged2))
        agent.holdSends = false
        agent.releaseSends()
        _ = await sending2.value

        // Error clears slow sending too, and it stays cleared past the threshold.
        agent.failSends = true
        let staged3 = store.stage("Slow fail", in: "a")!
        await store.send("Slow fail", in: "a", staged: staged3)
        let until = ContinuousClock.now + threshold + .milliseconds(300)
        while ContinuousClock.now < until {
            XCTAssertFalse(store.isSlowSending(staged3), "a failed send must not show Sending...")
            if store.isSlowSending(staged3) { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(store.isSlowSending(staged3))
    }

    func testIdempotentRetryReusesClientMessageIDWhileRaiseAndContinueGeneratesFreshOne() async throws {
        let agent = FakeAgent()
        let store = await store(agent)
        await store.open("a")

        agent.failSends = true
        await store.send("Retry me", in: "a")
        let failed = try XCTUnwrap(store.messages["a"]?.last)
        let originalCID = try XCTUnwrap(failed.clientMessageID)

        agent.failSends = false
        agent.sendReceipts = [SendReceipt(run: "run_1", queued: false, disposition: .started)]
        await store.retry(failed, in: "a")
        XCTAssertEqual(agent.sentMessages.last?.clientMessageID, originalCID)
        XCTAssertEqual(store.messages["a"]?.last?.clientMessageID, originalCID)
        XCTAssertEqual(store.messages["a"]?.last?.status, .sent)

        // Limit hit + raiseAndContinue uses a fresh clientMessageID.
        let countBeforeRaise = agent.sentMessages.count
        store.apply(.run(RunInfo(id: "run_1", conv: "a", state: "limit", limit: UsageLimitHit(kind: .tokens))))
        await store.raiseAndContinue(by: 1000, run: "run_1", in: "a")
        XCTAssertEqual(agent.sentMessages.count, countBeforeRaise + 1)
        let continuedCID = try XCTUnwrap(agent.sentMessages.last?.clientMessageID)
        XCTAssertNotEqual(continuedCID, originalCID)
    }

    func testOneShotCreateAndSendPromotesLocalConversationAndMigratesDraft() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["create_and_send"]
        agent.createdConversationID = "conv_server_1"
        let store = await store(agent)
        store.newMessageModel = "opus"

        let started = try XCTUnwrap(store.startConversation("Hello one-shot"))
        XCTAssertTrue(store.isLocalConversation(started.convID))
        XCTAssertNil(store.newMessageModel)
        XCTAssertTrue(store.isWorking(in: started.convID))
        XCTAssertEqual(store.viewIdentity(for: started.convID), started.convID)

        // User starts typing a second draft while creation is in flight.
        ComposerDrafts.shared.setText("Draft in flight", for: started.convID)
        defer { ComposerDrafts.shared.forget("conv_server_1") }

        let realID = await store.finishStartingConversation(started.convID, stagedMessageID: started.stagedID)
        XCTAssertEqual(realID, "conv_server_1")
        XCTAssertEqual(agent.createConversationCalls.count, 1)
        XCTAssertEqual(agent.createConversationCalls.first?.alias, "opus")
        XCTAssertEqual(agent.createConversationCalls.first?.message?.content, "Hello one-shot")
        XCTAssertTrue(agent.calls.isEmpty, "should not call legacy createConversation or setModel")
        XCTAssertTrue(agent.sentMessages.isEmpty, "should not send a second POST /messages")

        XCTAssertEqual(store.promotedConversations[started.convID], "conv_server_1")
        XCTAssertEqual(store.viewIdentity(for: "conv_server_1"), started.convID)
        XCTAssertEqual(store.conversations.first?.id, "conv_server_1")
        XCTAssertEqual(store.conversations.first?.alias, "opus")
        XCTAssertEqual(store.messages["conv_server_1"]?.first?.status, .sent)
        XCTAssertEqual(store.messages["conv_server_1"]?.first?.run, "run_created")
        XCTAssertEqual(ComposerDrafts.shared.text(for: "conv_server_1"), "Draft in flight")
        XCTAssertEqual(ComposerDrafts.shared.text(for: started.convID), "")
    }

    func testCreateConversationLegacyFallbackWithoutCapabilityAndWithAttachments() async throws {
        // 1. Without create_and_send capability.
        let legacyAgent = FakeAgent()
        legacyAgent.capabilities = []
        legacyAgent.createdConversationID = "conv_legacy"
        let legacyStore = await store(legacyAgent)
        legacyStore.newMessageModel = "fast"

        let sentConv = await legacyStore.send("Legacy start", in: nil)
        XCTAssertEqual(sentConv, "conv_legacy")
        XCTAssertTrue(legacyAgent.createConversationCalls.isEmpty)
        XCTAssertEqual(legacyAgent.calls, ["createConversation", "setModel fast conv_legacy"])
        XCTAssertEqual(legacyAgent.sentMessages.map(\.text), ["Legacy start"])

        // 2. With create_and_send capability, but attachments present -> falls back to create + upload + sendMessage.
        let attachmentAgent = FakeAgent()
        attachmentAgent.capabilities = ["create_and_send", "attachments"]
        attachmentAgent.createdConversationID = "conv_att"
        let attStore = await store(attachmentAgent)
        let att = OutgoingAttachment(name: "photo.jpg", type: "image/jpeg", kind: .image, data: Data([1, 2, 3]))
        let attConv = await attStore.send("With photo", attachments: [att], in: nil)
        XCTAssertEqual(attConv, "conv_att")
        XCTAssertTrue(attachmentAgent.createConversationCalls.isEmpty)
        XCTAssertEqual(attachmentAgent.uploadedNames, ["photo.jpg"])
        XCTAssertEqual(attachmentAgent.sentMessages.first?.attachments, ["uploaded_photo.jpg"])
    }

    func testSecondRapidSendDuringInFlightConversationCreationDeliversInOrder() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["create_and_send"]
        agent.createdConversationID = "conv_real"
        agent.holdCreates = true
        let store = await store(agent)

        let started = try XCTUnwrap(store.startConversation("First"))
        let createTask = Task { await store.finishStartingConversation(started.convID, stagedMessageID: started.stagedID) }
        for _ in 0..<200 where agent.heldCreateCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        // Second rapid send into local-conv-* while creation is in flight.
        let staged2 = try XCTUnwrap(store.stage("Second", in: started.convID))
        XCTAssertEqual(store.messages[started.convID]?.map(\.text), ["First", "Second"])
        let secondTask = Task { await store.send("Second", in: started.convID, staged: staged2) }

        agent.holdCreates = false
        agent.releaseCreates()
        let conv1 = await createTask.value
        let conv2 = await secondTask.value
        XCTAssertEqual(conv1, "conv_real")
        XCTAssertEqual(conv2, "conv_real")
        XCTAssertEqual(store.messages["conv_real"]?.map(\.text), ["First", "Second"])
        XCTAssertEqual(store.messages["conv_real"]?.map(\.status), [.sent, .sent])
        XCTAssertEqual(agent.sentMessages.map(\.text), ["Second"])
    }

    func testParallelAttachmentUploadsPreserveOrderAndKeepPartialUploadsOnRetry() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["attachments"]
        agent.uploadDelay = .milliseconds(60)
        let store = await store(agent)
        await store.open("a")

        let a1 = OutgoingAttachment(name: "first.txt", type: "text/plain", kind: .file, data: Data("1".utf8))
        let a2 = OutgoingAttachment(name: "second.txt", type: "text/plain", kind: .file, data: Data("2".utf8))
        let a3 = OutgoingAttachment(name: "third.txt", type: "text/plain", kind: .file, data: Data("3".utf8))

        await store.send("Three files", attachments: [a1, a2, a3], in: "a")
        XCTAssertGreaterThan(agent.maxConcurrentUploads, 1, "attachments should upload concurrently")
        XCTAssertEqual(agent.sentMessages.last?.attachments, ["uploaded_first.txt", "uploaded_second.txt", "uploaded_third.txt"])

        // Partial failure + retry only uploads the failed one.
        agent.uploadedNames.removeAll()
        agent.failUploadNames = ["second.txt"]
        // second.txt fails right away while first.txt is still uploading, so the failure is
        // always observed before the successful sibling finishes.
        agent.failUploadsImmediately = true
        let b1 = OutgoingAttachment(name: "first.txt", type: "text/plain", kind: .file, data: Data("1".utf8))
        let b2 = OutgoingAttachment(name: "second.txt", type: "text/plain", kind: .file, data: Data("2".utf8))
        await store.send("Partial", attachments: [b1, b2], in: "a")

        let failed = try XCTUnwrap(store.messages["a"]?.last)
        if case .failed = failed.status {} else { XCTFail("expected failed status") }
        XCTAssertFalse(failed.attachments[0].isLocal, "first attachment already uploaded")
        XCTAssertTrue(failed.attachments[1].isLocal, "second attachment remained local")

        agent.uploadedNames.removeAll()
        agent.failUploadNames = []
        await store.retry(failed, in: "a")
        XCTAssertEqual(agent.uploadedNames, ["second.txt"], "retry must only upload remaining local attachment")
        XCTAssertEqual(agent.sentMessages.last?.attachments, ["uploaded_first.txt", "uploaded_second.txt"])
    }

    func test409ConflictClearsClientMessageIDSoRetryRotatesAndSucceeds() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["create_and_send"]
        let store = await store(agent)
        await store.open("a")

        // 1. Existing conversation 409 conflict.
        let staged = try XCTUnwrap(store.stage("Conflict msg", in: "a"))
        let originalCID = try XCTUnwrap(store.messages["a"]?.first { $0.id == staged }?.clientMessageID)
        agent.sendError = AgentError.clientMessageIDConflict
        await store.send("Conflict msg", in: "a", staged: staged)

        let failed = try XCTUnwrap(store.messages["a"]?.first { $0.id == staged })
        if case .failed = failed.status {} else { XCTFail("expected failed status") }
        XCTAssertNil(failed.clientMessageID, "409 conflict must clear conflicting clientMessageID so retry doesn't loop 409 forever")

        agent.sendError = nil
        agent.sendReceipts = [SendReceipt(run: "run_ok", queued: false, disposition: .started)]
        await store.retry(failed, in: "a")
        let retriedCID = try XCTUnwrap(agent.sentMessages.last?.clientMessageID)
        XCTAssertNotEqual(retriedCID, originalCID, "retry after 409 must use a fresh client_message_id")
        XCTAssertEqual(store.messages["a"]?.last?.status, .sent)

        // 2. One-shot create_and_send 409 conflict.
        let started = try XCTUnwrap(store.startConversation("New conflict"))
        let origCreateCID = try XCTUnwrap(store.messages[started.convID]?.first?.clientMessageID)
        agent.createError = AgentError.clientMessageIDConflict
        let firstAttempt = await store.finishStartingConversation(started.convID, stagedMessageID: started.stagedID)
        XCTAssertNil(firstAttempt)
        let failedCreate = try XCTUnwrap(store.messages[started.convID]?.first)
        XCTAssertNil(failedCreate.clientMessageID)

        agent.createError = nil
        agent.createdConversationID = "conv_after_409"
        await store.retry(failedCreate, in: started.convID)
        XCTAssertEqual(store.promotedConversations[started.convID], "conv_after_409")
        let retriedCreateCID = try XCTUnwrap(agent.createConversationCalls.last?.message?.clientMessageID)
        XCTAssertNotEqual(retriedCreateCID, origCreateCID)
        XCTAssertEqual(store.messages["conv_after_409"]?.first?.status, .sent)
    }

    func testRefreshPreservesUnpromotedLocalConversationDuringCreationAndAfterFailure() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["create_and_send"]
        agent.holdCreates = true
        agent.createdConversationID = "conv_recovered"
        let store = await store(agent)

        let started = try XCTUnwrap(store.startConversation("Survive refresh"))
        let createTask = Task { await store.finishStartingConversation(started.convID, stagedMessageID: started.stagedID) }
        for _ in 0..<200 where agent.heldCreateCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        // Refresh while creation is in flight must keep local-conv-* in conversations list.
        await store.refresh()
        XCTAssertTrue(store.conversations.contains { $0.id == started.convID })

        // Fail creation and refresh again: local-conv-* must stay so user can tap Retry.
        agent.failCreate = true
        agent.holdCreates = false
        agent.releaseCreates()
        let firstResult = await createTask.value
        XCTAssertNil(firstResult)

        await store.refresh()
        XCTAssertTrue(store.conversations.contains { $0.id == started.convID })
        let failed = try XCTUnwrap(store.messages[started.convID]?.first)

        // Retry promotes cleanly and removes local-conv-*.
        agent.failCreate = false
        await store.retry(failed, in: started.convID)
        XCTAssertEqual(store.promotedConversations[started.convID], "conv_recovered")
        XCTAssertFalse(store.conversations.contains { $0.id == started.convID })
        XCTAssertTrue(store.conversations.contains { $0.id == "conv_recovered" })
    }

    func testStageAfterLocalConversationPromotionRoutesToRealConversationWithoutZombie() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["create_and_send"]
        agent.createdConversationID = "conv_promoted"
        let store = await store(agent)

        let started = try XCTUnwrap(store.startConversation("First"))
        let realID = await store.finishStartingConversation(started.convID, stagedMessageID: started.stagedID)
        XCTAssertEqual(realID, "conv_promoted")

        // Simulate a rapid send from ConversationView still holding the stale local-conv-* ID
        // before SwiftUI's onChange updates navigator.selection.
        let staged2 = try XCTUnwrap(store.stage("Second right after promote", in: started.convID))
        XCTAssertNil(store.messages[started.convID], "must not create zombie messages entry for stale local-conv-*")
        XCTAssertFalse(store.conversations.contains { $0.id == started.convID }, "must not re-insert zombie local-conv-* row")
        XCTAssertEqual(store.messages["conv_promoted"]?.map(\.text), ["First", "Second right after promote"])

        let sentConv = await store.send("Second right after promote", in: started.convID, staged: staged2)
        XCTAssertEqual(sentConv, "conv_promoted")
        XCTAssertEqual(store.messages["conv_promoted"]?.filter { $0.text == "Second right after promote" }.count, 1)
    }

    func testDeleteLocalConversationWhileCreationInFlightDoesNotResurrectOnResponse() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["create_and_send"]
        agent.holdCreates = true
        agent.createdConversationID = "conv_deleted_in_flight"
        let store = await store(agent)

        let started = try XCTUnwrap(store.startConversation("Nevermind"))
        let createTask = Task { await store.finishStartingConversation(started.convID, stagedMessageID: started.stagedID) }
        for _ in 0..<200 where agent.heldCreateCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        await store.delete(started.convID)
        XCTAssertFalse(store.conversations.contains { $0.id == started.convID })

        agent.holdCreates = false
        agent.releaseCreates()
        let result = await createTask.value
        XCTAssertNil(result)
        XCTAssertNil(store.promotedConversations[started.convID])
        XCTAssertFalse(store.conversations.contains { $0.id == "conv_deleted_in_flight" })
    }

    func testRetrySecondFailedMessageWhileCreationInFlightAndSendIntoFailedLocalConv() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["create_and_send"]
        agent.createdConversationID = "conv_recovered"
        let store = await store(agent)

        // 1. Start local-conv-* and send a second message while creation is in flight, then fail creation.
        agent.holdCreates = true
        let started = try XCTUnwrap(store.startConversation("First"))
        let createTask = Task { await store.finishStartingConversation(started.convID, stagedMessageID: started.stagedID) }
        for _ in 0..<200 where agent.heldCreateCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        let staged2 = try XCTUnwrap(store.stage("Second", in: started.convID))
        let secondTask = Task { await store.send("Second", in: started.convID, staged: staged2) }

        agent.failCreate = true
        agent.holdCreates = false
        agent.releaseCreates()
        _ = await createTask.value
        _ = await secondTask.value

        let failedFirst = try XCTUnwrap(store.messages[started.convID]?.first { $0.text == "First" })
        let failedSecond = try XCTUnwrap(store.messages[started.convID]?.first { $0.text == "Second" })
        if case .failed = failedFirst.status {} else { XCTFail("expected First to fail") }
        if case .failed = failedSecond.status {} else { XCTFail("expected Second to fail") }

        // 2. Send a brand new message into the failed unpromoted local-conv-* -> must retry creation and succeed.
        agent.failCreate = false
        let staged3 = try XCTUnwrap(store.stage("Third retries creation", in: started.convID))
        let sentConv = await store.send("Third retries creation", in: started.convID, staged: staged3)
        XCTAssertEqual(sentConv, "conv_recovered")
        XCTAssertEqual(store.promotedConversations[started.convID], "conv_recovered")
        XCTAssertEqual(store.messages["conv_recovered"]?.first { $0.text == "Third retries creation" }?.status, .sent)

        // 3. Also test retrying a second failed message while creation is in flight.
        let started2 = try XCTUnwrap(store.startConversation("Retry 1"))
        agent.createdConversationID = "conv_retry_both"
        agent.failCreate = true
        _ = await store.finishStartingConversation(started2.convID, stagedMessageID: started2.stagedID)
        // Add a second failed message via send() while still failing.
        let stagedRetry2 = try XCTUnwrap(store.stage("Retry 2", in: started2.convID))
        _ = await store.send("Retry 2", in: started2.convID, staged: stagedRetry2)

        let r1 = try XCTUnwrap(store.messages[started2.convID]?.first { $0.text == "Retry 1" })
        let r2 = try XCTUnwrap(store.messages[started2.convID]?.first { $0.text == "Retry 2" })

        agent.failCreate = false
        agent.holdCreates = true
        let retry1Task = Task { await store.retry(r1, in: started2.convID) }
        for _ in 0..<200 where agent.heldCreateCount == 0 { try? await Task.sleep(for: .milliseconds(5)) }

        // Retry second failed message while first retry's creation is in flight.
        let retry2Task = Task { await store.retry(r2, in: started2.convID) }

        agent.holdCreates = false
        agent.releaseCreates()
        await retry1Task.value
        await retry2Task.value

        XCTAssertEqual(store.promotedConversations[started2.convID], "conv_retry_both")
        XCTAssertEqual(store.messages["conv_retry_both"]?.first { $0.text == "Retry 1" }?.status, .sent)
        XCTAssertEqual(store.messages["conv_retry_both"]?.first { $0.text == "Retry 2" }?.status, .sent)
    }

    func testLoadAssetsSkipsLocalConversationAndLoadsAfterPromotion() async throws {
        let agent = FakeAgent()
        agent.capabilities = ["create_and_send"]
        agent.createdConversationID = "conv_with_assets"
        agent.stubbedAssets["conv_with_assets"] = ConversationAssets(
            conversationID: "conv_with_assets",
            links: [ConversationLink(id: "lnk_1", url: "https://example.com", title: "Example", sender: .user, createdAt: Date())]
        )
        let store = await store(agent)

        let started = try XCTUnwrap(store.startConversation("Check https://example.com"))
        await store.loadAssets(started.convID)
        XCTAssertTrue(agent.assetCalls.isEmpty, "must not request assets for unpromoted local-conv-*")
        XCTAssertFalse(store.derivedAssets.contains(started.convID))
        XCTAssertFalse(store.hasLoadedAssets(started.convID))

        let realID = await store.finishStartingConversation(started.convID, stagedMessageID: started.stagedID)
        XCTAssertEqual(realID, "conv_with_assets")

        await store.loadAssets("conv_with_assets")
        XCTAssertEqual(agent.assetCalls, ["conv_with_assets"])
        XCTAssertTrue(store.hasLoadedAssets("conv_with_assets"))
        XCTAssertEqual(store.assets(in: "conv_with_assets").links.map(\.url), ["https://example.com"])
    }
}

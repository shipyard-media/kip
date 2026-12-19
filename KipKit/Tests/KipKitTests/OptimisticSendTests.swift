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
}

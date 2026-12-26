import XCTest
@testable import KipKit

/// Notices for a closed iPhone or iPad (kip#134).
@MainActor
final class NoticesTests: XCTestCase {
    private let suite = "NoticesTests"
    private var defaults: UserDefaults!
    private var courier: Courier!
    private var gate: Gate!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        courier = Courier()
        gate = Gate()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeDesk() -> NoticeDesk {
        let gate = self.gate!
        return NoticeDesk(carrier: courier, defaults: defaults, now: { [unowned self] in self.clock }, wait: { _ in await gate.hold() })
    }

    /// Lets everything that's waiting go on, and finish.
    private func pass() async {
        await rest()
        gate.open()
        await rest()
    }

    private func rest() async {
        for _ in 0..<5 { try? await Task.sleep(for: .milliseconds(4)) }
    }

    private func run(_ state: String, _ id: String = "run_1", conv: String = "conv_a") -> AgentEvent {
        .run(RunInfo(id: id, conv: conv, state: state))
    }

    private func ask(_ state: String = "pending", id: String = "tc_1", kind: Approval.Kind = .tool, conv: String? = "conv_a") -> AgentEvent {
        .approval(Approval(id: id, kind: kind, title: "Send an email to Dana", conv: conv, state: state))
    }

    // MARK: What a notice is

    func testItsNameGivesItBack() throws {
        let notice = try XCTUnwrap(Notice(kind: .question, conv: "conv_a", about: "tc_1"))
        XCTAssertEqual(notice.name, "question.conv_a.tc_1")
        XCTAssertEqual(Notice(name: notice.name), notice)
        let nowhere = try XCTUnwrap(Notice(kind: .approval, conv: nil, about: "apr-2"))
        XCTAssertEqual(Notice(name: nowhere.name), nowhere)
        for bad in ["setup", "finished.conv_a", "other.conv_a.run_1", "finished.conv_a.run_1.x", "finished.conv a.run_1", "finished.conv_a."] {
            XCTAssertNil(Notice(name: bad), bad)
        }
        XCTAssertNil(Notice(kind: .finished, conv: "conv_a", about: "a.b"), "it couldn't be read back")
    }

    func testItSaysOnlyWhatKindOfNewsItIs() throws {
        let notice = try XCTUnwrap(Notice(Approval(id: "tc_1", kind: .tool, title: "Send an email to Dana", target: "dana@example.com", conv: "conv_a")))
        XCTAssertEqual(notice.title, "Kip would like your OK")
        for word in ["Dana", "email"] {
            XCTAssertFalse((notice.title + notice.body + notice.name).contains(word))
        }
        XCTAssertEqual(Notice(Approval(id: "tc_2", kind: .question, title: "Which one?"))?.title, "Kip has a question")
        XCTAssertEqual(Notice(RunInfo(id: "run_1", conv: "conv_a", state: "success"))?.title, "Kip is done")
        XCTAssertEqual(Notice(RunInfo(id: "run_1", conv: "conv_a", state: "limit"))?.kind, .failed)
        for state in ["running", "queued", "cancelling", "cancelled"] {
            XCTAssertNil(Notice(RunInfo(id: "run_1", conv: "conv_a", state: state)), state)
        }
    }

    func testTheEventIsRead() {
        XCTAssertEqual(AgentEvent.decode(#"{"type":"seen","conv":"conv_a"}"#), .seen(conv: "conv_a"))
        XCTAssertNil(AgentEvent.decode(#"{"type":"seen"}"#))
    }

    func testWhichConversationHasNews() {
        XCTAssertEqual(Notice.conversation(withNewsIn: ask()), "conv_a")
        XCTAssertNil(Notice.conversation(withNewsIn: ask("approved")))
        XCTAssertEqual(Notice.conversation(withNewsIn: run("success")), "conv_a")
        XCTAssertNil(Notice.conversation(withNewsIn: run("running")))
    }

    // MARK: Telling once, and only when nobody's looking

    func testAFinishedRunIsToldOnce() async {
        let desk = makeDesk()
        desk.hear(run("running"))
        desk.hear(run("success"))
        desk.hear(run("success"))
        await rest()
        XCTAssertEqual(courier.sent, [], "a device showing it gets a moment to say so")
        await pass()
        desk.hear(run("success"))
        await pass()
        XCTAssertEqual(courier.sent.map(\.name), ["finished.conv_a.run_1"])
    }

    func testAConversationOnScreenRingsNowhere() async {
        let desk = makeDesk()
        desk.hear(run("success"))
        desk.hear(ask())
        desk.hear(ask(id: "tc_2", conv: "conv_b"))
        desk.hear(.seen(conv: "conv_a"))
        await pass()
        XCTAssertEqual(courier.sent.map(\.name), ["approval.conv_b.tc_2"], "only the one nobody has open")
        desk.reread([Approval(id: "tc_1", kind: .tool, title: "", conv: "conv_a"), Approval(id: "tc_2", kind: .tool, title: "", conv: "conv_b")])
        await pass()
        XCTAssertEqual(courier.sent.count, 1, "seen and not answered yet is still seen")
    }

    func testAnsweringOrOpeningItTakesItBack() async {
        let desk = makeDesk()
        desk.hear(ask())
        desk.hear(run("success", "run_2", conv: "conv_b"))
        await pass()
        XCTAssertEqual(courier.sent.count, 2)
        desk.hear(ask("approved"))
        await pass()
        XCTAssertEqual(courier.back.map(\.name), ["approval.conv_a.tc_1"])
        desk.hear(.seen(conv: "conv_b"))
        desk.hear(.seen(conv: "conv_b"))
        await pass()
        XCTAssertEqual(courier.back.map(\.name), ["approval.conv_a.tc_1", "finished.conv_b.run_2"])
    }

    func testAnAnswerThatOnlyNamesTheRequestCounts() async {
        let desk = makeDesk()
        desk.hear(ask(kind: .question))
        await pass()
        // The event that ends a request may carry only its id and state.
        desk.hear(ask("expired", kind: .tool, conv: nil))
        await pass()
        XCTAssertEqual(courier.back.map(\.name), ["question.conv_a.tc_1"])
    }

    func testWithAnotherMessageWaitingOnlyTheLastReplyIsNews() async {
        let desk = makeDesk()
        desk.hear(run("success"))
        desk.hear(run("running", "run_2"))
        await pass()
        XCTAssertEqual(courier.sent, [])
        desk.hear(run("success", "run_2"))
        await pass()
        XCTAssertEqual(courier.sent.map(\.about), ["run_2"])
    }

    func testARequestStaysWhileTheRunGoesOn() async {
        let desk = makeDesk()
        desk.hear(ask())
        desk.hear(run("running"))
        await pass()
        XCTAssertEqual(courier.sent.map(\.about), ["tc_1"])
        XCTAssertEqual(courier.back, [])
    }

    func testTheSameRequestWithoutItsConversationIsNotToldAgain() async {
        let desk = makeDesk()
        desk.hear(ask())
        await pass()
        desk.hear(ask(conv: nil))
        await pass()
        XCTAssertEqual(courier.sent.count, 1)
    }

    // MARK: When Kip was closed, or iCloud away

    func testARestartTellsNothingTwiceAndTidiesUp() async {
        let first = makeDesk()
        first.hear(ask())
        first.hear(ask(id: "tc_2"))
        await pass()
        let second = makeDesk()
        second.reread([Approval(id: "tc_1", kind: .tool, title: "", conv: "conv_a"), Approval(id: "tc_3", kind: .tool, title: "", conv: "conv_a")])
        await pass()
        XCTAssertEqual(courier.sent.map(\.about), ["tc_1", "tc_2", "tc_3"], "only what's new since")
        XCTAssertEqual(courier.back.map(\.about), ["tc_2"], "answered meanwhile")
    }

    func testItTriesAgainWhenICloudIsAway() async {
        courier.failures = 2
        let desk = makeDesk()
        desk.hear(run("success"))
        for _ in 0..<3 { await pass() }
        XCTAssertEqual(courier.sent.count, 1)
        for _ in 0..<3 { await pass() }
        XCTAssertEqual(courier.sent.count, 1)
    }

    func testAfterAFewTriesItGivesUp() async {
        courier.failures = 100
        let desk = makeDesk()
        desk.hear(run("success"))
        for _ in 0..<8 { await pass() }
        XCTAssertEqual(courier.sent, [])
        XCTAssertEqual(courier.failures, 100 - 1 - NoticeDesk.retries.count)
        XCTAssertEqual(desk.entries, [:])
    }

    func testOneSeenWhileItsOnItsWayIsTakenBack() async {
        let desk = makeDesk()
        courier.onSend = { desk.hear(.seen(conv: "conv_a")) }
        desk.hear(run("success"))
        await pass()
        XCTAssertEqual(courier.sent.count, 1)
        XCTAssertEqual(courier.back.count, 1)
        XCTAssertEqual(desk.entries.values.map(\.state), [.over])
    }

    func testOneThatCouldNotBeTakenBackGoesLater() async {
        let desk = makeDesk()
        desk.hear(run("success"))
        await pass()
        courier.failures = 1
        desk.hear(.seen(conv: "conv_a"))
        await pass()
        XCTAssertEqual(courier.back, [])
        desk.tidy()
        await pass()
        XCTAssertEqual(courier.back.count, 1)
    }

    func testOldOnesLeaveICloud() async {
        let desk = makeDesk()
        desk.hear(run("success"))
        await pass()
        desk.tidy()
        await pass()
        XCTAssertEqual(courier.back, [])
        clock.addTimeInterval(3 * 24 * 60 * 60)
        desk.tidy()
        await pass()
        XCTAssertEqual(courier.back.count, 1)
        desk.tidy()
        XCTAssertEqual(desk.entries, [:], "and nothing is kept about them")
    }
}

/// iCloud's place in the tests.
@MainActor
private final class Courier: NoticeCarrier {
    struct Away: Error {}
    var sent: [Notice] = []
    var back: [Notice] = []
    var failures = 0
    var onSend: (() -> Void)?

    func send(_ notice: Notice) async throws {
        onSend?()
        try fail()
        sent.append(notice)
    }

    func takeBack(_ notice: Notice) async throws {
        try fail()
        back.append(notice)
    }

    private func fail() throws {
        guard failures > 0 else { return }
        failures -= 1
        throw Away()
    }
}

/// Holds each wait until the test lets it go.
@MainActor
private final class Gate {
    private var held: [CheckedContinuation<Void, Never>] = []

    func hold() async {
        await withCheckedContinuation { held.append($0) }
    }

    func open() {
        let all = held
        held = []
        for one in all { one.resume() }
    }
}

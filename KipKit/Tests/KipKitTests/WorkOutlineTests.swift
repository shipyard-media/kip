import XCTest
@testable import KipKit

/// The steps behind a reply: what Kip did in order, with its stages, notes and thoughts, and
/// the one line they fold into.
@MainActor
final class WorkOutlineTests: XCTestCase {
    private func tool(_ id: String, _ tool: String, _ target: String? = nil, ok: Bool? = true, in parent: String? = nil, at seconds: Double? = nil) -> WorkStep {
        WorkStep(id: id, run: "r", tool: tool, target: target, ok: ok, finished: ok != nil, parent: parent,
                 date: seconds.map { Date(timeIntervalSince1970: $0) })
    }

    private func stage(_ id: String, _ stage: WorkStage, ok: Bool? = true, at seconds: Double? = nil) -> WorkStep {
        WorkStep(id: id, run: "r", tool: "", ok: ok, finished: ok != nil, role: .stage(stage),
                 date: seconds.map { Date(timeIntervalSince1970: $0) })
    }

    private func words(_ id: String, _ role: WorkStep.Role, in parent: String? = nil, hasText: Bool = true) -> WorkStep {
        WorkStep(id: id, run: "r", tool: "", finished: true, role: role, parent: parent, hasText: hasText)
    }

    // MARK: The list

    func testStepsOfTheSameKindInARowAreOneRow() {
        let rows = WorkOutline.rows([
            tool("1", "exeat.read", "a.md"), tool("2", "exeat.read", "b.md"),
            tool("3", "exeat.exec", "npm test"), tool("4", "exeat.read", "c.md"),
        ])
        XCTAssertEqual(rows.map(\.title), ["Read 2 files", "Ran \u{201C}npm test\u{201D}", "Read c.md"])
        XCTAssertEqual(rows.map(\.id), ["1", "3", "4"], "a row keeps its id as more join it, so it doesn't jump")
    }

    func testAStepThatIsStillGoingNamesTheRow() {
        let rows = WorkOutline.rows([tool("1", "exeat.read", "a.md"), tool("2", "exeat.read", "b.md", ok: nil)])
        XCTAssertEqual(rows.map(\.title), ["Reading b.md"])
        XCTAssertTrue(rows[0].isOpen)
    }

    func testStagesHoldWhatHappenedInThem() {
        let rows = WorkOutline.rows([
            stage("s1", .plan), words("n1", .note, in: "s1"),
            stage("s2", .code), tool("t1", "files.edit", "index.html", in: "s2"),
            stage("s3", .verify, ok: false), tool("t2", "exeat.exec", "npm test", ok: false, in: "s3"),
            stage("s4", .revise),
            stage("s5", .reReview),
        ])
        XCTAssertEqual(rows.map(\.title), ["Planned it", "Made the change", "Checked it, and it needed work", "Fixed what that found", "Looked it over again"])
        XCTAssertEqual(rows.map { $0.children.map(\.title) }, [["Notes"], ["Edited index.html"], ["Ran \u{201C}npm test\u{201D}"], [], []])
        XCTAssertFalse(rows[2].failed, "a check that finds something did its job")
        XCTAssertTrue(rows[2].children[0].failed)
    }

    func testAStepWhoseStageIsMissingStillShows() {
        XCTAssertEqual(WorkOutline.rows([tool("t", "files.edit", "a.txt", in: "gone")]).map(\.title), ["Edited a.txt"])
    }

    func testNotesAndThoughtsWithNothingToReadAreLeftOut() {
        XCTAssertTrue(WorkOutline.rows([words("n", .note, hasText: false), words("t", .thought, hasText: false)]).isEmpty)
    }

    func testWhatYouAllowedSitsWhereItHappened() {
        let allowed = Record(outcome: .allowed, title: "Reading a file")
        let steps = [tool("1", "exeat.read", "a.md", at: 10), tool("2", "exeat.exec", "ls", at: 20)]
        let kinds = { (date: Double?) -> [String] in
            WorkOutline.rows(steps, records: [DatedRecord(allowed, date: date.map { Date(timeIntervalSince1970: $0) })]).map(\.id)
        }
        XCTAssertEqual(kinds(12), ["1", "record-1-0", "2"])
        XCTAssertEqual(kinds(25), ["1", "2", "record-2-0"])
        XCTAssertEqual(kinds(nil), ["1", "2", "record-end-0"])
        XCTAssertEqual(WorkOutline.rows([], records: [DatedRecord(allowed)]).count, 1)
    }

    func testWhatYouAllowedInAStageStaysInIt() {
        let rows = WorkOutline.rows([stage("s", .code, at: 1), tool("t", "files.edit", "a.txt", in: "s", at: 2)],
                                    records: [DatedRecord(Record(outcome: .denied), date: Date(timeIntervalSince1970: 3))])
        XCTAssertEqual(rows.map(\.id), ["s"])
        XCTAssertEqual(rows[0].children.map(\.id), ["t", "record-t-0"])
    }

    // MARK: The line

    private func line(_ steps: [WorkStep], records: [DatedRecord] = [], state: String = "success", seconds: Double? = 40) -> String? {
        FinishedWork.text(rows: WorkOutline.rows(steps, records: records), steps: steps,
                          time: seconds.map { RunTime(run: "r", state: state, seconds: $0) })
    }

    func testTheLineSaysHowLongAndHowManySteps() {
        XCTAssertEqual(line([tool("1", "exeat.read"), tool("2", "exeat.read"), tool("3", "exeat.exec")]), "Worked for 40 seconds \u{00B7} 2 steps")
        XCTAssertEqual(line([tool("1", "exeat.read")]), "Worked for 40 seconds \u{00B7} 1 step")
        XCTAssertEqual(line([stage("s", .plan), words("n", .note, in: "s"), stage("c", .code)]), "Worked for 40 seconds \u{00B7} 2 steps")
    }

    func testAThoughtAloneIsThinking() {
        XCTAssertEqual(line([words("t", .thought)], seconds: 12), "Thought for 12 seconds")
        XCTAssertEqual(line([words("t", .thought), tool("1", "exeat.read")]), "Worked for 40 seconds \u{00B7} 1 step", "thoughts aren't counted as steps")
    }

    func testAStoppedReplySaysSo() {
        XCTAssertEqual(line([tool("1", "exeat.read")], state: "cancelled", seconds: 5), "Stopped after 5 seconds \u{00B7} 1 step")
    }

    func testAStepThatFailedShowsInTheLineOnlyWhenTheReplyFailed() {
        let steps = [tool("1", "exeat.exec", ok: false), tool("2", "exeat.read")]
        XCTAssertEqual(line(steps), "Worked for 40 seconds \u{00B7} 2 steps")
        XCTAssertEqual(line(steps, state: "error"), "Worked for 40 seconds \u{00B7} 2 steps \u{00B7} 1 step didn\u{2019}t work")
    }

    func testAQuickAnswerGetsNoLine() {
        XCTAssertNil(line([]))
        XCTAssertNil(line([words("n", .note, hasText: false)]))
    }

    func testTheLineNamesACodingAgentThatAnsweredInstead() {
        var time = RunTime(run: "r", state: "success", seconds: 40)
        time.by = "Claude Code"
        let steps = [tool("1", "files.read")]
        XCTAssertEqual(FinishedWork.text(rows: WorkOutline.rows(steps, records: []), steps: steps, time: time),
                       "Claude Code worked for 40 seconds \u{00B7} 1 step")
        // Even when it answered without a step.
        XCTAssertEqual(FinishedWork.text(rows: [], steps: [], time: time), "Claude Code worked for 40 seconds")
        XCTAssertEqual(try JSONDecoder().decode(RunTime.self, from: Data(#"{"run":"r","state":"success","ms":40000,"by":"Claude Code"}"#.utf8)), time)
    }

    func testAnAgentThatDoesNotSayHowLongStillGetsALine() {
        XCTAssertEqual(line([tool("1", "exeat.read"), tool("2", "exeat.read")], seconds: nil), "Read 2 files")
        XCTAssertEqual(line([], records: [DatedRecord(Record(outcome: .allowed))], seconds: nil), "You allowed 1 thing")
        XCTAssertEqual(line([], records: [DatedRecord(Record(outcome: .unanswered))], seconds: nil), "1 thing didn\u{2019}t go ahead")
    }

    func testHowLongReadsAsYoudSayIt() {
        XCTAssertEqual([0.2, 1, 59.4, 60, 119, 3600, 3660, 7500].map(FinishedWork.duration),
                       ["a moment", "1 second", "59 seconds", "1 minute", "2 minutes", "1 hour", "1 hour 1 minute", "2 hours 5 minutes"])
        XCTAssertEqual(FinishedWork.duration(59.7), "1 minute")
    }

    // MARK: The reply's menu

    func testTheMenuSaysTheTimeOfAQuickAnswerToo() {
        func title(_ steps: [WorkStep], state: String = "success", seconds: Double? = 8, plan: AgentPlan? = nil) -> String? {
            FinishedWork.menuTitle(rows: WorkOutline.rows(steps), steps: steps,
                                   time: seconds.map { RunTime(run: "r", state: state, seconds: $0) }, plan: plan)
        }
        XCTAssertEqual(title([tool("1", "exeat.read")]), "Worked for 8 seconds, 1 step")
        XCTAssertEqual(title([]), "Worked for 8 seconds")
        XCTAssertEqual(title([], state: "cancelled", seconds: 3), "Stopped after 3 seconds")
        XCTAssertNil(title([], seconds: nil), "nothing is known about it")
        let plan = AgentPlan(steps: [.init(id: "1", text: "One", state: .done), .init(id: "2", text: "Two", state: .active)])
        XCTAssertEqual(title([tool("1", "exeat.read")], plan: plan), "Worked for 8 seconds, 1 step, 1 of 2 done")
        XCTAssertEqual(title([], seconds: nil, plan: plan), "1 of 2 done")
    }

    // MARK: What the agent sends

    func testHistoryCarriesTheStepsAndHowLongTheyTook() throws {
        let json = """
        {"id": "conv_1", "messages": [],
         "work": [{"run": "run_1", "tc": "tc_1", "tool": "exeat.read", "ok": true}],
         "steps": [
           {"id": "st_1", "run": "run_1", "n": 1, "kind": "stage", "stage": "plan", "state": "finished", "ok": true, "ts": "2026-12-22T10:00:00.000Z"},
           {"id": "st_2", "run": "run_1", "n": 2, "kind": "note", "parent": "st_1", "state": "finished", "has_text": true},
           {"id": "tc_1", "run": "run_1", "n": 3, "kind": "tool", "tool": "exeat.read", "target": "a.md", "state": "started"},
           {"id": "st_9", "run": "run_1", "n": 4, "kind": "something_new", "state": "finished"},
           {"nonsense": true}
         ],
         "runs": [{"run": "run_1", "state": "success", "ms": 50000, "waited_ms": 10000}, {"nonsense": 1}]}
        """
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.work.map(\.id), ["st_1", "st_2", "tc_1"])
        XCTAssertEqual(history.work[0].role, .stage(.plan))
        XCTAssertNotNil(history.work[0].date)
        XCTAssertEqual(history.work[1].parent, "st_1")
        XCTAssertTrue(history.work[1].hasText)
        XCTAssertFalse(history.work[2].finished)
        XCTAssertEqual(history.runTimes, [RunTime(run: "run_1", state: "success", seconds: 40)], "the time it waited for you isn't work")
    }

    func testStepEvents() {
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"step","conv":"c","run":"r","id":"tc_1","n":1,"kind":"tool","tool":"files.edit","target":"a.txt","state":"finished","ok":true,"ms":12}"#),
            .step(conv: "c", WorkStep(id: "tc_1", run: "r", tool: "files.edit", target: "a.txt", ok: true, finished: true))
        )
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"run.time","conv":"c","run":"r","state":"cancelled","ms":5000,"waited_ms":0}"#),
            .runTime(conv: "c", RunTime(run: "r", state: "cancelled", seconds: 5))
        )
        XCTAssertNil(AgentEvent.decode(#"{"type":"step","conv":"c","run":"r","id":"x","kind":"something_new"}"#))
    }

    func testAStepToldTwiceIsOneStep() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.step(conv: "c", tool("tc_1", "exeat.read", "a.md", ok: nil)))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.read", target: "a.md", state: "started", ok: nil, summary: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.read", state: "finished", ok: true, summary: nil))
        store.apply(.step(conv: "c", tool("tc_1", "exeat.read", "a.md", ok: nil)))
        XCTAssertEqual(store.work(in: "c", run: "r").map(\.id), ["tc_1"])
        XCTAssertTrue(store.work(in: "c", run: "r")[0].finished, "a late start doesn't open a finished step again")
        store.apply(.step(conv: "c", tool("tc_2", "plan.update", ok: nil)))
        XCTAssertEqual(store.work(in: "c", run: "r").count, 1, "keeping its own list isn't a step")
    }

    func testTheStageIsWhatItSaysItIsDoing() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.step(conv: "c", stage("s", .code, ok: nil)))
        store.apply(.step(conv: "c", tool("t", "files.edit", "a.txt", ok: nil, in: "s")))
        XCTAssertEqual(store.currentStep(in: "c")?.live, "Making the change")
        store.apply(.step(conv: "c", stage("s", .code)))
        XCTAssertEqual(store.currentStep(in: "c")?.live, "Editing a.txt")
    }

    func testACommandsOwnWordsWaitUntilYouOpenTheSteps() {
        let step = tool("1", "exeat.exec", "rm -rf build && make", ok: nil)
        XCTAssertFalse(step.live.contains("rm"))
        XCTAssertTrue(step.present.contains("rm"))
    }

    func testHowLongItTookIsKeptPerReply() {
        let store = ChatStore()
        store.apply(.runTime(conv: "c", RunTime(run: "r1", state: "success", seconds: 4)))
        store.apply(.runTime(conv: "c", RunTime(run: "r2", state: "cancelled", seconds: 2)))
        XCTAssertEqual(store.runTimes["r1"]?.seconds, 4)
        XCTAssertEqual(store.runTimes["r2"]?.wasStopped, true)
    }

    func testTheExampleChatShowsAJobByItsStages() async {
        let demo = DemoAgent()
        let store = ChatStore(service: demo, address: DemoAgent.address)
        await store.refresh()
        let conv = "conv_demo_page"
        await store.open(conv)
        let steps = store.work(in: conv, run: "run_demo_page")
        XCTAssertEqual(FinishedWork.text(rows: WorkOutline.rows(steps), steps: steps, time: store.runTimes["run_demo_page"]),
                       "Worked for 41 seconds \u{00B7} 4 steps")
        XCTAssertTrue(store.work(in: conv, run: "run_demo_quick").isEmpty)
        await store.loadStepTexts(run: "run_demo_page")
        XCTAssertNotNil(store.stepTexts["run_demo_page"]?["st_plan_note"])
    }
}

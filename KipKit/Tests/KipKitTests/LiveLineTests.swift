import XCTest
@testable import KipKit

/// What the line at the end of a conversation says while Kip works (kip#174).
@MainActor
final class LiveLineTests: XCTestCase {
    private func plan(_ states: [AgentPlan.Step.State]) -> AgentPlan {
        AgentPlan(title: "t", steps: states.enumerated().map { AgentPlan.Step(id: "\($0.offset)", text: "Step \($0.offset)", state: $0.element) })
    }

    private func stage(_ stage: WorkStage, finished: Bool = true) -> WorkStep {
        WorkStep(id: UUID().uuidString, run: "r", tool: "", finished: finished, role: .stage(stage))
    }

    private func course(_ steps: [WorkStep] = [], plan: AgentPlan? = nil) -> LiveLine.Course? {
        LiveLine.reading(live: "Making the change", plan: plan, steps: steps, asks: nil)?.course
    }

    func testThereIsNoneWhileKipRests() {
        XCTAssertNil(LiveLine.reading(live: nil, plan: nil, steps: [], asks: nil))
        XCTAssertNil(LiveLine.reading(live: nil, plan: plan([.done, .pending]), steps: [], asks: nil))
    }

    func testTheChecklistSaysWhichStepItIs() {
        let line = LiveLine.reading(live: "Making the change", plan: plan([.done, .active, .pending, .pending]), steps: [], asks: nil)
        XCTAssertEqual(line?.course, LiveLine.Course(step: 2, count: 4))
        XCTAssertEqual(line?.spoken, "Kip is working, step 2 of 4: Making the change\u{2026}")
        XCTAssertEqual(course(plan: plan([.done, .pending, .pending]))?.step, 2, "between two steps, the next one")
        XCTAssertNil(course(plan: plan([.active])), "one step is nothing to count")
    }

    func testACodingJobKnowsTheStagesAhead() {
        XCTAssertEqual(course([stage(.plan, finished: false)]), LiveLine.Course(step: 1, count: 4))
        XCTAssertEqual(course([stage(.plan), stage(.code, finished: false)]), LiveLine.Course(step: 2, count: 4))
        XCTAssertEqual(course([stage(.code, finished: false)])?.count, 3, "a job that skips planning is shorter")
        XCTAssertEqual(course([stage(.plan), stage(.code), stage(.verify), stage(.review), stage(.revise, finished: false)]),
                       LiveLine.Course(step: 5, count: 6), "what the review found adds two")
        XCTAssertNil(course([WorkStep(id: "1", run: "r", tool: "exeat.read", finished: true)]))
    }

    func testWhatWaitsForYouComesFirst() {
        let line = LiveLine.reading(live: "Making the change", plan: plan([.done, .active]), steps: [], asks: .approval)
        XCTAssertEqual(line, LiveLine(state: .needsYou, words: "Waiting for your OK"))
        XCTAssertEqual(LiveLine.reading(live: nil, plan: nil, steps: [], asks: .question)?.words, "Waiting for your answer")
    }

    func testTheStoreReadsIt() {
        let store = ChatStore()
        XCTAssertNil(store.liveLine(in: "c"))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        XCTAssertEqual(store.liveLine(in: "c")?.words, "Kip is on it\u{2026}")
        store.apply(.step(conv: "c", stage(.code, finished: false)))
        XCTAssertEqual(store.liveLine(in: "c")?.words, "Making the change\u{2026}")
        XCTAssertEqual(store.liveLine(in: "c")?.course?.count, 3)
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "done")))
        XCTAssertNil(store.liveLine(in: "c"))
    }
}

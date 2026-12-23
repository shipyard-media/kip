import XCTest
@testable import KipKit

/// Kip's boat on the water above the message field (kip#156).
@MainActor
final class WaterlineTests: XCTestCase {
    private func plan(_ states: [AgentPlan.Step.State]) -> AgentPlan {
        AgentPlan(title: "t", steps: states.enumerated().map { AgentPlan.Step(id: "\($0.offset)", text: "Step \($0.offset)", state: $0.element) })
    }

    private func stage(_ stage: WorkStage, finished: Bool = true) -> WorkStep {
        WorkStep(id: UUID().uuidString, run: "r", tool: "", finished: finished, role: .stage(stage))
    }

    private func working(_ steps: [WorkStep] = [], plan: AgentPlan? = nil) -> Waterline {
        Waterline.reading(live: "Making the change", plan: plan, steps: steps, asks: nil, stuck: false)
    }

    func testItRestsAtTheLeftWithNothingToSay() {
        let water = Waterline.reading(live: nil, plan: nil, steps: [], asks: nil, stuck: false)
        XCTAssertEqual(water, Waterline(state: .resting))
        XCTAssertEqual(water.position, Waterline.rest)
    }

    func testAChecklistWithSomethingLeftStaysWithinReach() {
        let water = Waterline.reading(live: nil, plan: plan([.done, .done, .pending]), steps: [], asks: nil, stuck: false)
        XCTAssertEqual(water.state, .resting)
        XCTAssertEqual(water.words, "2 of 3 done")
    }

    func testTheChecklistIsItsCourse() {
        let water = working(plan: plan([.done, .active, .pending, .pending]))
        XCTAssertEqual(water.course, Waterline.Course(step: 2, count: 4, done: 1))
        XCTAssertEqual(water.position, Waterline.dot(1, of: 4))
        XCTAssertEqual(water.spoken, "Kip is working, step 2 of 4: Making the change")
        XCTAssertEqual(working(plan: plan([.done, .pending, .pending])).course?.step, 2, "between two steps, the next one")
    }

    func testAOneStepChecklistHasNoDots() {
        XCTAssertNil(working(plan: plan([.active])).course)
    }

    func testACodingJobKnowsTheStagesAhead() {
        XCTAssertEqual(working([stage(.plan, finished: false)]).course, Waterline.Course(step: 1, count: 4, done: 0))
        XCTAssertEqual(working([stage(.plan), stage(.code, finished: false)]).course, Waterline.Course(step: 2, count: 4, done: 1))
        XCTAssertEqual(working([stage(.code, finished: false)]).course?.count, 3, "a job that skips planning is shorter")
        XCTAssertEqual(working([stage(.plan), stage(.code), stage(.verify), stage(.review), stage(.revise, finished: false)]).course,
                       Waterline.Course(step: 5, count: 6, done: 4), "what the review found adds two")
    }

    func testTheBoatNeverGoesBackWhileAJobGoesAsPlanned() {
        let stages: [WorkStage] = [.plan, .code, .verify, .review]
        let places = (1...4).map { n in working(stages.prefix(n).map { stage($0) }).position }
        XCTAssertEqual(places, places.sorted())
        XCTAssertEqual(places.first, Waterline.dot(0, of: 4))
        XCTAssertEqual(places.last, Waterline.dot(3, of: 4))
    }

    func testManyStepsAreOneLineThatFills() throws {
        let course = try XCTUnwrap(working(plan: plan(Array(repeating: .done, count: 5) + Array(repeating: .pending, count: 5))).course)
        XCTAssertFalse(course.showsDots)
        XCTAssertEqual(course.fraction, 0.5)
    }

    func testWithNoStepsToSteerByItDriftsALittleWithEachThingItDoes() {
        let step = WorkStep(id: "1", run: "r", tool: "exeat.read", finished: true)
        XCTAssertLessThan(working().position, working([step, step]).position)
        XCTAssertLessThan(working(Array(repeating: step, count: 100)).position, Waterline.arrival)
        XCTAssertNil(working([step]).course)
    }

    func testItStopsWhereItIsWhenItNeedsYou() {
        let checklist = plan([.done, .active, .pending])
        let water = Waterline.reading(live: "Making the change", plan: checklist, steps: [], asks: .approval, stuck: false)
        XCTAssertEqual(water.state, .needsYou)
        XCTAssertEqual(water.words, "Needs your OK")
        XCTAssertEqual(water.position, working(plan: checklist).position)
        XCTAssertEqual(Waterline.reading(live: nil, plan: nil, steps: [], asks: .question, stuck: false).words, "Has a question for you")
    }

    func testItTipsWhenItCouldNotFinishUntilTheNextTry() {
        XCTAssertEqual(Waterline.reading(live: nil, plan: nil, steps: [], asks: nil, stuck: true).state, .stuck)
        XCTAssertEqual(Waterline.reading(live: "Kip is on it", plan: nil, steps: [], asks: nil, stuck: true).state, .working)
    }

    func testTheStoreReadsTheWater() {
        let store = ChatStore()
        XCTAssertEqual(store.waterline(in: "c").state, .resting)
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        XCTAssertEqual(store.waterline(in: "c").words, "Kip is on it")
        store.apply(.step(conv: "c", stage(.code, finished: false)))
        XCTAssertEqual(store.waterline(in: "c").words, "Making the change")
        XCTAssertEqual(store.waterline(in: "c").course?.count, 3)
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "done")))
        XCTAssertEqual(store.waterline(in: "c").state, .resting)
        XCTAssertEqual(store.waterline(in: nil).state, .resting)
    }
}

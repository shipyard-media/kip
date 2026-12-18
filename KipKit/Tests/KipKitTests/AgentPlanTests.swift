import XCTest
@testable import KipKit

@MainActor
final class AgentPlanTests: XCTestCase {
    private let event = #"{"type":"plan","conv":"c","run":"r","plan":{"title":"best surf spot?","steps":[{"id":"s2","text":"Search memory for surf spots","state":"done"},{"id":"s3","text":"Check the demo loads","state":"active"},{"id":"s4","text":"Reply with the best spot","state":"pending"}],"done":1,"total":3}}"#

    func testThePlanEventDecodes() {
        guard case .plan(let conv, let run, let plan)? = AgentEvent.decode(event) else { return XCTFail("not a plan") }
        XCTAssertEqual(conv, "c")
        XCTAssertEqual(run, "r")
        XCTAssertEqual(plan.title, "best surf spot?")
        XCTAssertEqual(plan.steps.map(\.text), ["Search memory for surf spots", "Check the demo loads", "Reply with the best spot"])
        XCTAssertEqual(plan.steps.map(\.state), [.done, .active, .pending])
        XCTAssertEqual(plan.doneCount, 1)
        XCTAssertEqual(plan.current?.text, "Check the demo loads")
        XCTAssertFalse(plan.isFinished)
    }

    func testOddStepsAreKeptOrSkippedNotFatal() {
        // A hand-written step with no id, a repeated id, an unknown state and a step with no text.
        let json = #"{"type":"plan","conv":"c","plan":{"steps":[{"text":"a"},{"id":"s1","text":"b","state":"later"},{"id":"s1","text":"c","state":"done"},{"id":"s9"}]}}"#
        guard case .plan(_, _, let plan)? = AgentEvent.decode(json) else { return XCTFail("not a plan") }
        XCTAssertEqual(plan.steps.map(\.text), ["a", "b", "c"])
        XCTAssertEqual(plan.steps.map(\.state), [.pending, .pending, .done])
        XCTAssertEqual(Set(plan.steps.map(\.id)).count, 3, "ids are unique for the list")
        XCTAssertEqual(plan.title, "")
        XCTAssertNil(AgentEvent.decode(#"{"type":"plan","plan":{"steps":[]}}"#), "no conversation")
    }

    func testTheHistoryCarriesThePlan() throws {
        let json = #"{"id":"c","messages":[],"plan":{"title":"t","steps":[{"id":"s2","text":"one","state":"done"},{"id":"s3","text":"two","state":"pending"}],"done":1,"total":2,"run":"r"}}"#
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.plan?.steps.count, 2)
        XCTAssertEqual(history.plan?.run, "r")
        // An older agent sends none, and a broken one doesn't break the history.
        let old = try JSONDecoder().decode(ConversationHistory.self, from: Data(#"{"id":"c","messages":[]}"#.utf8))
        XCTAssertNil(old.plan)
        let odd = try JSONDecoder().decode(ConversationHistory.self, from: Data(#"{"id":"c","messages":[],"plan":"plans/x.md"}"#.utf8))
        XCTAssertNil(odd.plan)
    }

    func testTheChecklistShowsWhileWorkingAndAfterwardsOnlyIfUnfinished() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        // A request with one step, or none yet, shows nothing.
        store.apply(.plan(conv: "c", run: "r", plan: AgentPlan(steps: [.init(id: "s2", text: "Answer", state: .active)])))
        XCTAssertNil(store.visiblePlan(in: "c"))
        guard case .plan(_, _, let three)? = AgentEvent.decode(event) else { return XCTFail("not a plan") }
        store.apply(.plan(conv: "c", run: "r", plan: three))
        XCTAssertEqual(store.visiblePlan(in: "c")?.steps.count, 3)
        // The run ends with a step left: it stays, so you can see what's left.
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "success")))
        XCTAssertNotNil(store.visiblePlan(in: "c"))
        // Every step done and the agent finished: put away.
        var done = three
        for i in done.steps.indices { done.steps[i].state = .done }
        store.apply(.plan(conv: "c", run: "r", plan: done))
        XCTAssertTrue(done.isFinished)
        XCTAssertNil(store.visiblePlan(in: "c"))
        // A new request starts with no steps under it, so the old checklist goes.
        store.apply(.run(RunInfo(id: "r2", conv: "c", state: "running")))
        store.apply(.plan(conv: "c", run: "r2", plan: AgentPlan(title: "next", steps: [])))
        XCTAssertNil(store.visiblePlan(in: "c"))
    }
}

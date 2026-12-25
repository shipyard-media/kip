import XCTest
@testable import KipKit

@MainActor
final class WorkTests: XCTestCase {
    private func step(_ tool: String, _ target: String? = nil, ok: Bool? = true) -> WorkStep {
        WorkStep(id: UUID().uuidString, run: "r", tool: tool, target: target, ok: ok, finished: true)
    }

    func testTheSummaryCountsStepsByKindInTheOrderTheyCame() {
        let steps = [step("exeat.read"), step("exeat.exec"), step("exeat.read"), step("exeat.read"),
                     step("user.show"), step("memory.search")]
        XCTAssertEqual(WorkSummary.text(for: steps, locale: Locale(identifier: "en_US")),
                       "Read 3 files, ran a command, and checked its memory")
        XCTAssertNil(WorkSummary.text(for: [step("user.show")]))
        XCTAssertNil(WorkSummary.text(for: []))
        XCTAssertEqual(WorkKind(tool: "photos.open"), .photo)
        XCTAssertEqual(WorkSummary.text(for: [step("photos.open")]), "Looked at a photo again")
    }

    func testSkillStepsAreCountedAsSkillsNotMemory() {
        XCTAssertEqual(WorkKind(tool: "musterbook.skills.write"), .skillWrite)
        XCTAssertEqual(WorkKind(tool: "musterbook.skills.delete"), .skillDelete)
        XCTAssertEqual(WorkKind(tool: "musterbook.skills.list"), .skill)
        XCTAssertEqual(WorkKind(tool: "musterbook.memory.write"), .memoryWrite)
        XCTAssertEqual(step("musterbook.skills.write", "split-check").present, "Saving a skill")
        let steps = [step("musterbook.skills.list"), step("musterbook.skills.write", "split-check")]
        XCTAssertEqual(WorkSummary.text(for: steps, locale: Locale(identifier: "en_US")),
                       "Looked up a skill and saved a skill")
        // Kip using one of its skills, and the page the skill makes, which has a card of its own.
        XCTAssertEqual(WorkKind(tool: "skill.open"), .skillUse)
        XCTAssertEqual(WorkKind(tool: "skill__page"), .show)
        XCTAssertEqual(WorkSummary.text(for: [step("skill.open", "Split the Check"), step("skill.page")],
                                        locale: Locale(identifier: "en_US")), "Used a skill")
        XCTAssertEqual(WorkSummary.text(for: [step("musterbook.skills.delete")], locale: Locale(identifier: "en_US")),
                       "Deleted a skill")
    }

    func testFailuresAreCounted() {
        XCTAssertNil(WorkSummary.failures(in: [step("exeat.read")]))
        XCTAssertEqual(WorkSummary.failures(in: [step("web.get", ok: false), step("exeat.read")]), "1 step didn\u{2019}t work")
    }

    func testWhatItsDoingNamesTheThing() {
        XCTAssertEqual(step("exeat.read", "README.md").present, "Reading README.md")
        XCTAssertEqual(step("exeat.edit", "App.swift").present, "Editing App.swift")
        XCTAssertEqual(step("exeat.exec", "npm test").present, "Running \u{201C}npm test\u{201D}")
        XCTAssertEqual(step("web.get", "example.com").present, "Reading example.com")
        XCTAssertEqual(step("exeat.read").present, "Reading a file")
        XCTAssertEqual(step("memory.search", "dogs").present, "Checking its memory")
    }

    func testHistoryCarriesTheWork() throws {
        let json = """
        {"id": "conv_1", "messages": [], "work": [
          {"run": "run_1", "tc": "tc_1", "tool": "exeat.read", "target": "README.md", "ok": true, "ts": "x"},
          {"run": "run_1", "tc": "tc_2", "tool": "exeat.exec"},
          {"nonsense": true}
        ]}
        """
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.work.count, 2)
        XCTAssertEqual(history.work[0], WorkStep(id: "tc_1", run: "run_1", tool: "exeat.read", target: "README.md", ok: true, finished: true))
        XCTAssertFalse(history.work[1].finished)
    }

    func testToolEventsBuildTheSteps() {
        let store = ChatStore()
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.read", target: "README.md", state: "started", ok: nil, summary: nil))
        XCTAssertEqual(store.currentStep(in: "c")?.present, "Reading README.md")
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.read", state: "finished", ok: true, summary: "12 lines"))
        XCTAssertNil(store.currentStep(in: "c"))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_2", tool: "plan.update", state: "started", ok: nil, summary: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_3", tool: "user.ask", state: "started", ok: nil, summary: nil))
        store.apply(.tool(conv: "c", run: "r", tool: "exeat.exec", state: "started", ok: nil, summary: nil))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "done")))
        let steps = store.work(in: "c", run: "r")
        XCTAssertEqual(steps.map(\.tool), ["exeat.read", "exeat.exec"])
        XCTAssertTrue(steps.allSatisfy(\.finished))
    }

    func testToolEventsCarryTheirTarget() {
        let event = AgentEvent.decode(#"{"type":"tool","conv":"c","run":"r","tc":"tc_1","tool":"exeat.read","state":"started","target":"README.md"}"#)
        XCTAssertEqual(event, .tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.read", target: "README.md", state: "started", ok: nil, summary: nil))
    }
}

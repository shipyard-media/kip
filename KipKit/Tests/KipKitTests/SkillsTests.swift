import XCTest
@testable import KipKit

/// Settings › Skills: what your Mac says about its skills, and changing them.
final class SkillsTests: XCTestCase {
    private func decode(_ json: String) throws -> SkillList {
        try JSONDecoder().decode(SkillList.self, from: Data(json.utf8))
    }

    func testTheListKeepsKipsOrderAndTellsYoursApart() throws {
        let list = try decode("""
        {"skills": [
          {"name": "split-the-check", "title": "Split the Check", "summary": "Splits it.", "source": "built_in", "on": true},
          {"name": "plan-dinners", "title": "Plan Dinners", "summary": "Plans them.", "source": "changed", "on": false},
          {"name": "surf-check", "title": "Surf check", "summary": "", "source": "yours", "on": true}
        ]}
        """)
        XCTAssertEqual(list.fromKip.map(\.name), ["split-the-check", "plan-dinners"])
        XCTAssertEqual(list.yours.map(\.title), ["Surf check"])
        XCTAssertFalse(list.skills[1].isOn)
        XCTAssertFalse(list.isMissingYours)
    }

    func testAnswersFromANewerOrStrugglingMacStillShow() throws {
        let list = try decode("""
        {"skills": [{"name": "new-thing", "source": "from_the_future"}], "problem": "the skills you saved can't be read right now"}
        """)
        XCTAssertEqual(list.skills, [KipSkill(name: "new-thing", title: "new-thing", summary: "", source: .builtIn, isOn: true)])
        XCTAssertTrue(list.isMissingYours)
    }

    func testTurningOneChangesOnlyThatOne() {
        let list = SkillList(skills: [
            KipSkill(name: "a", title: "A", summary: "", source: .builtIn, isOn: true),
            KipSkill(name: "b", title: "B", summary: "", source: .yours, isOn: true),
        ])
        XCTAssertEqual(list.turning("b", on: false).skills.map(\.isOn), [true, false])
        XCTAssertEqual(list.turning("nothing", on: false), list)
    }

    func testOnlyPlainNamesGoIntoAPath() {
        for name in ["split-the-check", "my_skill", "v1.2"] { XCTAssertTrue(KipSkill.isPlainName(name), name) }
        for name in ["", "..", ".hidden", "a/b", "a b", "a?b", String(repeating: "a", count: 65)] {
            XCTAssertFalse(KipSkill.isPlainName(name), name)
        }
    }

    func testTheDemoRemovesYoursAndRestoresKips() async throws {
        let demo = DemoAgent()
        let before = try await demo.skills()
        XCTAssertEqual(before.fromKip.count, 6)
        let restored = try await demo.removeSkill("plan-dinners")
        XCTAssertEqual(restored.skills.first { $0.name == "plan-dinners" }?.source, .builtIn)
        let removed = try await demo.removeSkill("surf-check")
        XCTAssertTrue(removed.yours.isEmpty)
        let off = try await demo.setSkill("split-the-check", on: false)
        XCTAssertEqual(off.skills.first { $0.name == "split-the-check" }?.isOn, false)
    }
}

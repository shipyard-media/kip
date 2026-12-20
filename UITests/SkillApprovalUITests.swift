import XCTest

/// Saving a skill (#45): when Kip asks your OK to save a skill, the card says "Saving a skill",
/// not "Saving to memory". Demo mode (KIP_DEMO=1) with KIP_DEMO_SCREEN=skills.
final class SkillApprovalUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testSkillSaveAskReadsAsSavingASkill() {
        let app = XCUIApplication()
        app.launchEnvironment["KIP_DEMO"] = "1"
        app.launchEnvironment["KIP_DEMO_SCREEN"] = "skills"
        app.launch()

        let asked = app.staticTexts.matching(NSPredicate(format: "label == %@", "Remember this as a skill so I can use my split check skill"))
        XCTAssertTrue(asked.firstMatch.waitForExistence(timeout: 10), "the request to save a skill is shown")

        let title = app.staticTexts.matching(NSPredicate(format: "label == %@", "Saving a skill"))
        XCTAssertTrue(title.firstMatch.waitForExistence(timeout: 10), "the approval card says Saving a skill")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label == %@", "split-check")).firstMatch.exists,
                      "the card names the skill")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label == %@", "Saving to memory")).firstMatch.exists,
                       "saving a skill is never shown as saving to memory")
    }
}

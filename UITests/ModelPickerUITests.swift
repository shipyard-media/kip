import XCTest

final class ModelPickerUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["KIP_DEMO"] = "1"
        app.launchEnvironment["KIP_DEMO_SCREEN"] = screen
        app.launch()
        return app
    }

    func testBrowseAndSelectFromConversation() {
        let app = launch("conversation")
        let header = app.buttons["modelPickerButton"]
        XCTAssertTrue(header.waitForExistence(timeout: 10))
        header.tap()
        XCTAssertTrue(app.staticTexts["Claude Code"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("Claude Code opus")
        app.buttons["Claude Opus 5.5"].tap()
        XCTAssertEqual(header.value as? String, "Claude Opus 5.5")
    }

    func testChooseAnOlderDefaultInSettings() {
        let app = launch("connections")
        let button = app.buttons["defaultModelPickerButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        let older = app.descendants(matching: .any)["olderModelsDisclosure"].firstMatch
        for _ in 0..<6 where !older.exists || !older.isHittable { app.swipeUp() }
        XCTAssertTrue(older.isHittable)
        older.tap()
        let opus = app.buttons["Claude Opus 4.5"]
        if !opus.isHittable { app.swipeUp() }
        opus.tap()
        XCTAssertEqual(button.value as? String, "Claude Opus 4.5")
    }

    func testSearchIncludesOlderModels() {
        let app = launch("modelPickerSearch")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertEqual(field.value as? String, "opus")
        let older = app.buttons["Claude Opus 4.5"]
        if !older.isHittable { app.swipeUp() }
        XCTAssertTrue(older.waitForExistence(timeout: 5))
        older.tap()
        XCTAssertEqual(app.buttons["modelPickerButton"].value as? String, "Claude Opus 4.5")
    }
}

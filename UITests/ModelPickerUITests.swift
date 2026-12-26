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
        // On the default model there's no name at the top; the picker is in the title's menu.
        let menu = app.descendants(matching: .any)["conversationMenu"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        let header = app.buttons["modelPickerButton"]
        XCTAssertFalse(header.exists)
        menu.tap()
        app.buttons["Model…"].tap()
        XCTAssertTrue(app.staticTexts["Claude Code"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.keyboards.firstMatch.exists)
        let field = app.searchFields.firstMatch
        field.tap()
        field.typeText("Claude Code opus")
        app.buttons["Claude Opus 5.5"].tap()
        // Another model than the default is worth saying.
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertEqual(header.value as? String, "Claude Opus 5.5")
    }

    /// On iPhone the inspector is a sheet, and the picker has to open over it (kip#207).
    func testPickFromTheInspectorAndGoBackToTheDefault() {
        let app = launch("inspector")
        let row = app.buttons["inspectorModelRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let before = row.value as? String
        row.tap()
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Claude Code opus")
        app.buttons["Claude Opus 5.5"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the inspector is still there")
        XCTAssertEqual(row.value as? String, "Claude Opus 5.5")
        row.tap()
        let useDefault = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Use Default'")).firstMatch
        XCTAssertTrue(useDefault.waitForExistence(timeout: 5))
        useDefault.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        XCTAssertEqual(row.value as? String, before)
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
        let header = app.buttons["modelPickerButton"]
        XCTAssertTrue(header.waitForExistence(timeout: 5))
        XCTAssertEqual(header.value as? String, "Claude Opus 4.5")
    }
}

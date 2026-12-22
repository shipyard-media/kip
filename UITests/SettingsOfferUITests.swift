import XCTest

/// Kip's card for changing settings you asked for in a conversation (kip#99).
final class SettingsOfferUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testTheCardShowsOldAndNewValuesAndChangeFinishesIt() {
        let app = XCUIApplication()
        app.launchEnvironment["KIP_DEMO"] = "1"
        app.launchEnvironment["KIP_DEMO_SCREEN"] = "settingsCard"
        app.launch()

        let card = app.descendants(matching: .any)["settingsOfferCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Daily limit"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["3M tokens"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'planloop'")).firstMatch.exists)

        let change = app.buttons["Change"].firstMatch
        XCTAssertTrue(change.waitForExistence(timeout: 5))
        change.tap()
        XCTAssertTrue(app.staticTexts["Settings Changed"].firstMatch.waitForExistence(timeout: 5))

        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
    }
}

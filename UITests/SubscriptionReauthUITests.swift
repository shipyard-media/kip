import XCTest

final class SubscriptionReauthUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testReauthPromptRendersPlainTextAndRetriesOnTap() {
        let app = XCUIApplication()
        app.launchEnvironment["KIP_DEMO"] = "1"
        app.launchEnvironment["KIP_DEMO_SCREEN"] = "reauthPrompt"
        app.launch()

        let card = app.descendants(matching: .any)["subscriptionReauthCard"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Sign in to Claude Code to continue"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'exeat'")).firstMatch.exists)

        let tryAgain = app.buttons["reauthTryAgainButton"].firstMatch
        XCTAssertTrue(tryAgain.waitForExistence(timeout: 5))
        tryAgain.tap()

        // After retry clears reauthNeeded and resends via DemoAgent, the card disappears.
        XCTAssertTrue(card.waitForNonExistence(timeout: 5))
    }
}

import XCTest

/// The Connect GitHub code sheet on iPhone: after Connect…, it opens and stays open while
/// GitHub waits for the code, including after the row behind it changes to Show Code….
final class GitHubConnectSheetUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["KIP_DEMO"] = "1"
        app.launchEnvironment["KIP_DEMO_SCREEN"] = "connections"
        app.launch()
        return app
    }

    private func assertSheetStaysOpen(_ app: XCUIApplication) {
        let title = app.staticTexts["Connect GitHub"]
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the Connect GitHub sheet opens")
        // Well past the sheet's first check with your Mac (every 3 seconds).
        for _ in 0..<6 {
            sleep(1)
            XCTAssertTrue(title.exists, "the Connect GitHub sheet stays open")
        }
        XCTAssertTrue(app.buttons["Copy Code"].exists)
        XCTAssertTrue(app.buttons["Open GitHub"].exists)
    }

    func testConnectGitHubSheetStaysOpenFromModelsAndConnections() {
        let app = launch()
        let connect = app.buttons["Connect…"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        connect.tap()
        assertSheetStaysOpen(app)
    }

    func testConnectGitHubSheetStaysOpenWhenOpenedAgainAfterCancel() {
        let app = launch()
        let connect = app.buttons["Connect…"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 10))
        connect.tap()
        assertSheetStaysOpen(app)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertFalse(app.staticTexts["Connect GitHub"].waitForExistence(timeout: 2))
        let again = app.buttons["Connect…"].firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 5))
        again.tap()
        assertSheetStaysOpen(app)
    }
}

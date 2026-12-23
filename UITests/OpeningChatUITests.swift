import XCTest

/// Opening a chat always shows its newest messages, never blank space (kip#173). The long one has
/// pages, stories and one-line answers, and its history and pictures arrive a moment late.
final class OpeningChatUITests: XCTestCase {
    private let lastLine = "That's everything for the kitchen. The last box is the one marked tea."

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(requests: Int) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["KIP_DEMO"] = "1"
        app.launchEnvironment["KIP_DEMO_SCREEN"] = "list"
        app.launchEnvironment["KIP_DEMO_LONG_CHAT"] = "\(requests)"
        app.launch()
        return app
    }

    private func open(_ title: String, in app: XCUIApplication) {
        // A long title is cut short in the list, and its label with it.
        let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", String(title.prefix(24)))).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "\(title) is in the list")
        row.tap()
    }

    private func goBack(in app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    private func assertOnScreen(_ words: String, in app: XCUIApplication, _ note: String) {
        let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 5), "\(note): the message is there")
        // Once it has settled, and with the late pictures in.
        usleep(1_200_000)
        XCTAssertTrue(app.windows.firstMatch.frame.intersects(text.frame) && text.isHittable, "\(note): it's on screen")
    }

    func testALongChatOpensAtItsNewestMessage() {
        let app = launch(requests: 40)
        for time in 1...8 {
            open("Sort out the kitchen", in: app)
            assertOnScreen(lastLine, in: app, "long chat, time \(time)")
            goBack(in: app)
            open("Find a time for the dentist next week", in: app)
            assertOnScreen("free Tuesday after 2", in: app, "short chat, time \(time)")
            goBack(in: app)
        }
    }

    func testAVeryLongChatOpensAtItsNewestMessage() {
        let app = launch(requests: 400)
        open("Sort out the kitchen", in: app)
        assertOnScreen(lastLine, in: app, "very long chat")
    }
}

import XCTest

/// Optimistic send on a slow connection: after Send, the message shows in the chat at once and
/// the message field is empty and stays empty until the delayed response arrives.
final class OptimisticSendUITests: XCTestCase {
    private let message = "In two minutes, remind me to wash my dishes"

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["KIP_DEMO"] = "1"
        app.launchEnvironment["KIP_DEMO_SCREEN"] = screen
        // A slow connection: sending takes 6 seconds.
        app.launchEnvironment["KIP_DEMO_SEND_DELAY"] = "6"
        app.launch()
        return app
    }

    private func composerField(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(
            NSPredicate(
                format: "elementType == %lu OR elementType == %lu",
                XCUIElement.ElementType.textView.rawValue,
                XCUIElement.ElementType.textField.rawValue
            )
        ).firstMatch
    }

    private func fieldText(_ field: XCUIElement) -> String {
        let value = (field.value as? String) ?? ""
        return value == "Message" ? "" : value
    }

    private func assertFieldStaysEmpty(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<8 {
            usleep(400_000)
            let field = composerField(app)
            XCTAssertTrue(field.exists, "the message field is there", file: file, line: line)
            XCTAssertEqual(fieldText(field), "", "the sent text must not stay in or come back to the field", file: file, line: line)
        }
    }

    private func bubbles(_ app: XCUIApplication, _ text: String) -> XCUIElementQuery {
        app.staticTexts.matching(NSPredicate(format: "label == %@", text))
    }

    func testSendClearsFieldAndShowsMessageWhileSendIsSlow() {
        let app = launch(screen: "conversation")
        let field = composerField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(message)
        app.buttons["Send"].firstMatch.tap()

        XCTAssertTrue(bubbles(app, message).firstMatch.waitForExistence(timeout: 2), "the message shows in the chat right away")
        XCTAssertEqual(fieldText(composerField(app)), "", "the field clears right away")
        assertFieldStaysEmpty(app)
        XCTAssertEqual(bubbles(app, message).count, 1, "the message shows once")
    }

    func testFollowUpWhileBusyClearsFieldAndShowsQueuedMessage() {
        let app = launch(screen: "conversation")
        let field = composerField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("first message")
        app.buttons["Send"].firstMatch.tap()
        sleep(7)

        composerField(app).tap()
        composerField(app).typeText(message)
        app.buttons["Send"].firstMatch.tap()
        XCTAssertTrue(bubbles(app, message).firstMatch.waitForExistence(timeout: 2), "the follow-up shows in the chat right away")
        assertFieldStaysEmpty(app)
        XCTAssertEqual(bubbles(app, message).count, 1, "the follow-up shows once")
    }

    func testSendingTheSameTextAgainRightAfterSendWorks() {
        let app = launch(screen: "conversation")
        let field = composerField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(message)
        app.buttons["Send"].firstMatch.tap()
        XCTAssertEqual(fieldText(composerField(app)), "")

        // Within 2 seconds, write the same message again (as pasting it would).
        UIPasteboard.general.string = message
        let again = composerField(app)
        again.tap()
        again.press(forDuration: 1.0)
        let paste = app.menuItems["Paste"]
        if paste.waitForExistence(timeout: 2) {
            paste.tap()
        } else {
            again.typeText(message)
        }
        XCTAssertEqual(fieldText(composerField(app)), message, "the same text entered again is kept")
        let send = app.buttons["Send"].firstMatch
        XCTAssertTrue(send.isEnabled, "Send works for the re-entered text")
        send.tap()
        XCTAssertEqual(fieldText(composerField(app)), "", "sending it again clears the field")
    }

    func testKeyboardStaysUpAfterSend() {
        let app = launch(screen: "conversation")
        let field = composerField(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(message)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 3))
        app.buttons["Send"].firstMatch.tap()
        usleep(800_000)
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard stays up after Send, as in Messages")
        composerField(app).typeText("next")
        XCTAssertEqual(fieldText(composerField(app)), "next", "you can keep typing right after Send")
    }

    func testSteerScreenShowsStopBesideSendSteeredCaptionAndUpNextControls() {
        let app = launch(screen: "steer")
        XCTAssertTrue(app.buttons["Stop"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Send"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Send"].firstMatch.isEnabled)
        XCTAssertTrue(app.staticTexts["Added to current task"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Up next"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Send now"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.exists)
    }
}

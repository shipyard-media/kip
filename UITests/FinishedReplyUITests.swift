import XCTest

/// A reply that finishes while its chat is open gets its buttons right there, and they work
/// (kip#234): after a quick answer, and after a longer job, where the boat nods first.
final class FinishedReplyUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func watch(_ work: String, until answer: String) {
        let app = XCUIApplication()
        app.launchEnvironment["KIP_DEMO"] = "1"
        app.launchEnvironment["KIP_DEMO_SCREEN"] = "list"
        app.launchEnvironment["KIP_DEMO_WORK"] = work
        app.launch()
        let row = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Green title for my page")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()

        let words = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", answer)).firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 40), "the answer comes in while you watch")
        // The nod and the fade take under 2 seconds.
        let copy = app.buttons.matching(NSPredicate(format: "label == 'Copy'"))
        let deadline = Date().addingTimeInterval(5)
        var below: XCUIElement?
        while below == nil, Date() < deadline {
            below = copy.allElementsBoundByIndex.first { $0.frame.minY >= words.frame.maxY && $0.isHittable }
            if below == nil { usleep(200_000) }
        }
        XCTAssertNotNil(below, "Copy is under the new answer without leaving the chat")
        below?.tap()
        XCTAssertTrue(app.buttons["Copied"].waitForExistence(timeout: 2), "and it works")
    }

    func testAQuickAnswerGetsItsButtons() {
        watch("quick", until: "The title is deep green.")
    }

    func testALongerJobGetsItsButtonsAfterTheNod() {
        watch("1", until: "The title is a deeper green now.")
    }
}

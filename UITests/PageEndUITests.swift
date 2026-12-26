import XCTest

/// Every line of a page Kip made can be reached, with the message field under it (kip#189).
final class PageEndUITests: XCTestCase {
    private let lastLine = "The last line of the page."

    override func setUp() {
        continueAfterFailure = false
    }

    private func openPage(_ kind: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["KIP_DEMO"] = "1"
        app.launchEnvironment["KIP_DEMO_SCREEN"] = "page"
        app.launchEnvironment["KIP_DEMO_PAGE"] = kind
        app.launch()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Web Page: Prices")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "the page's card is in the chat")
        card.tap()
        XCTAssertTrue(app.webViews.firstMatch.waitForExistence(timeout: 10), "the page is open")
        return app
    }

    /// The message field under the page. The chat behind the page has one too, so the lowest
    /// one you can tap counts.
    private func messageField(in app: XCUIApplication) -> XCUIElement? {
        let fields = app.textViews.allElementsBoundByIndex + app.textFields.allElementsBoundByIndex
        return fields.filter(\.isHittable).max { $0.frame.minY < $1.frame.minY }
    }

    private func assertEndIsReachable(_ app: XCUIApplication, _ note: String) throws {
        let page = app.webViews.firstMatch
        for _ in 1...12 { page.swipeUp(velocity: .fast) }
        usleep(1_000_000)
        let last = page.staticTexts[lastLine].firstMatch
        XCTAssertTrue(last.waitForExistence(timeout: 5), "\(note): the last line is there")
        let field = try XCTUnwrap(messageField(in: app), "\(note): the message field is there")
        XCTAssertLessThanOrEqual(page.frame.maxY, field.frame.minY, "\(note): the page ends above the field")
        XCTAssertLessThanOrEqual(last.frame.maxY, field.frame.minY, "\(note): the last line is above the field")
        XCTAssertGreaterThan(last.frame.minY, page.frame.minY, "\(note): the last line is on screen")
    }

    func testTheEndOfALongPage() throws {
        try assertEndIsReachable(openPage("long"), "long page")
    }

    func testAPageWithABarOfItsOwn() throws {
        try assertEndIsReachable(openPage("bar"), "page with a bar")
    }

    func testAPageThatScrollsInsideItself() throws {
        try assertEndIsReachable(openPage("inside"), "page that scrolls inside itself")
    }

    func testTheEndWhileYouType() throws {
        let app = openPage("long")
        try XCTUnwrap(messageField(in: app)).tap()
        try assertEndIsReachable(app, "with the keyboard up")
    }
}

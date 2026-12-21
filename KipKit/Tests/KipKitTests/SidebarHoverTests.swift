import XCTest
@testable import KipKit

final class SidebarHoverTests: XCTestCase {
    func testFillOnlyUnderThePointerAndNotOnTheSelection() {
        XCTAssertTrue(SidebarHover.showsFill(hovered: true, selected: false))
        XCTAssertFalse(SidebarHover.showsFill(hovered: true, selected: true))
        XCTAssertFalse(SidebarHover.showsFill(hovered: false, selected: false))
        XCTAssertFalse(SidebarHover.showsFill(hovered: false, selected: true))
    }

    func testDemoRow() {
        XCTAssertEqual(SidebarHover.demoRow(environment: ["KIP_DEMO": "1", "KIP_DEMO_HOVER_ROW": "0"]), 0)
        XCTAssertEqual(SidebarHover.demoRow(environment: ["KIP_DEMO": "1", "KIP_DEMO_HOVER_ROW": " 2 "]), 2)
    }

    func testDemoRowOnlyInDemoModeAndOnlyAnIndex() {
        XCTAssertNil(SidebarHover.demoRow(environment: ["KIP_DEMO_HOVER_ROW": "1"]))
        XCTAssertNil(SidebarHover.demoRow(environment: ["KIP_DEMO": "0", "KIP_DEMO_HOVER_ROW": "1"]))
        XCTAssertNil(SidebarHover.demoRow(environment: ["KIP_DEMO": "1"]))
        for raw in ["", "-1", "one", "1.5"] {
            XCTAssertNil(SidebarHover.demoRow(environment: ["KIP_DEMO": "1", "KIP_DEMO_HOVER_ROW": raw]), raw)
        }
    }
}

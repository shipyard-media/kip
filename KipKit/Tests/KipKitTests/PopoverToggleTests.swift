import XCTest
@testable import KipKit

final class PopoverToggleTests: XCTestCase {
    /// Plays clicks against a toggle the way the Mac delivers them: when the popover is open,
    /// a mouse-down anywhere outside it (the control included) first closes the popover, then
    /// reaches the control's mouse-down report, but never its action. Otherwise the click's
    /// mouse-down is reported and its mouse-up runs the action.
    private struct MacScreen {
        var toggle = PopoverToggle()
        var isPresented = false

        mutating func click(onControl: Bool = true, at time: TimeInterval, held: TimeInterval = 0.08) {
            let wasOpen = isPresented
            if wasOpen {
                isPresented = false
                toggle.popoverClosedItself(at: time)
            }
            guard onControl else { return }
            apply(toggle.pressBegan(at: time, isPresented: isPresented))
            if !wasOpen { apply(toggle.activated(pointerReleaseAt: time + held, isPresented: isPresented)) }
        }

        mutating func apply(_ change: Bool?) { if let change { isPresented = change } }
    }

    // MARK: Pressing the control

    func testPressOpensRightAwayAndItsReleaseDoesNothing() {
        var toggle = PopoverToggle()
        XCTAssertEqual(toggle.pressBegan(at: 10, isPresented: false), true)
        XCTAssertNil(toggle.activated(pointerReleaseAt: 10.1, isPresented: true))
    }

    func testPressWhileOpenCloses() {
        // If the control hears the mouse-down before the popover closes itself.
        var toggle = PopoverToggle()
        XCTAssertEqual(toggle.pressBegan(at: 10, isPresented: true), false)
        XCTAssertNil(toggle.activated(pointerReleaseAt: 10.1, isPresented: false))
    }

    func testPressThatClosedThePopoverLeavesItClosed() {
        // The popover closes on the mouse-down that then reaches the control: one click to close.
        var toggle = PopoverToggle()
        toggle.popoverClosedItself(at: 10)
        XCTAssertNil(toggle.pressBegan(at: 10, isPresented: false))
        // The next click opens it again.
        XCTAssertEqual(toggle.pressBegan(at: 10.5, isPresented: false), true)
    }

    func testOutsideClickElsewhereThenOnTheControlOpens() {
        var toggle = PopoverToggle()
        toggle.popoverClosedItself(at: 10)
        XCTAssertEqual(toggle.pressBegan(at: 10.3, isPresented: false), true)
        XCTAssertNil(toggle.activated(pointerReleaseAt: 10.38, isPresented: true))
    }

    func testSameClickBoundary() {
        var near = PopoverToggle()
        near.popoverClosedItself(at: 10)
        XCTAssertNil(near.pressBegan(at: 10 + PopoverToggle.sameClick * 0.9, isPresented: false))

        var apart = PopoverToggle()
        apart.popoverClosedItself(at: 10)
        XCTAssertEqual(apart.pressBegan(at: 10 + PopoverToggle.sameClick * 1.5, isPresented: false), true)
    }

    func testCloseLaterThanThePressStillCountsAsTheSameClick() {
        // A close stamped a hair after the press (the fallback clock, read a moment later) is
        // still that press's own.
        var toggle = PopoverToggle()
        toggle.popoverClosedItself(at: 10.002)
        XCTAssertNil(toggle.pressBegan(at: 10, isPresented: false))
    }

    func testOldCloseIsForgottenOnceUsed() {
        var toggle = PopoverToggle()
        toggle.popoverClosedItself(at: 10)
        XCTAssertNil(toggle.pressBegan(at: 10, isPresented: false))
        XCTAssertNil(toggle.activated(pointerReleaseAt: 10.1, isPresented: false))
        // Nothing left over to swallow a keyboard press or a later click.
        XCTAssertEqual(toggle.activated(pointerReleaseAt: nil, isPresented: false), true)
        XCTAssertEqual(toggle.pressBegan(at: 10.2, isPresented: true), false)
    }

    // MARK: Rapid clicking, as the Mac delivers it

    func testEveryClickTogglesWhenClickingFast() {
        for gap in [0.04, 0.1, 0.18, 0.3, 0.6] {
            var screen = MacScreen()
            var expected = false
            for i in 0..<9 {
                screen.click(at: 100 + Double(i) * gap, held: min(0.03, gap / 2))
                expected.toggle()
                XCTAssertEqual(screen.isPresented, expected, "click \(i + 1), \(gap)s apart")
            }
        }
    }

    func testClickElsewhereClosesAndTheNextClickOnTheControlOpens() {
        var screen = MacScreen()
        screen.click(at: 1)
        XCTAssertTrue(screen.isPresented)
        screen.click(onControl: false, at: 2)
        XCTAssertFalse(screen.isPresented)
        // However soon after: it's a new mouse-down.
        screen.click(at: 2.05)
        XCTAssertTrue(screen.isPresented)
        screen.click(at: 3)
        XCTAssertFalse(screen.isPresented)
    }

    func testClicksQueuedBehindABusyMainThreadKeepTheirOwnTimes() {
        // Events wait in the queue but carry the time they happened, so a close and a reopen
        // handled back to back are still two clicks.
        var screen = MacScreen()
        screen.click(at: 1)
        screen.click(at: 2, held: 0.02)
        screen.click(at: 2.05, held: 0.02)
        XCTAssertTrue(screen.isPresented)
    }

    // MARK: The action

    func testKeyboardAndVoiceOverToggle() {
        var toggle = PopoverToggle()
        XCTAssertEqual(toggle.activated(pointerReleaseAt: nil, isPresented: false), true)
        XCTAssertEqual(toggle.activated(pointerReleaseAt: nil, isPresented: true), false)
    }

    func testTouchTogglesEvenRightAfterThePopoverClosedItself() {
        // iPhone and iPad report no presses: a tap on the bar just after tapping away from the
        // popover still opens it.
        var toggle = PopoverToggle()
        toggle.popoverClosedItself(at: 10)
        XCTAssertEqual(toggle.activated(pointerReleaseAt: nil, isPresented: false), true)
    }

    func testReleaseWhosePressWentUnreportedDoesNotReopen() {
        // If the mouse-down closed the popover and never got reported, its mouse-up mustn't open
        // the popover again.
        var toggle = PopoverToggle()
        toggle.popoverClosedItself(at: 10)
        XCTAssertNil(toggle.activated(pointerReleaseAt: 10.12, isPresented: false))
        // The click after that opens it.
        XCTAssertEqual(toggle.activated(pointerReleaseAt: 10.6, isPresented: false), true)
    }

    func testUnreportedReleaseLongAfterACloseToggles() {
        var toggle = PopoverToggle()
        toggle.popoverClosedItself(at: 10)
        XCTAssertEqual(toggle.activated(pointerReleaseAt: 10 + PopoverToggle.longestClick + 0.5, isPresented: false), true)
    }

    func testOnlyOneReleaseIsSkippedPerPress() {
        // VoiceOver after a click can find that click's mouse-up still the current event: it acts.
        var toggle = PopoverToggle()
        XCTAssertEqual(toggle.pressBegan(at: 10, isPresented: false), true)
        XCTAssertNil(toggle.activated(pointerReleaseAt: 10.1, isPresented: true))
        XCTAssertEqual(toggle.activated(pointerReleaseAt: 10.1, isPresented: true), false)
    }

    func testReleaseBeforeThePressIsNotItsRelease() {
        // A mouse-up older than the latest press belongs to another click.
        var toggle = PopoverToggle()
        XCTAssertEqual(toggle.pressBegan(at: 10, isPresented: false), true)
        XCTAssertEqual(toggle.activated(pointerReleaseAt: 9.5, isPresented: true), false)
    }

    func testCancelledPressDoesNotSwallowTheKeyboard() {
        // Mouse-down on the bar, dragged off, let go elsewhere: no action. A keyboard press
        // afterwards still acts.
        var toggle = PopoverToggle()
        XCTAssertEqual(toggle.pressBegan(at: 10, isPresented: false), true)
        XCTAssertEqual(toggle.activated(pointerReleaseAt: nil, isPresented: true), false)
    }
}

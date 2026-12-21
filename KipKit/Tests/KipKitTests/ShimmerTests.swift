import XCTest
@testable import KipKit

/// #90: the light that sweeps across Kip's live work line.
final class ShimmerTests: XCTestCase {
    private let shimmer = Shimmer(sweep: 2, rest: 1, halfWidth: 0.25)

    func testASweepRunsFromZeroToOneThenRests() {
        XCTAssertEqual(shimmer.period, 3)
        XCTAssertEqual(shimmer.progress(at: 0), 0, accuracy: 1e-9)
        XCTAssertEqual(shimmer.progress(at: 1), 0.5, accuracy: 1e-9)
        XCTAssertEqual(shimmer.progress(at: 2), 1, accuracy: 1e-9)
        XCTAssertEqual(shimmer.progress(at: 2.5), 1, accuracy: 1e-9)
        XCTAssertEqual(shimmer.progress(at: 2.999), 1, accuracy: 1e-9)
    }

    func testSweepsRepeatEveryPeriod() {
        for t in stride(from: 0.0, to: 3.0, by: 0.13) {
            XCTAssertEqual(shimmer.progress(at: t + 3), shimmer.progress(at: t), accuracy: 1e-9)
            XCTAssertEqual(shimmer.progress(at: t + 3_000), shimmer.progress(at: t), accuracy: 1e-6)
        }
        // A date-based clock is a large number of seconds; it still lands in the right place.
        let big = 3.0 * 250_000_000 + 1
        XCTAssertEqual(shimmer.progress(at: big), 0.5, accuracy: 1e-4)
    }

    func testNegativeTimesStillFallInsideASweep() {
        XCTAssertEqual(shimmer.progress(at: -2), shimmer.progress(at: 1), accuracy: 1e-9)
        XCTAssertEqual(shimmer.progress(at: -0.5), 1, accuracy: 1e-9)
    }

    func testTheBandOnlyMovesForwardDuringASweep() {
        var last = -Double.infinity
        for t in stride(from: 0.0, through: 2.0, by: 0.05) {
            let center = shimmer.band(at: t).center
            XCTAssertGreaterThanOrEqual(center, last)
            last = center
        }
    }

    func testTheTextIsPlainAtBothEndsOfASweep() {
        // Starts wholly before the text and ends wholly past it, so wrapping never jumps.
        let start = shimmer.band(at: 0)
        XCTAssertLessThanOrEqual(start.end, 0 + 1e-9)
        let end = shimmer.band(at: 2)
        XCTAssertGreaterThanOrEqual(end.start, 1 - 1e-9)
        XCTAssertEqual(shimmer.band(at: 2.7), end)
    }

    func testTheBandKeepsItsWidthAndCrossesTheMiddleHalfwayThrough() {
        for t in stride(from: 0.0, to: 3.0, by: 0.17) {
            let band = shimmer.band(at: t)
            XCTAssertEqual(band.end - band.start, 0.5, accuracy: 1e-9)
        }
        XCTAssertEqual(shimmer.band(at: 1).center, 0.5, accuracy: 1e-9)
    }

    func testDegenerateTimingsDoNotTrap() {
        let still = Shimmer(sweep: 0, rest: 0, halfWidth: 0.3)
        XCTAssertEqual(still.progress(at: 5), 1)
        XCTAssertEqual(Shimmer().progress(at: .nan), 1)
        XCTAssertEqual(Shimmer(sweep: -1, rest: -1, halfWidth: -1), Shimmer(sweep: 0, rest: 0, halfWidth: 0))
    }
}

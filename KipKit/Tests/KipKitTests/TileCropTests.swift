import XCTest
@testable import KipKit

final class TileCropTests: XCTestCase {
    private let photo = CGSize(width: 1200, height: 900)

    func testNoSubjectIsATightMiddle() {
        let square = TileCrop.square(in: photo)
        XCTAssertEqual(square.width, 558, accuracy: 0.1)
        XCTAssertEqual(square.width, square.height)
        XCTAssertEqual(square.midX, 600, accuracy: 0.1)
        XCTAssertEqual(square.midY, 450, accuracy: 0.1)
    }

    func testCloseOnTheSubjectWithALittleAir() {
        let square = TileCrop.square(in: photo, around: CGRect(x: 700, y: 400, width: 400, height: 300))
        XCTAssertEqual(square.width, 440, accuracy: 0.1)
        XCTAssertEqual(square.midX, 900, accuracy: 0.1)
        XCTAssertEqual(square.midY, 550, accuracy: 0.1)
    }

    func testNeverTheWholePhotoNeverASpeckAndNeverOutside() {
        let whole = TileCrop.square(in: photo, around: CGRect(origin: .zero, size: photo))
        XCTAssertEqual(whole.width, 558, accuracy: 0.1)
        let speck = TileCrop.square(in: photo, around: CGRect(x: 1190, y: 890, width: 8, height: 8))
        XCTAssertEqual(speck.width, 270, accuracy: 0.1)
        XCTAssertEqual(speck.maxX, 1200, accuracy: 0.1)
        XCTAssertEqual(speck.maxY, 900, accuracy: 0.1)
        let outside = TileCrop.square(in: photo, around: CGRect(x: 5000, y: 0, width: 10, height: 10))
        XCTAssertEqual(outside, TileCrop.square(in: photo))
        XCTAssertEqual(TileCrop.square(in: .zero), .zero)
    }

    func testAPageShowsItsTopLeft() {
        XCTAssertEqual(TileCrop.corner(of: photo).origin, .zero)
        XCTAssertEqual(TileCrop.corner(of: photo).width, 558, accuracy: 0.1)
    }

    func testOnlyPicturesMakeATile() {
        XCTAssertNil(TileCrop.picture(from: Data("not a picture".utf8), isPage: false))
    }
}

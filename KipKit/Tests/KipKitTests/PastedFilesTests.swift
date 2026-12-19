import XCTest
@testable import KipKit

final class PastedFilesTests: XCTestCase {
    private let photo = URL(fileURLWithPath: "/Users/todd/Desktop/Beach Day.png")
    private let receipt = URL(fileURLWithPath: "/Users/todd/Documents/receipt.pdf")

    func testAPastedPathComesBackOut() {
        XCTAssertEqual(PastedFiles.textWithout([photo], old: "", new: "/Users/todd/Desktop/Beach Day.png"), "")
        XCTAssertEqual(PastedFiles.textWithout([photo], old: "Look at ", new: "Look at /Users/todd/Desktop/Beach Day.png"),
                       "Look at ")
        XCTAssertEqual(PastedFiles.textWithout([photo], old: "Look  please", new: "Look /Users/todd/Desktop/Beach Day.png please"),
                       "Look  please")
    }

    func testSeveralFilesAndOtherWaysOfWritingThem() {
        let both = "/Users/todd/Desktop/Beach Day.png\n/Users/todd/Documents/receipt.pdf"
        XCTAssertEqual(PastedFiles.textWithout([photo, receipt], old: "Hi", new: "Hi" + both), "Hi")
        XCTAssertEqual(PastedFiles.textWithout([photo], old: "", new: photo.absoluteString), "")
        XCTAssertEqual(PastedFiles.textWithout([photo, receipt], old: "", new: "Beach Day.png\rreceipt.pdf"), "")
    }

    func testTypingAndPastingWordsAreLeftAlone() {
        XCTAssertNil(PastedFiles.textWithout([photo], old: "Look", new: "Look "))
        XCTAssertNil(PastedFiles.textWithout([photo], old: "", new: "Here's the beach"))
        XCTAssertNil(PastedFiles.textWithout([], old: "", new: "/Users/todd/Desktop/Beach Day.png"))
        XCTAssertNil(PastedFiles.textWithout([photo], old: "/Users/todd/Desktop/Beach Day.png", new: ""))
    }
}

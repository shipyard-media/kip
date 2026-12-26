import XCTest
@testable import KipKit

/// Tables that fit the chat (kip#228).
final class TableShapeTests: XCTestCase {
    private func shape(_ header: [String], _ rows: [[String]]) -> TableShape {
        TableShape(header: header, rows: rows, alignments: [])
    }

    func testNumbersLineUpOnTheRight() {
        let cookies = shape(["Cookie", "Total", "Each person", "Note"], [["Sugar", "79", "9", "soft"], ["Oat", "1,207", "-", ""], ["Total", "**1,286**", "24"]])
        XCTAssertEqual(cookies.alignments, [.leading, .trailing, .trailing, .leading])
        XCTAssertEqual(cookies.rows[2], ["Total", "**1,286**", "24", ""], "a short row gets empty cells")
        for number in ["$1,240.50", "~15%", "3 h", "+2", "-$5", "12 \u{20AC}", "$20-$30", "US$12", "1.5x"] {
            XCTAssertTrue(TableShape.isNumbers([number]), number)
        }
        for words in ["2024-12-24", "10:30", "B12", "4 people here", "", "-"] {
            XCTAssertFalse(TableShape.isNumbers([words]), words)
        }
        XCTAssertEqual(shape(["Year", "What"], [["2024", "Moved"]]).alignments[0], .leading, "the first column names the rows")
    }

    func testATotalIsTheLastRowThatSaysSo() {
        XCTAssertTrue(shape(["a", "b"], [["x", "1"], ["**Total**", "1"]]).hasTotal)
        XCTAssertFalse(shape(["a", "b"], [["x", "1"], ["y", "1"]]).hasTotal)
        XCTAssertFalse(shape(["a", "b"], [["Total", "1"]]).hasTotal)
    }

    /// An iPhone's card, less the space at its sides.
    private let phone: CGFloat = 341

    func testFourOrdinaryColumnsFitAPhone() throws {
        let widths = try XCTUnwrap(TableShape.fit(least: [54, 35, 46, 35], most: [150, 35, 46, 35], in: phone))
        XCTAssertEqual(widths.reduce(0, +) + 3 * TableShape.gap, phone, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(widths[0], 140)
        XCTAssertEqual(widths[1], widths[3], accuracy: 0.5)
    }

    func testLongCellsWrapButWordsDoNotBreak() throws {
        let least: [CGFloat] = [60, 70, 90], most: [CGFloat] = [90, 400, 95]
        let widths = try XCTUnwrap(TableShape.fit(least: least, most: most, in: phone))
        XCTAssertEqual(widths.reduce(0, +) + 2 * TableShape.gap, phone, accuracy: 0.5)
        for (width, word) in zip(widths, least) { XCTAssertGreaterThanOrEqual(width, word - 0.5) }
        XCTAssertGreaterThan(widths[1], widths[0])
        XCTAssertNil(TableShape.fit(least: [90, 80, 80, 80, 80], most: [150, 120, 120, 120, 120], in: phone))
    }

    func testATableThatScrollsIsCutInTheMiddleOfAColumn() {
        for (least, most) in [([60, 50, 50, 50, 50, 50, 50], [80, 60, 60, 60, 60, 60, 60]), ([50, 60, 60, 60, 60, 60], [70, 75, 75, 75, 75, 75])] as [([CGFloat], [CGFloat])] {
            let widths = TableShape.scrolling(least: least, most: most, in: phone)
            var x = widths[0]
            var cut: CGFloat?
            for width in widths.dropFirst() {
                x += TableShape.gap
                if x < phone, x + width > phone { cut = (phone - x) / width }
                x += width
            }
            XCTAssertEqual(cut ?? 0, 0.5, accuracy: 0.02)
        }
    }
}

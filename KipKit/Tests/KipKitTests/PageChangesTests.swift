import XCTest
@testable import KipKit

/// A page that changes beside the conversation (kip#163).
final class PageChangesTests: XCTestCase {
    func testOnlyAFileThatDiffersIsAChange() {
        var served = ServedFiles()
        let long = Data(repeating: 7, count: 5000)
        served.add("a/index.html", long)
        served.add("a/style.css", Data("h1 {}".utf8))
        XCTAssertEqual(served.paths, ["a/index.html", "a/style.css"])
        XCTAssertFalse(served.isChanged("a/index.html", long))
        XCTAssertTrue(served.isChanged("a/index.html", long + Data([1])))
        var end = long
        end[4999] = 8
        XCTAssertTrue(served.isChanged("a/index.html", end), "a change far into the file counts")
        XCTAssertTrue(served.isChanged("a/style.css", nil), "it's gone")
        XCTAssertFalse(served.isChanged("a/other.js", nil), "the page never used it")
        served.forget()
        XCTAssertTrue(served.paths.isEmpty)
    }

    func testAPageWithManyFilesIsCheckedByTheFirst() {
        var served = ServedFiles()
        for i in 0..<100 { served.add("\(i)", Data([1])) }
        XCTAssertEqual(served.paths.count, ServedFiles.most)
        served.add("0", Data([2]))
        XCTAssertFalse(served.isChanged("0", Data([2])), "one it has is still kept up to date")
    }

    func testVoiceOverHearsWhatChanged() {
        XCTAssertEqual(PageChanges.spoken(nil), "Page updated")
        XCTAssertEqual(PageChanges.spoken(["count": 1, "words": ""]), "Page updated")
        XCTAssertEqual(PageChanges.spoken(["count": 1, "words": "Prices"]), "Page updated. Changed: Prices")
    }

    func testTheScriptsGetWhatTheyNeed() {
        let arguments = PageChanges.arguments(seen: ["prints": ["1:2"], "x": 0.0, "y": 120.0], still: true, color: "#FF9500")
        XCTAssertEqual(arguments["prints"] as? [String], ["1:2"])
        XCTAssertEqual(arguments["y"] as? Double, 120)
        XCTAssertEqual(Set(arguments.keys), ["prints", "x", "y", "still", "color", "time", "most"])
        for name in arguments.keys { XCTAssertTrue(PageChanges.after.contains(name), name) }
    }

    func testTheNewestCardOfAPage() {
        let first = AgentPreview(id: "1", path: "a/index.html", conv: "c", title: "A", kind: .page)
        let other = AgentPreview(id: "2", path: "b/index.html", conv: "c", title: "B", kind: .page)
        let second = AgentPreview(id: "3", path: "a/index.html", conv: "c", title: "A", kind: .page)
        XCTAssertEqual(PageCards.newest(of: first, in: [first, second, other]).id, "3")
        XCTAssertEqual(PageCards.newest(of: first, in: [other]).id, "1")
    }
}

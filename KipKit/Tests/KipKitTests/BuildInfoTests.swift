import XCTest
@testable import KipKit

final class BuildInfoTests: XCTestCase {
    func testReadsWhatTheBuildScriptWrites() {
        let info = BuildInfo(infoDictionary: [
            "CFBundleShortVersionString": "0.1.0",
            "CFBundleVersion": "142",
            BuildInfo.Key.date: "2026-12-18T04:12:30Z",
            BuildInfo.Key.commit: "1a2b3c4",
            BuildInfo.Key.hasLocalChanges: true,
        ])
        XCTAssertEqual(info.version, "0.1.0")
        XCTAssertEqual(info.build, "142")
        XCTAssertEqual(info.versionAndBuild, "0.1.0 (142)")
        XCTAssertEqual(info.date, Date(timeIntervalSince1970: 1_797_567_150))
        XCTAssertEqual(info.commit, "1a2b3c4")
        XCTAssertTrue(info.hasLocalChanges)
    }

    func testABuildThatWasntStampedStillShowsItsVersion() {
        let info = BuildInfo(infoDictionary: ["CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "1"])
        XCTAssertEqual(info, BuildInfo(version: "0.1.0", build: "1"))
        XCTAssertNil(info.date)
        XCTAssertNil(info.commit)
        XCTAssertFalse(info.hasLocalChanges)
    }

    func testOddValuesAreLeftOut() {
        let info = BuildInfo(infoDictionary: [
            BuildInfo.Key.date: "yesterday",
            BuildInfo.Key.commit: "  ",
            BuildInfo.Key.hasLocalChanges: "NO",
        ])
        XCTAssertEqual(info.versionAndBuild, "0 (0)")
        XCTAssertNil(info.date)
        XCTAssertNil(info.commit)
        XCTAssertFalse(info.hasLocalChanges)
    }
}

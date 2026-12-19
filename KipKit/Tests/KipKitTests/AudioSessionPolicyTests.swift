import XCTest
@testable import KipKit

final class AudioSessionPolicyTests: XCTestCase {
    func testSilentPlaybackMixesWithOtherApps() {
        XCTAssertEqual(AudioSessionPolicy.silentPlayback.category, .ambient)
        XCTAssertEqual(AudioSessionPolicy.silentPlayback.category.rawValue, "AVAudioSessionCategoryAmbient")
        XCTAssertTrue(AudioSessionPolicy.silentPlayback.options.contains(.mixWithOthers))
        XCTAssertFalse(AudioSessionPolicy.silentPlayback.options.contains(.duckOthers))
    }

    func testOptionBitsMatchAVAudioSession() {
        // AVAudioSession.CategoryOptions.mixWithOthers == 0x1, .duckOthers == 0x2.
        XCTAssertEqual(AudioSessionPolicy.Options.mixWithOthers.rawValue, 1)
        XCTAssertEqual(AudioSessionPolicy.Options.duckOthers.rawValue, 2)
        XCTAssertEqual(AudioSessionPolicy.Category.record.rawValue, "AVAudioSessionCategoryRecord")
    }

    func testDictationStillRecordsAndDucks() {
        XCTAssertEqual(AudioSessionPolicy.dictation.category, .record)
        XCTAssertEqual(AudioSessionPolicy.dictation.options, [.duckOthers])
    }

    func testBoatLeavesDictationAlone() {
        XCTAssertFalse(AudioSessionPolicy.mayMixWithOthers(currentCategory: "AVAudioSessionCategoryRecord"))
        XCTAssertFalse(AudioSessionPolicy.mayMixWithOthers(currentCategory: "AVAudioSessionCategoryPlayAndRecord"))
        // The defaults, and what's left after dictation.
        XCTAssertTrue(AudioSessionPolicy.mayMixWithOthers(currentCategory: "AVAudioSessionCategorySoloAmbient"))
        XCTAssertTrue(AudioSessionPolicy.mayMixWithOthers(currentCategory: "AVAudioSessionCategoryAmbient"))
        XCTAssertTrue(AudioSessionPolicy.mayMixWithOthers(currentCategory: "AVAudioSessionCategoryPlayback"))
    }
}

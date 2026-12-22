import XCTest
@testable import KipKit

final class ProfileTests: XCTestCase {
    func testDecoding() throws {
        let json = #"{"user":{"id":"owner","display_name":"Sam","avatar":{}},"device":{"name":"Phone"},"switchable":true,"future":42}"#
        let profile = try JSONDecoder().decode(UserProfile.self, from: Data(json.utf8))
        XCTAssertEqual(profile, UserProfile(userID: "owner", displayName: "Sam", deviceName: "Phone", switchable: true))
        let missing = try JSONDecoder().decode(UserProfile.self, from: Data(#"{"extra":true}"#.utf8))
        XCTAssertEqual(missing, UserProfile())
    }

    func testName() {
        XCTAssertEqual(ProfileSummary.name(profile: UserProfile(displayName: "Sam"), localFullName: "Todd"), "Sam")
        XCTAssertEqual(ProfileSummary.name(profile: UserProfile(displayName: " "), localFullName: " Todd "), "Todd")
        XCTAssertEqual(ProfileSummary.name(profile: nil, localFullName: nil), "You")
    }

    func testInitials() {
        for (name, initials) in [("Todd Smith", "TS"), ("Todd", "T"), ("😀 Fun", "😀F"), ("émile zola", "ÉZ")] {
            XCTAssertEqual(ProfileSummary.initials(name), initials)
        }
        XCTAssertNil(ProfileSummary.initials("  "))
        XCTAssertNil(ProfileSummary.initials("😀 +"))
    }

    func testTint() {
        // Published FNV-1a 64-bit vector for "hello".
        XCTAssertEqual(ProfileSummary.tintIndex(for: "hello", count: 101), Int(0xa430d84680aabd0b as UInt64 % 101))
        for seed in ["", "owner", "🦊"] {
            XCTAssertTrue((0..<6).contains(ProfileSummary.tintIndex(for: seed, count: 6)))
        }
    }

    func testStatus() {
        let cases: [(ChatStore.Connection, Bool, ProfileStatus, String)] = [
            (.connected, true, .thisMac, "On this Mac"), (.connected, false, .connected, "Connected to your Mac"),
            (.connecting, true, .connecting, "Reconnecting…"), (.offline("Try later"), false, .offline("Try later"), "Try later"),
            (.notSetUp, false, .notSetUp, "Not paired yet")
        ]
        for (connection, isMac, status, words) in cases {
            XCTAssertEqual(ProfileStatus(connection: connection, isMac: isMac), status)
            XCTAssertEqual(ProfileSummary.statusWords(status), words)
        }
    }

    func testProfileDemoScreen() {
        XCTAssertEqual(DemoScreen(environment: ["KIP_DEMO":"1", "KIP_DEMO_SCREEN":"profile"]), .profile)
        XCTAssertEqual(DemoScreen(environment: ["KIP_DEMO":"1", "KIP_DEMO_SCREEN":"steer"]), .steer)
        XCTAssertNil(DemoScreen(environment: ["KIP_DEMO_SCREEN":"profile"]))
    }
}

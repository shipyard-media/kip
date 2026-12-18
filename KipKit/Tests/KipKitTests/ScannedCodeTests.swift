import XCTest
@testable import KipKit

/// What Scan Code makes of the codes its camera reads.
final class ScannedCodeTests: XCTestCase {
    func testTheMacsPairingCodeIsReadForSettingsToConfirm() {
        let link = "kip://pair?url=https%3A%2F%2Fkip-studio.tail1234.ts.net&code=0123456789abcdef"
        let code = ScannedCode(link)
        XCTAssertEqual(code, .pairing(.invite(PairingInvite(url: URL(string: "https://kip-studio.tail1234.ts.net")!, code: "0123456789abcdef"))))
        XCTAssertEqual(code.link?.displayHost, "https://kip-studio.tail1234.ts.net")
        // The same link the Camera app would open: one pairing path for both.
        XCTAssertEqual(code.link, PairingLink(link))
    }

    func testWhatTheMacsQRCodeHoldsRoundTrips() {
        let invite = PairingInvite(url: URL(string: "http://100.64.0.7:7878")!, code: "abcd1234")
        XCTAssertEqual(ScannedCode(invite.link), .pairing(.invite(invite)))
    }

    func testSpacesAroundTheCodeDontMatter() {
        let code = ScannedCode("  kip://pair?url=http%3A%2F%2F100.64.0.7%3A7878&code=abcd1234\n")
        XCTAssertEqual(code.link?.displayHost, "100.64.0.7:7878")
    }

    func testOlderTokenLinksStillScan() {
        let code = ScannedCode("kip://pair?url=http%3A%2F%2F100.64.0.7%3A7878&token=abc123")
        XCTAssertEqual(code, .pairing(.address(AgentAddress(url: URL(string: "http://100.64.0.7:7878")!, token: "abc123"))))
    }

    func testOtherCodesArePassedOver() {
        for payload in [
            "",
            "https://example.com/menu",
            "WIFI:T:WPA;S:Home;P:secret;;",
            "https://example.com/pair?url=http%3A%2F%2F100.64.0.7&code=abcd1234",
            "kip://settings",
            "kip://pair?url=http%3A%2F%2F100.64.0.7%3A7878",
            "kip://pair?url=ftp%3A%2F%2F100.64.0.7&code=abcd1234",
            "kip://pair?url=http%3A%2F%2F100.64.0.7&code=ab%2F..%2Fcd",
            "kip://pair?url=file%3A%2F%2F%2Fetc&code=abcd1234",
        ] {
            XCTAssertEqual(ScannedCode(payload), .notForKip, payload)
            XCTAssertNil(ScannedCode(payload).link, payload)
        }
    }

    func testAVeryLongCodeIsPassedOver() {
        let padding = String(repeating: "a", count: ScannedCode.longest)
        XCTAssertEqual(ScannedCode("kip://pair?url=http%3A%2F%2F100.64.0.7&code=abcd1234&x=\(padding)"), .notForKip)
    }

    func testALinkToTheMacItselfCantPairAPhone() {
        for host in ["127.0.0.1%3A7878", "localhost%3A7878"] {
            let code = ScannedCode("kip://pair?url=http%3A%2F%2F\(host)&code=abcd1234")
            XCTAssertEqual(code, .onlyOnThatMac, host)
            XCTAssertNil(code.link, host)
        }
        XCTAssertEqual(ScannedCode("kip://pair?url=http%3A%2F%2F127.0.0.1%3A7878&token=abc123"), .onlyOnThatMac)
    }

    func testALinkKnowsItsMacsAddress() {
        let invite = PairingInvite(url: URL(string: "http://100.64.0.7:7878")!, code: "abcd1234")
        XCTAssertEqual(PairingLink.invite(invite).url, invite.url)
        let address = AgentAddress(url: URL(string: "https://studio.tail1234.ts.net")!, token: "t")
        XCTAssertEqual(PairingLink.address(address).url, address.url)
    }
}

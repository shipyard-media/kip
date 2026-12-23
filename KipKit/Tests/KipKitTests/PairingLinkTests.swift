import XCTest
@testable import KipKit

final class PairingLinkTests: XCTestCase {
    func testReadsAOneTimeCodeFromTheMacsQRCode() {
        let link = "kip://pair?url=http%3A%2F%2F100.64.0.7%3A7878&code=0123456789abcdef0123456789abcdef"
        let invite = PairingInvite(link: link)
        XCTAssertEqual(invite?.url.absoluteString, "http://100.64.0.7:7878")
        XCTAssertEqual(invite?.code, "0123456789abcdef0123456789abcdef")
        XCTAssertEqual(PairingLink(link), invite.map(PairingLink.invite))
        XCTAssertEqual(PairingLink(link)?.displayHost, "100.64.0.7:7878")
        // A code link has no token, so it isn't an address by itself.
        XCTAssertNil(AgentAddress(pairingLink: link))
    }

    func testOlderTokenLinksStillPair() {
        let link = "kip://pair?url=http%3A%2F%2F100.64.0.7%3A7878&token=abc123"
        XCTAssertEqual(PairingLink(link), .address(AgentAddress(url: URL(string: "http://100.64.0.7:7878")!, token: "abc123")))
    }

    func testRefusesOddCodes() {
        XCTAssertNil(PairingInvite(link: "kip://pair?url=http%3A%2F%2F1.2.3.4&code="))
        XCTAssertNil(PairingInvite(link: "kip://pair?url=http%3A%2F%2F1.2.3.4&code=ab%2F..%2Fcd"))
        XCTAssertNil(PairingInvite(link: "https://example.com/pair?url=http%3A%2F%2F1.2.3.4&code=abcdef12"))
        XCTAssertNil(PairingLink("kip://pair?url=http%3A%2F%2F1.2.3.4"))
    }

    func testReadsWhatPlanloopdPrints() {
        let link = "kip://pair?url=http%3A%2F%2F100.64.0.7%3A7878&token=abc123"
        let address = AgentAddress(pairingLink: link)
        XCTAssertEqual(address?.url.absoluteString, "http://100.64.0.7:7878")
        XCTAssertEqual(address?.token, "abc123")
        XCTAssertEqual(address?.displayHost, "100.64.0.7:7878")
    }

    func testReadsAnHTTPSLinkFromTailscaleServe() {
        let link = "kip://pair?url=https%3A%2F%2Fstudio.tail1234.ts.net&token=abc123"
        let address = AgentAddress(pairingLink: link)
        XCTAssertEqual(address?.url.absoluteString, "https://studio.tail1234.ts.net")
        XCTAssertEqual(address?.displayHost, "https://studio.tail1234.ts.net")
        // Settings shows displayHost and connects to url(from:) of what it shows.
        XCTAssertEqual(address.flatMap { AgentAddress.url(from: $0.displayHost) }, address?.url)
    }

    func testRefusesOtherLinks() {
        XCTAssertNil(AgentAddress(pairingLink: "https://example.com/pair?url=x&token=y"))
        XCTAssertNil(AgentAddress(pairingLink: "kip://pair?url=http%3A%2F%2F1.2.3.4"))
        XCTAssertNil(AgentAddress(pairingLink: "kip://pair?url=ftp%3A%2F%2F1.2.3.4&token=t"))
    }

    func testTypedAddresses() {
        XCTAssertEqual(AgentAddress.url(from: "100.64.0.7:7878")?.absoluteString, "http://100.64.0.7:7878")
        XCTAssertEqual(AgentAddress.url(from: " studio.tail1234.ts.net:7878/ ")?.absoluteString, "http://studio.tail1234.ts.net:7878")
        XCTAssertEqual(AgentAddress.url(from: "studio.tail1234.ts.net")?.absoluteString, "https://studio.tail1234.ts.net")
        XCTAssertEqual(AgentAddress.url(from: "https://studio.tail1234.ts.net/")?.absoluteString, "https://studio.tail1234.ts.net")
        XCTAssertNil(AgentAddress.url(from: ""))
        XCTAssertNil(AgentAddress.url(from: "file:///etc"))
    }

    func testIdsInPathsAreChecked() {
        XCTAssertEqual(try AgentClient.segment("tc_ab-12"), "tc_ab-12")
        XCTAssertThrowsError(try AgentClient.segment("../x"))
        XCTAssertThrowsError(try AgentClient.segment(""))
    }

    func testAPairingRequestCarriesNoToken() {
        let client = AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: ""))
        XCTAssertNil(client.makeRequest("POST", "v1/pair").value(forHTTPHeaderField: "Authorization"))
    }

    func testTheAgentsErrorCodesBecomePlainWords() {
        func failure(_ status: Int, _ body: String) -> AgentError? {
            let response = HTTPURLResponse(url: URL(string: "http://127.0.0.1:7878/v1/x")!, statusCode: status, httpVersion: nil, headerFields: nil)!
            do {
                try AgentClient.check(response, body: Data(body.utf8))
                return nil
            } catch {
                return error as? AgentError
            }
        }
        XCTAssertEqual(failure(401, #"{"error":"bad","code":"bad_code"}"#), .badCode)
        XCTAssertEqual(failure(401, #"{"error":"x","code":"unpaired"}"#), .unauthorized)
        XCTAssertEqual(failure(401, ""), .unauthorized)
        XCTAssertEqual(failure(403, #"{"error":"x","code":"not_admin"}"#), .notAllowed)
        XCTAssertEqual(failure(403, #"{"error":"x","code":"mac_only"}"#), .notAllowed)
        XCTAssertEqual(failure(404, #"{"error":"no such conversation"}"#), .server(404, "no such conversation"))
        XCTAssertNil(failure(204, ""))
        for e in [AgentError.unauthorized, .notAllowed, .badCode, .notConnected, .badResponse, .unreachable(""), .signInUnavailable] {
            let words = e.errorDescription ?? ""
            for part in ["planloop", "exeat", "musterbook", "token"] {
                XCTAssertFalse(words.lowercased().contains(part), "\(e): \(words)")
            }
        }
    }

    func testDevicesAndCodesDecode() throws {
        let devices = #"{"devices":[{"id":"dev_1","name":"Studio","admin":true,"created":"2026-12-17T13:00:00.000-08:00","current":true},{"id":"dev_2","name":"iPhone","admin":false,"created":"2026-12-17T13:05:00.000-08:00"}]}"#
        struct List: Decodable { var devices: [PairedDevice] }
        let list = try JSONDecoder().decode(List.self, from: Data(devices.utf8)).devices
        XCTAssertEqual(list.map(\.name), ["Studio", "iPhone"])
        XCTAssertEqual(list.map(\.admin), [true, false])
        XCTAssertNotNil(list[0].created)
        XCTAssertEqual(list.map(\.current), [true, nil])
        XCTAssertEqual(list.map(\.lastSeen), [nil, nil])

        // kip#151: when a device last connected, from a Mac that says.
        let seen = #"{"devices":[{"id":"dev_3","name":"iPhone","admin":false,"created":"2026-12-17T13:05:00.000-08:00","last_seen":"2026-12-22T17:01:00.000-08:00"},{"id":"dev_4","name":"iPhone","last_seen":42}]}"#
        let two = try JSONDecoder().decode(List.self, from: Data(seen.utf8)).devices
        XCTAssertNotNil(two[0].lastSeen)
        XCTAssertNil(two[1].lastSeen, "an odd value is no date, and no failure")

        let offer = #"{"code":"abcd1234","expires":"2026-12-17T21:10:00Z","url":"http://100.64.0.7:7878","link":"kip://pair?url=http%3A%2F%2F100.64.0.7%3A7878&code=abcd1234"}"#
        let decoded = try JSONDecoder().decode(PairingOffer.self, from: Data(offer.utf8))
        XCTAssertEqual(decoded.code, "abcd1234")
        XCTAssertNotNil(decoded.expires)
        XCTAssertEqual(decoded.link.flatMap(PairingInvite.init(link:))?.code, "abcd1234")

        let noListener = try JSONDecoder().decode(PairingOffer.self, from: Data(#"{"code":"abcd1234","expires":"2026-12-17T21:10:00Z","url":null,"link":null}"#.utf8))
        XCTAssertNil(noListener.link)
    }

    func testEveryDeviceButThisOneCanBeRemoved() throws {
        let devices = #"{"devices":[{"id":"dev_legacy","name":"Paired with a link from planloopd --pair (before devices)","admin":true,"created":"","current":false},{"id":"dev_1","name":"Studio","admin":true,"created":"2026-12-17T13:00:00.000-08:00","current":true},{"id":"dev_2","name":"iPhone","admin":false,"current":false}]}"#
        struct List: Decodable { var devices: [PairedDevice] }
        let list = try JSONDecoder().decode(List.self, from: Data(devices.utf8)).devices
        XCTAssertEqual(list.map(\.displayName), ["Paired earlier", "Studio", "iPhone"])
        XCTAssertEqual(list.map(\.canBeRemoved), [true, false, true])
        XCTAssertTrue(list[0].isFromBeforeDevices)
        for device in list {
            XCTAssertFalse(device.displayName.lowercased().contains("planloop"), device.displayName)
        }

        // An agent that doesn't say which device is asking: only devices that can't pair others.
        XCTAssertFalse(PairedDevice(id: "dev_1", name: "Studio", admin: true).canBeRemoved)
        XCTAssertTrue(PairedDevice(id: "dev_2", name: "iPhone").canBeRemoved)
    }

    // kip#151: one id per install, kept, so pairing again replaces the old entry.
    func testThisInstallKeepsOneID() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "kip-install-id-test"))
        defaults.removePersistentDomain(forName: "kip-install-id-test")
        let first = AgentClient.installID(defaults: defaults)
        XCTAssertEqual(UUID(uuidString: first)?.uuidString, first)
        XCTAssertEqual(AgentClient.installID(defaults: defaults), first)
        defaults.removePersistentDomain(forName: "kip-install-id-test")
    }

    func testRequestsCarryTheToken() {
        let client = AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: "secret"))
        let request = client.makeRequest("GET", "v1/health")
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:7878/v1/health")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
    }
}

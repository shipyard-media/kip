import XCTest
@testable import KipKit

final class PairingLinkTests: XCTestCase {
    func testReadsWhatPlanloopdPrints() {
        let link = "kip://pair?url=http%3A%2F%2F100.64.0.7%3A7878&token=abc123"
        let address = AgentAddress(pairingLink: link)
        XCTAssertEqual(address?.url.absoluteString, "http://100.64.0.7:7878")
        XCTAssertEqual(address?.token, "abc123")
        XCTAssertEqual(address?.displayHost, "100.64.0.7:7878")
    }

    func testRefusesOtherLinks() {
        XCTAssertNil(AgentAddress(pairingLink: "https://example.com/pair?url=x&token=y"))
        XCTAssertNil(AgentAddress(pairingLink: "kip://pair?url=http%3A%2F%2F1.2.3.4"))
        XCTAssertNil(AgentAddress(pairingLink: "kip://pair?url=ftp%3A%2F%2F1.2.3.4&token=t"))
    }

    func testTypedAddresses() {
        XCTAssertEqual(AgentAddress.url(from: "100.64.0.7:7878")?.absoluteString, "http://100.64.0.7:7878")
        XCTAssertEqual(AgentAddress.url(from: " studio.tail1234.ts.net:7878/ ")?.absoluteString, "http://studio.tail1234.ts.net:7878")
        XCTAssertNil(AgentAddress.url(from: ""))
        XCTAssertNil(AgentAddress.url(from: "file:///etc"))
    }

    func testIdsInPathsAreChecked() {
        XCTAssertEqual(try AgentClient.segment("tc_ab-12"), "tc_ab-12")
        XCTAssertThrowsError(try AgentClient.segment("../x"))
        XCTAssertThrowsError(try AgentClient.segment(""))
    }

    func testRequestsCarryTheToken() {
        let client = AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: "secret"))
        let request = client.makeRequest("GET", "v1/health")
        XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:7878/v1/health")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
    }
}

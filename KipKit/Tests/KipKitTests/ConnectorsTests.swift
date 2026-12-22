import XCTest
@testable import KipKit

final class ConnectorsTests: XCTestCase {
    func testTheListNeverCarriesATokenOnlyWhetherThereIsOne() throws {
        let json = #"{"servers":[{"name":"shop","url":"https://mcp.shop.example/api/mcp","has_token":true,"added":"2026-12-22T14:00:00Z"},{"name":"docs","url":"https://docs.example.com/mcp"}]}"#
        struct List: Decodable { var servers: [Connector] }
        let list = try JSONDecoder().decode(List.self, from: Data(json.utf8)).servers
        XCTAssertEqual(list.map(\.name), ["shop", "docs"])
        XCTAssertTrue(list[0].hasToken)
        XCTAssertFalse(list[1].hasToken)
        XCTAssertEqual(list[0].host, "mcp.shop.example")
        XCTAssertEqual(list[1].host, "docs.example.com")
        // What a paired device gets: the host, no address.
        let hostOnly = try JSONDecoder().decode(Connector.self, from: Data(#"{"name":"shop_pay","host":"pay.example","has_token":false}"#.utf8))
        XCTAssertEqual(hostOnly.host, "pay.example")
        XCTAssertEqual(hostOnly.title, "Shop Pay")
    }

    func testTypedNamesBecomeNamesYourMacTakes() {
        XCTAssertEqual(Connector.name(from: "Shop"), "shop")
        XCTAssertEqual(Connector.name(from: "Shop Pay"), "shop_pay")
        XCTAssertEqual(Connector.name(from: "  Linear!! "), "linear")
        XCTAssertEqual(Connector.name(from: "2Do App"), "do_app")
        XCTAssertEqual(Connector.name(from: "../github"), "github")
        XCTAssertNil(Connector.name(from: "123"))
        XCTAssertNil(Connector.name(from: "  "))
        XCTAssertEqual(Connector.name(from: String(repeating: "a", count: 40))?.count, 32)
        // A cut that lands on a gap still gives a name the Mac takes.
        let cut = Connector.name(from: String(repeating: "a", count: 31) + " b")
        XCTAssertEqual(cut, String(repeating: "a", count: 31))
        XCTAssertTrue(Connector.isPlainName(cut ?? ""))
        XCTAssertTrue(Connector.isPlainName("shop_pay"))
        XCTAssertFalse(Connector.isPlainName("Shop"))
        XCTAssertFalse(Connector.isPlainName("shop/x"))
        XCTAssertTrue(Connector.reservedNames.contains("github"))
    }

    func testOnlyHttpsAddressesWithAHostNameAreOffered() {
        XCTAssertTrue(Connector.looksLikeAddress("https://mcp.example.com/mcp"))
        XCTAssertTrue(Connector.looksLikeAddress(" https://mcp.example.com "))
        XCTAssertFalse(Connector.looksLikeAddress("http://mcp.example.com/mcp"))
        XCTAssertFalse(Connector.looksLikeAddress("https://localhost/mcp"))
        XCTAssertFalse(Connector.looksLikeAddress("https://me:pw@mcp.example.com/"))
        XCTAssertFalse(Connector.looksLikeAddress("mcp.example.com"))
        XCTAssertFalse(Connector.looksLikeAddress("https://10.0.0.5/mcp"))
        XCTAssertFalse(Connector.looksLikeAddress("https://printer.local/mcp"))
        XCTAssertFalse(Connector.looksLikeAddress("https://[::1]/mcp"))
    }

    func testNewMacsLetTheAgentUseConnectors() throws {
        let ready = try XCTUnwrap(ExeatPlanloopPolicy.makePlanloopReady("version: 1\ndefault: deny\n"))
        XCTAssertTrue(ready.contains("mcp]") || ready.contains("- mcp"), ready)
    }

    func testDemoConnectorsCanBeAddedAndRemoved() async throws {
        let demo = DemoAgent()
        let start = try await demo.connectors()
        XCTAssertFalse(start.isEmpty)
        let added = try await demo.saveConnector(name: "linear", url: "https://mcp.linear.example/mcp", token: "tok_demo_123456")
        XCTAssertTrue(added.contains { $0.name == "linear" && $0.hasToken && $0.host == "mcp.linear.example" })
        let removed = try await demo.removeConnector("linear")
        XCTAssertFalse(removed.contains { $0.name == "linear" })
    }

    #if os(macOS)
    func testExeatAnswersAreRead() throws {
        let answer = Data("HTTP/1.1 400 Error\r\ncontent-type: application/json\r\nContent-Length: 13\r\n\r\n{\"error\":\"x\"}".utf8)
        let (status, body) = try ExeatSocket.parse(answer)
        XCTAssertEqual(status, 400)
        XCTAssertEqual(String(decoding: body, as: UTF8.self), #"{"error":"x"}"#)
        XCTAssertThrowsError(try ExeatSocket.parse(Data("garbage".utf8)))
    }

    func testAConnectorTokenIsNeverSentToAnAgentElsewhere() async {
        let remote = AgentClient(address: AgentAddress(url: URL(string: "https://studio.tailnet.ts.net:7878")!, token: "t"))
        do {
            _ = try await remote.saveConnector(name: "shop", url: "https://mcp.shop.example/", token: "tok_should_stay_home")
            XCTFail("a remote agent must not take a token")
        } catch AgentError.notAllowed {
        } catch {
            XCTFail("\(error)")
        }
    }
    #endif
}

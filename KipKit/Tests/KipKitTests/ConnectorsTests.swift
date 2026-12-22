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
    }

    func testNewMacsLetTheAgentUseConnectors() throws {
        let ready = try XCTUnwrap(ExeatPlanloopPolicy.makePlanloopReady("version: 1\ndefault: deny\n"))
        XCTAssertTrue(ready.contains("mcp]") || ready.contains("- mcp"), ready)
    }
}

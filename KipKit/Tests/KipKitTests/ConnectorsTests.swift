import XCTest
@testable import KipKit

final class ConnectorsTests: XCTestCase {
    func testTheListNeverCarriesATokenOnlyWhetherThereIsOne() throws {
        let json = #"{"servers":[{"name":"shop","url":"https://mcp.shop.example/api/mcp","has_token":true,"added":"2026-12-22T14:00:00Z"},{"name":"docs","url":"https://docs.example.com/mcp"}]}"#
        let answer = try JSONDecoder().decode(ConnectorList.self, from: Data(json.utf8))
        XCTAssertNil(answer.services, "a Mac from before the list")
        let list = answer.servers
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
        XCTAssertFalse(start.servers.isEmpty)
        let added = try await demo.saveConnector(name: "linear", url: "https://mcp.linear.example/mcp", token: "tok_demo_123456")
        XCTAssertTrue(added.servers.contains { $0.name == "linear" && $0.hasToken && $0.host == "mcp.linear.example" })
        let removed = try await demo.removeConnector("linear")
        XCTAssertFalse(removed.servers.contains { $0.name == "linear" })
    }

    func testAStartedSignInHasTheServicesListAndAPageToOpen() throws {
        let json = #"{"servers":[{"name":"clickup","title":"ClickUp","host":"mcp.clickup.com","has_token":true,"signed_in":false,"needs_sign_in":true}],"services":[{"id":"notion","title":"Notion","about":"Pages and databases","host":"mcp.notion.com"}],"sign_in":{"auth_url":"https://auth.example/authorize?state=a%2Bb"}}"#
        let list = try JSONDecoder().decode(ConnectorList.self, from: Data(json.utf8))
        XCTAssertEqual(list.servers[0].title, "ClickUp")
        XCTAssertTrue(list.servers[0].needsSignIn)
        XCTAssertFalse(list.servers[0].signedIn)
        XCTAssertEqual(list.services?.map(\.id), ["notion"])
        XCTAssertEqual(list.signInPage?.absoluteString, "https://auth.example/authorize?state=a%2Bb")
        for bad in ["http://auth.example/", "file:///etc/passwd", "kip://pair"] {
            let json = #"{"servers":[],"sign_in":{"auth_url":""# + bad + #""}}"#
            XCTAssertThrowsError(try JSONDecoder().decode(ConnectorList.self, from: Data(json.utf8)), bad)
        }
    }

    func testStepsInAServiceNameTheService() {
        XCTAssertEqual(ToolLabel.describe("notion.search"), "Using Notion")
        XCTAssertEqual(ToolLabel.describe("hugging_face__hub_repo_search"), "Using Hugging Face")
        XCTAssertEqual(ToolLabel.describe("exeat.search"), "Searching files")
        XCTAssertEqual(WorkKind(tool: "todoist.find"), .other)
        // The Mac's own words for the card, which name the service, are shown as they are.
        XCTAssertEqual(ToolLabel.approval(tool: "notion.notion-search", label: "Use Notion: search (trip)").title,
                       "Use Notion: search (trip)")
    }

    func testOnlyTheReturnPageIsTakenAsAnAnswer() {
        XCTAssertEqual(SignInReturn.callback(in: "GET /callback?code=a%2Bb&state=s HTTP/1.1\r\nHost: localhost:50000\r\n\r\n", port: 50000),
                       "http://localhost:50000/callback?code=a%2Bb&state=s")
        for other in ["GET /favicon.ico HTTP/1.1", "GET /callback HTTP/1.1", "POST /callback?code=a HTTP/1.1", "GET /callbackx?code=a HTTP/1.1", ""] {
            XCTAssertNil(SignInReturn.callback(in: other, port: 50000), other)
        }
        let reply = SignInReturn.reply(found: true)
        XCTAssertTrue(reply.hasPrefix("HTTP/1.1 302"))
        XCTAssertTrue(reply.contains("Location: com.toddw.kip.signin://done\r\n"))
        XCTAssertFalse(reply.contains("code"), "the answer goes nowhere else")
    }

    func testTheReturnAddressWorksOnThisDeviceAndOpensAgain() async throws {
        let back = SignInReturn()
        defer { back.stop() }
        let address = try await back.start()
        XCTAssertEqual(address.host, "localhost")
        XCTAssertEqual(address.path, "/callback")
        XCTAssertNil(back.callback)
        // As when Kip comes back from the background.
        await back.reopen()

        final class Stay: NSObject, URLSessionTaskDelegate {
            func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                            newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
                completionHandler(nil)
            }
        }
        let icon = try XCTUnwrap(URL(string: "/favicon.ico", relativeTo: address))
        let (_, missing) = try await URLSession.shared.data(from: icon)
        XCTAssertEqual((missing as? HTTPURLResponse)?.statusCode, 404)
        XCTAssertNil(back.callback)

        let answer = try XCTUnwrap(URL(string: address.absoluteString + "?code=c1&state=s1"))
        let (_, response) = try await URLSession.shared.data(from: answer, delegate: Stay())
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 302)
        XCTAssertEqual(back.callback, answer.absoluteString)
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

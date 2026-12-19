import XCTest
@testable import KipKit

final class PrivateNetworkTests: XCTestCase {
    func testKnowsAddressesOnThePrivateNetwork() {
        for yes in ["http://100.64.0.7:7878", "http://100.127.255.254", "http://kip-studio.tail1234.ts.net",
                    "https://Studio.Tail1234.TS.net", "http://[fd7a:115c:a1e0::1]:80"] {
            XCTAssertTrue(PrivateNetworkAddress.contains(URL(string: yes)!), yes)
        }
        for no in ["http://100.128.0.1", "http://100.63.0.1", "http://192.168.1.20:7878", "http://127.0.0.1:7878",
                   "https://example.com", "http://ts.net.example.com", "http://[fd00::1]"] {
            XCTAssertFalse(PrivateNetworkAddress.contains(URL(string: no)!), no)
        }
    }

    func testKnowsLoopback() {
        for yes in ["http://127.0.0.1:7878", "http://localhost:7878", "http://[::1]:7878", "http://127.1.2.3"] {
            XCTAssertTrue(PrivateNetworkAddress.isLoopback(URL(string: yes)!), yes)
        }
        for no in ["http://100.64.0.7:7878", "http://kip-studio.tail1234.ts.net", "http://192.168.1.20"] {
            XCTAssertFalse(PrivateNetworkAddress.isLoopback(URL(string: no)!), no)
        }
    }

    func testDoorsFollowTheLocalAgent() {
        let local = URL(string: "http://127.0.0.1:7878")!
        let open = PrivateNetworkDoors(connected: true, address: local, dictation: 9000)
        XCTAssertEqual(open.agent, 7878)
        XCTAssertEqual(open.dictation, 9000)
        let agentOnly = PrivateNetworkDoors(connected: true, address: local, dictation: nil)
        XCTAssertEqual(agentOnly.agent, 7878)
        XCTAssertNil(agentOnly.dictation)
        for (connected, address) in [(false, local), (true, nil), (true, URL(string: "http://localhost")),
                                     (true, URL(string: "http://192.168.1.4:7878")),
                                     (true, URL(string: "http://127.0.0.1.example.com:7878"))] {
            let closed = PrivateNetworkDoors(connected: connected, address: address, dictation: 9000)
            XCTAssertNil(closed.agent)
            XCTAssertNil(closed.dictation)
        }
    }

    func testReadsTheStatus() {
        let json = """
        {"BackendState":"Running","AuthURL":"",
         "Self":{"DNSName":"kip-studio.tail1234.ts.net.","TailscaleIPs":["100.101.102.103","fd7a:115c:a1e0::1"],"UserID":42},
         "User":{"42":{"LoginName":"todd@example.com"}}}
        """
        let status = PrivateNetworkStatus(json: Data(json.utf8))
        XCTAssertEqual(status?.state, .connected)
        XCTAssertEqual(status?.name, "kip-studio.tail1234.ts.net")
        XCTAssertEqual(status?.address, "100.101.102.103")
        XCTAssertEqual(status?.account, "todd@example.com")
        XCTAssertEqual(status?.url(port: 80)?.absoluteString, "http://kip-studio.tail1234.ts.net")
        XCTAssertEqual(status?.url(port: 7878)?.absoluteString, "http://kip-studio.tail1234.ts.net:7878")
    }

    func testANewDeviceNeedsSigningIn() {
        let json = #"{"BackendState":"NeedsLogin","AuthURL":"https://login.tailscale.com/a/abc123","Self":{"DNSName":""}}"#
        let status = PrivateNetworkStatus(json: Data(json.utf8))
        XCTAssertEqual(status?.state, .needsSignIn(URL(string: "https://login.tailscale.com/a/abc123")))
        XCTAssertNil(status?.name)
        XCTAssertNil(status?.url(port: 80))
        // Only an https sign-in page is ever opened.
        let odd = PrivateNetworkStatus(json: Data(#"{"BackendState":"NeedsLogin","AuthURL":"javascript:alert(1)"}"#.utf8))
        XCTAssertEqual(odd?.state, .needsSignIn(nil))
        XCTAssertEqual(PrivateNetworkStatus(json: Data(#"{"BackendState":"Starting"}"#.utf8))?.state, .starting)
        XCTAssertEqual(PrivateNetworkStatus(json: Data(#"{"BackendState":"NeedsMachineAuth"}"#.utf8))?.state, .needsApproval)
        XCTAssertNil(PrivateNetworkStatus(json: Data("nope".utf8)))
    }

    func testWithoutMagicDNSTheAddressIsUsed() {
        let json = #"{"BackendState":"Running","Self":{"DNSName":"","TailscaleIPs":["100.101.102.103"]}}"#
        XCTAssertEqual(PrivateNetworkStatus(json: Data(json.utf8))?.url(port: 80)?.absoluteString, "http://100.101.102.103")
    }

    func testHostNames() {
        XCTAssertEqual(privateNetworkHostName(for: "Todd’s MacBook Air"), "kip-todd-s-macbook-air")
        XCTAssertEqual(privateNetworkHostName(for: "iPhone"), "kip-iphone")
        XCTAssertEqual(privateNetworkHostName(for: "Café"), "kip-cafe")
        XCTAssertEqual(privateNetworkHostName(for: "!!!"), "kip-device")
        XCTAssertLessThanOrEqual(privateNetworkHostName(for: String(repeating: "a", count: 100)).count, 63)
    }

    func testAnInviteMakesTheLinkItWasReadFrom() {
        let invite = PairingInvite(url: URL(string: "http://kip-studio.tail1234.ts.net")!, code: "0123456789abcdef")
        XCTAssertEqual(invite.link, "kip://pair?url=http%3A%2F%2Fkip-studio.tail1234.ts.net&code=0123456789abcdef")
        XCTAssertEqual(PairingInvite(link: invite.link), invite)
    }

    func testALinkToTheMacItselfIsNeverShownOrUsed() async {
        let loopback = "kip://pair?url=http%3A%2F%2F127.0.0.1%3A7878&code=0123456789abcdef"
        XCTAssertEqual(PairingInvite(link: loopback)?.isReachableFromOtherDevices, false)
        XCTAssertNil(PairingOffer(code: "0123456789abcdef", expires: nil, link: loopback).usableLink)
        let good = "kip://pair?url=https%3A%2F%2Fstudio.tail1234.ts.net&code=0123456789abcdef"
        XCTAssertEqual(PairingOffer(code: "0123456789abcdef", expires: nil, link: good).usableLink, good)
        do {
            _ = try await AgentClient.pair(PairingInvite(link: loopback)!, name: "iPhone")
            XCTFail("paired with 127.0.0.1")
        } catch {
            XCTAssertEqual(error as? AgentError, .unreachableLink)
        }
    }

    func testReadsWhyThereIsNoLink() throws {
        let json = #"{"code":"0123456789abcdef","expires":"2026-12-18T01:00:00Z","url":null,"link":null,"problem":{"code":"tailscale_missing","message":"…"}}"#
        let offer = try JSONDecoder().decode(PairingOffer.self, from: Data(json.utf8))
        XCTAssertNil(offer.link)
        XCTAssertEqual(offer.problem, "tailscale_missing")
        let older = try JSONDecoder().decode(PairingOffer.self, from: Data(#"{"code":"0123456789abcdef"}"#.utf8))
        XCTAssertNil(older.problem)
    }

    func testOnlyPrivateNetworkAddressesUseIt() async throws {
        let network = FakeNetwork()
        let far = AgentClient(address: AgentAddress(url: URL(string: "http://kip-studio.tail1234.ts.net")!, token: "t"), network: network)
        let tunneled = try await far.urlSession()
        XCTAssertTrue(tunneled === network.made)
        let near = AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: "t"), network: network)
        let direct = try await near.urlSession()
        XCTAssertFalse(direct === network.made)
    }

    func testSignedOutSaysWhatToDo() async {
        let client = AgentClient(address: AgentAddress(url: URL(string: "http://100.64.0.7")!, token: "t"), network: FakeNetwork(on: false))
        do {
            _ = try await client.health()
            XCTFail("reached the Mac while signed out")
        } catch {
            XCTAssertEqual(error as? AgentError, .privateNetworkOff)
        }
    }
}

private final class FakeNetwork: PrivateNetwork, @unchecked Sendable {
    let made = URLSession(configuration: .ephemeral)
    let on: Bool

    init(on: Bool = true) { self.on = on }

    func session() async throws -> URLSession {
        guard on else { throw AgentError.privateNetworkOff }
        return made
    }

    func testFindsTheSignInUnderAFolderWithASpace() throws {
        let base = FileManager.default.temporaryDirectory
            .appending(path: "Kip Tests \(UUID().uuidString)/Application Support/PrivateNetwork", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: base.deletingLastPathComponent().deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        XCTAssertFalse(PrivateNetworkStateFile.exists(in: base))
        XCTAssertNil(PrivateNetworkStateFile.size(in: base))
        try Data("{}".utf8).write(to: PrivateNetworkStateFile.url(in: base))
        XCTAssertTrue(PrivateNetworkStateFile.exists(in: base))
        XCTAssertEqual(PrivateNetworkStateFile.size(in: base), 2)
        // The mistake this guards against: a percent-encoded path never finds the file.
        XCTAssertFalse(FileManager.default.fileExists(atPath: PrivateNetworkStateFile.url(in: base).path()))
    }
}

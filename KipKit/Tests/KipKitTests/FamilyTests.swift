import XCTest
@testable import KipKit

final class FamilyTests: XCTestCase {
    func testReadsWhoseSpaceThisDeviceIsIn() throws {
        let member = try JSONDecoder().decode(KipMe.self, from: Data("""
        {"person": {"id": "p_01ABCD", "name": "Sam", "owner": false}, "device": {"id": "dev_1", "admin": false}, "manages_people": false}
        """.utf8))
        XCTAssertEqual(member.person.name, "Sam")
        XCTAssertFalse(member.isOwner)
        XCTAssertFalse(member.managesPeople)

        let owner = try JSONDecoder().decode(KipMe.self, from: Data("""
        {"person": {"id": "owner", "name": null, "owner": true}, "manages_people": true}
        """.utf8))
        XCTAssertTrue(owner.isOwner)
        XCTAssertTrue(owner.managesPeople)
        XCTAssertNil(owner.person.name)
    }

    func testReadsSomeoneJustAddedWithTheirCode() throws {
        let added = try JSONDecoder().decode(NewKipPerson.self, from: Data("""
        {"person": {"id": "p_01ABCD", "name": "Sam", "created": "2026-12-22T11:00:00-08:00", "owner": false,
          "pairing": {"code": "0123456789abcdef", "expires": "2026-12-22T19:10:00Z", "url": null, "link": null,
                      "problem": {"code": "tailscale_missing", "message": "x"}, "person": "p_01ABCD",
                      "local_url": "http://127.0.0.1:7878"}}}
        """.utf8))
        XCTAssertEqual(added.person.id, "p_01ABCD")
        XCTAssertEqual(added.pairing.code, "0123456789abcdef")
        XCTAssertNil(added.pairing.link)
    }

    func testAnotherLoginJoinsWithTheCodeAtThisMacsOwnAddress() {
        let local = URL(string: "http://127.0.0.1:7878")!
        let invite = FamilyMembership.invite(code: " 0123 4567 89ab cdef ", localURL: local)
        XCTAssertEqual(invite?.url, local)
        XCTAssertEqual(invite?.code, "0123456789abcdef")
        XCTAssertNil(FamilyMembership.invite(code: "no!", localURL: local))
        XCTAssertNil(FamilyMembership.invite(code: "0123456789abcdef", localURL: nil))
    }

    func testRemembersJoiningAnotherLogin() {
        let defaults = UserDefaults(suiteName: "FamilyTests-\(UUID().uuidString)")!
        let membership = FamilyMembership(defaults: defaults)
        XCTAssertFalse(membership.joinedAnotherLogin)
        membership.setJoinedAnotherLogin(true)
        XCTAssertTrue(FamilyMembership(defaults: defaults).joinedAnotherLogin)
        membership.setJoinedAnotherLogin(false)
        XCTAssertFalse(membership.joinedAnotherLogin)
    }

    func testAJoinedLoginSaysTheOwnersLoginMustStayOpen() {
        let text = AgentError.reason(for: .cannotConnectToHost, onThisMac: true, fromAnotherLogin: true)
        XCTAssertTrue(text.contains("logging out of it stops Kip"))
        XCTAssertFalse(AgentError.reason(for: .cannotConnectToHost, onThisMac: true).contains("logging out"))
    }
}

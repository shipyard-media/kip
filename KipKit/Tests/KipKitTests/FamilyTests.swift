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

    func testReadsWhatEachPersonsKipAnswersWith() throws {
        let family = try JSONDecoder().decode(KipFamily.self, from: Data("""
        {"people": [
          {"id": "owner", "name": null, "owner": true, "me": true},
          {"id": "p_01ABCD", "name": "Sam", "owner": false, "me": false,
           "model": {"alias": "openrouter/anthropic/claude-sonnet-5", "name": "Claude Sonnet 5", "provider": "openrouter",
                     "provider_name": "OpenRouter", "can_chat": true}},
          {"id": "p_01EFGH", "name": "Ana", "owner": false, "me": false, "model": {"alias": null, "can_chat": false}}],
         "new_person": {"model": {"alias": null, "can_chat": false}}}
        """.utf8))
        XCTAssertEqual(family.members.map(\.name), ["Sam", "Ana"])
        XCTAssertEqual(family.members[0].model?.providerName, "OpenRouter")
        XCTAssertEqual(family.members[1].model?.canChat, false)
        XCTAssertEqual(family.newPersonModel?.canChat, false)

        // A Mac from before this says only who's there.
        let older = try JSONDecoder().decode(KipFamily.self, from: Data(#"{"people": [{"id": "p_01ABCD", "name": "Sam", "owner": false}]}"#.utf8))
        XCTAssertNil(older.members[0].model)
        XCTAssertNil(older.newPersonModel)
    }

    func testTheOwnerSeesThatSomeoneHasAPlanAndNeverWhich() throws {
        func words(_ model: String) throws -> String? {
            try JSONDecoder().decode(KipPerson.self, from: Data("""
            {"id": "p_01ABCD", "name": "Jo", "owner": false, "devices": 1, "model": \(model)}
            """.utf8)).howTheyAnswer
        }
        XCTAssertEqual(try words(#"{"alias": null, "can_chat": true, "own_plan": true}"#), "Uses a plan of their own")
        XCTAssertEqual(try words(#"{"alias": "openrouter/x", "provider": "openrouter", "can_chat": true, "own_plan": true}"#), "Uses a plan of their own")
        XCTAssertEqual(try words(#"{"alias": "openrouter/x", "provider": "openrouter", "can_chat": true, "own_plan": false}"#), "Uses your API key")
        XCTAssertEqual(try words(#"{"alias": null, "can_chat": false}"#), "Can’t chat yet. Jo can sign in to a plan, or you can add an API key.")
    }

    func testReadsWhetherAFamilyMembersKipCanAnswer() throws {
        func canChat(_ extra: String) throws -> Bool? {
            try JSONDecoder().decode(KipMe.self, from: Data("""
            {"person": {"id": "p_01ABCD", "name": "Sam", "owner": false}, "manages_people": false\(extra)}
            """.utf8)).canChat
        }
        XCTAssertEqual(try canChat(#", "can_chat": false"#), false)
        XCTAssertEqual(try canChat(#", "can_chat": true"#), true)
        XCTAssertNil(try canChat(""))
    }

    /// What only the Mac's owner can put right isn't shown to a family member as their problem.
    func testErrorsOnlyTheMacsOwnerCanPutRight() {
        for raw in [
            "This coding agent is signed in with the Mac owner's own account, which can't be shared with anyone else. You'll need your own sign-in for it, which Kip can't set up for you yet.",
            "model alias `openrouter/x` needs exeat egress (E1) for openrouter, and exeat does not offer it right now",
            "model server answered 401: {\"error\": \"openrouter\"}",
            "model server answered 402: openrouter",
            "cannot reach the model at http://127.0.0.1:11434/v1",
        ] {
            XCTAssertTrue(AgentWords.needsTheMac(AgentWords.error(raw)), AgentWords.error(raw))
        }
        for raw in ["model server answered 429: openrouter", "planloopd is shutting down", "No results"] {
            XCTAssertFalse(AgentWords.needsTheMac(AgentWords.error(raw)), AgentWords.error(raw))
        }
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

    func testKnowsAnotherLoginsKipByItsRefusal() {
        XCTAssertTrue(FamilyMembership.isUnpaired(status: 401, body: Data(#"{"error": "x", "code": "unpaired"}"#.utf8)))
        XCTAssertFalse(FamilyMembership.isUnpaired(status: 401, body: Data("Unauthorized".utf8)))
        XCTAssertFalse(FamilyMembership.isUnpaired(status: 200, body: Data(#"{"code": "unpaired"}"#.utf8)))
        XCTAssertFalse(FamilyMembership.isUnpaired(status: nil, body: Data()))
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

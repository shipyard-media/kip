import Foundation
import XCTest
@testable import KipKit

/// A command for your own Mac (kip#226): the card shows exactly what runs, and an OK is worth
/// something only for that.
final class CommandAskTests: XCTestCase {
    private let mac = CommandAsk.Mac(id: "MAC-1", name: "Studio", login: "sam")

    private func args(_ change: (inout [String: JSONValue]) -> Void = { _ in }) -> JSONValue {
        var o: [String: JSONValue] = [
            "id": .string("tc_1"), "command": .string("df -h /"), "folder": .string("~"),
            "why": .string("To see how full your disk is"), "expires": .number(1_800_000_000),
            "mac": .object(["id": .string("MAC-1"), "name": .string("Studio"), "login": .string("sam"),
                            "same_login": .bool(true)]),
            "read": .array([.object(["kind": .string("web"), "name": .string("example.com")]),
                            .object(["kind": .string("mail")])]),
        ]
        change(&o)
        return .object(o)
    }

    /// The same case planloop's `mac_command.rs` tests, so both sides make the same proof.
    func testProofMatchesTheMacs() {
        let ask = CommandAsk(id: "tc_01TEST", command: "echo \"héllo\"\nls", folder: "~/Téléchargements",
                             why: "", expires: 1_800_000_000, mac: mac)
        let key = String(repeating: "ab", count: 32)
        XCTAssertEqual(ask.proof(key: key), "5c7e160a7af3dc5c1b2f0e7558ebac6e23ba454e93a963d9873aecd65b361dc4")
        XCTAssertEqual(CommandProof.login(key: key, mac: "MAC-1"),
                       "ea5ad01dfd2df1a2b7c00e46231c3f38ea4ee75c287b9d389e154d860d2f0b37")
        var other = ask
        other.command += " "
        XCTAssertNotEqual(ask.proof(key: key), other.proof(key: key))
    }

    /// The same case planloop's `mac_command.rs` tests.
    func testChatProofMatchesTheMacs() {
        let ok = ChatOk(chat: "conv_01TEST", mac: "MAC-1", at: 1_800_000_000)
        XCTAssertEqual(ok.until, 1_802_592_000, "30 days")
        XCTAssertEqual(ok.proof(key: String(repeating: "ab", count: 32)),
                       "8e72b96560a97ec93350351d1cd58532c25301ffcb9d10d80975ae9f03382b6f")
    }

    func testOnlyAnOrdinaryCommandOffersTheWholeChat() throws {
        let plain = try XCTUnwrap(CommandAsk(tool: "mac.run", args: args { $0["whole_chat"] = .bool(true) }))
        XCTAssertTrue(plain.wholeChat)
        XCTAssertNil(plain.riskNote)
        let risky = try XCTUnwrap(CommandAsk(tool: "mac.run", args: args {
            $0["whole_chat"] = .bool(true)
            $0["risk"] = .string("deletes")
        }))
        XCTAssertFalse(risky.wholeChat)
        XCTAssertEqual(risky.riskNote, "This deletes something.")
        XCTAssertNotNil(CommandAsk(tool: "mac.run", args: args { $0["risk"] = .string("something new") })?.riskNote)
    }

    /// What the program that runs a command reads: planloop's `asks` and `ChatFile`.
    func testTheMacKeepsItsOwnAnswers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let answers = MacAnswers(folder: folder)
        XCTAssertEqual(answers.ask, .every)
        try answers.setAsk(.risky)
        XCTAssertEqual(answers.ask, .risky)
        func file(_ name: String) throws -> [String: JSONValue]? {
            try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: folder.appendingPathComponent(name))).objectValue
        }
        XCTAssertEqual(try file("asks.json"), ["ask": .string("risky")])
        try answers.keep(ChatOk(chat: "conv_1", mac: "MAC-1", at: 5))
        XCTAssertEqual(try file("chats/conv_1.json")?["mac"], .string("MAC-1"))
        XCTAssertEqual(try file("chats/conv_1.json")?["at"], .number(5))
        try answers.forget("conv_1", at: 9)
        XCTAssertEqual(try file("chats/conv_1.json"), ["off": .number(9)])
        XCTAssertThrowsError(try answers.forget("../asks", at: 9))
    }

    func testReadsTheWholeRequest() throws {
        let ask = try XCTUnwrap(CommandAsk(tool: "mac.run", args: args()))
        XCTAssertEqual(ask.command, "df -h /")
        XCTAssertEqual(ask.mac, CommandAsk.Mac(id: "MAC-1", name: "Studio", login: "sam", sameLogin: true))
        XCTAssertEqual(ask.question, "Run this on Studio?")
        XCTAssertEqual(ask.place, "In the home folder of sam")
        let note = try XCTUnwrap(ask.readNote)
        XCTAssertTrue(note.contains("example.com") && note.contains("your email"), note)
        XCTAssertNil(CommandAsk(tool: "mac.run", args: args { $0["read"] = nil })?.readNote)
    }

    func testARequestWithAPartMissingCantBeAllowed() {
        for part in ["id", "command", "folder", "expires", "mac"] {
            XCTAssertNil(CommandAsk(tool: "mac.run", args: args { $0[part] = nil }), part)
        }
        XCTAssertNil(CommandAsk(tool: "contacts.create", args: args()))
    }

    func testTheCardCarriesIt() throws {
        let json = #"{"id":"ap_1","kind":"tool","tool":"mac.run","label":"Run on Studio: df -h /","conv":"c_1","state":"pending","args":{"id":"tc_1","command":"df -h /","folder":"~","why":"x","expires":1800000000,"mac":{"id":"MAC-1","name":"Studio","login":"sam","same_login":false}}}"#
        let approval = try JSONDecoder().decode(PlanloopApproval.self, from: Data(json.utf8)).approval
        XCTAssertEqual(approval.kind, .tool)
        XCTAssertEqual(approval.command?.command, "df -h /")
        XCTAssertEqual(approval.deed?.kind, .runCommand)
        XCTAssertEqual(approval.deed?.name, "df -h /")
        XCTAssertEqual(approval.title, "Running a command on your Mac")
    }

    func testWhoCanAllowIt() {
        let link = CommandLink(mac: "MAC-1", name: "Studio", key: String(repeating: "0a", count: 32))
        let ask = CommandAsk(id: "tc_1", command: "ls", why: "", expires: 1, mac: mac)
        XCTAssertEqual(ask.way(thisDevice: "MAC-1", links: []), .here)
        XCTAssertEqual(ask.way(thisDevice: "PHONE", links: []), .notFromHere)
        XCTAssertEqual(ask.way(thisDevice: "PHONE", links: [link]), .linked(key: link.key))
        var same = ask
        same.mac.sameLogin = true
        XCTAssertEqual(same.way(thisDevice: "PHONE", links: []), .agent)
    }

    func testTheCodeOnTheMacsScreen() {
        let link = CommandLink(mac: "0B1E2D3C-AAAA", name: "Sam\u{2019}s Mac & more", key: CommandProof.newKey())
        XCTAssertEqual(CommandLink(link: link.link), link)
        XCTAssertEqual(ScannedCode(link.link), .commands(link))
        // It never pairs, and a pairing link never allows commands.
        XCTAssertNil(PairingLink(link.link))
        XCTAssertNil(CommandLink(link: "kip://pair?url=http%3A%2F%2F100.64.0.7%3A7878&code=abcd1234"))
        XCTAssertNil(CommandLink(link: "kip://commands?mac=0B1E2D3C-AAAA&name=x&key=short"))
    }

    func testTheOrderHoldsWhatWasShownHere() throws {
        let job = try JSONDecoder().decode(MacJob.self, from: Data(#"{"type":"run","id":"tc_1","ask":{"id":"tc_1","mac":"MAC-1","command":"ls /","folder":"~","expires":5},"proofs":{}}"#.utf8))
        let shown = CommandAsk(id: "tc_1", command: "ls", why: "", expires: 5, mac: mac)
        let log = URL(fileURLWithPath: "/tmp/ran.jsonl")
        let order = try XCTUnwrap(MacOrder(job: job, thisMac: "MAC-1", allowedHere: shown, linked: [],
                                           loginKey: nil, log: log, protect: [], ports: [7878]))
        let line = try order.line()
        XCTAssertEqual(line.last, 0x0A)
        XCTAssertEqual(line.filter { $0 == 0x0A }.count, 1)
        let o = try JSONDecoder().decode(JSONValue.self, from: line).objectValue
        // What the agent wants and what the screen showed go along apart; the program compares them.
        XCTAssertEqual(o?["ask"]?.objectValue?["command"], .string("ls /"))
        XCTAssertEqual(o?["allowed_here"]?.objectValue?["command"], .string("ls"))
        XCTAssertNil(o?["chat_proofs"], "left out, not null")
        XCTAssertNil(MacOrder(job: MacJob(type: "check", id: "tc_1"), thisMac: "MAC-1", allowedHere: shown,
                              linked: [], loginKey: nil, log: log, protect: [], ports: []))
    }

    func testTheOrderPassesTheChatsAnswerAlong() throws {
        let job = try JSONDecoder().decode(MacJob.self, from: Data(#"{"type":"run","id":"tc_1","ask":{"id":"tc_1","mac":"MAC-1","command":"ls","folder":"~","expires":5},"proofs":{},"chat":"conv_1","chat_ok":{"chat":"conv_1","mac":"MAC-1","at":1,"until":2},"chat_proofs":{"agent":"ab"}}"#.utf8))
        let order = try XCTUnwrap(MacOrder(job: job, thisMac: "MAC-1", allowedHere: nil, linked: [], loginKey: nil,
                                           log: URL(fileURLWithPath: "/tmp/ran.jsonl"), protect: [], ports: []))
        let o = try JSONDecoder().decode(JSONValue.self, from: order.line()).objectValue
        XCTAssertEqual(o?["chat"], .string("conv_1"))
        XCTAssertEqual(o?["chat_ok"]?.objectValue?["until"], .number(2))
        XCTAssertEqual(o?["chat_proofs"]?.objectValue?["agent"], .string("ab"))
    }

    func testTheRecord() {
        let ran = RanCommand.list("""
        {"id":"tc_1","at":"2026-12-24T20:00:00Z","state":"started","command":"ls","folder":"~","allowed_on":"this Mac"}
        {"id":"tc_1","at":"2026-12-24T20:00:01Z","state":"done","exit":0,"ms":12}
        not a line
        {"id":"tc_2","at":"2026-12-24T20:01:00Z","state":"started","command":"sleep 60","folder":"~","allowed_on":"iPhone"}
        """)
        XCTAssertEqual(ran.map(\.command), ["sleep 60", "ls"])
        XCTAssertEqual(ran.map(\.outcome), ["Didn\u{2019}t finish", "Worked"])
    }
}

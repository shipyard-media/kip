import XCTest
@testable import KipKit
@testable import MessagesReading

/// Reading the Messages history: people, numbers and messages here are all made up.
final class MessagesReadingTests: XCTestCase {
    private static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    // MARK: The words inside a message

    /// The bytes macOS keeps a message's text in.
    private func archive(_ text: String, class name: String = "NSAttributedString") -> Data {
        func length(_ n: Int) -> [UInt8] {
            if n < 0x80 { return [UInt8(n)] }
            if n < 0x8000 { return [0x81, UInt8(n & 0xFF), UInt8(n >> 8)] }
            return [0x82, UInt8(n & 0xFF), UInt8((n >> 8) & 0xFF), UInt8((n >> 16) & 0xFF), UInt8(n >> 24)]
        }
        func new(_ s: String) -> [UInt8] { [0x84] + length(s.utf8.count) + Array(s.utf8) }
        var b: [UInt8] = [4, 11]
        b += Array("streamtyped".utf8)
        b += [0x81, 0xE8, 0x03]
        b += new("@")
        b += [0x84, 0x84]
        b += new(name)
        b += [0, 0x84]
        b += new("NSObject")
        b += [0, 0x85, 0x92, 0x84, 0x84]
        b += new("NSString")
        b += [1, 0x94]
        b += new("+")
        b += length(text.utf8.count)
        b += Array(text.utf8)
        b += [0x86, 0x86]
        return Data(b)
    }

    func testTheWordsComeOutOfTheArchive() {
        for text in ["Hi", "Dinner at Café Größe? 🎉", String(repeating: "long ", count: 60), String(repeating: "x", count: 40_000)] {
            XCTAssertEqual(TypedStream.string(in: archive(text)), text)
        }
        XCTAssertNil(TypedStream.string(in: archive("Hi", class: "NSTask")), "only text, whatever it names")
        XCTAssertNil(TypedStream.string(in: Data()))
        let whole = archive("Dinner Friday")
        for n in 0..<(whole.count - 2) { XCTAssertNil(TypedStream.string(in: whole.prefix(n)), "cut at \(n)") }
    }

    func testBrokenArchivesNeverStopIt() {
        let whole = [UInt8](archive("Dinner Friday"))
        for i in whole.indices {
            for value: UInt8 in [0x00, 0x7F, 0x81, 0x82, 0x84, 0x92, 0xFF] {
                var changed = whole
                changed[i] = value
                _ = TypedStream.string(in: Data(changed))
            }
        }
    }

    // MARK: Codes

    private struct Case: Decodable {
        var from: String?
        var text: String
        var want: String?
    }

    /// The same cases scripts/test-messages.py tries with the same patterns.
    func testSignInCodesAreHidden() throws {
        let file = Self.repo.appendingPathComponent("scripts/messages-code-cases.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: file))
        XCTAssertGreaterThan(cases.count, 20)
        for c in cases {
            let (text, hid) = CodeHider.hide(in: c.text, sender: c.from)
            XCTAssertEqual(text, c.want ?? c.text)
            XCTAssertEqual(hid, c.want != nil, c.text)
        }
    }

    func testEveryPatternCompiles() {
        for p in [CodeHider.certain, CodeHider.maybe, CodeHider.warning, CodeHider.autofill, CodeHider.digits, CodeHider.mixed, CodeHider.linkCue, CodeHider.link] {
            XCTAssertNoThrow(try NSRegularExpression(pattern: p, options: [.caseInsensitive]), p)
        }
    }

    // MARK: Numbers

    func testTheSameNumberWrittenDifferently() {
        XCTAssertTrue(MessagesAddress.same("(555) 010-0123", "+15550100123"))
        XCTAssertTrue(MessagesAddress.same("07700 900123", "+447700900123"))
        XCTAssertTrue(MessagesAddress.same("Sam@Example.com", "sam@example.com"))
        XCTAssertFalse(MessagesAddress.same("+15550100123", "+15550100124"))
        XCTAssertFalse(MessagesAddress.same("24273", "+15550124273"), "a short number is only itself")
        XCTAssertFalse(MessagesAddress.same("", ""))
    }

    // MARK: A made-up history

    #if os(macOS)
    /// Writes the history scripts/test-messages.py tests its queries on, and opens it.
    private func madeUpHistory() throws -> MessagesArchive {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("chat.db").path
        let python = "/usr/bin/python3"
        guard FileManager.default.isExecutableFile(atPath: python) else { throw XCTSkip("needs python3") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = [Self.repo.appendingPathComponent("scripts/test-messages.py").path, "--make", path]
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        return MessagesArchive(path: path)
    }

    func testConversationsLatestFirst() throws {
        let history = try madeUpHistory()
        let answer = history.answer(.chats(ChatsQuery()))
        XCTAssertNil(answer.problem)
        XCTAssertEqual(answer.chats.map(\.id), ["any;-;+15550100123", "any;-;+15550100125", "SMS;-;24273", "any;+;chat100200300"],
                       "one person's iMessage and SMS are one conversation")
        let club = try XCTUnwrap(answer.chats.last)
        XCTAssertTrue(club.isGroup)
        XCTAssertEqual(club.name, "Book Club")
        XCTAssertEqual(club.addresses, ["+15550100123", "+15550100124", "sam@example.com"])
        XCTAssertEqual(answer.chats.map(\.filtered), [false, false, true, false])

        let one = history.answer(.chats(ChatsQuery(addresses: ["(555) 010-0125"], limit: 1)))
        XCTAssertEqual(one.chats.map(\.id), ["any;-;+15550100125"])
        XCTAssertTrue(history.answer(.chats(ChatsQuery(limit: 1))).more)
    }

    func testOneConversation() throws {
        let history = try madeUpHistory()
        let answer = history.answer(.read(ReadQuery(chat: "any;-;+15550100123", limit: 50)))
        XCTAssertEqual(answer.messages.map(\.id), ["S1", "D1", "D2", "D3", "D4", "D5", "D6", "D7", "O2"])
        let by = Dictionary(uniqueKeysWithValues: answer.messages.map { ($0.id, $0) })
        XCTAssertEqual(by["S1"]?.text, "old plain text")
        XCTAssertEqual(by["S1"]?.service, "SMS")
        XCTAssertEqual(by["D1"]?.text, "Dinner Friday at 7?")
        XCTAssertEqual(by["D1"]?.from, "+15550100123")
        XCTAssertEqual(by["D2"]?.isFromMe, true)
        XCTAssertNil(by["D2"]?.from)
        XCTAssertEqual(by["D2"]?.reactions, [.init(symbol: "👍", from: "+15550100123")], "one each, and the last one counts")
        XCTAssertEqual(by["D1"]?.reactions, [.init(symbol: "🎉", from: nil)], "one that was taken back is gone")
        XCTAssertEqual(by["D3"]?.text, "")
        XCTAssertEqual(by["D3"]?.attachments, [.init(name: "menu.pdf", type: "application/pdf", bytes: 48213)])
        XCTAssertEqual(by["D4"]?.edited, true)
        XCTAssertEqual(by["D5"]?.unsent, true)
        XCTAssertEqual(by["D6"]?.unreadable, true)

        let latest = history.answer(.read(ReadQuery(chat: "any;-;+15550100123", limit: 2)))
        XCTAssertEqual(latest.messages.map(\.id), ["D7", "O2"])
        XCTAssertTrue(latest.more)
        XCTAssertNotNil(history.answer(.read(ReadQuery(chat: "any;-;nobody"))).problem)
    }

    func testCodesStayInTheReader() throws {
        let history = try madeUpHistory()
        let bank = history.answer(.read(ReadQuery(chat: "SMS;-;24273")))
        XCTAssertEqual(bank.messages.first?.text, "Your Example Bank code is [code hidden]. Never share it.")
        XCTAssertEqual(bank.messages.first?.hidCode, true)
        XCTAssertTrue(history.answer(.search(SearchQuery(text: "481920"))).messages.isEmpty, "searching isn't a way to guess one")
    }

    func testSearch() throws {
        let history = try madeUpHistory()
        XCTAssertEqual(history.answer(.search(SearchQuery(text: "cafe"))).messages.map(\.id), ["D4"], "without the accent")
        XCTAssertEqual(history.answer(.search(SearchQuery(text: "see you"))).messages.map(\.id), ["O2", "O1"])
        XCTAssertEqual(history.answer(.search(SearchQuery(text: "see you", chat: "any;-;+15550100125"))).messages.map(\.id), ["O1"])
    }

    func testWhetherATextWentOut() throws {
        let history = try madeUpHistory()
        let start = Date(timeIntervalSinceReferenceDate: 819_000_000)
        func sent(_ address: String, _ text: String = "See you at 6") -> SentState? {
            history.answer(.sent(SentQuery(text: text, since: start.addingTimeInterval(59 * 60), address: address))).sent
        }
        XCTAssertEqual(sent("+15550100123"), SentState(outcome: .delivered, service: "iMessage"))
        XCTAssertEqual(sent("+15550100125")?.outcome, .failed)
        XCTAssertEqual(sent("+15550100123", "Something else")?.outcome, .notFound)
        XCTAssertEqual(sent("+15550100199")?.outcome, .notFound)
    }

    func testNoHistoryAndNoAccess() throws {
        XCTAssertEqual(MessagesArchive(path: "/nonexistent/chat.db").answer(.status).access, .empty)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertEqual(MessagesArchive(path: file.path).answer(.chats(ChatsQuery())).access, .denied)
    }

    func testTheReaderGoesByTheOutermostApp() {
        let inside = URL(fileURLWithPath: "/Applications/Kip.app/Contents/Helpers/Kip Messages.app/Contents/MacOS/Kip Messages")
        XCTAssertEqual(MessagesReader.hostApp(of: inside)?.lastPathComponent, "Kip.app")
        XCTAssertNil(MessagesReader.hostApp(of: URL(fileURLWithPath: "/usr/local/bin/kip-connections")))
        XCTAssertEqual(MessagesReader.serviceName(host: "com.example.Kip"), "com.example.Kip.Messages")
        XCTAssertNotNil(MessagesReader.signedBy(team: "ABCDE12345"))
        XCTAssertNil(MessagesReader.signedBy(team: "\" or true"), "a team is ten letters and digits")
    }
    #endif
}

import Foundation
import XCTest
@testable import KipKit
#if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#endif

/// Stands in for your Mac: records what Kip uploads and sends, and can be told to fail.
final class AttachmentAgent: AgentService, @unchecked Sendable {
    private let lock = NSLock()
    private var _uploads: [String] = []
    private var _sent: [(text: String, attachments: [String])] = []
    var failUploadsNamed: Set<String> = []
    var failSends = false

    var uploads: [String] { lock.withLock { _uploads } }
    var sent: [(text: String, attachments: [String])] { lock.withLock { _sent } }

    func health() async throws -> AgentHealth {
        AgentHealth(name: "planloop", version: nil, apiVersion: 1, capabilities: ["attachments"])
    }
    func conversations() async throws -> [ConversationSummary] { [] }
    func createConversation() async throws -> String { "conv_new" }
    func history(_ conv: String) async throws -> ConversationHistory { ConversationHistory(id: conv, messages: []) }
    func send(_ text: String, to conv: String) async throws -> String {
        try await send(text, attachments: [], to: conv)
    }
    func send(_ text: String, attachments: [String], to conv: String) async throws -> String {
        if failSends { throw AgentError.unreachable("Offline.") }
        lock.withLock { _sent.append((text, attachments)) }
        return "run_1"
    }
    func upload(_ attachment: OutgoingAttachment, to conv: String) async throws -> Attachment {
        if failUploadsNamed.contains(attachment.name) { throw AgentError.attachmentTooLarge }
        lock.withLock { _uploads.append(attachment.name) }
        return Attachment(id: "att_\(attachment.name.filter(\.isLetter))", name: attachment.name, type: attachment.type,
                          size: attachment.data.count, kind: attachment.kind, path: ".kip/uploads/\(attachment.name)")
    }
    func attachmentData(_ id: String, in conv: String) async throws -> Data { Data("bytes of \(id)".utf8) }
    func cancel(run: String) async throws {}
    func approvals() async throws -> [Approval] { [] }
    func approve(_ id: String) async throws {}
    func deny(_ id: String) async throws {}
    func answer(_ id: String, with text: String) async throws {}
    func events() -> AsyncStream<AgentStreamUpdate> { AsyncStream { $0.finish() } }
}

@MainActor
final class AttachmentTests: XCTestCase {
    private func file(_ name: String, _ text: String = "hello") -> OutgoingAttachment {
        OutgoingAttachment(name: name, type: "text/plain", kind: .file, data: Data(text.utf8))
    }

    func testAttachmentMessageIdentifiesKip() async throws {
        StubProtocol.reset(reply: #"{"run":"r_1"}"#)
        let run = try await StubProtocol.agent().send("a photo", attachments: ["att_1"], to: "c_1")
        XCTAssertEqual(run, "r_1")
        let request = try XCTUnwrap(StubProtocol.seen().first)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(request.body.utf8)) as? [String: Any])
        XCTAssertEqual(body["client"] as? String, "kip")
        XCTAssertEqual(body["content"] as? String, "a photo")
        XCTAssertEqual(body["attachments"] as? [String], ["att_1"])
    }

    func testAPhotoOnlyMessageUploadsThenSendsTheIds() async {
        let agent = AttachmentAgent()
        let store = ChatStore(service: agent)
        let photo = OutgoingAttachment(name: "Photo.jpg", type: "image/jpeg", kind: .image, data: Data([1, 2, 3]),
                                       thumbnail: Data([9]))
        let conv = await store.send("  ", attachments: [photo], in: nil)
        XCTAssertEqual(conv, "conv_new")
        XCTAssertEqual(agent.uploads, ["Photo.jpg"])
        XCTAssertEqual(agent.sent.first?.text, "")
        XCTAssertEqual(agent.sent.first?.attachments, ["att_Photojpg"])
        let message = store.messages["conv_new"]?.last
        XCTAssertEqual(message?.status, .sent)
        XCTAssertEqual(message?.attachments.map(\.id), ["att_Photojpg"])
        XCTAssertEqual(message?.attachments.first?.path, ".kip/uploads/Photo.jpg")
        // The preview made on this device stays with the uploaded photo.
        XCTAssertEqual(store.thumbnails["att_Photojpg"], Data([9]))
        // A conversation that starts with only a photo is named after it.
        XCTAssertEqual(store.conversations.first?.title, "Photo.jpg")
    }

    func testTryAgainUploadsOnlyWhatDidntArrive() async {
        let agent = AttachmentAgent()
        agent.failUploadsNamed = ["b.txt"]
        let store = ChatStore(service: agent)
        await store.send("Two files", attachments: [file("a.txt"), file("b.txt")], in: "c")
        let failed = store.messages["c"]!.last!
        guard case .failed(let why) = failed.status else { return XCTFail("expected a failure") }
        XCTAssertTrue(why.contains("too big"), why)
        XCTAssertEqual(failed.attachments.map(\.isLocal), [false, true])
        XCTAssertTrue(agent.sent.isEmpty)

        agent.failUploadsNamed = []
        await store.retry(failed, in: "c")
        XCTAssertEqual(agent.uploads, ["a.txt", "b.txt"])
        XCTAssertEqual(agent.sent.first?.attachments, ["att_atxt", "att_btxt"])
        XCTAssertEqual(store.messages["c"]?.count, 1)
        XCTAssertEqual(store.messages["c"]?.last?.status, .sent)
    }

    func testAMessageWithNothingInItIsntSent() async {
        let agent = AttachmentAgent()
        let store = ChatStore(service: agent)
        let conv = await store.send(" \n", in: "c")
        XCTAssertEqual(conv, "c")
        XCTAssertNil(store.messages["c"])
        XCTAssertTrue(agent.sent.isEmpty)
    }

    func testAttachingDependsOnYourMac() async {
        let store = ChatStore(service: AttachmentAgent())
        XCTAssertFalse(store.canAttach)
        await store.refresh()
        XCTAssertTrue(store.canAttach)
    }

    func testHistoryCarriesAttachments() throws {
        let json = """
        {"id": "conv_1", "messages": [
          {"seq": 1, "ts": "2026-12-18T02:04:36Z", "run": "r_1", "role": "user", "content": "",
           "attachments": [{"id": "att_1", "name": "Receipt.pdf", "type": "application/pdf", "size": 2048,
                            "kind": "file", "path": ".kip/uploads/Receipt.pdf"},
                           {"id": "att_2", "name": "Photo.jpg", "type": "image/jpeg", "size": 10}]},
          {"seq": 2, "role": "assistant", "content": "Got them."}
        ]}
        """
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.messages.first?.text, "")
        XCTAssertEqual(history.messages.first?.attachments.map(\.name), ["Receipt.pdf", "Photo.jpg"])
        XCTAssertEqual(history.messages.first?.attachments.last?.kind, .image)
        XCTAssertEqual(history.messages.last?.attachments, [])
    }

    func testVideosAndKindsKipDoesntKnowYetDecode() throws {
        let json = """
        [{"id": "a", "name": "Clip.mp4", "type": "video/mp4", "size": 9, "kind": "video"},
         {"id": "b", "name": "Song.m4a", "type": "audio/mp4", "size": 9, "kind": "audio"},
         {"id": "c", "name": "Clip.mov", "type": "video/quicktime", "size": 9}]
        """
        let list = try JSONDecoder().decode([Attachment].self, from: Data(json.utf8))
        XCTAssertEqual(list.map(\.kind), [.video, .file, .video])
        XCTAssertTrue(list[0].isVideo)
        XCTAssertEqual(Attachment(id: "x", name: "", type: "video/mp4", size: 1, kind: .video).displayName, "Video")
    }

    func testTheAgentsFilesArriveAsTheirOwnMessage() {
        let event = AgentEvent.decode("""
        {"type": "file", "conv": "c", "run": "run_1", "tc": "tc_1", "content": "Here is the page.",
         "attachments": [{"id": "att_9", "name": "example.com.png", "type": "image/png", "size": 2048,
                          "kind": "image", "path": ".screenshots/example.com.png"}]}
        """)
        guard case .file(let conv, let run, let tc, let text, let attachments)? = event else {
            return XCTFail("\(String(describing: event))")
        }
        XCTAssertEqual([conv, run, tc, text], ["c", "run_1", "tc_1", "Here is the page."])
        XCTAssertEqual(attachments.first?.name, "example.com.png")
        // A file event with nothing in it is not shown.
        XCTAssertNil(AgentEvent.decode(#"{"type": "file", "conv": "c", "attachments": []}"#))

        let store = ChatStore(service: AttachmentAgent())
        store.apply(.message(conv: "c", run: "run_1", delta: "Taking a look", content: nil))
        store.apply(event!)
        store.apply(event!)
        store.apply(.message(conv: "c", run: "run_1", delta: nil, content: "That's the home page."))
        let list = store.messages["c"] ?? []
        // Before the reply it came with, as your Mac's history has it, and only once.
        XCTAssertEqual(list.map(\.text), ["Here is the page.", "That's the home page."])
        XCTAssertEqual(list.first?.role, .assistant)
        XCTAssertEqual(list.first?.attachments.map(\.id), ["att_9"])
    }

    func testHistoryCarriesWhatTheAgentSent() throws {
        let json = """
        {"id": "conv_1", "messages": [
          {"seq": 1, "role": "user", "content": "Screenshot example.com"},
          {"seq": 4, "run": "r_1", "role": "assistant", "content": "Here is the page.",
           "attachments": [{"id": "att_3", "name": "example.com.png", "type": "image/png", "size": 10, "kind": "image"}]},
          {"seq": 5, "run": "r_1", "role": "assistant", "content": "Done."}
        ]}
        """
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.messages.map(\.role), [.user, .assistant, .assistant])
        XCTAssertEqual(history.messages[1].attachments.first?.isImage, true)
    }

    func testBigVideosWaitUntilOpened() async {
        let store = ChatStore(service: AttachmentAgent())
        let big = Attachment(id: "att_v", name: "Long.mp4", type: "video/mp4",
                             size: AttachmentLimits.videoPreviewBytes + 1, kind: .video)
        await store.loadPreview(of: big, in: "c")
        XCTAssertNil(store.thumbnails["att_v"])
    }

    func testNamesStayApart() {
        XCTAssertEqual(AttachmentNames.unique("Photo.jpg", among: []), "Photo.jpg")
        XCTAssertEqual(AttachmentNames.unique("Photo.jpg", among: ["photo.jpg"]), "Photo 2.jpg")
        XCTAssertEqual(AttachmentNames.unique("Photo.jpg", among: ["Photo.jpg", "Photo 2.jpg"]), "Photo 3.jpg")
        XCTAssertEqual(AttachmentNames.unique("Makefile", among: ["Makefile"]), "Makefile 2")
        XCTAssertEqual(AttachmentNames.clean("/Users/todd/Desktop/notes.txt", fallback: "File"), "notes.txt")
        XCTAssertEqual(AttachmentNames.clean("..", fallback: "File"), "File")
        XCTAssertEqual(AttachmentNames.clean(nil, fallback: "Photo"), "Photo")
    }

    func testUploadNamesAreEscaped() {
        let url = AgentClient.withName("a+b c/é.txt", URL(string: "http://mac:7878/v1/conversations/c/attachments")!)
        XCTAssertEqual(url.absoluteString, "http://mac:7878/v1/conversations/c/attachments?name=a%2Bb%20c%2F%C3%A9.txt")
    }

    func testRefusalsAreInPlainWords() throws {
        let url = URL(string: "http://mac:7878/")!
        func refusal(_ status: Int, _ body: String) -> AgentError? {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            do {
                try AgentClient.check(response, body: Data(body.utf8))
                return nil
            } catch {
                return error as? AgentError
            }
        }
        XCTAssertEqual(refusal(413, ""), .attachmentTooLarge)
        XCTAssertEqual(refusal(413, #"{"error":"too big","code":"too_large"}"#), .attachmentTooLarge)
        XCTAssertEqual(refusal(415, #"{"error":"looks like a key","code":"secret_file"}"#), .attachmentPrivate)
        XCTAssertEqual(refusal(400, #"{"error":"the file is empty","code":"empty"}"#), .attachmentEmpty)
        for error in [AgentError.attachmentTooLarge, .attachmentPrivate, .attachmentEmpty, .attachmentsUnsupported] {
            let words = error.localizedDescription.lowercased()
            for part in ["planloop", "exeat", "sandbox", "413", "415"] {
                XCTAssertFalse(words.contains(part), words)
            }
        }
    }

    #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
    /// A big JPEG with a location in it, the way a phone's camera writes one.
    private func cameraPhoto(width: Int, height: Int) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let out = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil))
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 33.66, kCGImagePropertyGPSLatitudeRef: "N",
                                    kCGImagePropertyGPSLongitude: 118.0, kCGImagePropertyGPSLongitudeRef: "W"]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGPSDictionary: gps] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return out as Data
    }

    private func properties(_ data: Data) -> [CFString: Any] {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!
        return CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
    }

    func testPhotosAreShrunkAndLoseTheirLocation() throws {
        let original = try cameraPhoto(width: 4032, height: 3024)
        XCTAssertNotNil(properties(original)[kCGImagePropertyGPSDictionary])
        let prepared = try AttachmentPreparer.prepare(data: original, filename: "IMG_0001.HEIC", type: .heic)
        XCTAssertEqual(prepared.kind, .image)
        XCTAssertEqual(prepared.type, "image/jpeg")
        XCTAssertEqual(prepared.name, "IMG_0001.jpg")
        let props = properties(prepared.data)
        XCTAssertNil(props[kCGImagePropertyGPSDictionary])
        XCTAssertEqual(props[kCGImagePropertyPixelWidth] as? Int, 2048)
        XCTAssertEqual(props[kCGImagePropertyPixelHeight] as? Int, 1536)
        XCTAssertNotNil(prepared.thumbnail)
    }

    func testDocumentsAreSentAsTheyAre() throws {
        let pdf = Data("%PDF-1.4 not really".utf8)
        let prepared = try AttachmentPreparer.prepare(data: pdf, filename: "Lease.pdf", type: .pdf)
        XCTAssertEqual(prepared.kind, .file)
        XCTAssertEqual(prepared.type, "application/pdf")
        XCTAssertEqual(prepared.data, pdf)
        XCTAssertThrowsError(try AttachmentPreparer.prepare(data: Data(), filename: "empty.txt", type: .plainText)) {
            XCTAssertEqual($0 as? AttachmentProblem, .empty("empty.txt"))
        }
        let big = Data(count: AttachmentLimits.fileBytes + 1)
        XCTAssertThrowsError(try AttachmentPreparer.prepare(data: big, filename: "disk.img", type: .diskImage)) {
            XCTAssertEqual($0 as? AttachmentProblem, .tooLarge("disk.img"))
        }
    }
    #endif
}

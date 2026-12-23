import XCTest
@testable import KipKit

final class AssetsTests: XCTestCase {
    // MARK: Decoding GET /v1/conversations/{id}/assets

    static let payload = #"""
    {
      "conversation_id": "conv_1",
      "media_and_files": [
        {
          "id": "asset_1",
          "kind": "image",
          "source": "upload",
          "name": "receipt.png",
          "mime_type": "image/png",
          "size_bytes": 12345,
          "relative_path": ".kip/uploads/receipt.png",
          "absolute_path": "/Users/sam/Project/.kip/uploads/receipt.png",
          "url": "/v1/conversations/conv_1/attachments/att_1",
          "message_id": "msg_1",
          "run_id": "run_1",
          "created_at": "2026-12-21T20:00:00Z"
        },
        {
          "id": "asset_2",
          "kind": "pdf",
          "source": "generated",
          "name": "report.pdf",
          "mime_type": null,
          "size_bytes": null,
          "relative_path": null,
          "absolute_path": null,
          "url": null,
          "message_id": null,
          "run_id": null,
          "created_at": "2026-12-21T19:00:00.123-08:00"
        },
        { "id": "asset_3", "kind": "file", "source": "workspace", "name": "notes.md", "created_at": "2026-12-21T18:00:00Z" }
      ],
      "links": [
        {
          "id": "link_1",
          "url": "https://github.com/shipyard-media/kip/pull/31",
          "domain": "github.com",
          "title": "Inspector PR",
          "sender": "assistant",
          "message_id": "msg_2",
          "run_id": "run_1",
          "created_at": "2026-12-21T20:01:00Z"
        },
        { "id": "link_2", "url": "https://example.com/", "domain": "example.com", "title": null, "sender": "user",
          "message_id": null, "run_id": null, "created_at": "2026-12-21T17:00:00Z" }
      ]
    }
    """#

    func testDecodesTheAssetsPayload() throws {
        let assets = try JSONDecoder().decode(ConversationAssets.self, from: Data(Self.payload.utf8))
        XCTAssertEqual(assets.conversationID, "conv_1")
        XCTAssertEqual(assets.mediaAndFiles.map(\.id), ["asset_1", "asset_2", "asset_3"])
        XCTAssertEqual(assets.links.map(\.id), ["link_1", "link_2"])

        let receipt = assets.mediaAndFiles[0]
        XCTAssertEqual(receipt.kind, .image)
        XCTAssertEqual(receipt.source, .upload)
        XCTAssertEqual(receipt.name, "receipt.png")
        XCTAssertEqual(receipt.mimeType, "image/png")
        XCTAssertEqual(receipt.sizeBytes, 12345)
        XCTAssertEqual(receipt.relativePath, ".kip/uploads/receipt.png")
        XCTAssertEqual(receipt.absolutePath, "/Users/sam/Project/.kip/uploads/receipt.png")
        XCTAssertEqual(receipt.url, "/v1/conversations/conv_1/attachments/att_1")
        XCTAssertEqual(receipt.messageID, "msg_1")
        XCTAssertEqual(receipt.runID, "run_1")
        XCTAssertEqual(receipt.createdAt, Timestamp.date("2026-12-21T20:00:00Z"))
        XCTAssertNotNil(receipt.createdAt)
        XCTAssertEqual(receipt.category, .image)
        XCTAssertEqual(receipt.attachmentID, "att_1")
        XCTAssertEqual(receipt.sizeText, ByteCountFormatter.string(fromByteCount: 12345, countStyle: .file))
        // In a hidden folder: fetched as an attachment, never from the project folder.
        XCTAssertNil(receipt.projectPath)

        let report = assets.mediaAndFiles[1]
        XCTAssertEqual(report.kind, .pdf)
        XCTAssertEqual(report.source, .generated)
        XCTAssertNil(report.mimeType)
        XCTAssertNil(report.sizeBytes)
        XCTAssertNil(report.sizeText)
        XCTAssertNil(report.relativePath)
        XCTAssertNil(report.absolutePath)
        XCTAssertNil(report.url)
        XCTAssertNil(report.messageID)
        XCTAssertNil(report.runID)
        XCTAssertNil(report.attachmentID)
        XCTAssertNotNil(report.createdAt)
        XCTAssertEqual(report.category, .pdf)

        let notes = assets.mediaAndFiles[2]
        XCTAssertEqual(notes.source, .workspace)
        XCTAssertNil(notes.mimeType)
        XCTAssertEqual(notes.category, .file)

        let pr = assets.links[0]
        XCTAssertEqual(pr.url, "https://github.com/shipyard-media/kip/pull/31")
        XCTAssertEqual(pr.domain, "github.com")
        XCTAssertEqual(pr.title, "Inspector PR")
        XCTAssertEqual(pr.sender, .assistant)
        XCTAssertEqual(pr.messageID, "msg_2")
        XCTAssertEqual(pr.runID, "run_1")
        XCTAssertEqual(pr.displayTitle, "Inspector PR")
        XCTAssertEqual(pr.destination, URL(string: "https://github.com/shipyard-media/kip/pull/31"))

        let home = assets.links[1]
        XCTAssertNil(home.title)
        XCTAssertEqual(home.sender, .user)
        XCTAssertNil(home.messageID)
        XCTAssertEqual(home.displayTitle, "example.com")
    }

    func testUnknownKindsSourcesAndSendersStillDecode() throws {
        let json = #"""
        {"media_and_files": [{"id": "a", "kind": "hologram", "source": "satellite", "name": "x.holo"}],
         "links": [{"id": "l", "url": "https://kip.example/a", "sender": "robot"}]}
        """#
        let assets = try JSONDecoder().decode(ConversationAssets.self, from: Data(json.utf8))
        XCTAssertNil(assets.conversationID)
        XCTAssertEqual(assets.mediaAndFiles.first?.kind, .other("hologram"))
        XCTAssertEqual(assets.mediaAndFiles.first?.kind.rawValue, "hologram")
        XCTAssertEqual(assets.mediaAndFiles.first?.source, .other("satellite"))
        XCTAssertEqual(assets.mediaAndFiles.first?.category, .file)
        XCTAssertEqual(assets.links.first?.sender, .other("robot"))
        // No domain sent: read from the address.
        XCTAssertEqual(assets.links.first?.domain, "kip.example")
    }

    func testOneMalformedItemIsLeftOutNotTheList() throws {
        let json = #"""
        {"conversation_id": "c",
         "media_and_files": [
            {"kind": "image", "name": "no id.png"},
            {"id": 42, "name": "number id"},
            "not an object",
            {"id": "ok", "kind": "image", "name": "fine.png", "size_bytes": "big", "created_at": 12},
            {"id": "ok2", "name": "fine.txt"}
         ],
         "links": [
            {"id": "nourl", "sender": "user"},
            {"id": "good", "url": "https://example.com/a", "sender": "user"},
            {"url": "https://example.com/b"}
         ]}
        """#
        let assets = try JSONDecoder().decode(ConversationAssets.self, from: Data(json.utf8))
        XCTAssertEqual(assets.mediaAndFiles.map(\.id), ["ok", "ok2"])
        // A field of the wrong type is left out, not the item.
        XCTAssertNil(assets.mediaAndFiles[0].sizeBytes)
        XCTAssertNil(assets.mediaAndFiles[0].createdAt)
        XCTAssertEqual(assets.links.map(\.id), ["good", "https://example.com/b"])
    }

    func testMissingOrWrongTypedListsAreEmpty() throws {
        let assets = try JSONDecoder().decode(ConversationAssets.self, from: Data(#"{"media_and_files": {"oops": 1}}"#.utf8))
        XCTAssertTrue(assets.isEmpty)
    }

    func testNameFallsBackToThePath() throws {
        let json = #"{"id": "a", "relative_path": "site/index.html"}"#
        let asset = try JSONDecoder().decode(ConversationAsset.self, from: Data(json.utf8))
        XCTAssertEqual(asset.name, "index.html")
        XCTAssertEqual(asset.kind, .file)
        XCTAssertEqual(asset.source, .other(""))
        XCTAssertTrue(asset.isHTMLPage)
    }

    func testKindFollowsTheTypeWhenMissing() throws {
        let image = try JSONDecoder().decode(ConversationAsset.self, from: Data(#"{"id": "a", "mime_type": "image/jpeg"}"#.utf8))
        XCTAssertEqual(image.kind, .image)
        let pdf = try JSONDecoder().decode(ConversationAsset.self, from: Data(#"{"id": "b", "mime_type": "application/pdf"}"#.utf8))
        XCTAssertEqual(pdf.kind, .pdf)
    }

    // MARK: What it is

    private func asset(_ name: String, mime: String?, kind: ConversationAsset.Kind = .file) -> ConversationAsset {
        ConversationAsset(id: name, kind: kind, source: .generated, name: name, mimeType: mime)
    }

    func testRecognizesHTMLPages() {
        XCTAssertTrue(asset("page", mime: "text/html").isHTMLPage)
        XCTAssertTrue(asset("page", mime: "text/html; charset=utf-8").isHTMLPage)
        XCTAssertTrue(asset("page", mime: "application/xhtml+xml").isHTMLPage)
        XCTAssertTrue(asset("index.html", mime: nil).isHTMLPage)
        XCTAssertTrue(asset("index.HTM", mime: "application/octet-stream").isHTMLPage)
        XCTAssertTrue(asset("index.xhtml", mime: "text/plain").isHTMLPage)
        XCTAssertFalse(asset("index.html", mime: "image/png").isHTMLPage)
        XCTAssertFalse(asset("notes.txt", mime: "text/plain").isHTMLPage)
        XCTAssertEqual(asset("index.html", mime: nil).category, .page)
        // The path says so when the name doesn't.
        let fromPath = ConversationAsset(id: "a", kind: .file, source: .workspace, name: "Forecast", relativePath: "site/index.html")
        XCTAssertTrue(fromPath.isHTMLPage)
    }

    func testRecognizesVideos() {
        XCTAssertTrue(asset("clip", mime: "video/mp4").isVideo)
        XCTAssertTrue(asset("clip.mov", mime: nil).isVideo)
        XCTAssertTrue(asset("clip.webm", mime: "application/octet-stream").isVideo)
        XCTAssertTrue(asset("Clip.M4V", mime: nil).isVideo)
        XCTAssertFalse(asset("song.mp3", mime: "audio/mpeg").isVideo)
        XCTAssertFalse(asset("clip.mov", mime: "text/html").isVideo)
        XCTAssertEqual(asset("clip.mov", mime: nil).category, .video)
        XCTAssertFalse(asset("clip.mov", mime: nil).isImage)
    }

    func testRecognizesImagesAndPDFs() {
        XCTAssertTrue(asset("shot", mime: "image/png").isImage)
        XCTAssertTrue(asset("shot.heic", mime: nil).isImage)
        XCTAssertTrue(asset("shot", mime: nil, kind: .image).isImage)
        XCTAssertTrue(asset("report.pdf", mime: nil).isPDF)
        XCTAssertTrue(asset("report", mime: "application/pdf").isPDF)
        XCTAssertTrue(asset("report", mime: nil, kind: .pdf).isPDF)
        XCTAssertEqual(asset("data.csv", mime: "text/csv").category, .file)
        XCTAssertEqual(asset("", mime: "image/png").displayName, "Picture")
    }

    func testAttachmentAndProjectPaths() {
        let upload = ConversationAsset(id: "a", kind: .image, source: .upload, name: "x.png", mimeType: "image/png",
                                       sizeBytes: 10, relativePath: ".kip/uploads/x.png",
                                       url: "http://mac:7878/v1/conversations/c/attachments/att_9")
        XCTAssertEqual(upload.attachmentID, "att_9")
        XCTAssertEqual(upload.attachment, Attachment(id: "att_9", name: "x.png", type: "image/png", size: 10, kind: .image,
                                                     path: ".kip/uploads/x.png"))
        XCTAssertEqual(upload.thumbnailKey(in: "c"), "att_9")
        XCTAssertNil(upload.projectPath)

        let workspace = ConversationAsset(id: "b", kind: .file, source: .workspace, name: "a.csv", relativePath: "data/a.csv")
        XCTAssertNil(workspace.attachmentID)
        XCTAssertEqual(workspace.projectPath, "data/a.csv")
        XCTAssertNotEqual(workspace.thumbnailKey(in: "c"), workspace.thumbnailKey(in: "d"))

        let served = ConversationAsset(id: "c", kind: .file, source: .workspace, name: "a b.csv", url: "/v1/files/data/a%20b.csv")
        XCTAssertEqual(served.projectPath, "data/a b.csv")

        let climbing = ConversationAsset(id: "d", kind: .file, source: .workspace, name: "x", relativePath: "../secret")
        XCTAssertNil(climbing.projectPath)

        let badID = ConversationAsset(id: "e", kind: .file, source: .upload, name: "x",
                                      url: "/v1/conversations/c/attachments/..%2Fx")
        XCTAssertNil(badID.attachmentID)
        XCTAssertNil(ConversationAsset(id: "f", kind: .file, source: .upload, name: "x", url: "/v1/other/attachments/a").attachmentID)
    }

    func testHTMLPagesOpenInKipsViewer() throws {
        let attached = ConversationAsset(id: "a", kind: .file, source: .generated, name: "report.html", mimeType: "text/html",
                                         relativePath: ".kip/outbox/report.html", url: "/v1/conversations/c/attachments/att_1",
                                         runID: "r1")
        let page = try XCTUnwrap(attached.asAgentPreview(in: "c"))
        XCTAssertEqual(page.kind, .page)
        XCTAssertEqual(page.run, "r1")
        XCTAssertEqual(page.source, .attachment(conversationID: "c", attachmentID: "att_1", filename: "report.html", projectPath: nil))

        let project = ConversationAsset(id: "asset_2", kind: .file, source: .workspace, name: "index.html",
                                        relativePath: "site/index.html")
        let projectPage = try XCTUnwrap(project.asAgentPreview(in: "c"))
        XCTAssertEqual(projectPage.source, .project)
        XCTAssertEqual(projectPage.path, "site/index.html")
        XCTAssertEqual(projectPage.id, "asset-asset_2")
        XCTAssertEqual(projectPage.conv, "c")
        XCTAssertEqual(projectPage.viewerURL, PreviewURL.url(for: "site/index.html", in: "c"))

        XCTAssertNil(asset("photo.png", mime: "image/png").asAgentPreview(in: "c"))
        // A page Kip can't reach.
        XCTAssertNil(ConversationAsset(id: "x", kind: .file, source: .upload, name: "a.html").asAgentPreview(in: "c"))
    }

    func testAFileComesFromTheConversationsFolder() async throws {
        AssetsHTTPStub.reset(status: 200, body: "hello")
        _ = try await AssetsHTTPStub.client().projectFile("site/my page.html", in: "conv_A1", range: nil)
        XCTAssertEqual(AssetsHTTPStub.seen().map(\.path), ["/v1/conversations/conv_A1/files/site/my page.html"])

        // The Mac says it isn't there: another conversation's file must not open instead.
        AssetsHTTPStub.reset(status: 404, body: #"{"error":"no such file","code":"not_found"}"#)
        let missing = try await AssetsHTTPStub.client().projectFile("index.html", in: "conv_A1", range: nil)
        XCTAssertEqual(missing.status, 404)
        XCTAssertEqual(AssetsHTTPStub.seen().count, 1)

        // A Mac from before conversations had folders doesn't know the address.
        AssetsHTTPStub.reset(status: 404, body: "")
        _ = try await AssetsHTTPStub.client().projectFile("index.html", in: "conv_A1", range: nil)
        XCTAssertEqual(AssetsHTTPStub.seen().map(\.path), ["/v1/conversations/conv_A1/files/index.html", "/v1/files/index.html"])
    }

    // MARK: Links

    func testNormalizesLinks() {
        XCTAssertEqual(LinkNormalizer.key(for: "HTTPS://GitHub.com/Kip/#readme"), "https://github.com/Kip")
        XCTAssertEqual(LinkNormalizer.key(for: "https://github.com/Kip"), "https://github.com/Kip")
        XCTAssertEqual(LinkNormalizer.key(for: " https://example.com/// "), "https://example.com")
        XCTAssertEqual(LinkNormalizer.key(for: "https://example.com/a?q=1#x"), "https://example.com/a?q=1")
        // The path's case matters; the host's doesn't.
        XCTAssertNotEqual(LinkNormalizer.key(for: "https://example.com/A"), LinkNormalizer.key(for: "https://example.com/a"))
        XCTAssertEqual(LinkNormalizer.domain(of: "https://www.GitHub.com/kip"), "github.com")
        XCTAssertEqual(LinkNormalizer.domain(of: "not a url"), "")
    }

    func testLinkDisplay() {
        let link = ConversationLink(id: "l", url: "https://github.com/shipyard-media/kip/pull/31/", sender: .tool)
        XCTAssertEqual(link.domain, "github.com")
        XCTAssertEqual(link.displayPath, "shipyard-media/kip/pull/31")
        XCTAssertEqual(link.displayTitle, "shipyard-media/kip/pull/31")
        XCTAssertEqual(ConversationLink(id: "l", url: "https://example.com/a%20b", sender: .user).displayPath, "a b")
        XCTAssertEqual(ConversationLink(id: "l", url: "https://example.com", title: "  ", sender: .user).title, nil)
        XCTAssertNil(ConversationLink(id: "l", url: "javascript:alert(1)", sender: .user).destination)
        XCTAssertNil(ConversationLink(id: "l", url: "file:///etc/passwd", sender: .user).destination)
    }

    // MARK: Merging live updates

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func testMergeReplacesFilesByIDNewestFirst() {
        var assets = ConversationAssets(conversationID: "c", mediaAndFiles: [
            ConversationAsset(id: "b", kind: .file, source: .upload, name: "b", createdAt: t0.addingTimeInterval(20)),
            ConversationAsset(id: "a", kind: .file, source: .upload, name: "a", createdAt: t0.addingTimeInterval(10)),
        ])
        assets.merge(files: [
            ConversationAsset(id: "a", kind: .file, source: .upload, name: "a renamed", createdAt: t0.addingTimeInterval(10)),
            ConversationAsset(id: "c", kind: .image, source: .generated, name: "c", createdAt: t0.addingTimeInterval(30)),
            ConversationAsset(id: "c", kind: .image, source: .generated, name: "c twice", createdAt: t0.addingTimeInterval(30)),
        ], links: [])
        XCTAssertEqual(assets.mediaAndFiles.map(\.id), ["c", "b", "a"])
        XCTAssertEqual(assets.mediaAndFiles.map(\.name), ["c", "b", "a renamed"])
    }

    func testMergeDedupsLinksByIDOrAddressKeepingTitles() {
        var assets = ConversationAssets(conversationID: "c", links: [
            ConversationLink(id: "l1", url: "https://github.com/kip", title: "Kip on GitHub", sender: .assistant,
                             createdAt: t0.addingTimeInterval(10)),
            ConversationLink(id: "l2", url: "https://example.com/a", sender: .user, createdAt: t0.addingTimeInterval(5)),
        ])
        assets.merge(files: [], links: [
            // Same address written differently: replaces l1, keeps its title.
            ConversationLink(id: "l3", url: "HTTPS://GitHub.com/kip/#top", sender: .user, createdAt: t0.addingTimeInterval(30)),
            // Same id: replaces l2.
            ConversationLink(id: "l2", url: "https://example.com/a", title: "A", sender: .user, createdAt: t0.addingTimeInterval(6)),
            ConversationLink(id: "l4", url: "https://new.example/", sender: .tool, createdAt: t0.addingTimeInterval(20)),
        ])
        XCTAssertEqual(assets.links.map(\.id), ["l3", "l4", "l2"])
        XCTAssertEqual(assets.links[0].title, "Kip on GitHub")
        XCTAssertEqual(assets.links[2].title, "A")
    }

    // MARK: Finding them in the conversation (older Macs)

    private func message(_ id: String, _ role: ChatMessage.Role, _ text: String, minutes: Double,
                         attachments: [Attachment] = [], status: ChatMessage.Status = .sent, run: String? = nil) -> ChatMessage {
        ChatMessage(id: id, role: role, text: text, run: run ?? "run_\(id)", date: t0.addingTimeInterval(minutes * 60),
                    status: status, attachments: attachments)
    }

    func testExtractsAttachmentsAndPreviewsNewestFirst() {
        let photo = Attachment(id: "att_photo", name: "Photo.jpg", type: "image/jpeg", size: 100, kind: .image)
        let report = Attachment(id: "att_report", name: "report.pdf", type: "application/pdf", size: 200, kind: .file)
        let page = Attachment(id: "att_page", name: "page.html", type: "text/html", size: 300, kind: .file, path: "site/page.html")
        let pending = Attachment(id: "local-123", name: "Pending.jpg", type: "image/jpeg", size: 1, kind: .image)
        let messages = [
            message("m1", .user, "Here", minutes: 1, attachments: [photo]),
            message("m2", .assistant, "Done", minutes: 2, attachments: [report, page], run: "r2"),
            message("m3", .user, "Another", minutes: 3, attachments: [pending], status: .sending),
            message("m4", .user, "Failed", minutes: 4, attachments: [photo], status: .failed("nope")),
        ]
        let previews = [
            AgentPreview(id: "p1", run: "r2", path: "demo/index.html", title: "Demo", kind: .page),
            // Already listed as an attachment: by id, and by path.
            AgentPreview(id: "p2", run: "r2", path: "x.html", title: "X", kind: .page,
                         source: .attachment(conversationID: "c", attachmentID: "att_page", filename: "page.html", projectPath: nil)),
            AgentPreview(id: "p3", run: "r2", path: "site/page.html", title: "Page", kind: .page),
            AgentPreview(id: "p4", run: nil, path: "chart.png", title: "Chart", kind: .image, date: t0.addingTimeInterval(600)),
        ]
        let assets = AssetExtractor.assets(in: "c", messages: messages, previews: previews)
        XCTAssertEqual(assets.conversationID, "c")
        XCTAssertEqual(assets.mediaAndFiles.map(\.id), ["preview-p4", "preview-p1", "att_report", "att_page", "att_photo"])

        let byID = Dictionary(uniqueKeysWithValues: assets.mediaAndFiles.map { ($0.id, $0) })
        XCTAssertEqual(byID["att_photo"]?.source, .upload)
        XCTAssertEqual(byID["att_photo"]?.kind, .image)
        XCTAssertEqual(byID["att_photo"]?.messageID, "m1")
        XCTAssertEqual(byID["att_photo"]?.url, "/v1/conversations/c/attachments/att_photo")
        XCTAssertEqual(byID["att_photo"]?.attachmentID, "att_photo")
        XCTAssertEqual(byID["att_report"]?.source, .generated)
        XCTAssertEqual(byID["att_report"]?.kind, .pdf)
        XCTAssertEqual(byID["att_page"]?.category, .page)
        XCTAssertEqual(byID["preview-p1"]?.source, .generated)
        XCTAssertEqual(byID["preview-p1"]?.category, .page)
        // A card's time is its reply's when it has none of its own.
        XCTAssertEqual(byID["preview-p1"]?.createdAt, t0.addingTimeInterval(120))
        XCTAssertEqual(byID["preview-p1"]?.asAgentPreview(in: "c")?.id, "p1")
        XCTAssertEqual(byID["preview-p4"]?.category, .image)
        XCTAssertNil(byID["preview-p4"]?.asAgentPreview(in: "c"))
    }

    func testExtractsLinksFromBothSidesNewestFirstWithoutDuplicates() {
        let messages = [
            message("m1", .user, "Look at https://example.com/a and [the docs](https://docs.example.com/guide).", minutes: 1),
            message("m2", .assistant, "Sure: https://EXAMPLE.com/a/#section is the same page. See **https://kip.example/x**.", minutes: 2),
            message("m3", .assistant, "Still typing https://partial.exa", minutes: 3, status: .streaming),
            message("m4", .user, "No links here.", minutes: 4),
        ]
        let links = AssetExtractor.assets(in: "c", messages: messages, previews: []).links
        XCTAssertEqual(links.map(\.url), ["https://EXAMPLE.com/a/#section", "https://kip.example/x", "https://docs.example.com/guide"])
        XCTAssertEqual(links.map(\.sender), [.assistant, .assistant, .user])
        XCTAssertEqual(links[2].title, "the docs")
        XCTAssertEqual(links[0].messageID, "m2")
        XCTAssertEqual(links[0].domain, "example.com")
        XCTAssertEqual(Set(links.map(\.id)).count, 3)
    }

    func testAnOlderTitleCarriesToTheNewestShare() {
        let messages = [
            message("m1", .assistant, "[Kip](https://kip.example/)", minutes: 1),
            message("m2", .user, "Opening https://kip.example now", minutes: 2),
        ]
        let links = AssetExtractor.assets(in: "c", messages: messages, previews: []).links
        XCTAssertEqual(links.count, 1)
        XCTAssertEqual(links[0].messageID, "m2")
        XCTAssertEqual(links[0].sender, .user)
        XCTAssertEqual(links[0].title, "Kip")
    }

    func testLinksInMarkdown() {
        XCTAssertEqual(AssetExtractor.links(in: "See [the **guide**](https://example.com/guide \"Guide\") now"),
                       [.init(url: "https://example.com/guide", title: "the guide")])
        XCTAssertEqual(AssetExtractor.links(in: "![chart](https://example.com/chart.png)"),
                       [.init(url: "https://example.com/chart.png", title: "chart")])
        XCTAssertEqual(AssetExtractor.links(in: "[https://a.example](https://a.example)"),
                       [.init(url: "https://a.example", title: nil)])
        XCTAssertEqual(AssetExtractor.links(in: "[Bracket](https://en.wikipedia.org/wiki/Swift_(programming_language))"),
                       [.init(url: "https://en.wikipedia.org/wiki/Swift_(programming_language)", title: "Bracket")])
        XCTAssertEqual(AssetExtractor.links(in: "[empty]()  [mail](mailto:a@b.c)"), [])
        // In the order they're written, Markdown and bare alike.
        XCTAssertEqual(AssetExtractor.links(in: "https://one.example then [two](https://two.example)").map(\.url),
                       ["https://one.example", "https://two.example"])
    }

    func testBareLinksLoseTrailingPunctuation() {
        let cases: [(String, [String])] = [
            ("Go to https://example.com.", ["https://example.com"]),
            ("Try https://example.com/a?b=1, or not", ["https://example.com/a?b=1"]),
            ("(see https://example.com/x)", ["https://example.com/x"]),
            ("(see https://en.wikipedia.org/wiki/Foo_(bar))", ["https://en.wikipedia.org/wiki/Foo_(bar)"]),
            ("https://example.com/path)).", ["https://example.com/path"]),
            ("\"https://example.com/q\"!", ["https://example.com/q"]),
            ("<https://example.com/angle>", ["https://example.com/angle"]),
            ("Is it https://example.com/a?", ["https://example.com/a"]),
            ("*https://example.com/em*", ["https://example.com/em"]),
            ("[x] https://example.com/list]", ["https://example.com/list"]),
            ("HTTP://Example.com/Caps", ["HTTP://Example.com/Caps"]),
            ("ftp://example.com and https:// and http://", []),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(AssetExtractor.links(in: text).map(\.url), expected, text)
        }
    }

    func testCodeIsSkipped() {
        let text = """
        Real: https://real.example/one

        ```bash
        curl https://code.example/fenced
        ```

        Inline `https://code.example/inline` too, and ``a `https://code.example/double` b``.

        ~~~~
        https://code.example/tilde
        ~~~
        still code: https://code.example/still
        ~~~~
        After: https://real.example/two
        ```
        unclosed https://code.example/unclosed
        """
        XCTAssertEqual(AssetExtractor.links(in: text).map(\.url), ["https://real.example/one", "https://real.example/two"])
    }

    func testOnlyWrittenRowsCount() {
        let record = ChatMessage(id: "r", role: .user, text: "https://record.example", date: t0,
                                 kind: .record(Record(outcome: .allowed, title: "Opening", target: "https://record.example")))
        let note = ChatMessage(id: "n", role: .assistant, text: "Note: https://note.example", date: t0, kind: .note)
        let links = AssetExtractor.assets(in: "c", messages: [record, note], previews: []).links
        XCTAssertEqual(links.map(\.url), ["https://note.example"])
        XCTAssertEqual(links.first?.sender, .assistant)
    }

    // MARK: The inspector's search

    func testSearchFiltersFilesAndLinks() throws {
        let assets = try JSONDecoder().decode(ConversationAssets.self, from: Data(Self.payload.utf8))
        XCTAssertEqual(InspectorSearch.filter(assets, query: "").mediaAndFiles.count, 3)
        XCTAssertEqual(InspectorSearch.filter(assets, query: "   ").links.count, 2)

        let receipt = InspectorSearch.filter(assets, query: "RECEIPT")
        XCTAssertEqual(receipt.mediaAndFiles.map(\.id), ["asset_1"])
        XCTAssertTrue(receipt.links.isEmpty)

        XCTAssertEqual(InspectorSearch.filter(assets, query: "image/png").mediaAndFiles.map(\.id), ["asset_1"])
        XCTAssertEqual(InspectorSearch.filter(assets, query: "pdf").mediaAndFiles.map(\.id), ["asset_2"])
        XCTAssertEqual(InspectorSearch.filter(assets, query: "workspace").mediaAndFiles.map(\.id), ["asset_3"])
        XCTAssertEqual(InspectorSearch.filter(assets, query: "uploads").mediaAndFiles.map(\.id), ["asset_1"])
        XCTAssertEqual(InspectorSearch.filter(assets, query: "photo").mediaAndFiles.map(\.id), ["asset_1"])
        // Every word has to match.
        XCTAssertEqual(InspectorSearch.filter(assets, query: "upload png").mediaAndFiles.map(\.id), ["asset_1"])
        XCTAssertTrue(InspectorSearch.filter(assets, query: "upload pdf").mediaAndFiles.isEmpty)

        XCTAssertEqual(InspectorSearch.filter(assets, query: "inspector").links.map(\.id), ["link_1"])
        XCTAssertEqual(InspectorSearch.filter(assets, query: "example.com").links.map(\.id), ["link_2"])
        XCTAssertEqual(InspectorSearch.filter(assets, query: "pull/31").links.map(\.id), ["link_1"])
        XCTAssertEqual(InspectorSearch.filter(assets, query: "assistant").links.map(\.id), ["link_1"])
        XCTAssertTrue(InspectorSearch.filter(assets, query: "nothing-like-this").isEmpty)

        let page = ConversationAsset(id: "p", kind: .file, source: .generated, name: "Résumé.html", mimeType: "text/html")
        XCTAssertTrue(InspectorSearch.matches(page, query: "resume"))
        XCTAssertTrue(InspectorSearch.matches(page, query: "web page"))
        XCTAssertTrue(InspectorSearch.matches(page, query: "html"))
    }

    // MARK: Asking your Mac

    func testAssetQueryIsEscaped() {
        let base = URL(string: "http://mac:7878/v1/conversations/c/assets")!
        XCTAssertEqual(AgentClient.withAssetQuery(kind: nil, query: nil, base), base)
        XCTAssertEqual(AgentClient.withAssetQuery(kind: nil, query: "  ", base), base)
        XCTAssertEqual(AgentClient.withAssetQuery(kind: .link, query: nil, base).absoluteString,
                       "http://mac:7878/v1/conversations/c/assets?kind=link")
        XCTAssertEqual(AgentClient.withAssetQuery(kind: .image, query: "a+b & c", base).absoluteString,
                       "http://mac:7878/v1/conversations/c/assets?kind=image&q=a%2Bb%20%26%20c")
    }

    func testClientReadsAssets() async throws {
        AssetsHTTPStub.reset(status: 200, body: Self.payload)
        let assets = try await AssetsHTTPStub.client().assets("conv_1", kind: .pdf, query: "report")
        XCTAssertEqual(assets.mediaAndFiles.count, 3)
        let seen = try XCTUnwrap(AssetsHTTPStub.seen().last)
        XCTAssertEqual(seen.method, "GET")
        XCTAssertEqual(seen.path, "/v1/conversations/conv_1/assets?kind=pdf&q=report")
        XCTAssertEqual(seen.token, "Bearer test")
    }

    func testClientRefusesUnsafeConversationIDs() async {
        AssetsHTTPStub.reset(status: 200, body: Self.payload)
        do {
            _ = try await AssetsHTTPStub.client().assets("../etc")
            XCTFail("Expected a refusal")
        } catch {
            XCTAssertEqual(error as? AgentError, .badResponse)
        }
        XCTAssertTrue(AssetsHTTPStub.seen().isEmpty)
    }

    func testClientPassesAnOlderMacsAnswerOn() async {
        for status in [404, 405] {
            AssetsHTTPStub.reset(status: status, body: #"{"error":"not found"}"#)
            do {
                _ = try await AssetsHTTPStub.client().assets("conv_1")
                XCTFail("Expected an error")
            } catch {
                XCTAssertTrue(ChatStore.cannotListAssets(error), "\(status)")
            }
        }
        XCTAssertFalse(ChatStore.cannotListAssets(AgentError.server(500, "boom")))
        XCTAssertFalse(ChatStore.cannotListAssets(AgentError.unauthorized))
        XCTAssertTrue(ChatStore.cannotListAssets(AgentError.needsUpdate))
    }

    // MARK: Demo

    func testDemoHasAssetsForTheWeatherConversation() async throws {
        let demo = DemoAgent()
        let all = try await demo.assets("conv_demo_weather")
        XCTAssertEqual(Set(all.mediaAndFiles.map(\.category)), [.image, .video, .pdf, .page, .file])
        XCTAssertEqual(Set(all.mediaAndFiles.map(\.source)), [.upload, .generated, .workspace])
        XCTAssertEqual(Set(all.links.map(\.sender)), [.user, .assistant, .tool])
        XCTAssertEqual(all.mediaAndFiles, ConversationAssets.newestFirst(all.mediaAndFiles, date: \.createdAt))
        XCTAssertEqual(all.links, ConversationAssets.newestFirst(all.links, date: \.createdAt))
        let links = try await demo.assets("conv_demo_weather", kind: .link, query: nil)
        XCTAssertTrue(links.mediaAndFiles.isEmpty)
        XCTAssertFalse(links.links.isEmpty)
        let pdfs = try await demo.assets("conv_demo_weather", kind: .pdf, query: nil)
        XCTAssertEqual(pdfs.mediaAndFiles.map(\.kind), [.pdf])
        let none = try await demo.assets("conv_demo_brew")
        XCTAssertTrue(none.isEmpty)
        // The page opens in Kip's viewer, and its picture and document have something in them.
        let page = try XCTUnwrap(all.mediaAndFiles.first { $0.category == .page })
        XCTAssertNotNil(page.asAgentPreview(in: "conv_demo_weather"))
        let html = try await demo.attachmentData("att_demo_page", in: "conv_demo_weather")
        XCTAssertTrue(HTMLContent.looksLikeHTML(html))
        let radar = try await demo.attachmentData("att_demo_radar", in: "conv_demo_weather")
        XCTAssertEqual(Array(radar.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let rules = try await demo.attachmentData("att_demo_rules", in: "conv_demo_weather")
        XCTAssertEqual(String(decoding: rules.prefix(5), as: UTF8.self), "%PDF-")
        let csv = try await demo.projectFile("forecast/saturday-hourly.csv", in: nil, range: nil)
        XCTAssertEqual(csv.status, 200)
        let missing = try await demo.projectFile("nope.txt", in: nil, range: nil)
        XCTAssertEqual(missing.status, 404)
    }
}

/// Answers every request with one status and body, and records what was asked.
final class AssetsHTTPStub: URLProtocol {
    struct Seen { var method: String; var path: String; var token: String }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var log: [Seen] = []
    nonisolated(unsafe) private static var status = 200
    nonisolated(unsafe) private static var body = "{}"

    static func reset(status: Int, body: String) {
        lock.lock(); defer { lock.unlock() }
        log = []
        self.status = status
        self.body = body
    }

    static func seen() -> [Seen] {
        lock.lock(); defer { lock.unlock() }
        return log
    }

    static func client() -> AgentClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AssetsHTTPStub.self]
        return AgentClient(address: AgentAddress(url: URL(string: "http://127.0.0.1:7878")!, token: "test"),
                           session: URLSession(configuration: config))
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        Self.lock.lock()
        Self.log.append(Seen(method: request.httpMethod ?? "", path: url.path + (url.query.map { "?\($0)" } ?? ""),
                             token: request.value(forHTTPHeaderField: "Authorization") ?? ""))
        let status = Self.status
        let body = Self.body
        Self.lock.unlock()
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

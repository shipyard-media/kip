import Foundation
import XCTest
@testable import KipKit

final class HTMLPageTests: XCTestCase {
    func testHTMLDetection() {
        XCTAssertTrue(HTMLContent.isHTML(mime: "text/html", filename: "index"))
        XCTAssertTrue(HTMLContent.isHTML(mime: "text/html; charset=utf-8", filename: "index.html"))
        XCTAssertTrue(HTMLContent.isHTML(mime: "TEXT/HTML; CHARSET=UTF-8", filename: "a.txt"))
        XCTAssertTrue(HTMLContent.isHTML(mime: "application/xhtml+xml", filename: "page"))
        XCTAssertTrue(HTMLContent.isHTML(mime: "APPLICATION/XHTML+XML; charset=utf-8", filename: "page"))
        XCTAssertTrue(HTMLContent.isHTML(mime: "application/octet-stream", filename: "PAGE.HTML"))
        XCTAssertTrue(HTMLContent.isHTML(mime: "text/plain", filename: "index.htm"))
        XCTAssertTrue(HTMLContent.isHTML(mime: "", filename: "app.xhtml"))

        XCTAssertFalse(HTMLContent.isHTML(mime: "image/svg+xml", filename: "icon.svg"))
        XCTAssertFalse(HTMLContent.isHTML(mime: "text/markdown", filename: "README.md"))
        XCTAssertFalse(HTMLContent.isHTML(mime: "application/javascript", filename: "app.js"))
        XCTAssertFalse(HTMLContent.isHTML(mime: "image/png", filename: "a.html"))

        let imageNamedHTML = Attachment(id: "a1", name: "a.html", type: "image/png", size: 100, kind: .image)
        XCTAssertFalse(imageNamedHTML.isHTMLPage)
        let pngFileNamedHTML = Attachment(id: "a2", name: "a.html", type: "image/png", size: 100, kind: .file)
        XCTAssertFalse(pngFileNamedHTML.isHTMLPage)
        let htmlFile = Attachment(id: "a3", name: "splitter.html", type: "text/html", size: 100, kind: .file)
        XCTAssertTrue(htmlFile.isHTMLPage)

        XCTAssertTrue(HTMLContent.isHTML(mime: "; charset=utf-8", filename: "a.html"))
        XCTAssertFalse(HTMLContent.isHTML(mime: "; charset=utf-8", filename: "a.txt"))
        XCTAssertFalse(HTMLContent.isHTMLMIME("; charset=utf-8"))
    }

    func testExtractTitle() {
        let basic = Data("<html><head><title>Bill Splitter</title></head><body>Hi</body></html>".utf8)
        XCTAssertEqual(HTMLContent.extractTitle(from: basic), "Bill Splitter")

        let multiline = Data("<TITLE lang=\"en\">\n  Monthly   Budget \n\t Tool </TITLE>".utf8)
        XCTAssertEqual(HTMLContent.extractTitle(from: multiline), "Monthly Budget Tool")

        let entities = Data("<title>A &amp; B &lt;3&gt; &quot;C&quot; &apos;D&apos; &#39;E&#39;&nbsp;&#x20AC;10 &#8364;20</title>".utf8)
        XCTAssertEqual(HTMLContent.extractTitle(from: entities), "A & B <3> \"C\" 'D' 'E' €10 €20")

        let ignoredCommentsAndScripts = Data("""
        <html><head>
        <!-- <title>Commented Out</title> -->
        <script>const x = "<title>Script Title</title>";</script>
        <style>/* <title>Style Title</title> */</style>
        <title>Real Title</title>
        </head></html>
        """.utf8)
        XCTAssertEqual(HTMLContent.extractTitle(from: ignoredCommentsAndScripts), "Real Title")

        XCTAssertNil(HTMLContent.extractTitle(from: Data("<html><body>No title</body></html>".utf8)))
        XCTAssertNil(HTMLContent.extractTitle(from: Data("<title>   \n\t  </title>".utf8)))

        let longTitle = String(repeating: "x", count: 100)
        XCTAssertEqual(HTMLContent.extractTitle(from: Data("<title>\(longTitle)</title>".utf8))?.count, 80)

        let latin1 = Data([0x3C, 0x74, 0x69, 0x74, 0x6C, 0x65, 0x3E, 0x43, 0x61, 0x66, 0xE9, 0x3C, 0x2F, 0x74, 0x69, 0x74, 0x6C, 0x65, 0x3E])
        XCTAssertEqual(HTMLContent.extractTitle(from: latin1), "Café")

        // 16 KB boundary with a 4-byte UTF-8 sequence split across byte 16384: keeps valid UTF-8
        // instead of falling back to Latin-1.
        let utf8Header = Data("<title>Café — Title</title>".utf8)
        let padCount = 16 * 1024 - 2 - utf8Header.count
        var splitBoundary = utf8Header
        splitBoundary.append(Data(repeating: 0x20, count: padCount))
        splitBoundary.append(Data("🎉tail".utf8))
        XCTAssertEqual(HTMLContent.extractTitle(from: splitBoundary), "Café — Title")

        let pastLimit = Data(repeating: 0x20, count: 16 * 1024) + Data("<title>Too Late</title>".utf8)
        XCTAssertNil(HTMLContent.extractTitle(from: pastLimit))
    }

    func testHTMLPathRefFind() {
        let reply = """
        Open `splitter/index.html` or [the bill app](apps/bill.htm "Bill App").
        Also check /work/charts/summary.xhtml and ./bill.html.
        """
        XCTAssertEqual(
            HTMLPathRef.find(in: reply).map(\.path),
            ["splitter/index.html", "apps/bill.htm", "charts/summary.xhtml"]
        )

        let filtered = """
        ```html
        ignored/in-fence.html
        ```
        ~~~
        also/in-tilde-fence.html
        ~~~
        Skip https://example.com/a.html and http://example.com/b.html and file:///tmp/c.html.
        Skip mailto:user@example.com/d.html and data:text/html,e.html and javascript:f.html.
        Skip /etc/passwd.html and ../escape.html and sub/./page.html and .kip/x.html and .git/y.html.
        Keep `./demo/page.html` and `/work/demo/page.html` and demo/page.html once.
        """
        XCTAssertEqual(HTMLPathRef.find(in: filtered).map(\.path), ["demo/page.html"])

        let crlfFences = "```html\r\nignored/crlf.html\r\n```\r\nOpen `kept/crlf.html`.\r\n"
        XCTAssertEqual(HTMLPathRef.find(in: crlfFences).map(\.path), ["kept/crlf.html"])
    }

    func testAttachmentProjectPreviewPath() {
        let uploaded = Attachment(id: "att_1", name: "x.html", type: "text/html", size: 50, kind: .file, path: ".kip/uploads/x.html")
        XCTAssertNil(uploaded.projectPreviewPath)
        let uploadedPreview = uploaded.asAgentPreview(in: "conv_1", run: "run_1")
        XCTAssertEqual(uploadedPreview.viewerURL.absoluteString, "kip-preview://attachment/conv_1/att_1/x.html")
        XCTAssertFalse(uploadedPreview.isProjectBacked)

        let hidden = Attachment(id: "att_2", name: "a.html", type: "text/html", size: 50, kind: .file, path: ".hidden/a.html")
        XCTAssertNil(hidden.projectPreviewPath)

        let traversal = Attachment(id: "att_3", name: "a.html", type: "text/html", size: 50, kind: .file, path: "../a.html")
        XCTAssertNil(traversal.projectPreviewPath)

        let project = Attachment(id: "att_4", name: "index.html", type: "text/html", size: 50, kind: .file, path: "splitter/index.html")
        XCTAssertEqual(project.projectPreviewPath, "splitter/index.html")
        let projectPreview = project.asAgentPreview(in: "conv_1", run: "run_1")
        XCTAssertEqual(projectPreview.viewerURL.absoluteString, "kip-preview://files/splitter/index.html")
        XCTAssertTrue(projectPreview.isProjectBacked)

        for badName in ["..", ".", "/", "\\", "a\\b.html"] {
            let att = Attachment(id: "att_bad", name: badName, type: "text/html", size: 10, kind: .file)
            let pv = att.asAgentPreview(in: "conv_1", run: "run_1")
            XCTAssertNotNil(PreviewURL.route(of: pv.viewerURL), "Invalid route for \(badName)")
        }
    }

    func testPreviewURLRoutesAndTrailingSlash() {
        let folderURL = PreviewURL.url(for: "demo/")
        XCTAssertEqual(folderURL.absoluteString, "kip-preview://files/demo/")
        XCTAssertEqual(PreviewURL.path(of: folderURL), "demo/")
        XCTAssertEqual(PreviewURL.route(of: folderURL), .project("demo/"))

        let attURL = PreviewURL.attachmentURL(conversationID: "conv_1", attachmentID: "att_1", filename: "my page.html")
        XCTAssertEqual(attURL.absoluteString, "kip-preview://attachment/conv_1/att_1/my%20page.html")
        XCTAssertEqual(
            PreviewURL.route(of: attURL),
            .attachment(conversationID: "conv_1", attachmentID: "att_1", filename: "my page.html")
        )

        XCTAssertNil(PreviewURL.route(of: URL(string: "kip-preview://attachment/conv_1/att_1/sub/other.html")!))
        XCTAssertNil(PreviewURL.route(of: URL(string: "kip-preview://attachment/conv_1/att_1/sub%2Fother.html")!))
        XCTAssertNil(PreviewURL.route(of: URL(string: "kip-preview://attachment/conv_1/../page.html")!))
        XCTAssertNil(PreviewURL.route(of: URL(string: "kip-preview://attachment/conv_1/att_1/a%5Cb.html")!))
        XCTAssertNil(PreviewURL.route(of: URL(string: "kip-preview://attachment/conv_1/att_1/.")!))
        XCTAssertNil(PreviewURL.route(of: URL(string: "kip-preview://attachment/conv_1/att_1/")!))
    }

    func testAgentPreviewCodableAndExportFileName() throws {
        let legacyJSON = #"{"id":"pv_1","path":"demo/index.html","title":"Demo","kind":"page"}"#
        let decodedLegacy = try JSONDecoder().decode(AgentPreview.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decodedLegacy.source, .project)

        let unknownSourceJSON = #"{"id":"pv_4","path":"demo/index.html","title":"Demo","kind":"page","source":{"unknown":{"x":1}}}"#
        let decodedUnknown = try JSONDecoder().decode(AgentPreview.self, from: Data(unknownSourceJSON.utf8))
        XCTAssertEqual(decodedUnknown.source, .project)

        let attachmentPreview = AgentPreview(
            id: "att-att_1",
            run: "r1",
            path: "page.html",
            title: "Page",
            kind: .page,
            source: .attachment(conversationID: "c1", attachmentID: "att_1", filename: "page.html", projectPath: nil)
        )
        let encoded = try JSONEncoder().encode(attachmentPreview)
        let decoded = try JSONDecoder().decode(AgentPreview.self, from: encoded)
        XCTAssertEqual(decoded, attachmentPreview)

        let noExt = AgentPreview(id: "pv_2", path: "demo/", title: "Demo", kind: .page)
        XCTAssertEqual(noExt.exportFileName, "demo.html")
        let withExt = AgentPreview(id: "pv_3", path: "demo/app.xhtml", title: "App", kind: .page)
        XCTAssertEqual(withExt.exportFileName, "app.xhtml")
    }

    func testFallbackDedupe() {
        let candidates = [
            HTMLPathRef(path: "splitter/index.html"),
            HTMLPathRef(path: "charts/out.html"),
            HTMLPathRef(path: "other/report.html"),
        ]
        let previews = [
            AgentPreview(id: "pv_1", run: "r1", path: "./splitter/index.html", title: "Splitter", kind: .page),
            AgentPreview(id: "pv_2", run: "r2", path: "other/report.html", title: "Other", kind: .page),
        ]
        let messages = [
            ChatMessage(
                id: "m1",
                role: .assistant,
                text: "",
                run: "r1",
                attachments: [
                    Attachment(id: "a1", name: "out.html", type: "text/html", size: 10, kind: .file, path: "charts/out.html"),
                    Attachment(id: "a2", name: "report.html", type: "text/html", size: 10, kind: .file, path: ".kip/uploads/report.html"),
                ]
            ),
        ]
        let remaining = HTMLFallback.paths(in: "r1", candidates: candidates, existingPreviews: previews, messages: messages)
        XCTAssertEqual(remaining, ["other/report.html"])

        let firstMsg = ChatMessage(
            id: "m_a",
            role: .assistant,
            text: "See demo/one.html and demo/two.html",
            run: "r3",
            status: .sent
        )
        let secondMsg = ChatMessage(
            id: "m_b",
            role: .assistant,
            text: "Again demo/two.html and demo/three.html",
            run: "r3",
            status: .sent
        )
        let runMessages = [firstMsg, secondMsg]
        XCTAssertEqual(
            HTMLFallback.paths(for: firstMsg, existingPreviews: [], messages: runMessages),
            ["demo/one.html", "demo/two.html"]
        )
        XCTAssertEqual(
            HTMLFallback.paths(for: secondMsg, existingPreviews: [], messages: runMessages),
            ["demo/three.html"]
        )
    }

    func testPreviewNavigationPolicy() {
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "kip-preview://files/a.html"), isLinkActivated: false, isMainFrame: true, isNewWindow: false),
            .allow
        )
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "about:blank"), isLinkActivated: false, isMainFrame: true, isNewWindow: false),
            .allow
        )
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "data:text/html,hi"), isLinkActivated: false, isMainFrame: true, isNewWindow: false),
            .allow
        )
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "blob:null/123"), isLinkActivated: false, isMainFrame: true, isNewWindow: false),
            .allow
        )
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "https://cdn.example.com/embed"), isLinkActivated: false, isMainFrame: false, isNewWindow: false),
            .allow
        )
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "https://example.com"), isLinkActivated: true, isMainFrame: true, isNewWindow: false),
            .openExternally
        )
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "mailto:hi@example.com"), isLinkActivated: true, isMainFrame: false, isNewWindow: true),
            .openExternally
        )
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "https://example.com"), isLinkActivated: false, isMainFrame: true, isNewWindow: false),
            .cancel
        )
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "https://example.com"), isLinkActivated: false, isMainFrame: false, isNewWindow: true),
            .cancel
        )
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "file:///etc/passwd"), isLinkActivated: true, isMainFrame: true, isNewWindow: false),
            .cancel
        )
        XCTAssertEqual(
            PreviewNavigation.decide(url: URL(string: "javascript:alert(1)"), isLinkActivated: true, isMainFrame: true, isNewWindow: false),
            .cancel
        )

        XCTAssertTrue(PreviewNavigation.canDownload(url: URL(string: "blob:null/123")))
        XCTAssertTrue(PreviewNavigation.canDownload(url: URL(string: "data:text/csv,a,b")))
        XCTAssertTrue(PreviewNavigation.canDownload(url: URL(string: "kip-preview://files/out.csv")))
        XCTAssertTrue(PreviewNavigation.canDownload(url: URL(string: "https://example.com/out.csv")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://127.0.0.1:8080/secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://localhost:3000/secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://192.168.1.10/secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://10.0.0.1/secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://mac.tail1234.ts.net/secret")))
        XCTAssertTrue(PreviewNavigation.canDownload(url: URL(string: "https://example.com./out.csv")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://localhost./secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://sub.localhost./secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://127.0.0.1./secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://192.168.1.10./secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://mac.local./secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://mac.tail1234.ts.net./secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "http://./secret")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "file:///etc/passwd")))
        XCTAssertFalse(PreviewNavigation.canDownload(url: URL(string: "javascript:alert(1)")))
    }

    @MainActor
    func testChatStoreVerifyAndShareHelpers() async throws {
        let fake = FakeHTMLService()
        let store = ChatStore(
            service: fake,
            address: AgentAddress(url: URL(string: "http://192.168.1.10:7878")!, token: "tok")
        )

        let verified = await store.verifyHTMLPath("demo/index.html")
        XCTAssertEqual(verified?.title, "Demo App")
        XCTAssertEqual(verified?.kind, .page)
        XCTAssertNil(verified?.run)
        XCTAssertEqual(verified?.id, "path-demo_index.html")
        let callsAfterVerify = await fake.fileCalls
        XCTAssertEqual(callsAfterVerify.count, 1)
        XCTAssertEqual(callsAfterVerify.first?.range, "bytes=0-16383")

        // Cached on second call
        _ = await store.verifyHTMLPath("demo/index.html")
        let callsAfterSecond = await fake.fileCalls
        XCTAssertEqual(callsAfterSecond.count, 1)

        let missing = await store.verifyHTMLPath("missing.html")
        XCTAssertNil(missing)
        let nonHTML = await store.verifyHTMLPath("data.json")
        XCTAssertNil(nonHTML)
        let sniffed = await store.verifyHTMLPath("noheader.html")
        XCTAssertEqual(sniffed?.title, "Sniffed Page")

        // 5xx responses are not negatively cached
        _ = await store.verifyHTMLPath("flaky.html")
        _ = await store.verifyHTMLPath("flaky.html")
        let flakyCalls = await fake.fileCalls.filter { $0.path == "flaky.html" }
        XCTAssertEqual(flakyCalls.count, 2)

        // Attachment-only page falls back cleanly and cannot be shared via Safari link
        let attOnly = Attachment(id: "att_1", name: "local.html", type: "text/html", size: 20, kind: .file, path: ".kip/uploads/local.html")
            .asAgentPreview(in: "c1", run: "r1")
        let attBytes = try await store.htmlBytes(for: attOnly)
        XCTAssertEqual(String(data: attBytes, encoding: .utf8), "<title>Uploaded</title>")
        let shareNil = try await store.safariShareURL(for: attOnly)
        XCTAssertNil(shareNil)

        let copyURL = try await store.localHTMLCopy(for: attOnly)
        defer { try? FileManager.default.removeItem(at: copyURL.deletingLastPathComponent()) }
        XCTAssertEqual(copyURL.lastPathComponent, "local.html")
        XCTAssertEqual(try Data(contentsOf: copyURL), attBytes)

        // Project-backed page produces Safari share URL on reachable LAN address
        if let verified {
            let shared = try await store.safariShareURL(for: verified)
            XCTAssertEqual(shared?.absoluteString, "http://192.168.1.10:7878/s/tok123/index.html")
        }

        // Private-network (Tailscale) address: Safari share works on macOS, nil on iOS
        let tsStore = ChatStore(
            service: fake,
            address: AgentAddress(url: URL(string: "http://mac.tail1234.ts.net:7878")!, token: "tok")
        )
        if let verified {
            let tsShared = try await tsStore.safariShareURL(for: verified)
            #if os(iOS)
            XCTAssertNil(tsShared)
            #else
            XCTAssertEqual(tsShared?.absoluteString, "http://mac.tail1234.ts.net:7878/s/tok123/index.html")
            #endif
        }
    }
}

private actor FakeHTMLService: AgentService {
    struct FileCall: Sendable {
        let path: String
        let range: String?
    }

    var fileCalls: [FileCall] = []

    func health() async throws -> AgentHealth { AgentHealth(name: "planloop", version: "1", apiVersion: 1, capabilities: []) }
    func conversations() async throws -> [ConversationSummary] { [] }
    func createConversation() async throws -> String { "c1" }
    func history(_ conv: String) async throws -> ConversationHistory { ConversationHistory(id: conv, messages: []) }
    func send(_ text: String, to conv: String) async throws -> String { "r1" }
    func cancel(run: String) async throws {}
    func approvals() async throws -> [Approval] { [] }
    func approve(_ id: String) async throws {}
    func deny(_ id: String) async throws {}
    func answer(_ id: String, with text: String) async throws {}
    nonisolated func events() -> AsyncStream<AgentStreamUpdate> { AsyncStream { $0.finish() } }

    func projectFile(_ path: String, range: String?) async throws -> ProjectFile {
        fileCalls.append(FileCall(path: path, range: range))
        switch path {
        case "demo/index.html":
            return ProjectFile(
                data: Data("<!doctype html><html><head><title>Demo App</title></head></html>".utf8),
                status: 206,
                headers: ["Content-Type": "text/html; charset=utf-8"]
            )
        case "data.json":
            return ProjectFile(
                data: Data("{\"ok\":true}".utf8),
                status: 200,
                headers: ["Content-Type": "application/json"]
            )
        case "noheader.html":
            return ProjectFile(
                data: Data("<!DOCTYPE html><title>Sniffed Page</title>".utf8),
                status: 200,
                headers: [:]
            )
        case "flaky.html":
            return ProjectFile(data: Data(), status: 503, headers: [:])
        default:
            return ProjectFile(data: Data(), status: 404, headers: [:])
        }
    }

    func attachmentData(_ id: String, in conv: String) async throws -> Data {
        Data("<title>Uploaded</title>".utf8)
    }

    func share(_ path: String) async throws -> SharedLink {
        SharedLink(id: "shr_1", path: "/s/tok123/index.html", file: path)
    }
}

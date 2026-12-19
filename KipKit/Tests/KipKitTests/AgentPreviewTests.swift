import WebKit
import XCTest
@testable import KipKit

final class AgentPreviewTests: XCTestCase {
    func testPreviewEventBecomesACard() {
        let json = #"{"type":"preview","conv":"c","run":"r","tc":"tc_1","preview":{"id":"pv_0123456789abcdef","path":"demo/index.html","title":"Spinning cube","kind":"page","checked":true,"loaded":true,"errors":[],"image":true}}"#
        guard case .preview(let conv, let p)? = AgentEvent.decode(json) else { return XCTFail("not a preview") }
        XCTAssertEqual(conv, "c")
        XCTAssertEqual(p.run, "r")
        XCTAssertEqual(p.title, "Spinning cube")
        XCTAssertEqual(p.kind, .page)
        XCTAssertTrue(p.checked)
        XCTAssertTrue(p.hasPicture)
        XCTAssertFalse(p.hasProblems)
        XCTAssertNil(p.checkSummary)
        XCTAssertEqual(p.fileName, "index.html")
        XCTAssertEqual(p.folder, "demo")
        XCTAssertEqual(p.symbol, "safari")
    }

    func testAMalformedPreviewIsSkippedNotFatal() {
        XCTAssertNil(AgentEvent.decode(#"{"type":"preview","conv":"c","preview":"pv_1"}"#))
    }

    func testUnknownKindAndMissingTitleFallBack() throws {
        let p = try JSONDecoder().decode(AgentPreview.self, from: Data(#"{"id":"pv_1","path":"out/model.glb","kind":"hologram"}"#.utf8))
        XCTAssertEqual(p.kind, .file)
        XCTAssertEqual(p.title, "model.glb")
        XCTAssertFalse(p.checked)
    }

    func testChecksThatFoundProblemsSaySo() throws {
        let broken = try JSONDecoder().decode(AgentPreview.self, from: Data(#"{"id":"pv_1","path":"a.html","kind":"page","checked":true,"loaded":true,"errors":["ReferenceError: THREE is not defined"]}"#.utf8))
        XCTAssertTrue(broken.hasProblems)
        XCTAssertEqual(broken.checkSummary, "Showed 1 error on your Mac")
        let stuck = try JSONDecoder().decode(AgentPreview.self, from: Data(#"{"id":"pv_2","path":"a.html","kind":"page","checked":true,"loaded":false}"#.utf8))
        XCTAssertEqual(stuck.checkSummary, "Didn't finish loading on your Mac")
    }

    func testHistoryCarriesPreviewsAndSurvivesABadOne() throws {
        let json = #"{"id":"c","messages":[],"previews":[{"id":"pv_1","run":"r","seq":4,"ts":"2026-12-18T02:48:00.000Z","path":"demo/index.html","title":"Demo","kind":"page"},{"oops":true}]}"#
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.previews.map(\.id), ["pv_1"])
        XCTAssertEqual(history.previews.first?.run, "r")
        XCTAssertNotNil(history.previews.first?.date)
        let old = try JSONDecoder().decode(ConversationHistory.self, from: Data(#"{"id":"c","messages":[]}"#.utf8))
        XCTAssertTrue(old.previews.isEmpty)
    }

    func testViewerAddressesStayInsideTheProject() {
        let url = PreviewURL.url(for: "demo/my page.html")
        XCTAssertEqual(url.scheme, "kip-preview")
        XCTAssertEqual(PreviewURL.path(of: url), "demo/my page.html")
        // What a page's own relative link resolves to.
        let sibling = URL(string: "js/app.js", relativeTo: url)!.absoluteURL
        XCTAssertEqual(PreviewURL.path(of: sibling), "demo/js/app.js")
        XCTAssertNil(PreviewURL.path(of: URL(string: "kip-preview://files/a/%2E%2E/b")!))
        XCTAssertNil(PreviewURL.path(of: URL(string: "https://files/demo/index.html")!))
        XCTAssertNil(PreviewURL.path(of: URL(string: "kip-preview://elsewhere/demo/index.html")!))
    }

    func testFilePathsAreEncodedPartByPart() {
        XCTAssertEqual(AgentClient.filePath("demo/index.html"), "demo/index.html")
        XCTAssertEqual(AgentClient.filePath("demo/my page?.html"), "demo/my%20page%3F.html")
        XCTAssertEqual(AgentClient.filePath("demo/"), "demo/")
        XCTAssertEqual(AgentClient.filePath(""), "")
        XCTAssertNil(AgentClient.filePath("../secret"))
        XCTAssertNil(AgentClient.filePath("demo/./index.html"))
        XCTAssertNil(AgentClient.filePath("/etc/passwd"))
        XCTAssertNil(AgentClient.filePath("demo//index.html"))
        let base = URL(string: "http://kip-mac.tail1234.ts.net")!
        XCTAssertEqual(AgentClient.url(on: base, percentEncodedPath: "v1/files/demo/my%20page.html")?.absoluteString,
                       "http://kip-mac.tail1234.ts.net/v1/files/demo/my%20page.html")
    }

    func testShareLinksGoOnTheMacsPrivateAddressOnly() throws {
        let link = try JSONDecoder().decode(SharedLink.self, from: Data(#"{"id":"shr_1","path":"/s/abc/index.html","file":"demo/index.html","expires":"2026-12-19T02:48:00Z"}"#.utf8))
        let base = URL(string: "http://kip-mac.tail1234.ts.net")!
        XCTAssertEqual(link.url(on: base)?.absoluteString, "http://kip-mac.tail1234.ts.net/s/abc/index.html")
        XCTAssertNotNil(link.expires)
        XCTAssertNil(SharedLink(id: "shr_2", path: "https://elsewhere.example/x").url(on: base))
    }

    func testShareLinksRequireAnEncodedPath() {
        let base = URL(string: "http://kip.example")!
        for path in ["/s/%", "/s/%zz", "/s/a b", "/s/é", "/s/a?b", "/s/a#b"] {
            XCTAssertNil(SharedLink(id: "s", path: path).url(on: base), path)
        }
        let path = "/s/my%20caf%C3%A9%2Ffile"
        XCTAssertEqual(SharedLink(id: "s", path: path).url(on: base)?.absoluteString, "http://kip.example" + path)
    }

    func testPreviewCopyRequiresSafeComponents() {
        let folder = URL(filePath: "/tmp/Previews", directoryHint: .isDirectory)
        var preview = AgentPreview(id: "pv_1", path: "assets/my file.pdf", title: "", kind: .file)
        XCTAssertEqual(preview.copyURL(in: folder)?.path, "/tmp/Previews/pv_1/my file.pdf")
        for bad in ["", ".", "..", "/absolute", "a/b", "a\\b", "a\0b"] {
            preview.id = bad
            XCTAssertNil(preview.copyURL(in: folder), bad)
        }
        preview.id = "pv_1"
        for bad in ["", "/", "demo/.", "demo/..", "demo/a\\b", "demo/a\0b"] {
            preview.path = bad
            XCTAssertNil(preview.copyURL(in: folder), bad)
        }
    }

    func testSavingACopyPreservesAnExistingFileOnFailure() throws {
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(component: "source")
        let target = folder.appending(component: "target")
        let original = Data("original".utf8)
        let replacement = Data("replacement".utf8)
        try original.write(to: target)
        XCTAssertThrowsError(try AgentPreview.saveCopy(from: source, to: target))
        XCTAssertEqual(try Data(contentsOf: target), original)
        try replacement.write(to: source)
        try AgentPreview.saveCopy(from: source, to: target)
        XCTAssertEqual(try Data(contentsOf: target), replacement)
    }

    @MainActor
    func testMissingLocalNetworkRulesRefuseAWebViewConfiguration() {
        XCTAssertNil(ProjectWebViewConfiguration.make(handler: UnusedSchemeHandler(), rules: nil))
    }

    func testRefusalsAreWordedForPeople() {
        let hidden = ProjectFile(data: Data(#"{"error":"hidden","code":"hidden"}"#.utf8), status: 403, headers: [:])
        XCTAssertEqual(hidden.problem, "Hidden files aren't shown.")
        let gone = ProjectFile(data: Data(), status: 404, headers: [:])
        XCTAssertEqual(gone.problem, "This file isn't in the project anymore. It may have been moved or deleted.")
        XCTAssertNil(ProjectFile(data: Data(), status: 206, headers: [:]).problem)
    }

    @MainActor
    func testStoreKeepsCardsWithTheirRun() {
        let store = ChatStore()
        let p = AgentPreview(id: "pv_1", run: "r", path: "demo/index.html", title: "Demo", kind: .page)
        store.apply(.preview(conv: "c", p))
        XCTAssertEqual(store.previews(in: "c", run: "r").map(\.id), ["pv_1"])
        XCTAssertEqual(store.previewsWithoutReply(in: "c").map(\.id), ["pv_1"])
        store.apply(.message(conv: "c", run: "r", delta: nil, content: "Here it is."))
        XCTAssertTrue(store.previewsWithoutReply(in: "c").isEmpty)
        var checked = p
        checked.checked = true
        checked.loaded = true
        store.apply(.preview(conv: "c", checked))
        XCTAssertEqual(store.previews["c"]?.count, 1)
        XCTAssertEqual(store.previews["c"]?.first?.checked, true)
    }
}

private final class UnusedSchemeHandler: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) { XCTFail("opened a preview") }
    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {}
}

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
        XCTAssertEqual(projectPreview.viewerURL, PreviewURL.url(for: "splitter/index.html", in: "conv_1"))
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
        XCTAssertEqual(PreviewURL.route(of: folderURL), .project("demo/", conv: nil))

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

    private func wrote(_ target: String, run: String = "r1", tool: String = "exeat.write", ok: Bool? = true) -> WorkStep {
        WorkStep(id: UUID().uuidString, run: run, tool: tool, target: target, ok: ok, finished: ok != nil)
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
        // The run wrote all three, but two are already shown as a preview / attachment.
        let work = [wrote("index.html"), wrote("out.html"), wrote("report.html")]
        let remaining = HTMLFallback.paths(in: "r1", candidates: candidates, existingPreviews: previews, messages: messages, work: work)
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
        let runWork = [wrote("one.html", run: "r3"), wrote("two.html", run: "r3"), wrote("three.html", run: "r3", tool: "exeat.edit")]
        XCTAssertEqual(
            HTMLFallback.paths(for: firstMsg, existingPreviews: [], messages: runMessages, work: runWork),
            ["demo/one.html", "demo/two.html"]
        )
        XCTAssertEqual(
            HTMLFallback.paths(for: secondMsg, existingPreviews: [], messages: runMessages, work: runWork),
            ["demo/three.html"]
        )
    }

    /// Issue #91: listing what's in /work must not attach cards for pages nobody touched.
    func testFallbackSkipsUntouchedHTMLMentionedInProse() {
        let reply = ChatMessage(
            id: "m1",
            role: .assistant,
            text: "Here's what's in /work: `index.html` and sticks-and-stones-bill-splitter.html, plus notes.md.",
            run: "r1",
            status: .sent
        )
        XCTAssertEqual(
            HTMLPathRef.find(in: reply.text).map(\.path),
            ["index.html", "sticks-and-stones-bill-splitter.html"]
        )
        // No steps at all.
        XCTAssertEqual(HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: []), [])
        // Only looking: reads, listings, searches, and commands that merely name the files.
        let looked = [
            wrote("work", tool: "exeat.ls"),
            wrote("index.html", tool: "exeat.read"),
            wrote("sticks-and-stones-bill-splitter.html", tool: "fs.read"),
            wrote("*.html", tool: "exeat.glob"),
            wrote("ls -la /work", tool: "exeat.exec"),
            wrote("cat index.html", tool: "exeat.exec"),
            wrote("open sticks-and-stones-bill-splitter.html", tool: "exeat.exec"),
            wrote("ls -o index.html", tool: "exeat.exec"),
            wrote("cat index.html > /tmp/copy.txt", tool: "exeat.exec"),
            wrote("index.html", tool: "web.get"),
        ]
        XCTAssertEqual(HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: looked), [])
        // Writes that failed, or that happened in another run, don't count either.
        let elsewhere = [
            wrote("index.html", ok: false),
            wrote("sticks-and-stones-bill-splitter.html", run: "r0"),
            wrote("other.html"),
        ]
        XCTAssertEqual(HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: elsewhere), [])
        // A reply without a run can't be tied to any steps.
        let runless = ChatMessage(id: "m2", role: .assistant, text: "See index.html", status: .sent)
        XCTAssertEqual(HTMLFallback.paths(for: runless, existingPreviews: [], messages: [runless], work: [wrote("index.html", run: "")]), [])
    }

    func testFallbackShowsPagesTheRunWrote() {
        let reply = ChatMessage(
            id: "m1",
            role: .assistant,
            text: "I built the splitter at `/work/splitter/index.html`. The old about.html is unchanged.",
            run: "r1",
            status: .sent
        )
        // exeat.write names the basename; the mention's directory doesn't need to be in the target.
        XCTAssertEqual(
            HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: [wrote("about.html", tool: "exeat.read"), wrote("index.html")]),
            ["splitter/index.html"]
        )
        // Edits, fs.write, a still-running step, and case differences all count.
        for step in [
            wrote("index.html", tool: "exeat.edit"),
            wrote("index.html", tool: "fs.write"),
            wrote("index.html", ok: nil),
            wrote("Index.HTML"),
            wrote("/work/splitter/index.html"),
            wrote("splitter/index.html"),
        ] {
            XCTAssertEqual(
                HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: [step]),
                ["splitter/index.html"],
                "\(step.tool) \(step.target ?? "")"
            )
        }
        // A target with directories has to agree with the mention.
        XCTAssertEqual(HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: [wrote("charts/index.html")]), [])
        // A long name planloopd cut short with an ellipsis still matches by prefix.
        let long = ChatMessage(
            id: "m3",
            role: .assistant,
            text: "Open a-really-long-page-name-for-the-quarterly-bill-splitting-report-2026.html",
            run: "r1",
            status: .sent
        )
        let cut = String("a-really-long-page-name-for-the-quarterly-bill-splitting-report-2026.html".prefix(60)) + "\u{2026}"
        XCTAssertEqual(
            HTMLFallback.paths(for: long, existingPreviews: [], messages: [long], work: [wrote(cut)]),
            ["a-really-long-page-name-for-the-quarterly-bill-splitting-report-2026.html"]
        )
    }

    func testFallbackCountsShellCommandsOnlyWhenTheyVisiblyWriteThePage() {
        let reply = ChatMessage(id: "m1", role: .assistant, text: "Made report.html for you.", run: "r1", status: .sent)
        for command in [
            "cat > report.html <<'EOF'",
            "cat >> ./report.html << EOF",
            "echo '<h1>Hi</h1>'>report.html",
            "python3 gen.py | tee report.html",
            "python3 gen.py | tee -a /work/report.html",
            "pandoc notes.md --output report.html",
            "pandoc notes.md --output=report.html",
            "printf x >| \"report.html\"",
        ] {
            XCTAssertEqual(
                HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: [wrote(command, tool: "exeat.exec")]),
                ["report.html"],
                command
            )
        }
        for command in [
            "cat report.html",
            "wc -l report.html > counts.txt",
            "grep title report.html 2>&1",
            "cp report.html backup.html",
            "python3 serve.py report.html",
            "cat > report.html <<'EOF'",
        ] {
            let tool = command.hasPrefix("cat >") ? "exeat.read" : "exeat.exec"
            XCTAssertEqual(
                HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: [wrote(command, tool: tool)]),
                [],
                command
            )
        }
        XCTAssertEqual(HTMLFallback.commandOutputs(in: "cat a.html > b.html 2>&1"), ["b.html"])
        XCTAssertEqual(HTMLFallback.commandOutputs(in: "ls -la"), [])
    }

    func testExplicitlyShownPagesKeepTheirOwnCardWithoutAFallbackDuplicate() {
        // user.show: the preview event is the card; the reply's mention of it adds nothing.
        let shown = AgentPreview(id: "pv_1", run: "r1", path: "/work/splitter/index.html", title: "Splitter", kind: .page)
        let reply = ChatMessage(id: "m1", role: .assistant, text: "Here it is: splitter/index.html", run: "r1", status: .sent)
        let work = [
            wrote("index.html"),
            wrote("index.html", tool: "user.show"),
        ]
        XCTAssertEqual(HTMLFallback.paths(for: reply, existingPreviews: [shown], messages: [reply], work: work), [])
        // A preview from a different run doesn't cover this run's write.
        let older = AgentPreview(id: "pv_0", run: "r0", path: "splitter/index.html", title: "Splitter", kind: .page)
        XCTAssertEqual(HTMLFallback.paths(for: reply, existingPreviews: [older], messages: [reply], work: work), ["splitter/index.html"])

        // user.send_file: the HTML attachment is its own card (rendered in the bubble) and
        // covers the path, even though the run wrote the file.
        let page = Attachment(id: "a1", name: "chart.html", type: "text/html", size: 10, kind: .file, path: "charts/chart.html")
        XCTAssertTrue(page.isHTMLPage)
        XCTAssertEqual(page.asAgentPreview(in: "c1", run: "r2").path, "charts/chart.html")
        let sent = ChatMessage(id: "m2", role: .assistant, text: "Sent charts/chart.html", run: "r2", status: .sent, attachments: [page])
        let sendWork = [wrote("chart.html", run: "r2"), wrote("chart.html", run: "r2", tool: "user.send_file")]
        XCTAssertEqual(HTMLFallback.paths(for: sent, existingPreviews: [], messages: [sent], work: sendWork), [])

        // The show/send steps on their own are not evidence of a write.
        let mention = ChatMessage(id: "m3", role: .assistant, text: "Also see guide.html", run: "r2", status: .sent)
        let showOnly = [wrote("guide.html", run: "r2", tool: "user.show"), wrote("guide.html", run: "r2", tool: "user.send_file")]
        XCTAssertEqual(HTMLFallback.paths(for: mention, existingPreviews: [], messages: [mention], work: showOnly), [])
    }

    @MainActor
    func testFallbackFollowsTheStoreWorkFromToolEventsAndHistory() throws {
        let store = ChatStore()
        let reply = ChatMessage(id: "m1", role: .assistant, text: "Made `demo/index.html`; `demo/about.html` is unchanged.", run: "r", status: .sent)
        func fallback() -> [String] {
            HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: store.work["c"] ?? [])
        }
        XCTAssertEqual(fallback(), [])
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "running")))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.read", target: "about.html", state: "started", ok: nil, summary: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.read", state: "finished", ok: true, summary: nil))
        XCTAssertEqual(fallback(), [])
        store.apply(.tool(conv: "c", run: "r", tc: "tc_2", tool: "exeat.write", target: "index.html", state: "started", ok: nil, summary: nil))
        store.apply(.tool(conv: "c", run: "r", tc: "tc_2", tool: "exeat.write", state: "finished", ok: true, summary: nil))
        store.apply(.run(RunInfo(id: "r", conv: "c", state: "done")))
        XCTAssertEqual(fallback(), ["demo/index.html"])

        // The same steps read back from history.
        let json = """
        {"id": "c", "messages": [], "work": [
          {"run": "r", "tc": "tc_1", "tool": "exeat.read", "target": "about.html", "ok": true},
          {"run": "r", "tc": "tc_2", "tool": "exeat.write", "target": "index.html", "ok": false},
          {"run": "r", "tc": "tc_3", "tool": "exeat.edit", "target": "index.html", "ok": true}
        ]}
        """
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(
            HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: history.work),
            ["demo/index.html"]
        )
        XCTAssertEqual(
            HTMLFallback.paths(for: reply, existingPreviews: [], messages: [reply], work: Array(history.work.prefix(2))),
            []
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

        let verified = await store.verifyHTMLPath("demo/index.html", in: "c1")
        XCTAssertEqual(verified?.title, "Demo App")
        XCTAssertEqual(verified?.kind, .page)
        XCTAssertNil(verified?.run)
        XCTAssertEqual(verified?.id, "path-demo_index.html")
        let callsAfterVerify = await fake.fileCalls
        XCTAssertEqual(callsAfterVerify.count, 1)
        XCTAssertEqual(callsAfterVerify.first?.range, "bytes=0-16383")

        // Cached on second call
        _ = await store.verifyHTMLPath("demo/index.html", in: "c1")
        let callsAfterSecond = await fake.fileCalls
        XCTAssertEqual(callsAfterSecond.count, 1)

        let missing = await store.verifyHTMLPath("missing.html", in: "c1")
        XCTAssertNil(missing)
        let nonHTML = await store.verifyHTMLPath("data.json", in: "c1")
        XCTAssertNil(nonHTML)
        let sniffed = await store.verifyHTMLPath("noheader.html", in: "c1")
        XCTAssertEqual(sniffed?.title, "Sniffed Page")

        // 5xx responses are not negatively cached
        _ = await store.verifyHTMLPath("flaky.html", in: "c1")
        _ = await store.verifyHTMLPath("flaky.html", in: "c1")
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

/// Two conversations that each made an `index.html`, and an older one of the same name in the
/// shared folder (kip#145).
final class SamePageNameTests: XCTestCase {
    private func makeCard(_ conv: String) throws -> AgentPreview {
        let json = #"{"id":"pv_\#(conv)","path":"index.html","title":"Page","kind":"page","url":"/v1/conversations/\#(conv)/files/index.html"}"#
        return try JSONDecoder().decode(AgentPreview.self, from: Data(json.utf8))
    }

    func testTheMacsAddressNamesTheFolder() throws {
        let card = try makeCard("conv_A1")
        XCTAssertEqual(card.conv, "conv_A1")
        // A window that opens again after a restart still knows.
        XCTAssertEqual(try JSONDecoder().decode(AgentPreview.self, from: JSONEncoder().encode(card)), card)

        XCTAssertEqual(ProjectAddress.conversation(in: "/v1/conversations/conv_A1/files/a/b.html"), "conv_A1")
        for other in [nil, "/v1/files/index.html", "https://example.com/v1/conversations/conv_A1/files/a.html",
                      "//example.com/v1/conversations/c/files/a", "/v1/conversations/../files/a", "/v1/conversations/c/attachments/a"] {
            XCTAssertNil(ProjectAddress.conversation(in: other), other ?? "nil")
        }
    }

    func testAPageStaysInItsOwnFolder() throws {
        let a = PreviewURL.url(for: "demo/index.html", in: "conv_A1")
        let b = PreviewURL.url(for: "demo/index.html", in: "conv_a1")
        XCTAssertNotEqual(a.absoluteString.lowercased(), b.absoluteString.lowercased())
        XCTAssertEqual(PreviewURL.route(of: a), .project("demo/index.html", conv: "conv_A1"))
        // Its own scripts and pictures, by either kind of link.
        for link in ["app.js", "/demo/app.js"] {
            let file = try XCTUnwrap(URL(string: link, relativeTo: a)).absoluteURL
            XCTAssertEqual(PreviewURL.route(of: file), .project("demo/app.js", conv: "conv_A1"), link)
        }
        let mine = try XCTUnwrap(PreviewURL.route(of: a))
        XCTAssertTrue(mine.sharesFolder(with: .project("other.html", conv: "conv_A1")))
        XCTAssertFalse(mine.sharesFolder(with: .project("index.html", conv: "conv_B2")))
        XCTAssertFalse(mine.sharesFolder(with: .project("index.html", conv: nil)))
        XCTAssertNil(PreviewURL.route(of: URL(string: "kip-preview://chat-zz/index.html")!))
        XCTAssertNil(PreviewURL.route(of: URL(string: "kip-preview://chat-2e2e/index.html")!))
    }

    func testThePageCheckOpensTheRightOne() throws {
        let json = #"{"id":"rnd_1","path":"index.html","url":"/v1/conversations/conv_A1/files/index.html","width":1280,"height":800}"#
        let request = try JSONDecoder().decode(PageCheckRequest.self, from: Data(json.utf8))
        XCTAssertEqual(request.viewerURL, PreviewURL.url(for: "index.html", in: "conv_A1"))
        XCTAssertEqual(PageCheckRequest(id: "rnd_2", path: "index.html").viewerURL, PreviewURL.url(for: "index.html"))
    }

    @MainActor
    func testEachConversationShowsSavesAndSharesItsOwn() async throws {
        let mac = TwoPagesAgent()
        let base = URL(string: "http://192.168.1.10:7878")!
        let store = ChatStore(service: mac, address: AgentAddress(url: base, token: "tok"))
        store.shareBase = { base }
        for conv in ["conv_A1", "conv_B2"] {
            let card = try makeCard(conv)
            let want = Data("<!doctype html><title>\(conv)</title>".utf8)
            let title = await store.htmlTitle(for: card)
            XCTAssertEqual(title, conv)
            let copy = try await store.localHTMLCopy(for: card)
            XCTAssertEqual(try Data(contentsOf: copy), want)
            // Made again over the old one, so what's shared is always the page as it is now.
            try Data("older".utf8).write(to: copy)
            let again = try await store.localHTMLCopy(for: card)
            XCTAssertEqual(again, copy)
            XCTAssertEqual(again.pathExtension, "html")
            XCTAssertEqual(try Data(contentsOf: again), want)
            _ = try await store.shareLink(for: card)
            let shared = await mac.shared
            XCTAssertEqual(shared.last, conv)

            // A page only named in the reply, with no card from the Mac.
            let named = await store.verifyHTMLPath("index.html", in: conv)
            XCTAssertEqual(named?.title, conv)
            XCTAssertEqual(named?.conv, conv)

            // The inspector: the same id in both, since it comes from the path.
            let listed = ConversationAsset(id: "asset_1", kind: .file, source: .workspace, name: "index.html",
                                           mimeType: "text/html", relativePath: "index.html")
            let file = try await store.file(for: listed, in: conv)
            XCTAssertEqual(try Data(contentsOf: file), want)
            let opened = try XCTUnwrap(listed.asAgentPreview(in: conv))
            let openedTitle = await store.htmlTitle(for: opened)
            XCTAssertEqual(openedTitle, conv)

            // Other kinds of file go the same way.
            let picture = ConversationAsset(id: "asset_2", kind: .image, source: .workspace, name: "chart.png",
                                            mimeType: "image/png", relativePath: "chart.png")
            await store.loadThumbnail(of: picture, in: conv)
            XCTAssertNotNil(store.thumbnail(for: picture, in: conv))
        }
        let asked = await mac.asked
        XCTAssertFalse(asked.contains(nil), "The shared folder's page is another conversation's")
        XCTAssertEqual(Set(asked), ["conv_A1", "conv_B2"])
    }
}

private actor TwoPagesAgent: AgentService {
    var asked: [String?] = []
    var shared: [String?] = []

    func health() async throws -> AgentHealth { AgentHealth(name: "planloop", version: "1", apiVersion: 1, capabilities: []) }
    func conversations() async throws -> [ConversationSummary] { [] }
    func createConversation() async throws -> String { "conv_A1" }
    func history(_ conv: String) async throws -> ConversationHistory { ConversationHistory(id: conv, messages: []) }
    func send(_ text: String, to conv: String) async throws -> String { "r1" }
    func cancel(run: String) async throws {}
    func approvals() async throws -> [Approval] { [] }
    func approve(_ id: String) async throws {}
    func deny(_ id: String) async throws {}
    func answer(_ id: String, with text: String) async throws {}
    nonisolated func events() -> AsyncStream<AgentStreamUpdate> { AsyncStream { $0.finish() } }

    func projectFile(_ path: String, in conv: String?, range: String?) async throws -> ProjectFile {
        asked.append(conv)
        return ProjectFile(data: Data("<!doctype html><title>\(conv ?? "an older chat")</title>".utf8), status: 200,
                           headers: ["Content-Type": "text/html; charset=utf-8"])
    }

    func share(_ path: String, in conv: String?) async throws -> SharedLink {
        shared.append(conv)
        return SharedLink(id: "shr_1", path: "/s/tok/index.html", file: path)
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

    func projectFile(_ path: String, in conv: String?, range: String?) async throws -> ProjectFile {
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

    func share(_ path: String, in conv: String?) async throws -> SharedLink {
        SharedLink(id: "shr_1", path: "/s/tok123/index.html", file: path)
    }
}

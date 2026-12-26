import XCTest
@testable import KipKit

final class AgentEventTests: XCTestCase {
    func testProfileEvent() {
        let event = #"{"type":"profile","profile":{"user":{"id":"owner","display_name":"Sam"},"switchable":true,"extra":0}}"#
        XCTAssertEqual(AgentEvent.decode(event), .profile(UserProfile(userID: "owner", displayName: "Sam", switchable: true)))
        XCTAssertNil(AgentEvent.decode(#"{"type":"profile","profile":{"unknown":1}}"#))
    }

    func testRunEvent() {
        let json = #"{"type":"run","run":{"id":"run_1","conv":"conv_1","state":"running","alias":"fast","plan":"p","trace":"t","started":"2026-12-17T09:41:00.000-08:00"}}"#
        XCTAssertEqual(AgentEvent.decode(json), .run(RunInfo(id: "run_1", conv: "conv_1", state: "running", alias: "fast")))
    }

    func testToolEventNamesTheCodingAgent() {
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"tool","conv":"c","run":"r","tc":"tc_1","tool":"exeat.run","state":"running","sandbox":"sbx_1","agent":"claude","agent_name":"Claude Code","agent_note":"Grok Build isn't signed in, so Claude Code ran this instead."}"#),
            .tool(conv: "c", run: "r", tc: "tc_1", tool: "exeat.run", state: "running", ok: nil, summary: nil, agent: "Claude Code")
        )
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"tool","conv":"c","run":"r","tool":"exeat.read","state":"started"}"#),
            .tool(conv: "c", run: "r", tool: "exeat.read", state: "started", ok: nil, summary: nil)
        )
    }

    func testMessageDeltaAndContent() {
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"message","conv":"c","run":"r","role":"assistant","delta":"Hi"}"#),
            .message(conv: "c", run: "r", delta: "Hi", content: nil)
        )
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"message","conv":"c","run":"r","role":"assistant","content":"Hi there"}"#),
            .message(conv: "c", run: "r", delta: nil, content: "Hi there")
        )
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"message","conv":"c","run":"r","role":"assistant","content":"I'll look into that.","opening":true}"#),
            .message(conv: "c", run: "r", delta: nil, content: "I'll look into that.", opening: true)
        )
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"message","conv":"c","run":"r","role":"assistant","content":"Hi there","segment":1}"#),
            .message(conv: "c", run: "r", delta: nil, content: "Hi there", segment: 1)
        )
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"message","conv":"c","run":"r","role":"assistant","content":"Hi there","segment":"bad"}"#),
            .message(conv: "c", run: "r", delta: nil, content: "Hi there", segment: nil)
        )
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"message","conv":"c","run":"r","role":"assistant","delta":"Hello","segment":2}"#),
            .message(conv: "c", run: "r", delta: "Hello", content: nil, segment: 2)
        )
    }

    func testToolApprovalReadsItsArguments() {
        let json = #"{"type":"approval","conv":"c","run":"r","approval":{"id":"tc_1","kind":"tool","tool":"shell.exec","label":"Run a command","args":{"command":"ls"},"conv":"c","run":"r","created":"2026-12-17T09:41:00.123-08:00","state":"pending","timeout_secs":300}}"#
        guard case .approval(let a)? = AgentEvent.decode(json) else { return XCTFail("not an approval") }
        XCTAssertEqual(a.kind, .tool)
        XCTAssertEqual(a.title, "Run a command")
        XCTAssertEqual(a.tool, "shell.exec")
        XCTAssertEqual(a.detail, "command: \"ls\"")
        XCTAssertTrue(a.isPending)
        XCTAssertNotNil(a.expires)
    }

    func testQuestionUsesTheQuestionAsItsTitle() {
        let json = #"{"type":"approval","approval":{"id":"tc_2","kind":"question","tool":"user.ask","question":"Which calendar?","state":"pending"}}"#
        guard case .approval(let a)? = AgentEvent.decode(json) else { return XCTFail("not an approval") }
        XCTAssertEqual(a.kind, .question)
        XCTAssertEqual(a.title, "Which calendar?")
        XCTAssertNil(a.tool)
        XCTAssertEqual(a.options, [])
    }

    // kip#154: a question's choices come as options, shown as buttons.
    func testAQuestionsChoicesAreItsOptions() {
        let json = #"{"type":"approval","approval":{"id":"tc_3","kind":"question","tool":"user.ask","question":"My check still fails. Should I keep trying, or stop here?","options":["Keep trying"," Stop here ",""],"state":"pending"}}"#
        guard case .approval(let a)? = AgentEvent.decode(json) else { return XCTFail("not an approval") }
        XCTAssertEqual(a.options, ["Keep trying", "Stop here"])
        // Options that don't decode leave a question without buttons, never no question.
        let odd = #"{"type":"approval","approval":{"id":"tc_4","kind":"question","question":"Which?","options":"yes|no","state":"pending"}}"#
        guard case .approval(let b)? = AgentEvent.decode(odd) else { return XCTFail("not an approval") }
        XCTAssertEqual(b.title, "Which?")
        XCTAssertEqual(b.options, [])
    }

    func testForwardedExeatApprovalIsASandboxApprovalInItsConversation() {
        let json = #"{"type":"approval","approval":{"id":"ap_8bed2e1eac13","session_id":"ses_12510","sandbox":"sbx_2a683f2c","label":"connect example.com","detail":"CONNECT  host=example.com","created":"2026-12-17T04:46:12.744135535+00:00","state":"pending","host":"example.com","expires":"2026-12-17T04:56:12.744139475+00:00"},"conv":"conv_1","run":"run_1"}"#
        guard case .approval(let a)? = AgentEvent.decode(json) else { return XCTFail("not an approval") }
        XCTAssertEqual(a.kind, .sandbox)
        XCTAssertEqual(a.title, "Connecting to a website")
        XCTAssertEqual(a.target, "example.com")
        XCTAssertEqual(a.detail, "CONNECT  host=example.com")
        XCTAssertEqual(a.conv, "conv_1")
        XCTAssertEqual(a.run, "run_1")
        XCTAssertEqual(a.timeoutSecs, 600)
        XCTAssertTrue(a.isPending)
    }

    func testAnUnlistedSiteAsksInPlainWords() {
        let json = #"{"type":"approval","approval":{"id":"ap_8bed2e1eac14","sandbox":"sbx_2a683f2c","label":"open linkedin.com","detail":"CONNECT www.linkedin.com:443","created":"2026-12-17T04:46:12.744135535+00:00","state":"pending","host":"www.linkedin.com","site":"linkedin.com","expires":"2026-12-17T04:56:12.744139475+00:00"},"conv":"conv_1","run":"run_1"}"#
        guard case .approval(let a)? = AgentEvent.decode(json) else { return XCTFail("not an approval") }
        XCTAssertEqual(a.kind, .site)
        XCTAssertEqual(a.site, "linkedin.com")
        XCTAssertEqual(a.title, "Allow Kip to open linkedin.com?")
        XCTAssertNil(a.target)
        XCTAssertNil(a.detail, "the connection's own detail means nothing to people")
        XCTAssertEqual(a.conv, "conv_1")
        XCTAssertEqual(a.timeoutSecs, 600)
    }

    func testWhatAPageNeedsFromOtherSitesIsOneQuestionThatNamesThemAll() {
        let json = #"{"type":"approval","approval":{"id":"ap_8bed2e1eac16","label":"load files from fonts.net, shopcdn.com for shop.com","detail":"fonts.net, shopcdn.com","created":"2026-12-17T04:46:12.744135535+00:00","state":"pending","sites":["fonts.net","shopcdn.com"],"page":"shop.com","expires":"2026-12-17T04:56:12.744139475+00:00"},"conv":"conv_1","run":"run_1"}"#
        guard case .approval(let a)? = AgentEvent.decode(json) else { return XCTFail("not an approval") }
        XCTAssertEqual(a.kind, .site)
        XCTAssertNil(a.site)
        XCTAssertEqual(a.pageSites, ["fonts.net", "shopcdn.com"])
        XCTAssertEqual(a.title, "Let shop.com load files from other websites?")
        XCTAssertEqual(a.target, "fonts.net and shopcdn.com")
        XCTAssertFalse(a.ended)
        // One odd name and the card can't say what a yes would open, so it isn't this card.
        XCTAssertEqual(ExeatApproval(id: "ap_1", label: "x", state: "pending", sites: ["fonts.net", "a b"]).approval.kind, .sandbox)
    }

    func testAnInstallAsksWhatAndWhyInPlainWords() {
        let json = #"{"type":"approval","approval":{"id":"ap_8bed2e1eac15","sandbox":"sbx_2a683f2c","label":"install Node packages vite, three","detail":"npm install -g vite three","created":"2026-12-17T04:46:12.744135535+00:00","state":"pending","install":{"kind":"npm","what":"Node packages","packages":["vite","three"],"why":"to build the tugboat page"},"expires":"2026-12-17T04:56:12.744139475+00:00"},"conv":"conv_1","run":"run_1"}"#
        guard case .approval(let a)? = AgentEvent.decode(json) else { return XCTFail("not an approval") }
        XCTAssertEqual(a.kind, .install)
        XCTAssertEqual(a.title, "Allow Kip to install vite and three?")
        XCTAssertEqual(a.target, "To build the tugboat page.")
        XCTAssertEqual(a.detail, "npm install -g vite three")
        XCTAssertEqual(a.install?.alwaysNote, "Always Allow lets Kip install Node packages without asking again.")
        XCTAssertEqual(a.conv, "conv_1")
        XCTAssertEqual(a.timeoutSecs, 600)

        let rust = InstallAsk(kind: "rust", what: "Rust")
        XCTAssertEqual(rust.question, "Allow Kip to install Rust?")
        XCTAssertEqual(InstallAsk(kind: "golang", what: "Go", packages: ["1.23.4"]).question, "Allow Kip to install Go 1.23.4?")
        let project = InstallAsk(kind: "npm", what: "Node packages", project: "Ultra-Water")
        XCTAssertEqual(project.question, "Allow Kip to install this project\u{2019}s Node packages?")
        let system = InstallAsk(kind: "apt", what: "System packages", packages: ["ffmpeg"])
        XCTAssertEqual(system.alwaysNote, "Always Allow lets Kip install system packages without asking again.")
        let many = InstallAsk(kind: "pip", what: "Python packages", packages: ["a", "b", "c", "d", "e", "f"])
        XCTAssertEqual(many.question, "Allow Kip to install a, b, c, d and 2 more?")
    }

    func testASiteThatIsNotAPlainNameIsAnOrdinarySandboxAsk() {
        for odd in ["", "localhost", "linkedin.com/../x", "LinkedIn .com", "x..com", ".com"] {
            let a = ExeatApproval(id: "ap_1", label: "connect example.com", state: "pending", host: "example.com", site: odd).approval
            XCTAssertEqual(a.kind, .sandbox, odd)
            XCTAssertNil(a.site, odd)
        }
        XCTAssertEqual(ExeatApproval.plainSite("LinkedIn.com"), "linkedin.com")
    }

    func testNanosecondTimesAreRead() {
        XCTAssertEqual(Timestamp.millisecondsOnly("2026-12-17T04:46:12.744135535+00:00"), "2026-12-17T04:46:12.744+00:00")
        XCTAssertEqual(Timestamp.millisecondsOnly("2026-12-17T09:41:00.123-08:00"), "2026-12-17T09:41:00.123-08:00")
        XCTAssertEqual(Timestamp.millisecondsOnly("2026-12-17T09:41:00Z"), "2026-12-17T09:41:00Z")
        XCTAssertNotNil(Timestamp.date("2026-12-17T04:46:12.744135535+00:00"))
    }

    func testUnknownTypesAreIgnored() {
        XCTAssertNil(AgentEvent.decode(#"{"type":"something_new","x":1}"#))
        XCTAssertNil(AgentEvent.decode("not json"))
    }

    func testApprovalListIncludesExeat() throws {
        let json = #"{"approvals":[{"id":"tc_1","kind":"tool","tool":"shell.exec","label":"Run","state":"pending"}],"exeat":[{"id":"ap_1","session_id":"s","label":"Reach github.com","detail":"GET only","created":"2026-12-17T09:41:00Z","state":"pending"}]}"#
        let list = try JSONDecoder().decode(ApprovalList.self, from: Data(json.utf8))
        XCTAssertEqual(list.all.map(\.id), ["tc_1", "ap_1"])
        XCTAssertEqual(list.all.last?.kind, .sandbox)
    }

    func testHistoryAndConversationRows() throws {
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(#"{"id":"conv_1","messages":[{"seq":1,"ts":"2026-12-17T09:41:00.123-08:00","run":"run_1","role":"user","content":"Hi"},{"seq":2,"ts":"2026-12-17T09:41:02.000-08:00","run":"run_1","role":"assistant","content":"Hello"}]}"#.utf8))
        XCTAssertEqual(history.messages.map(\.text), ["Hi", "Hello"])
        XCTAssertEqual(history.messages.map(\.role), [.user, .assistant])
        XCTAssertNotNil(history.messages.first?.date)

        struct List: Decodable { var conversations: [ConversationSummary] }
        let list = try JSONDecoder().decode(List.self, from: Data(#"{"conversations":[{"id":"conv_1","title":"Hi","runs":1,"last_run":"run_1","updated":"2026-12-17T09:41:02.000-08:00","active_run":"run_2"},{"id":"conv_2","runs":0}]}"#.utf8))
        XCTAssertEqual(list.conversations.first?.activeRun, "run_2")
        XCTAssertNil(list.conversations.last?.title)
    }

    func testAnsweredQuestionsAndDecisionsStayInTheHistory() throws {
        let json = #"""
        {"id":"conv_1","messages":[
          {"seq":1,"run":"run_1","role":"user","content":"plan my surf"},
          {"seq":3,"run":"run_1","role":"assistant","content":"Which beach?","kind":"question","id":"tc_1"},
          {"seq":4,"run":"run_1","role":"user","content":"Goldenwest","kind":"answer","id":"tc_1","state":"answered"},
          {"seq":5,"run":"run_1","role":"assistant","content":"Checking the tide now.","kind":"note"},
          {"seq":7,"run":"run_1","role":"user","content":"","kind":"approval","id":"tc_2","state":"approved","tool":"exeat.read","label":"exeat.read: README.md"},
          {"seq":9,"run":"run_1","role":"user","content":"","kind":"approval","id":"ap_3f9c","state":"denied","tool":"exeat.run","label":"connect linkedin.com"},
          {"seq":11,"run":"run_1","role":"user","content":"","kind":"answer","id":"tc_4","state":"expired"},
          {"seq":12,"run":"run_1","role":"user","content":"","kind":"something_new"}
        ]}
        """#
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        let m = history.messages
        XCTAssertEqual(m.count, 7, "a kind this Kip doesn't know is left out")
        XCTAssertEqual(m[1].kind, .question)
        XCTAssertEqual(m[1].role, .assistant)
        XCTAssertEqual(m[2].kind, .answer)
        XCTAssertEqual(m[2].text, "Goldenwest")
        XCTAssertEqual(m[2].about, "tc_1")
        XCTAssertEqual(m[3].kind, .note)
        XCTAssertTrue(m[3].isBubble)
        XCTAssertEqual(m[4].kind, .record(Record(outcome: .allowed, title: "Reading a file", target: "README.md")))
        XCTAssertEqual(m[5].kind, .record(Record(outcome: .denied, title: "Connecting to a website", target: "linkedin.com")),
                       "a sandbox request is named by its own label, not the tool that was running")
        XCTAssertEqual(m[6].kind, .record(Record(outcome: .unanswered)))
        XCTAssertFalse(m[4].isBubble)
        XCTAssertTrue(m[2].isBubble)
    }

    func testASandboxRequestWithNoLabelNamesNoBuildingBlock() throws {
        let json = #"{"id":"c","messages":[{"seq":1,"role":"user","content":"","kind":"approval","id":"ap_1","state":"expired","tool":"exeat.run","label":"exeat approval"}]}"#
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.messages.first?.kind, .record(Record(outcome: .unanswered, title: "Using a tool")))
    }

    func testConversationListEvents() {
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"conversation","change":"renamed","conv":"c","title":"Dog demo","renamed":true}"#),
            .conversationRenamed(conv: "c", title: "Dog demo", renamed: true)
        )
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"conversation","change":"titled","conv":"c","title":"Three.js dog demo","renamed":false}"#),
            .conversationRenamed(conv: "c", title: "Three.js dog demo", renamed: false)
        )
        XCTAssertEqual(AgentEvent.decode(#"{"type":"conversation","change":"deleted","conv":"c"}"#), .conversationDeleted("c"))
        XCTAssertEqual(
            AgentEvent.decode(#"{"type":"conversations","change":"reordered","order":["b","a"]}"#),
            .conversationsReordered(["b", "a"])
        )
        XCTAssertNil(AgentEvent.decode(#"{"type":"conversation","change":"pinned","conv":"c"}"#))
    }

    func testARenamedRowSaysSo() throws {
        let json = #"{"conversations":[{"id":"c","title":"Dog demo","renamed":true,"runs":1},{"id":"d","runs":0}]}"#
        struct List: Decodable { var conversations: [ConversationSummary] }
        let rows = try JSONDecoder().decode(List.self, from: Data(json.utf8)).conversations
        XCTAssertEqual(rows.map(\.renamed), [true, false])
    }

    func testQueuedRunAndUserMessageEvents() {
        let queuedJSON = #"{"type":"run","run":{"id":"run_2","conv":"conv_1","state":"queued","alias":"fast"}}"#
        guard case .run(let queuedRun)? = AgentEvent.decode(queuedJSON) else {
            return XCTFail("expected queued run event")
        }
        XCTAssertTrue(queuedRun.isQueued)
        XCTAssertFalse(queuedRun.isRunning)

        let runningJSON = #"{"type":"run","run":{"id":"run_2","conv":"conv_1","state":"running","alias":"fast"}}"#
        guard case .run(let runningRun)? = AgentEvent.decode(runningJSON) else {
            return XCTFail("expected running run event")
        }
        XCTAssertFalse(runningRun.isQueued)
        XCTAssertTrue(runningRun.isRunning)

        let userJSON = #"{"type":"message","conv":"conv_1","run":"run_2","role":"user","content":"Follow up","scheduled":"sch_1"}"#
        XCTAssertEqual(
            AgentEvent.decode(userJSON),
            .userMessage(conv: "conv_1", run: "run_2", content: "Follow up", attachments: [], scheduled: "sch_1")
        )
    }

    func testSendReceiptDecoding() throws {
        let queued = try JSONDecoder().decode(
            SendReceipt.self,
            from: Data(#"{"run":"run_2","conv":"conv_1","alias":"fast","trace":"t","queued":true,"position":1}"#.utf8)
        )
        XCTAssertEqual(queued, SendReceipt(run: "run_2", queued: true, position: 1))

        let immediate = try JSONDecoder().decode(
            SendReceipt.self,
            from: Data(#"{"run":"run_1","conv":"conv_1","queued":false}"#.utf8)
        )
        XCTAssertEqual(immediate, SendReceipt(run: "run_1", queued: false, position: nil))

        let legacy = try JSONDecoder().decode(
            SendReceipt.self,
            from: Data(#"{"run":"run_0"}"#.utf8)
        )
        XCTAssertEqual(legacy, SendReceipt(run: "run_0", queued: false, position: nil))
    }

    func testHistoryDecodesQueuedMessagesAndConversationQueuedCount() throws {
        let json = #"""
        {
          "id": "conv_1",
          "active_run": "run_1",
          "messages": [
            {"seq": 1, "ts": "2026-12-18T10:00:00Z", "run": "run_1", "role": "user", "content": "First"}
          ],
          "queued": [
            {
              "run": "run_2",
              "role": "user",
              "content": "Second",
              "ts": "2026-12-18T10:00:05Z",
              "attachments": [{"id": "att_1", "name": "Notes.txt", "type": "text/plain", "size": 42, "kind": "file"}],
              "scheduled": "sch_9"
            }
          ]
        }
        """#
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.activeRun, "run_1")
        XCTAssertEqual(history.messages.map(\.text), ["First"])
        XCTAssertEqual(history.queued.count, 1)
        let q = try XCTUnwrap(history.queued.first)
        XCTAssertEqual(q.run, "run_2")
        XCTAssertEqual(q.role, .user)
        XCTAssertEqual(q.text, "Second")
        XCTAssertEqual(q.status, .queued)
        XCTAssertNotNil(q.date)
        XCTAssertEqual(q.attachments.map(\.name), ["Notes.txt"])
        XCTAssertEqual(q.scheduled, "sch_9")

        struct List: Decodable { var conversations: [ConversationSummary] }
        let list = try JSONDecoder().decode(
            List.self,
            from: Data(#"{"conversations":[{"id":"conv_1","active_run":"run_1","queued_count":2},{"id":"conv_2"}]}"#.utf8)
        )
        XCTAssertEqual(list.conversations.map(\.queuedCount), [2, 0])
    }

    func testAssetsUpdatedEvent() throws {
        let json = #"""
        {"type": "assets.updated", "conversation_id": "conv_1",
         "added_media_and_files": [
            {"id": "asset_1", "kind": "image", "source": "generated", "name": "chart.png", "mime_type": "image/png",
             "size_bytes": 2048, "url": "/v1/conversations/conv_1/attachments/att_1", "message_id": "msg_1",
             "run_id": "run_1", "created_at": "2026-12-21T20:00:00Z"},
            {"name": "no id"}
         ],
         "added_links": [
            {"id": "link_1", "url": "https://github.com/kip", "domain": "github.com", "title": "Kip", "sender": "tool",
             "created_at": "2026-12-21T20:00:00Z"},
            {"id": "broken"}
         ]}
        """#
        guard case .assetsUpdated(let conv, let files, let links)? = AgentEvent.decode(json) else {
            return XCTFail("Expected assets.updated")
        }
        XCTAssertEqual(conv, "conv_1")
        XCTAssertEqual(files.map(\.id), ["asset_1"])
        XCTAssertEqual(files.first?.attachmentID, "att_1")
        XCTAssertEqual(files.first?.source, .generated)
        XCTAssertEqual(links.map(\.id), ["link_1"])
        XCTAssertEqual(links.first?.sender, .tool)
        XCTAssertEqual(links.first?.title, "Kip")
    }

    func testAssetsUpdatedFallsBackToConvAndToleratesMissingLists() {
        XCTAssertEqual(AgentEvent.decode(#"{"type":"assets.updated","conv":"c","added_links":[{"url":"https://a.example","sender":"user"}]}"#),
                       .assetsUpdated(conv: "c", files: [], links: [ConversationLink(id: "https://a.example", url: "https://a.example", sender: .user)]))
        XCTAssertEqual(AgentEvent.decode(#"{"type":"assets.updated","conversation_id":"c"}"#),
                       .assetsUpdated(conv: "c", files: [], links: []))
        // conversation_id wins over conv.
        XCTAssertEqual(AgentEvent.decode(#"{"type":"assets.updated","conversation_id":"a","conv":"b"}"#),
                       .assetsUpdated(conv: "a", files: [], links: []))
        // A list of the wrong shape is left out, not the event.
        XCTAssertEqual(AgentEvent.decode(#"{"type":"assets.updated","conv":"c","added_media_and_files":{"x":1}}"#),
                       .assetsUpdated(conv: "c", files: [], links: []))
        XCTAssertNil(AgentEvent.decode(#"{"type":"assets.updated","added_links":[]}"#))
        XCTAssertNil(AgentEvent.decode(#"{"type":"assets.updated","conversation_id":""}"#))
    }

    func testRunErrorDecodesSubscriptionSignInRequirementFromRunOrRoot() throws {
        let nested = #"""
        {"type":"run","run":{"id":"run_sub_1","conv":"c1","state":"error","code":"subscription_sign_in_required","agent":"claude","error":"Claude not signed in"}}
        """#
        guard case .run(let r1)? = AgentEvent.decode(nested) else { return XCTFail("expected run event") }
        let req1 = try XCTUnwrap(r1.subscriptionSignInRequirement)
        XCTAssertEqual(req1.agent, "claude")
        XCTAssertEqual(req1.run, "run_sub_1")
        XCTAssertEqual(req1.preferredMethodID, "claude-subscription")

        let root = #"""
        {"type":"run","code":"subscription_sign_in_required","agent":"agy","run":{"id":"run_sub_2","conv":"c1","state":"error","error":"Sign in required"}}
        """#
        guard case .run(let r2)? = AgentEvent.decode(root) else { return XCTFail("expected run event") }
        let req2 = try XCTUnwrap(r2.subscriptionSignInRequirement)
        XCTAssertEqual(req2.agent, "agy")
        XCTAssertEqual(req2.run, "run_sub_2")
        XCTAssertEqual(req2.preferredMethodID, "agy-subscription")

        let legacy = #"""
        {"type":"run","run":{"id":"run_sub_3","conv":"c1","state":"error","error":"subscription agent `agent/codex/gpt-6` is not signed in"}}
        """#
        guard case .run(let r3)? = AgentEvent.decode(legacy) else { return XCTFail("expected run event") }
        let req3 = try XCTUnwrap(r3.subscriptionSignInRequirement)
        XCTAssertEqual(req3.agent, "codex")
        XCTAssertEqual(req3.preferredMethodID, "codex-subscription")
    }

    func testSendReceiptAllDispositionsUnknownAndLegacyFallback() throws {
        let cases: [(String, SendDisposition)] = [
            ("started", .started),
            ("steered", .steered),
            ("interrupted", .interrupted),
            ("stopped", .stopped),
            ("queued", .queued),
            ("future_mode", .unknown("future_mode")),
        ]
        for (raw, expected) in cases {
            let json = #"{"run":"run_1","queued":\#(raw == "queued"),"disposition":"\#(raw)","target_run":"run_0","client_message_id":"cid_1","steer_id":"str_1"}"#
            let receipt = try JSONDecoder().decode(SendReceipt.self, from: Data(json.utf8))
            XCTAssertEqual(receipt.disposition, expected)
            XCTAssertEqual(receipt.effectiveDisposition, expected)
            XCTAssertEqual(receipt.targetRun, "run_0")
            XCTAssertEqual(receipt.clientMessageID, "cid_1")
            XCTAssertEqual(receipt.steerID, "str_1")
        }

        let legacyQueued = try JSONDecoder().decode(SendReceipt.self, from: Data(#"{"run":"run_2","queued":true,"position":1}"#.utf8))
        XCTAssertNil(legacyQueued.disposition)
        XCTAssertEqual(legacyQueued.effectiveDisposition, .queued)

        let legacyStarted = try JSONDecoder().decode(SendReceipt.self, from: Data(#"{"run":"run_1"}"#.utf8))
        XCTAssertNil(legacyStarted.disposition)
        XCTAssertEqual(legacyStarted.effectiveDisposition, .started)
    }

    func testCreatedConversationDecodingAndEffectiveReceipt() throws {
        let legacy = try JSONDecoder().decode(CreatedConversation.self, from: Data(#"{"id":"conv_1","created":"2026-12-21T10:00:00Z"}"#.utf8))
        XCTAssertEqual(legacy.id, "conv_1")
        XCTAssertNil(legacy.effectiveReceipt)

        let flat = try JSONDecoder().decode(
            CreatedConversation.self,
            from: Data(#"{"id":"conv_2","alias":"opus","run":"run_9","disposition":"started","client_message_id":"cid_9","queued":false}"#.utf8)
        )
        XCTAssertEqual(flat.alias, "opus")
        XCTAssertEqual(flat.effectiveReceipt, SendReceipt(run: "run_9", queued: false, disposition: .started, clientMessageID: "cid_9"))

        let emptyStrings = try JSONDecoder().decode(
            SendReceipt.self,
            from: Data(#"{"run":"run_10","disposition":"started","client_message_id":"","steer_id":"","target_run":""}"#.utf8)
        )
        XCTAssertNil(emptyStrings.clientMessageID)
        XCTAssertNil(emptyStrings.steerID)
        XCTAssertNil(emptyStrings.targetRun)

        let nested = try JSONDecoder().decode(
            CreatedConversation.self,
            from: Data(#"{"id":"conv_3","alias":"fast","receipt":{"run":"run_3","queued":false,"disposition":"started","client_message_id":"cid_3"}}"#.utf8)
        )
        XCTAssertEqual(nested.effectiveReceipt, SendReceipt(run: "run_3", queued: false, disposition: .started, clientMessageID: "cid_3"))
    }

    func testRunInfoStatePredicates() {
        let running = RunInfo(id: "r1", conv: "c", state: "running")
        XCTAssertTrue(running.isRunning)
        XCTAssertFalse(running.isCancelling)
        XCTAssertTrue(running.isActive)
        XCTAssertFalse(running.isTerminal)

        let cancelling = RunInfo(id: "r2", conv: "c", state: "cancelling")
        XCTAssertFalse(cancelling.isRunning)
        XCTAssertTrue(cancelling.isCancelling)
        XCTAssertTrue(cancelling.isActive)
        XCTAssertFalse(cancelling.isTerminal)

        let queued = RunInfo(id: "r3", conv: "c", state: "queued")
        XCTAssertTrue(queued.isQueued)
        XCTAssertFalse(queued.isActive)
        XCTAssertFalse(queued.isTerminal)

        for terminalState in ["cancelled", "done", "error"] {
            let run = RunInfo(id: "r4", conv: "c", state: terminalState)
            XCTAssertTrue(run.isTerminal, terminalState)
            XCTAssertFalse(run.isActive, terminalState)
        }
    }

    func testUserMessageEchoAndSteerLifecycleEvents() {
        let userJSON = #"{"type":"message","conv":"conv_1","run":"run_1","role":"user","content":"Also check wind","client_message_id":"cid_1","disposition":"steered","steered":true,"steer_id":"str_1","target_run":"run_1"}"#
        XCTAssertEqual(
            AgentEvent.decode(userJSON),
            .userMessage(
                conv: "conv_1",
                run: "run_1",
                content: "Also check wind",
                attachments: [],
                scheduled: nil,
                clientMessageID: "cid_1",
                disposition: .steered,
                steered: true,
                steerID: "str_1",
                targetRun: "run_1"
            )
        )

        let acceptedJSON = #"{"type":"steer.accepted","conv":"conv_1","run":"run_1","target_run":"run_1","steer_id":"str_1","client_message_id":"cid_1","content":"Also check wind"}"#
        XCTAssertEqual(
            AgentEvent.decode(acceptedJSON),
            .steerAccepted(conv: "conv_1", run: "run_1", targetRun: "run_1", steerID: "str_1", clientMessageID: "cid_1", content: "Also check wind")
        )

        let appliedJSON = #"{"type":"steer.applied","conv":"conv_1","target_run":"run_1","steer_id":"str_1","client_message_id":"cid_1","at":"after_tools","stage":"model"}"#
        XCTAssertEqual(
            AgentEvent.decode(appliedJSON),
            .steerApplied(conv: "conv_1", run: "run_1", targetRun: "run_1", steerID: "str_1", clientMessageID: "cid_1", at: "after_tools", stage: "model")
        )

        let rejectedWithPromo = #"{"type":"steer.rejected","conv":"conv_1","run":"run_1","target_run":"run_1","steer_id":"str_1","client_message_id":"cid_1","reason":"run_ended","promoted_run":"run_2"}"#
        XCTAssertEqual(
            AgentEvent.decode(rejectedWithPromo),
            .steerRejected(conv: "conv_1", run: "run_1", targetRun: "run_1", steerID: "str_1", clientMessageID: "cid_1", reason: "run_ended", promotedRun: "run_2")
        )

        let rejectedWithoutPromo = #"{"type":"steer.rejected","conv":"conv_1","run":"run_1","target_run":"run_1","steer_id":"str_2","reason":"run_cancelled"}"#
        XCTAssertEqual(
            AgentEvent.decode(rejectedWithoutPromo),
            .steerRejected(conv: "conv_1", run: "run_1", targetRun: "run_1", steerID: "str_2", clientMessageID: nil, reason: "run_cancelled", promotedRun: nil)
        )
    }

    func testHistoryDecodesSteerAndClientMessageIDFields() throws {
        let json = #"""
        {
          "id": "conv_1",
          "active_run": "run_1",
          "messages": [
            {"seq": 1, "run": "run_1", "role": "user", "content": "First", "client_message_id": "cid_1", "disposition": "started"},
            {"seq": 2, "run": "run_1", "role": "user", "content": "Steer", "client_message_id": "cid_2", "steered": true, "steer_id": "str_1", "target_run": "run_1"}
          ],
          "queued": [
            {"run": "run_2", "role": "user", "content": "Later", "client_message_id": "cid_3", "disposition": "queued"}
          ]
        }
        """#
        let history = try JSONDecoder().decode(ConversationHistory.self, from: Data(json.utf8))
        XCTAssertEqual(history.messages[0].clientMessageID, "cid_1")
        XCTAssertEqual(history.messages[0].disposition, .started)
        XCTAssertNil(history.messages[0].steerState)

        XCTAssertEqual(history.messages[1].clientMessageID, "cid_2")
        XCTAssertEqual(history.messages[1].disposition, .steered)
        XCTAssertEqual(history.messages[1].steerID, "str_1")
        XCTAssertEqual(history.messages[1].targetRun, "run_1")
        XCTAssertEqual(history.messages[1].steerState, .applied(at: nil))

        XCTAssertEqual(history.queued.first?.clientMessageID, "cid_3")
        XCTAssertEqual(history.queued.first?.disposition, .queued)
    }

    func testAgentHealthCapabilitiesSteerCaptionsAndWorkLiveStatus() {
        let health = AgentHealth(name: "planloop", version: "1", apiVersion: 1, capabilities: ["fast_submit", "mid_run_steer", "create_and_send"])
        XCTAssertTrue(health.supportsFastSubmit)
        XCTAssertTrue(health.supportsMidRunSteer)
        XCTAssertTrue(health.supportsCreateAndSend)

        let legacy = AgentHealth(name: "planloop", version: "0", apiVersion: 1, capabilities: [])
        XCTAssertFalse(legacy.supportsFastSubmit)
        XCTAssertFalse(legacy.supportsMidRunSteer)
        XCTAssertFalse(legacy.supportsCreateAndSend)

        XCTAssertEqual(SteerState.pending.caption, "Steering\u{2026}")
        XCTAssertEqual(SteerState.applied(at: "after_tools").caption, "Added to current task")
        XCTAssertEqual(SteerState.rejected(reason: "run_ended").caption, "Not added \u{2014} Kip had already finished")
        XCTAssertEqual(SteerState.rejected(reason: "run_cancelled").caption, "Not added \u{2014} stopped before it reached Kip")
        XCTAssertEqual(SteerState.rejected(reason: "run_errored").caption, "Not added \u{2014} the task ended with an error")
        XCTAssertEqual(SteerState.rejected(reason: "other").caption, "Not added to current task")

        let step = WorkStep(id: "tc_1", run: "r1", tool: "web.get", target: "weather.gov")
        XCTAssertEqual(WorkSummary.liveStatus(isCancelling: true, currentStep: step, activity: "web.get", activityAgent: nil), "Stopping\u{2026}")
        XCTAssertEqual(WorkSummary.liveStatus(isCancelling: false, currentStep: step, activity: "web.get", activityAgent: nil), "Reading weather.gov")
        XCTAssertEqual(WorkSummary.liveStatus(isCancelling: false, currentStep: nil, activity: "exeat.run", activityAgent: "Claude Code"), "Claude Code is working on your project")
        XCTAssertEqual(WorkSummary.liveStatus(isCancelling: false, currentStep: nil, activity: nil, activityAgent: nil), "Kip is on it")
    }
}

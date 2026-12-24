import XCTest
@testable import KipKit

/// Each person's own plans, from any of their devices (kip#137).
final class OwnPlansTests: XCTestCase {
    func testReadsThePlansAndLeavesOutOneThatDoesntWork() throws {
        let list = try JSONDecoder().decode(OwnPlanList.self, from: Data("""
        {"person": "p_01ABCD", "plans": [
          {"id": "agy", "name": "Google AI", "alias": "agent/agy", "signed_in": false, "state": "sign_in"},
          {"id": "codex", "name": "ChatGPT", "alias": "agent/codex", "signed_in": true, "state": "sign_in_again"},
          {"id": "claude", "name": "Claude", "alias": "agent/claude", "signed_in": true, "state": "ready"}]}
        """.utf8))
        XCTAssertEqual(OwnPlan.listed(list.plans).map(\.id), ["claude", "codex"])
        XCTAssertEqual(OwnPlan.note(list.plans), "Kip uses it when a job suits it.")
        XCTAssertNil(OwnPlan.note([]))
        var google = list.plans[0]
        google.signedIn = true
        XCTAssertEqual(OwnPlan.listed([google]).map(\.id), ["agy"], "someone who has it still sees it")
    }

    func testOpensOnlyAServicesOwnPage() throws {
        func page(_ url: String) throws -> URL? {
            try JSONDecoder().decode(PlanSignIn.self, from: Data("""
            {"id": "claude", "signed_in": false, "sign_in": {"state": "waiting", "url": "\(url)", "show_code": null,
             "paste_code": true, "expires_in": 900, "error": null}}
            """.utf8)).progress?.url
        }
        XCTAssertNotNil(try page("https://claude.ai/oauth/authorize?x=1"))
        XCTAssertNil(try page("https://claude.ai.example.com/"))
        XCTAssertNil(try page("http://claude.ai/"))
    }

    // MARK: At a plan's limit

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        c.locale = Locale(identifier: "en_US")
        return c
    }

    func testSaysOnceWhatAnswersWhileAPlanIsAtItsLimit() {
        let now = Timestamp.date("2026-12-24T20:00:00Z")!
        // The system puts a narrow space before PM.
        func note(_ limit: PlanLimit, isOwner: Bool) -> String? {
            limit.note(isOwner: isOwner, now: now, calendar: calendar)?.replacingOccurrences(of: "\u{202F}", with: " ")
        }
        var limit = PlanLimit(run: "run_1", plan: "claude", until: Timestamp.date("2026-12-25T01:00:00Z"), answersWith: .key, provider: "OpenRouter")
        XCTAssertEqual(note(limit, isOwner: false), "Your Claude plan is at its limit until 5:00 PM. Until then, Kip uses the model your family shares.")
        XCTAssertEqual(note(limit, isOwner: true), "Your Claude plan is at its limit until 5:00 PM. Until then, Kip uses your OpenRouter key, which you pay for.")
        limit.answersWith = .mac
        XCTAssertEqual(note(limit, isOwner: true), "Your Claude plan is at its limit until 5:00 PM.")
        limit.until = nil
        XCTAssertEqual(note(limit, isOwner: true), "Your Claude plan is at its limit for now.")
        limit.answersWith = nil
        XCTAssertNil(note(limit, isOwner: true), "another plan of theirs took over")
        XCTAssertEqual(PlanLimit.when(Timestamp.date("2026-12-27T01:00:00Z")!, now: now, calendar: calendar)
            .replacingOccurrences(of: "\u{202F}", with: " "), "Saturday at 5:00 PM")
    }

    func testReadsTheEventsAboutPlans() {
        let limit = AgentEvent.decode(#"{"type":"plans.at_limit","conv":"conv_1","run":"run_1","plan":"claude","until":"2026-12-25T01:00:00Z","answers_with":"key","provider_name":"OpenRouter","stopped":false}"#)
        XCTAssertEqual(limit, .planLimit(conv: "conv_1", PlanLimit(run: "run_1", plan: "claude", until: Timestamp.date("2026-12-25T01:00:00Z"),
                                                                  answersWith: .key, provider: "OpenRouter")))
        XCTAssertEqual(AgentEvent.decode(#"{"type":"plans.sign_in_ended","conv":"conv_1","run":"run_1","plan":"codex"}"#),
                       .planSignInEnded(conv: "conv_1", run: "run_1", plan: "codex"))
        XCTAssertEqual(AgentEvent.decode(#"{"type":"plans.offer","conv":"conv_1","run":"run_1"}"#), .planOffer(conv: "conv_1", run: "run_1"))
        XCTAssertEqual(AgentEvent.decode(#"{"type":"plans.offer_answered"}"#), .planOfferAnswered)
    }
}

/// The steps of a sign-in, against a Mac that answers as told.
@MainActor
final class PlanSignInFlowTests: XCTestCase {
    private final class Mac: PlanSigning {
        var states: [OwnPlan.State] = [.signIn]
        var added: [String] = []
        var cancelled = 0
        var codes: [String] = []
        var now: PlanSignIn
        var afterCode: PlanSignIn?
        let plan: String

        init(_ plan: String, page: String, showCode: String? = nil) {
            self.plan = plan
            now = PlanSignIn(id: plan, progress: .init(state: .waiting, url: URL(string: page), showCode: showCode,
                                                       pasteCode: showCode == nil, expiresIn: 900))
        }

        func readPlans() async throws -> [OwnPlan] {
            let state = states.count > 1 ? states.removeFirst() : states[0]
            return [OwnPlan(id: plan, name: plan, state: state)]
        }
        func addPlanTool(_ id: String) async throws { added.append(id) }
        func startPlanSignIn(_ id: String) async throws -> PlanSignIn { now }
        func planSignIn(_ id: String) async throws -> PlanSignIn { now }
        func finishPlanSignIn(_ id: String, code: String) async throws -> PlanSignIn {
            codes.append(code)
            if let afterCode { now = afterCode }
            return now
        }
        func cancelPlanSignIn(_ id: String) async throws { cancelled += 1 }
    }

    private func makeFlow(_ mac: Mac, defaults: UserDefaults? = nil, now: @escaping () -> Date = Date.init) -> PlanSignInFlow {
        PlanSignInFlow(plan: mac.plan, service: mac, defaults: defaults, every: .milliseconds(5), now: now)
    }

    private func wait(_ flow: PlanSignInFlow, for step: PlanSignInFlow.Step, line: UInt = #line) async {
        for _ in 0..<400 where flow.step != step { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(flow.step, step, line: line)
    }

    func testClaudeGivesACodeToPaste() async {
        let mac = Mac("claude", page: "https://claude.ai/oauth/authorize")
        let flow = makeFlow(mac)
        flow.start()
        await wait(flow, for: .approve)
        XCTAssertEqual(flow.page?.host, "claude.ai")
        XCTAssertNotNil(flow.until)
        flow.pageClosed()
        XCTAssertEqual(flow.step, .paste(refused: false))

        // Something else was on the clipboard: it never leaves the phone.
        flow.paste("milk and eggs")
        XCTAssertEqual(flow.step, .paste(refused: true))
        XCTAssertTrue(mac.codes.isEmpty)

        mac.afterCode = PlanSignIn(id: "claude", progress: .init(state: .failed))
        flow.paste("wrong-code")
        await wait(flow, for: .paste(refused: true))

        mac.afterCode = PlanSignIn(id: "claude", signedIn: true)
        flow.paste(" right-code\n")
        await wait(flow, for: .done)
        XCTAssertEqual(mac.codes, ["wrong-code", "right-code"])
        flow.close()
        XCTAssertEqual(mac.cancelled, 0)
    }

    func testChatGPTTakesACodeAfterItsSettingIsOn() async {
        let defaults = UserDefaults(suiteName: "PlanSignInFlowTests-\(UUID().uuidString)")!
        let mac = Mac("codex", page: "https://auth.openai.com/codex/device", showCode: "ABCD-1234")
        let first = makeFlow(mac, defaults: defaults)
        first.start()
        await wait(first, for: .settingFirst)
        first.settingIsOn()
        await wait(first, for: .enter(code: "ABCD-1234"))
        mac.now = PlanSignIn(id: "codex", signedIn: true, progress: .init(state: .done))
        await wait(first, for: .done)

        mac.now = PlanSignIn(id: "codex", progress: .init(state: .waiting, url: URL(string: "https://auth.openai.com/codex/device"), showCode: "WXYZ-9876"))
        let again = makeFlow(mac, defaults: defaults)
        again.start()
        await wait(again, for: .enter(code: "WXYZ-9876"))
        again.close()
        for _ in 0..<100 where mac.cancelled == 0 { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(mac.cancelled, 1, "closing the sheet stops a sign-in that isn't finished")
    }

    func testGetsWhatThePlanNeedsFirstAndSaysWhenItCant() async {
        let mac = Mac("claude", page: "https://claude.ai/oauth/authorize")
        mac.states = [.notAdded, .adding, .adding, .signIn]
        let claude = makeFlow(mac)
        claude.start()
        await wait(claude, for: .approve)
        XCTAssertEqual(mac.added, ["claude"])

        let other = Mac("grok", page: "https://accounts.x.ai/", showCode: "ABCD-1234")
        other.states = [.notAdded]
        let grok = makeFlow(other)
        grok.start()
        await wait(grok, for: .needsTheMac)
        XCTAssertTrue(other.added.isEmpty)
    }

    func testSaysWhenItTookTooLong() async {
        var time = Date()
        let mac = Mac("claude", page: "https://claude.ai/oauth/authorize")
        let flow = makeFlow(mac, now: { time })
        flow.start()
        await wait(flow, for: .approve)
        time = time.addingTimeInterval(901)
        mac.now = PlanSignIn(id: "claude", progress: .init(state: .failed, error: "timed out"))
        await wait(flow, for: .ranOut)
    }

    /// One whose sign-in ended still reads as signed in while the next is under way.
    func testAnOldSignInIsNotTheNewOne() async {
        let mac = Mac("claude", page: "https://claude.ai/oauth/authorize")
        mac.states = [.signInAgain]
        mac.now.signedIn = true
        let flow = makeFlow(mac)
        flow.start()
        await wait(flow, for: .approve)
    }
}

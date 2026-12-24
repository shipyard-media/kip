import Foundation
import XCTest
@testable import KipKit

final class DoctorTests: XCTestCase {
    private let buildingBlocks = ["planloop", "exeat", "musterbook", "daemon", "sandbox policy", "socket", "exit", "docker"]

    private func assertPlain(_ report: DoctorReport, file: StaticString = #filePath, line: UInt = #line) {
        for check in report.checks {
            let words = [check.title, check.summary, check.explanation ?? "", check.fix?.label ?? "", check.fix?.approvalMessage ?? ""]
                .joined(separator: " ").lowercased()
            for name in buildingBlocks {
                XCTAssertFalse(words.contains(name), "\(name) in \(check.id): \(words)", file: file, line: line)
            }
        }
        for name in buildingBlocks {
            XCTAssertFalse(report.headline.lowercased().contains(name), file: file, line: line)
        }
    }

    func testEverythingRunningIsAllGood() {
        let report = KipDoctor.evaluate(DoctorInputs(
            services: .allRunning,
            engine: .running,
            workspaceImage: .present,
            network: .connected(devicesCanReach: true),
            agents: [.init(id: "grok", name: "Grok Build", state: .ready, isDefault: true)]
        ))
        XCTAssertEqual(report.headline, "Everything\u{2019}s working")
        XCTAssertFalse(report.hasProblem)
        XCTAssertEqual(report.checks.map(\.id), ["assistant", "workspace", "engine", "memory", "agent.grok", "network"])
        XCTAssertEqual(report.checks.map(\.title), ["Assistant", "Workspace", "Apple\u{2019}s container tool", "Memory", "Grok Build", "Private network"])
        XCTAssertTrue(report.checks.allSatisfy { $0.fix == nil })
        assertPlain(report)
    }

    func testMissingMemoryNamesNoBuildingBlock() {
        // #122: "Memory: musterbook was not found on this Mac."
        var states = LocalServicesStatus.allRunning.states
        states[.musterbook] = .unavailable("musterbook was not found on this Mac.")
        let report = KipDoctor.evaluate(DoctorInputs(services: LocalServicesStatus(states: states), missingParts: [.musterbook]))
        XCTAssertTrue(report.hasProblem)
        XCTAssertEqual(report.headline, "Kip needs a hand")
        let memory = try! XCTUnwrap(report.checks.first { $0.id == "memory" })
        XCTAssertEqual(memory.summary, "Missing")
        XCTAssertEqual(report.sorted.first?.id, "parts", "problems come first")
        XCTAssertTrue(report.checks.first { $0.id == "parts" }!.explanation!.contains("its memory"))
        assertPlain(report)
    }

    func testAHelperThatGaveUpOffersRestartUnlessKipIsAlreadyRepairing() {
        var states = LocalServicesStatus.allRunning.states
        states[.exeat] = .failed("Stopped unexpectedly (exit 1) after 5 restarts.")
        let status = LocalServicesStatus(states: states)

        let paused = KipDoctor.evaluate(DoctorInputs(services: status))
        let workspace = paused.checks.first { $0.id == "workspace" }!
        XCTAssertEqual(workspace.status, .problem)
        XCTAssertEqual(workspace.summary, "Isn\u{2019}t running")
        XCTAssertEqual(workspace.fix?.action, .restartServices)
        XCTAssertEqual(workspace.fix?.remote, true, "a restart can be asked for from iPhone")
        XCTAssertFalse(workspace.fix!.needsApproval)
        assertPlain(paused)

        let repairing = KipDoctor.evaluate(DoctorInputs(services: status, autoRepairing: true))
        XCTAssertEqual(repairing.checks.first { $0.id == "workspace" }?.status, .working)
        XCTAssertEqual(repairing.headline, "Kip is fixing things\u{2026}")
    }

    func testAnotherAppOnTheAddressIsExplained() {
        var states = LocalServicesStatus.allRunning.states
        states[.planloopd] = .failed("Did not respond in time.")
        let report = KipDoctor.evaluate(DoctorInputs(services: LocalServicesStatus(states: states), addressInUse: true))
        let assistant = report.checks.first { $0.id == "assistant" }!
        XCTAssertEqual(assistant.summary, "Another app is in the way")
        XCTAssertEqual(assistant.fix?.action, .restartServices)
        assertPlain(report)
    }

    func testAppleToolNotRunningAsksBeforeStartingIt() {
        let report = KipDoctor.evaluate(DoctorInputs(services: .allRunning, engine: .notRunning))
        let engine = report.checks.first { $0.id == "engine" }!
        XCTAssertEqual(engine.title, "Apple\u{2019}s container tool")
        XCTAssertEqual(engine.status, .problem)
        XCTAssertEqual(engine.fix?.action, .startEngine)
        XCTAssertTrue(engine.fix!.needsApproval)
        XCTAssertNotNil(engine.fix?.approvalMessage)
        XCTAssertFalse(report.checks.contains { $0.id == "image" }, "the image can't be checked until the tool runs")
        assertPlain(report)

        let missing = KipDoctor.evaluate(DoctorInputs(services: .allRunning, engine: .notInstalled))
        let get = missing.checks.first { $0.id == "engine" }!
        XCTAssertEqual(get.fix?.action, .getEngine)
        XCTAssertFalse(get.fix!.remote, "opening a download page is for the Mac")
        assertPlain(missing)
    }

    func testProtectionOffExplainsThePasswordFirst() {
        var states = LocalServicesStatus.allRunning.states
        states[.exeat] = .failed("Stopped unexpectedly (exit 1) after 5 restarts.")
        let report = KipDoctor.evaluate(DoctorInputs(services: LocalServicesStatus(states: states), engine: .unprotected))
        let protection = report.checks.first { $0.id == "protection" }!
        XCTAssertEqual(protection.status, .problem)
        XCTAssertEqual(protection.fix?.action, .protectWorkspace)
        XCTAssertTrue(protection.fix!.needsApproval)
        XCTAssertTrue(protection.fix!.approvalMessage!.contains("password"))
        XCTAssertFalse(protection.fix!.remote, "the password is typed on the Mac")
        // Restarting the workspace can't help until then, so it isn't offered.
        let workspace = report.checks.first { $0.id == "workspace" }!
        XCTAssertEqual(workspace.summary, "Waiting")
        XCTAssertNil(workspace.fix)
        assertPlain(report)
    }

    func testAMacThatCannotRunTheAgentPointsToAnother() {
        XCTAssertTrue(AgentMac.canRunAgent(appleSilicon: true, macOS: 26))
        XCTAssertTrue(AgentMac.canRunAgent(appleSilicon: true, macOS: 27))
        XCTAssertFalse(AgentMac.canRunAgent(appleSilicon: true, macOS: 15))
        XCTAssertFalse(AgentMac.canRunAgent(appleSilicon: false, macOS: 26))

        let report = KipDoctor.evaluate(DoctorInputs(services: .stopped, engine: .unsupported))
        XCTAssertEqual(report.checks.map(\.id), ["mac", "network"], "services that never start aren't problems")
        XCTAssertEqual(report.checks[0].status, .problem)
        assertPlain(report)
        let linked = KipDoctor.evaluate(DoctorInputs(services: .stopped, engine: .unsupported, usesAnotherMac: true))
        XCTAssertFalse(linked.hasProblem)
    }

    func testWorkspaceSetupSteps() {
        func next(_ engine: DoctorInputs.Engine, _ image: DoctorInputs.WorkspaceImage = .unknown, before: Bool = false) -> WorkspaceSetupStep? {
            WorkspaceSetupStep.next(engine: engine, image: image, startedBefore: before)
        }
        XCTAssertEqual(next(.notInstalled), .tool)
        XCTAssertEqual(next(.notRunning), .protection)
        XCTAssertNil(next(.notRunning, before: true), "Kip starts it by itself")
        XCTAssertEqual(next(.unprotected, before: true), .protection)
        XCTAssertEqual(next(.running, .missing(canBuild: true)), .workspace)
        XCTAssertEqual(next(.running, .building), .workspace)
        XCTAssertNil(next(.running, .present))
        XCTAssertNil(next(.unsupported))
        XCTAssertNil(next(.unknown))
        for step in WorkspaceSetupStep.allCases {
            let words = (step.title + " " + step.explanation).lowercased()
            for name in buildingBlocks { XCTAssertFalse(words.contains(name), "\(name): \(words)") }
        }
    }

    func testMissingWorkspaceImage() {
        let canBuild = KipDoctor.evaluate(DoctorInputs(services: .allRunning, engine: .running, workspaceImage: .missing(canBuild: true)))
        let image = canBuild.checks.first { $0.id == "image" }!
        XCTAssertEqual(image.status, .problem)
        XCTAssertEqual(image.fix?.action, .buildWorkspace)
        XCTAssertTrue(image.fix!.needsApproval, "downloading software asks first")
        XCTAssertTrue(image.fix!.remote)
        assertPlain(canBuild)

        let cannot = KipDoctor.evaluate(DoctorInputs(services: .allRunning, engine: .running, workspaceImage: .missing(canBuild: false)))
        XCTAssertNil(cannot.checks.first { $0.id == "image" }?.fix)

        let building = KipDoctor.evaluate(DoctorInputs(services: .allRunning, engine: .running, workspaceImage: .building))
        XCTAssertEqual(building.checks.first { $0.id == "image" }?.status, .working)
    }

    func testAgentsShowSignInAndSetUpStatesWithoutFixingThemHere() {
        let list = [
            CodingAgent(id: "grok", name: "Grok Build", added: true, signedIn: false, isDefault: true, state: .added),
            CodingAgent(id: "claude", name: "Claude", added: true, signedIn: true, state: .added),
            CodingAgent(id: "codex", name: "Codex", added: true, signedIn: false, state: .added),
            CodingAgent(id: "agy", name: "agy", added: false, state: .failed, problem: "pull access denied"),
            CodingAgent(id: "other", name: "Other", state: .notAdded),
        ]
        let agents = DoctorInputs.Agent.from(list)
        XCTAssertEqual(agents.map(\.id), ["grok", "claude", "codex", "agy"], "agents nobody added aren't listed")
        let report = KipDoctor.evaluate(DoctorInputs(services: .allRunning, agents: agents))
        let grok = report.checks.first { $0.id == "agent.grok" }!
        XCTAssertEqual(grok.status, .problem, "the default agent signed out needs a hand")
        XCTAssertEqual(grok.fix?.action, .signInAgent)
        XCTAssertEqual(grok.fix?.target, "grok")
        XCTAssertEqual(grok.fix?.id, "sign_in_agent:grok")
        XCTAssertFalse(grok.fix!.remote, "signing in happens on the Mac")
        XCTAssertEqual(report.checks.first { $0.id == "agent.codex" }?.status, .notice)
        XCTAssertEqual(report.checks.first { $0.id == "agent.claude" }?.status, .ok)
        let agy = report.checks.first { $0.id == "agent.agy" }!
        XCTAssertEqual(agy.fix?.action, .reinstallAgent)
        XCTAssertTrue(agy.fix!.needsApproval)
        XCTAssertFalse(agy.explanation!.contains("pull access"), "the build's own words stay out")
        assertPlain(report)
    }

    func testAnAPIKeyAloneIsNotASubscriptionSignIn() {
        let agents = DoctorInputs.Agent.from([
            CodingAgent(id: "claude", name: "Claude Code", added: true, signedIn: true, subscriptionSignedIn: false, isDefault: true, state: .added),
            CodingAgent(id: "codex", name: "Codex", added: true, signedIn: false, subscriptionSignedIn: true, state: .added),
        ])
        XCTAssertEqual(agents.map(\.state), [.apiKeyOnly, .ready], "a subscription alone is signed in")

        let keyIsEnough = KipDoctor.evaluate(DoctorInputs(services: .allRunning, agents: agents))
        let saved = keyIsEnough.checks.first { $0.id == "agent.claude" }!
        XCTAssertEqual(saved.status, .ok)
        XCTAssertEqual(saved.summary, "API key saved")

        let needed = KipDoctor.evaluate(DoctorInputs(services: .allRunning, agents: agents, defaultModelNeedsSignIn: "claude"))
        let claude = needed.checks.first { $0.id == "agent.claude" }!
        XCTAssertEqual(claude.status, .problem)
        XCTAssertEqual(claude.summary, "Subscription not signed in")
        XCTAssertEqual(claude.fix?.action, .signInAgent)
        XCTAssertEqual(claude.fix?.target, "claude")
        XCTAssertEqual(needed.checks.first { $0.id == "agent.codex" }?.status, .ok)
        assertPlain(needed)
    }

    func testNothingToAnswerWith() {
        XCTAssertNil(KipDoctor.evaluate(DoctorInputs(services: .allRunning)).checks.first { $0.id == "model" })
        let report = KipDoctor.evaluate(DoctorInputs(services: .allRunning, nothingAnswers: true))
        let model = report.checks.first { $0.id == "model" }!
        XCTAssertEqual(model.status, .problem)
        XCTAssertEqual(model.fix?.action, .signInAgent)
        XCTAssertNil(model.fix?.target)
        assertPlain(report)
    }

    func testPrivateNetworkNotUsedIsFine() {
        let report = KipDoctor.evaluate(DoctorInputs(services: .allRunning))
        let network = report.checks.first { $0.id == "network" }!
        XCTAssertEqual(network.status, .off)
        XCTAssertFalse(report.hasProblem)
        XCTAssertEqual(report.headline, "Everything\u{2019}s working")

        let failed = KipDoctor.evaluate(DoctorInputs(services: .allRunning, network: .failed))
        XCTAssertEqual(failed.checks.first { $0.id == "network" }?.fix?.action, .reconnectNetwork)
        let cantReach = KipDoctor.evaluate(DoctorInputs(services: .allRunning, network: .connected(devicesCanReach: false)))
        XCTAssertEqual(cantReach.checks.first { $0.id == "network" }?.status, .notice)
    }

    func testKipOnTheMacNotConnectedToItsAssistant() {
        let report = KipDoctor.evaluate(DoctorInputs(
            services: .allRunning, thisMacConnected: false,
            connectionProblem: "Another app is using the address Kip needs."
        ))
        let connection = try! XCTUnwrap(report.checks.first { $0.id == "connection" })
        XCTAssertEqual(connection.status, .problem)
        XCTAssertEqual(connection.fix?.action, .connectThisMac)
        XCTAssertFalse(connection.fix!.remote)
        XCTAssertEqual(connection.explanation, "Another app is using the address Kip needs.")
        XCTAssertEqual(report.checks.map(\.id).prefix(2), ["assistant", "connection"])
        XCTAssertNil(KipDoctor.evaluate(DoctorInputs(services: .allRunning, thisMacConnected: true)).checks.first { $0.id == "connection" })
        assertPlain(report)
    }

    func testCodingAgentsLeftOutOfTheWorkspaceAreNamed() {
        let names = ["agy.yaml", "codex.yaml"].map { KipDoctor.agentName(forPolicyFile: $0) }
        XCTAssertEqual(names, ["agy", "Codex"])
        let report = KipDoctor.evaluate(DoctorInputs(services: .allRunning, agentsLeftOut: names))
        let check = try! XCTUnwrap(report.checks.first { $0.id == "agents-left-out" })
        XCTAssertEqual(check.summary, "agy and Codex are off")
        XCTAssertEqual(check.status, .notice)
        XCTAssertEqual(check.fix?.action, .restartServices)
        XCTAssertEqual(check.fix?.label, "Try Again")
        assertPlain(report)
        let one = KipDoctor.evaluate(DoctorInputs(services: .allRunning, agentsLeftOut: ["agy"]))
        XCTAssertEqual(one.checks.first { $0.id == "agents-left-out" }?.summary, "agy is off")
    }

    func testStoppedServicesOfferStart() {
        let report = KipDoctor.evaluate(DoctorInputs(services: .stopped))
        let assistant = report.checks.first { $0.id == "assistant" }!
        XCTAssertEqual(assistant.summary, "Off")
        XCTAssertEqual(assistant.fix?.label, "Start")
        XCTAssertEqual(report.sorted.prefix(3).map(\.status), [.problem, .problem, .problem])
    }

    func testReportTravelsAsJSONAndOlderAppsSkipWhatTheyDontKnow() throws {
        let report = KipDoctor.evaluate(DoctorInputs(services: .allRunning, engine: .notRunning), at: Date(timeIntervalSince1970: 1_798_000_000))
        let data = try JSONEncoder().encode(report)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["checked_at"] as? String, "2026-12-23T04:26:40Z")
        let fix = try XCTUnwrap(((json["checks"] as? [[String: Any]])?.first { $0["id"] as? String == "engine" })?["fix"] as? [String: Any])
        XCTAssertEqual(fix["action"] as? String, "start_engine")
        XCTAssertEqual(fix["needs_approval"] as? Bool, true)
        XCTAssertEqual(fix["remote"] as? Bool, true)
        XCTAssertEqual(try JSONDecoder().decode(DoctorReport.self, from: data), report)

        let newer = """
        {"checked_at": "2026-12-22T19:00:00Z", "checks": [
          {"id": "x", "title": "Something new", "status": "sparkly", "summary": "Fine",
           "fix": {"action": "teleport", "label": "Teleport"}},
          {"id": "broken"}
        ]}
        """
        let decoded = try JSONDecoder().decode(DoctorReport.self, from: Data(newer.utf8))
        XCTAssertEqual(decoded.checks.count, 1, "a check that can't be read is left out")
        XCTAssertEqual(decoded.checks[0].status, .notice)
        XCTAssertEqual(decoded.checks[0].fix?.action, .unknown)
    }

    func testSnapshotAndEvents() throws {
        let snapshot = try JSONDecoder().decode(DoctorSnapshot.self, from: Data("""
        {"report": null, "received_at": null, "pending": [{"id": "dfx_1", "fix": "restart_services"}, {"bad": 1}]}
        """.utf8))
        XCTAssertNil(snapshot.report)
        XCTAssertEqual(snapshot.pending, [.init(id: "dfx_1", fix: "restart_services")])

        guard case .doctorFix(let id, let fix)? = AgentEvent.decode(#"{"type":"doctor.fix","id":"dfx_2","fix":"start_engine"}"#) else {
            return XCTFail("doctor.fix")
        }
        XCTAssertEqual(id, "dfx_2")
        XCTAssertEqual(fix, "start_engine")
        guard case .doctor(let report)? = AgentEvent.decode(#"{"type":"doctor","doctor":{"checks":[{"id":"memory","title":"Memory","status":"ok","summary":"Running"}],"checked_at":"2026-12-22T19:00:00Z"}}"#) else {
            return XCTFail("doctor")
        }
        XCTAssertEqual(report.checks.first?.title, "Memory")
        XCTAssertNil(AgentEvent.decode(#"{"type":"doctor.fix","id":"","fix":"x"}"#))
    }

    func testFixLookupByID() {
        let report = KipDoctor.evaluate(DoctorInputs(
            services: .allRunning,
            agents: [.init(id: "claude", name: "Claude", state: .needsSignIn)]
        ))
        XCTAssertEqual(report.fix(id: "sign_in_agent:claude")?.action, .signInAgent)
        XCTAssertNil(report.fix(id: "restart_services"))
    }

    func testDiagnosticsHideSecretsAndTheHomeFolder() {
        let raw = """
        planloopd: listening on /Users/todd/Library/Application Support/Planloop/planloop.sock
        Authorization: Bearer abcdefghijklmnop1234
        ANTHROPIC_API_KEY=sk-ant-api03-AAAAAAAAAAAAAAAAAAAA
        token=1234567890abcdef
        {"api_key": "xai-AbCdEfGhIjKlMnOpQrSt"}
        github ghp_abcdefghijklmnopqrstuvwxyz123456 and github_pat_11ABCDEFG_abcdefghijklmnop
        tailscale tskey-auth-kAbCdEf12345-XYZ
        link kip://pair?url=http%3A%2F%2F127.0.0.1&code=ABCD-EFGH
        commit 5b8a99c0123456789abcdef0123456789abcdef0
        """
        let out = DoctorDiagnostics.redact(raw, homeDirectory: "/Users/todd")
        for secret in ["/Users/todd", "abcdefghijklmnop1234", "sk-ant", "1234567890abcdef", "xai-AbCd", "ghp_abc", "github_pat_11", "tskey-auth", "ABCD-EFGH"] {
            XCTAssertFalse(out.contains(secret), "\(secret) left in:\n\(out)")
        }
        XCTAssertTrue(out.contains("~/Library/Application Support/Planloop"))
        XCTAssertTrue(out.contains("5b8a99c0123456789abcdef0123456789abcdef0"), "commits stay, so a bug report says what ran")

        let report = KipDoctor.evaluate(DoctorInputs(services: .allRunning), at: Date(timeIntervalSince1970: 0))
        let text = DoctorDiagnostics.render(
            report: report,
            sections: [.init(title: "Background services", body: "exeat: Running; binary: /Users/todd/.local/bin/exeat")],
            homeDirectory: "/Users/todd"
        )
        XCTAssertTrue(text.hasPrefix("Kip diagnostics\nMade: 1970-01-01T00:00:00Z"))
        XCTAssertTrue(text.contains("== Background services ==\nexeat: Running; binary: ~/.local/bin/exeat"))
    }

#if os(macOS)
    func testEngineReport() {
        func engine(_ json: String) -> DoctorInputs.Engine? { DoctorMacProbe.engineReport(from: Data(json.utf8))?.engine }
        XCTAssertEqual(engine(#"{"name":"apple","state":"not_installed","detail":"x"}"#), .notInstalled)
        XCTAssertEqual(engine(#"{"state":"not_running"}"#), .notRunning)
        XCTAssertEqual(engine(#"{"state":"unprotected"}"#), .unprotected)
        XCTAssertEqual(engine(#"{"state":"unsupported"}"#), .unsupported)
        XCTAssertEqual(engine(#"{"state":"ready"}"#), .running)
        XCTAssertEqual(engine(#"{"state":"something newer"}"#), .unknown)
        XCTAssertNil(engine("{}"))
    }

    func testProtectScriptQuotesThePath() {
        let script = DoctorMacProbe.protectScript(helper: "/Applications/Kip.app/Contents/Helpers/exeat")
        XCTAssertTrue(script.hasPrefix("do shell script \"'/Applications/Kip.app/Contents/Helpers/exeat' setup-firewall\" with prompt \"Kip wants"), script)
        XCTAssertTrue(script.hasSuffix("with administrator privileges"))
        let odd = DoctorMacProbe.protectScript(helper: #"/a "b"/it's"#)
        XCTAssertTrue(odd.hasPrefix(#"do shell script "'/a \"b\"/it'\\''s' setup-firewall""#), odd)
    }

    func testDoctorCommandStopsAtItsTimeLimit() async {
        let ok = await DoctorCommand.run(URL(fileURLWithPath: "/bin/echo"), ["hi"], environment: [:], timeout: .seconds(5))
        XCTAssertEqual(ok?.status, 0)
        XCTAssertEqual(ok?.output, "hi\n")
        let slow = await DoctorCommand.run(URL(fileURLWithPath: "/bin/sleep"), ["30"], environment: [:], timeout: .milliseconds(300))
        XCTAssertNil(slow)
        let missing = await DoctorCommand.run(URL(fileURLWithPath: "/nonexistent/tool"), [], environment: [:], timeout: .seconds(1))
        XCTAssertNil(missing)
    }

    func testRecentLogKeepsTheLastLines() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("x.log")
        try (1...100).map { "line \($0)" }.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        XCTAssertEqual(DoctorMacProbe.tail(of: file, lines: 2), "line 99\nline 100")
        XCTAssertEqual(DoctorMacProbe.tail(of: dir.appendingPathComponent("none.log"), lines: 2), "(no log)")
    }
#endif
}

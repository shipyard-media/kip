import Foundation
import XCTest
@testable import KipKit

/// What Kip may reach, and an older Mac's way to more of it (kip#222).
final class SiteAccessTests: XCTestCase {
    private func decode(_ json: String) throws -> SiteAccess {
        try JSONDecoder().decode(SiteAccess.self, from: Data(json.utf8))
    }

    func testReadsWhatTheMacSays() throws {
        let older = try decode(#"""
        {"supported":true,"new_sites":{"now":"ask","chosen":null},
         "update":{"providers":["tavily","github"],"models":true},"blocked":["exa"]}
        """#)
        XCTAssertEqual(older, SiteAccess(newSites: .ask, update: ["tavily", "github", "models"], blocked: ["exa"]))
        let open = try decode(#"{"supported":true,"new_sites":{"now":"open","chosen":"open"},"update":{"providers":[],"models":false},"blocked":[]}"#)
        XCTAssertEqual(open, SiteAccess(newSites: .open))
        let blocked = try decode(#"{"supported":true,"new_sites":{"now":"block","chosen":null},"update":{"providers":[],"models":false},"blocked":[]}"#)
        XCTAssertNil(blocked.newSites, "neither choice holds while a settings file blocks them")
        XCTAssertFalse(try decode(#"{"supported":false}"#).isSupported)
    }

    func testWhySearchIsOff() throws {
        func state(_ json: String) throws -> WebSearchChoice.State? {
            try JSONDecoder().decode(WebSearchChoice.self, from: Data(json.utf8)).state
        }
        XCTAssertEqual(try state(#"{"provider":"exa","state":"no_key"}"#), .noKey)
        XCTAssertEqual(try state(#"{"provider":"exa","state":"key_refused"}"#), .keyRefused)
        XCTAssertEqual(try state(#"{"provider":"exa","state":"blocked"}"#), .blocked)
        XCTAssertNil(try state(#"{"provider":"exa","state":"something new"}"#))
        XCTAssertNil(try state(#"{"provider":"exa"}"#), "an older Mac doesn't say")
    }

    @MainActor
    func testTheChoiceIsKept() async throws {
        let store = ChatStore.live(environment: ["KIP_DEMO": "1"])
        await store.refresh()
        await store.loadSiteAccess()
        XCTAssertEqual(store.siteAccess?.newSites, .ask, "every Mac starts by asking")
        #if os(macOS)
        try await store.setNewSites(.open)
        XCTAssertEqual(store.siteAccess?.newSites, .open)
        #endif
        store.disconnect()
        XCTAssertNil(store.siteAccess)
    }

    func testNewMacsStartWithEverything() throws {
        let ready = try XCTUnwrap(ExeatPlanloopPolicy.makePlanloopReady("version: 1\ndefault: deny\n"))
        let rule = try XCTUnwrap(ExeatPlanloopPolicy.parseRoot(ready)?["clients"]?["planloopd"])
        let list = { (key: String) in (rule[key]?.sequence ?? []).compactMap { ExeatPlanloopPolicy.stringValue($0) } }
        for service in ["github", "google", "tavily", "exa", "brave", "mcp", "openrouter"] {
            XCTAssertTrue(list("providers").contains(service), service)
        }
        XCTAssertEqual(list("models"), ExeatPlanloopPolicy.allowedModels)
        for family in ["anthropic/*", "openai/*", "x-ai/*", "google/*", "groq/*"] {
            XCTAssertTrue(ExeatPlanloopPolicy.allowedModels.contains(family), family)
        }
        XCTAssertTrue(ExeatPlanloopPolicy.stockClaudePolicy.contains("\nunlisted_sites: ask\n"))
    }

    // MARK: The Doctor

    private func plain(_ check: DoctorCheck, file: StaticString = #filePath, line: UInt = #line) {
        let words = [check.title, check.summary, check.explanation ?? "", check.fix?.approvalMessage ?? ""].joined(separator: " ").lowercased()
        for word in ["tavily,", "mcp", "exeat", "planloop", "provider", "yaml", "policy", "sandbox"] {
            XCTAssertFalse(words.contains(word), "\(word) in \(words)", file: file, line: line)
        }
    }

    func testTheDoctorOffersTheUpdateInPlainWords() throws {
        let report = KipDoctor.evaluate(DoctorInputs(services: .allRunning, settingsUpdate: ["github", "tavily", "exa", "mcp", "models"]))
        let check = try XCTUnwrap(report.checks.first { $0.id == "settings" })
        XCTAssertEqual(check.status, .notice)
        XCTAssertEqual(check.fix?.action, .updateSettings)
        XCTAssertEqual(check.fix?.needsApproval, true)
        XCTAssertEqual(check.fix?.remote, true)
        XCTAssertTrue(check.explanation!.contains("GitHub, web search, connectors and more models"), check.explanation!)
        plain(check)
        let quiet = KipDoctor.evaluate(DoctorInputs(services: .allRunning)).checks.map(\.id)
        for id in ["settings", "settings-blocked", "new-sites", "workspace-old"] {
            XCTAssertFalse(quiet.contains(id), id)
        }
    }

    func testTheDoctorSaysWhatItCantCarryOver() throws {
        let report = KipDoctor.evaluate(DoctorInputs(
            services: .allRunning, settingsBlocked: ["exa"], newSitesBlocked: true, workspaceOutdated: true
        ))
        let blocked = try XCTUnwrap(report.checks.first { $0.id == "settings-blocked" })
        XCTAssertEqual(blocked.summary, "Exa is blocked")
        XCTAssertTrue(blocked.explanation!.contains("choose another service under Web Search"), blocked.explanation!)
        XCTAssertNil(blocked.fix, "that file is the person's to change")
        let sites = try XCTUnwrap(report.checks.first { $0.id == "new-sites" })
        XCTAssertTrue(sites.explanation!.contains("Ask About New Sites or Open Any Site"), sites.explanation!)
        let old = try XCTUnwrap(report.checks.first { $0.id == "workspace-old" })
        for check in [blocked, sites, old] { plain(check) }
        let model = KipDoctor.evaluate(DoctorInputs(services: .allRunning, settingsBlocked: ["openai", "xai"]))
        let two = try XCTUnwrap(model.checks.first { $0.id == "settings-blocked" })
        XCTAssertEqual(two.summary, "OpenAI and xAI are blocked")
        XCTAssertFalse(two.explanation!.contains("Web Search"))
    }
}

import Foundation
import XCTest
@testable import KipKit

final class PolicyUpgradeTests: XCTestCase {
    /// A planloop.yaml as an older Kip wrote it, with an edit of the person's own.
    private let older = ExeatPlanloopPolicy.managedHeader + """

    version: 1
    default: deny
    agents:
      tools:
        image: exeat-tools:local
        command: ["sleep", "infinity"]
    # my note about clients
    clients:
      planloopd:
        providers: [anthropic, openai, xai, groq, openrouter, gemini]  # models I pay for
        models: ["claude-*", "gpt-*"]
        daily_token_cap: 1000
      other:
        providers: [openai]

    """

    func testFindsWhatAnOlderMacIsMissing() {
        XCTAssertEqual(PolicyUpgrade.planloopdProviders(in: older), ["anthropic", "openai", "xai", "groq", "openrouter", "gemini"])
        XCTAssertEqual(PolicyUpgrade.missingProviders(in: older), ["github", "google", "tavily", "exa", "brave", "mcp"])
        XCTAssertTrue(PolicyUpgrade.isKipsOwn(older))
        XCTAssertFalse(PolicyUpgrade.isKipsOwn("version: 1\n"), "the person's own claude.yaml is never changed")
        XCTAssertEqual(PolicyUpgrade.missingProviders(in: "version: 1\n"), [], "no rule, nothing to add")
    }

    func testAddsOnlyTheProvidersAndKeepsEverythingElse() throws {
        let updated = try XCTUnwrap(PolicyUpgrade.adding(["github", "tavily"], to: older))
        XCTAssertEqual(PolicyUpgrade.planloopdProviders(in: updated),
                       ["anthropic", "openai", "xai", "groq", "openrouter", "gemini", "github", "tavily"])
        let before = older.components(separatedBy: "\n")
        let after = updated.components(separatedBy: "\n")
        XCTAssertEqual(before.count, after.count)
        let changed = zip(before, after).filter { $0 != $1 }
        XCTAssertEqual(changed.count, 1, "one line changes")
        XCTAssertEqual(changed.first?.1, "    providers: [anthropic, openai, xai, groq, openrouter, gemini, github, tavily]  # models I pay for")
        XCTAssertTrue(updated.hasPrefix(ExeatPlanloopPolicy.managedHeader))
        XCTAssertTrue(updated.contains("# my note about clients"))
        XCTAssertTrue(updated.contains("daily_token_cap: 1000"))
        XCTAssertTrue(updated.contains("  other:\n    providers: [openai]"), "another client's list stays")
        XCTAssertEqual(PolicyUpgrade.missingProviders(in: updated), ["google", "exa", "brave", "mcp"])
    }

    func testLeavesShapesItCantEditSafely() {
        let block = ExeatPlanloopPolicy.managedHeader + "\nversion: 1\nclients:\n  planloopd:\n    providers:\n      - anthropic\n"
        XCTAssertNil(PolicyUpgrade.adding(["github"], to: block), "a block list isn't edited by hand")
        let inline = ExeatPlanloopPolicy.managedHeader + "\nversion: 1\nclients: {planloopd: {providers: [anthropic]}}\n"
        XCTAssertNil(PolicyUpgrade.adding(["github"], to: inline))
        XCTAssertNil(PolicyUpgrade.adding(["git hub"], to: older), "only plain provider names")
        XCTAssertNil(PolicyUpgrade.adding(["anthropic"], to: older), "nothing new to add")
        let legacy = ExeatPlanloopPolicy.managedHeader + "\nversion: 1\nclients:\n  skipperd:\n    providers: [anthropic]\n"
        XCTAssertEqual(PolicyUpgrade.planloopdProviders(in: PolicyUpgrade.adding(["github"], to: legacy) ?? ""), ["anthropic", "github"])
        let empty = ExeatPlanloopPolicy.managedHeader + "\nversion: 1\nclients:\n  planloopd:\n    providers: []\n"
        XCTAssertEqual(PolicyUpgrade.planloopdProviders(in: PolicyUpgrade.adding(["github"], to: empty) ?? ""), ["github"])
    }

    func testAnEarlierKipsModelsAreBroughtUpToDateAndAPersonsOwnStay() throws {
        let list = ExeatPlanloopPolicy.earlierAllowedModels.map { "\"\($0)\"" }
        let start = ExeatPlanloopPolicy.managedHeader + "\nversion: 1\nclients:\n  planloopd:\n    providers: [anthropic, openrouter]\n"
        let oneLine = start + "    models: [\(list.joined(separator: ", "))]\n    daily_token_cap: 1000\n"
        // The way Kip's own writer breaks a long list.
        let wrapped = start + "    models: [\(list.prefix(6).joined(separator: ", ")),\n      \(list.dropFirst(6).joined(separator: ", "))]\n    daily_token_cap: 1000\n"
        for yaml in [oneLine, wrapped] {
            let updated = try XCTUnwrap(PolicyUpgrade.updatingModels(in: yaml))
            XCTAssertEqual(PolicyUpgrade.planloopdModels(in: updated), ExeatPlanloopPolicy.allowedModels)
            XCTAssertEqual(PolicyUpgrade.planloopdProviders(in: updated), ["anthropic", "openrouter"])
            XCTAssertTrue(updated.contains("    daily_token_cap: 1000"))
            XCTAssertNil(PolicyUpgrade.updatingModels(in: updated), "once is enough")
        }
        XCTAssertNil(PolicyUpgrade.updatingModels(in: older), "a list the person changed stays theirs")

        let ready = try XCTUnwrap(ExeatPlanloopPolicy.makePlanloopReady("version: 1\ndefault: deny\n"))
        XCTAssertEqual(PolicyUpgrade.planloopdModels(in: ready), ExeatPlanloopPolicy.allowedModels, "new Macs start with them")
        for family in ["anthropic/*", "openai/*", "x-ai/*", "google/*"] {
            XCTAssertTrue(ExeatPlanloopPolicy.allowedModels.contains(family), family)
        }
    }

    func testNewMacsGetGitHubAndWebSearch() {
        let ready = ExeatPlanloopPolicy.makePlanloopReady("version: 1\ndefault: deny\n") ?? ""
        let providers = PolicyUpgrade.planloopdProviders(in: ready) ?? []
        for p in ["github", "google", "tavily", "exa", "brave"] {
            XCTAssertTrue(providers.contains(p), "\(p) in \(providers)")
        }
    }

    #if os(macOS)
    /// A search key saved on a Mac set up before Kip could search (kip#201).
    func testASearchKeyBringsOnlyTheSearchServices() throws {
        let state = FileManager.default.temporaryDirectory.appendingPathComponent("kip-search-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: state) }
        let file = ExeatPlanloopPolicy.managedPolicyURL(stateDir: state)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertNil(PolicyUpgrade.searchPlan(stateDir: state), "no file yet")
        func write(_ providers: String) throws {
            let yaml = ExeatPlanloopPolicy.managedHeader + "\nversion: 1\nclients:\n  planloopd:\n    providers: [\(providers)]\n"
            try Data(yaml.utf8).write(to: file)
        }
        try write("anthropic")
        XCTAssertEqual(PolicyUpgrade.searchPlan(stateDir: state)?.providers, ["tavily", "exa", "brave"], "not GitHub or the rest")
        try write("anthropic, tavily, exa, brave")
        XCTAssertNil(PolicyUpgrade.searchPlan(stateDir: state))
    }
    #endif

    func testTheDoctorOffersTheUpdateInPlainWords() {
        let report = KipDoctor.evaluate(DoctorInputs(services: .allRunning, settingsUpdate: ["github", "tavily", "exa", "mcp"]))
        let check = try! XCTUnwrap(report.checks.first { $0.id == "settings" })
        XCTAssertEqual(check.status, .notice)
        XCTAssertEqual(check.fix?.action, .updateSettings)
        XCTAssertTrue(check.fix!.needsApproval)
        XCTAssertTrue(check.fix!.remote)
        XCTAssertTrue(check.explanation!.contains("GitHub, web search and connectors"), check.explanation!)
        for word in ["tavily", "mcp", "exeat", "planloop", "provider", "yaml"] {
            XCTAssertFalse((check.explanation! + check.fix!.approvalMessage!).lowercased().contains(word), word)
        }
        XCTAssertNil(KipDoctor.evaluate(DoctorInputs(services: .allRunning)).checks.first { $0.id == "settings" })
    }
}

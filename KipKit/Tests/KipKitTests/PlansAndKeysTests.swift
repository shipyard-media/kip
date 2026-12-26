import Foundation
import XCTest
@testable import KipKit

/// One person needs only a plan and reads nothing about other people; in a family everyone has a
/// plan of their own or uses the key, and Settings says why (kip#202, kip#137).
final class PlansAndKeysTests: XCTestCase {
    private func plan(_ id: String) -> ModelPlan { ModelPlan.plan(id)! }
    private let openRouter = ModelKey(id: "openrouter", title: "OpenRouter", saved: true)
    private let groq = ModelKey(id: "groq", title: "Groq", saved: true)

    func testOnePersonOnAPlanNeedsNoKey() {
        let claude = PlansAndKeys(plans: [plan("claude")])
        XCTAssertEqual(claude.plansNote, "Your Claude plan is all you need.")
        XCTAssertEqual(claude.keysStatus, "Not needed")
        XCTAssertEqual(claude.keysNote(onThisMac: true), "You only need a key to use models your plan doesn’t have.")

        let chatGPT = PlansAndKeys(plans: [plan("codex")])
        XCTAssertEqual(chatGPT.plansNote, "Your ChatGPT plan is enough to chat. It doesn’t cover web search or photos you send. For web search, you can add a search key in Connections.")
        XCTAssertEqual(chatGPT.keysStatus, "Optional")
        XCTAssertEqual(PlansAndKeys(plans: [plan("grok")], canSearch: true).plansNote,
                       "Your Grok plan is enough to chat. It doesn’t cover photos you send.")
        XCTAssertEqual(PlansAndKeys(plans: [plan("agy")]).plansNote,
                       "Your Google AI plan is enough to chat. It doesn’t cover web search. You can add a search key in Connections.")
        XCTAssertEqual(PlansAndKeys(plans: [plan("claude"), plan("codex")]).plansNote,
                       "Kip picks the plan that suits the job, and uses the other one when a plan reaches its limit.")
    }

    /// 80% of people use Kip alone: nothing on their pages mentions anyone else.
    func testOnYourOwnNothingMentionsOtherPeople() {
        for plans in [[], ["claude"], ["codex"], ["agy"], ["claude", "grok"]] {
            for keys in [[], [openRouter], [openRouter, groq]] {
                let alone = PlansAndKeys(plans: plans.map(plan), savedKeys: keys)
                for text in [alone.plansNote, alone.keysNote(onThisMac: true), alone.keysNote(onThisMac: false)] {
                    for word in ["family", "just you", "anyone", "only for you"] {
                        XCTAssertFalse(text.localizedCaseInsensitiveContains(word), text)
                    }
                }
            }
        }
    }

    func testWithNothingSetUpTheKeyRowSaysNothing() {
        XCTAssertEqual(PlansAndKeys().plansNote, "Kip answers with your plan, up to the plan’s own limits.")
        XCTAssertNil(PlansAndKeys().keysStatus)
    }

    func testTheNoteIsAboutThePlanBehindTheDefaultModel() {
        XCTAssertTrue(PlansAndKeys(plans: [plan("claude")], defaultPlan: plan("codex")).plansNote.hasPrefix("Your Claude plan"),
                      "a plan that's signed out isn't the one Kip answers with")
    }

    func testWithFamilyEveryoneHasTheirOwn() {
        func note(_ ids: [String], keys: [ModelKey] = []) -> String {
            PlansAndKeys(plans: ids.map(plan), savedKeys: keys, hasFamily: true).plansNote
        }
        XCTAssertEqual(note(["claude"]),
                       "Your Claude plan is all you need. Claude’s rules don’t let anyone else use it, so your family signs in to plans of their own.")
        XCTAssertEqual(note(["claude"], keys: [openRouter]),
                       "Your Claude plan is all you need. Claude’s rules don’t let anyone else use it, so your family signs in to plans of their own, or uses the key below.")
        XCTAssertTrue(note(["agy"]).hasSuffix("Google’s rules don’t let anyone else use your sign-in, so your family uses their own."))
        XCTAssertTrue(note(["claude", "codex"]).hasSuffix("Their rules don’t let anyone else use them, so your family signs in to plans of their own."))

        let noKey = PlansAndKeys(plans: [plan("claude")], hasFamily: true)
        XCTAssertEqual(noKey.keysStatus, "Optional")
        XCTAssertEqual(noKey.keysNote(onThisMac: true), "A key is for models your plan doesn’t have, or for family without a plan.")
        XCTAssertTrue(noKey.familyNote.hasSuffix("Anyone without one needs an API key, which you pay for."))
        let withKey = PlansAndKeys(savedKeys: [openRouter], hasFamily: true)
        XCTAssertTrue(withKey.familyNote.hasSuffix("Anyone without one uses your API key, which you pay for."))
    }

    /// A plan at its limit carries on with the key, so the page says that the key costs money then.
    func testAKeySaysWhenItIsPaidFor() {
        let plans = [plan("claude")]
        XCTAssertEqual(PlansAndKeys(plans: plans, savedKeys: [openRouter]).keysNote(onThisMac: true),
                       "You pay OpenRouter for what you use when you pick one of its models or your plan is at its limit. Keys stay on this Mac.")
        XCTAssertEqual(PlansAndKeys(plans: plans, savedKeys: [openRouter], hasFamily: true).keysNote(onThisMac: false),
                       "You pay OpenRouter for what your family uses, and for what you use when you pick one of its models or your plan is at its limit.")
        XCTAssertEqual(PlansAndKeys(savedKeys: [openRouter, groq]).keysNote(onThisMac: false), "You pay each service for what you use.")
        XCTAssertEqual(PlansAndKeys(savedKeys: [openRouter, groq]).keysStatus, "2 saved")
        XCTAssertEqual(PlansAndKeys.paysFor(name: "Sam", service: "OpenRouter"),
                       "Sam uses your OpenRouter key, which you pay for, unless they sign in to a plan of their own.")
    }

    func testAFamilyUsesOnlyModelsBehindAKey() {
        let list = ModelList(models: [
            AgentModel(alias: "openrouter/a", name: "A", kind: .api, providerSlug: "openrouter"),
            AgentModel(alias: "openrouter/gone", name: "Gone", available: false, kind: .api, providerSlug: "openrouter"),
            AgentModel(alias: "agent/claude/x", name: "X", kind: .subscription, agent: "claude"),
            AgentModel(alias: "local", name: "Local", kind: .local),
        ], defaultAlias: nil)
        XCTAssertEqual(list.forFamily.map(\.alias), ["openrouter/a"])
    }
}

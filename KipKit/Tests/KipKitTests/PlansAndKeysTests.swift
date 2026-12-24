import Foundation
import XCTest
@testable import KipKit

/// One person needs only a plan, a family needs a key, and Settings says why (kip#202).
final class PlansAndKeysTests: XCTestCase {
    private func plan(_ id: String) -> ModelPlan { ModelPlan.plan(id)! }
    private let openRouter = ModelKey(id: "openrouter", title: "OpenRouter", saved: true)
    private let groq = ModelKey(id: "groq", title: "Groq", saved: true)

    func testOnePersonOnAPlanNeedsNoKey() {
        let claude = PlansAndKeys(plans: [plan("claude")])
        XCTAssertEqual(claude.plansNote, "Your Claude plan is all you need when it’s just you.")
        XCTAssertEqual(claude.keysStatus, "Not needed")
        XCTAssertEqual(claude.keysNote(onThisMac: true), "You only need a key here to add family, or to use models your plan doesn’t have.")

        let chatGPT = PlansAndKeys(plans: [plan("codex")])
        XCTAssertEqual(chatGPT.plansNote, "Your ChatGPT plan is enough to chat when it’s just you. It doesn’t cover web search or photos you send. For web search, you can add a search key in Connections.")
        XCTAssertEqual(chatGPT.keysStatus, "Optional")
        XCTAssertEqual(PlansAndKeys(plans: [plan("grok")], canSearch: true).plansNote,
                       "Your Grok plan is enough to chat when it’s just you. It doesn’t cover photos you send.")

        XCTAssertEqual(PlansAndKeys(plans: [plan("agy")]).plansNote,
                       "Your Google AI plan is enough to chat when it’s just you. It doesn’t cover web search. You can add a search key in Connections.")
        XCTAssertEqual(PlansAndKeys(plans: [plan("agy")], canSearch: true).plansNote,
                       "Your Google AI plan is enough to chat when it’s just you.")
    }

    func testWithNothingSetUpTheKeyRowSaysNothing() {
        let none = PlansAndKeys()
        XCTAssertEqual(none.plansNote, "Kip answers with your plan, up to the plan’s own limits.")
        XCTAssertNil(none.keysStatus)
    }

    func testTheNoteIsAboutThePlanBehindTheDefaultModel() {
        let both = PlansAndKeys(plans: [plan("claude"), plan("codex")], defaultPlan: plan("codex"))
        XCTAssertTrue(both.plansNote.hasPrefix("Your ChatGPT plan"))
        XCTAssertTrue(PlansAndKeys(plans: [plan("claude")], defaultPlan: plan("codex")).plansNote.hasPrefix("Your Claude plan"),
                      "a plan that's signed out isn't the one Kip answers with")
    }

    func testWithFamilyYouKeepYourPlanAndTheyUseTheKey() {
        let family = PlansAndKeys(plans: [plan("claude")], savedKeys: [openRouter], hasFamily: true)
        XCTAssertEqual(family.plansNote, "You keep using your plan. Its rules don’t let anyone else use it, so your family uses the key below.")
        XCTAssertEqual(family.keysStatus, "1 saved")
        XCTAssertEqual(family.keysNote(onThisMac: true), "You pay OpenRouter for what your family uses, and for what you use if you pick one of its models. Keys stay on this Mac.")
        XCTAssertFalse(family.keysNote(onThisMac: false).contains("this Mac"))

        let alone = PlansAndKeys(plans: [plan("claude")], savedKeys: [openRouter])
        XCTAssertEqual(alone.plansNote, "Your Claude plan is all you need when it’s just you.")
        XCTAssertEqual(alone.keysNote(onThisMac: true), "You pay OpenRouter for what you use if you pick one of its models. Keys stay on this Mac.")
        XCTAssertEqual(PlansAndKeys(savedKeys: [openRouter, groq]).keysStatus, "2 saved")

        XCTAssertNil(PlansAndKeys(plans: [plan("claude")], hasFamily: true).keysStatus, "with family and no key, a key is needed")
    }

    func testWhyTheFamilyNeedsAKey() {
        XCTAssertEqual(PlansAndKeys(plans: [plan("claude")]).familyNeedsAKey,
                       "Your Claude plan is only for you. Its rules don’t let anyone else use it.\n\nWith a key, you pay the service for what your family uses. You keep using your plan.")
        XCTAssertTrue(PlansAndKeys(plans: [plan("claude"), plan("grok")]).familyNeedsAKey
            .hasPrefix("Your plans are only for you. Their rules don’t let anyone else use them."))
        XCTAssertTrue(PlansAndKeys(plans: [plan("agy")]).familyNeedsAKey
            .hasPrefix("Your Google AI sign-in is only for you. Google’s rules don’t let anyone else use it."))
        XCTAssertEqual(PlansAndKeys().familyNeedsAKey, "With a key, you pay the service for what your family uses.")
    }

    func testWhatSomeoneBeingAddedUses() {
        XCTAssertEqual(PlansAndKeys(plans: [plan("claude")]).whatTheyUse(name: "Sam", service: "OpenRouter"),
                       "Sam uses your OpenRouter key, and you pay for what they use. They can’t use your Claude plan, because its rules allow only you.")
        XCTAssertEqual(PlansAndKeys(plans: [plan("agy")]).whatTheyUse(name: "Sam", service: "OpenRouter"),
                       "Sam uses your OpenRouter key, and you pay for what they use. They can’t use your Google AI sign-in, because its rules allow only you.")
        XCTAssertEqual(PlansAndKeys().whatTheyUse(name: "Sam", service: "Groq"), "Sam uses your Groq key, and you pay for what they use.")
    }

    /// Google's rules are about the sign-in: with that plan alone, Kip never says the plan is
    /// only for one person.
    func testGooglesPlanIsNeverCalledYoursAlone() {
        for family in [false, true] {
            for keys in [[], [openRouter]] {
                let google = PlansAndKeys(plans: [plan("agy")], savedKeys: keys, hasFamily: family)
                for text in [google.plansNote, google.familyNeedsAKey, google.whatTheyUse(name: "Sam", service: "OpenRouter")] {
                    XCTAssertFalse(text.contains("plan is only for you"), text)
                    XCTAssertFalse(text.contains("Its rules"), text)
                }
            }
        }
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

# Checks for the next build

For this branch only. Don't merge this file to main.

**What's new since build 201:** one quiet line while Kip works and every answer in bubbles (#227), tables that fit (#228), solid bars (#229), the boat only while Kip works (#231), long answers as documents (#230). kip and planloop change. exeat doesn't.

**Not ready for a build yet:** it waits for the go-ahead. Nothing in kip has been compiled since build 201, only checked for syntax, so expect compile errors to fix. planloop's tests pass on Linux.

## Merging into the local build branch

- **`PlanSignInSheet.swift`:** its `Clipboard` is `SignInClipboard` here too, as in the local fix.
- **Boat animations:** merged into this branch from `claude/boat-animations-65tu65` as they were. In `ReplyFoot.swift` take this branch. In `PairedDevicesSection.swift`, `AddSomeoneSheet.swift`, `FamilyMemberViews.swift` and `WelcomeView.swift` keep the local ones: nothing there changed this round.
- **`ConversationView.swift`:** rows, `placedRow`, `isInFoot` and the sheets are this branch's. The cards in `footer(for:)` didn't change.
- **`KipBoatTests`:** take this branch's list of places. If the pairing animation draws a `KipMark` in another file, add that file.
- **planloop:** `MAX_SUBSCRIPTION_PREAMBLE_BYTES` is 4900 here. `CHANGELOG.md` wherever two branches meet.

Likely compile stops: `scrollEdgeEffectHidden` in `Composer.swift` (iOS 26 only), the `TableGrid` layout in `TableCard.swift`, and the menus and popover in `ReplyActions.swift`.

## 1. Tests

1. KipKit, only what changed: `swift test --filter "ReplyTurn|ReplyBubble|ReplySegments|ReplyDocument|TableShape|KipBoat|BoatMotion|WorkOutline|LiveLine"`. Then all of it once, before the build goes out.
2. planloop: `cargo test -p planloopd` once, after the merge. `coding_workflow` can run out of time beside other tests; run it by itself before calling it a failure.

## 2. This round, on the Mac and on an iPhone

1. "How much free space do I have?" Pass: the boat with one gray line, each step replacing the last. Then the answer in a bubble, and only the buttons under it, in line with the words. No boat, and nothing jumps.
2. A job over 5 seconds. Pass: the boat levels, nods once and fades as the buttons appear. A quick answer: straight to the buttons. With Reduce Motion: a plain swap.
3. The three dots. Pass: "Worked for 8 seconds, 1 step", and tapping it opens the steps. A sheet on iPhone, a popover on the Mac.
4. An older reply. Pass: no buttons. Touch and hold on iPhone, or point at it on the Mac: the same buttons, time and steps.
5. Something that needs an OK. Pass: only the card, no boat. After Allow, the boat is back.
6. Stop a reply halfway. Pass: what Kip said stays, then "Stopped", then the buttons, with no nod.
7. A chat from before this build with several lines before an answer. Pass: only the answer shows.
8. A table with four columns, then one with eight. Pass: four fit an iPhone with nothing cut. Eight scroll beside the first column, with the right edge faded.
9. Scroll a long chat, keyboard up and down, light and dark. Pass: no words show through the title bar, the field or the + button, and the newest reply ends above the field.
10. "Write me a thorough guide to planning a week in Japan." Pass: one to three sentences, then a card with a title and "3 minute read". It says Writing and opens while it's being written. iPhone: full screen, with Done and Share. Mac: beside the chat. Copy gives the whole document.
11. "Draft a long email to my landlord." Pass: it stays in the chat.
12. VoiceOver. Pass: "Kip is working" and "Kip is done".

## 3. Still untried from build 201

1. **Bubble with a real reply:** the first check above covers it.
2. **Picks card:** "Three gift ideas for my dad, around $100." Pass: one or two sentences with its pick, then the card, that pick first, never a text list first.
3. **Website card:** ask for a site that isn't listed. Pass: a card. Don't Allow: Kip says you chose not to, and doesn't promise another question.
4. **A second person's plan** (their own account and device): they sign in to their own Claude plan on their iPhone. Pass: the page closes by itself, no page opens on the Mac, their coding question goes to their plan, and the owner's plan still answers. They sign out: the shared key answers and the owner is still signed in.

## Look here first

- An answer is missing, or shows as the gray line: `ReplyTurn`.
- The boat stays or the buttons don't come: `BoatClock.leavesAt` and `ReplyFoot.row`.
- A long answer isn't a document, or a short one is: `ReplyDocument.find`.
- Two cards under a paused or stopped request: `ConversationView.footer`.

## Commits

- kip `8f8cf3da9fda208ec2a1d897321e3da11199e962`, the commit before the one that added these lines
- planloop `5ebcdf0890f9fab2338f13df7a7b44654bfcc5fa`
- exeat `ac0e2beff1fc07a2f9b0424a5edfa6e9373b0f58`, the same as before

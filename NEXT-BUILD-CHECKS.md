# Checks for the next build

For this branch only. Don't merge this file to main.

**What's new since build 217:** buttons under a reply that finishes while its chat is open (#234), names for chats started outside the app (#235), bullets and numbers as two lists (#236). Only kip changes on this branch. The icon fixes are on `claude/calmer-chat-list-rtho05`, which merges with this one without conflicts.

**Not ready for a build yet:** it waits for the go-ahead. These three fixes have never been compiled, only checked for syntax.

## Merging into the local build branch

- **`ReplyFoot.swift`:** `row` is new, take this branch's. `BoatClock.presence` is gone, `isLeaving` replaces it.
- Keep the local fixes from 217 that aren't here: the cart rows in `ConversationView`, and the coding agent's name in `FinishedWork.menuTitle`.

## 1. Tests

1. KipKit, only what changed: `swift test --filter "BoatMotion|KipBoat|Markdown|ReplyBubble|TicksAndMade|Picks|ChatStore"`. Then all of it once, before the build goes out.
2. The new UI test, on an iPhone simulator: `FinishedReplyUITests`. It watches a 2 second answer and a longer job finish in an open chat, and presses Copy under each. Run it once on 217's code first, with this branch's `DemoAgent.swift` for the quick answer: it should fail there. If it passes there, the cause was something else, so look again before calling this fixed.

## 2. The three fixes, in new test chats

1. **Mac, chat open:** "What's the capital of Peru?" Don't touch anything. Pass: Copy, Try Again, the thumbs and the dots show under the answer within a second, and Copy works.
2. **Mac, chat open:** something that takes over 5 seconds. Pass: the boat nods once, then the same buttons, within 3 seconds of the answer.
3. Ask a second question in the same chat. Pass: the buttons move to the new answer. On screen the older one shows none until the pointer is over it. A screen reader's list still names the older ones, so go by a picture.
4. The first two again on an iPhone.
5. A chat made by the test script with a name. Pass: its name is in the Mac's list within a few seconds, with no reopening.
6. "Give me two bullets, then two numbered steps." Pass: two lists.

## 3. Still untried from build 217

1. The three dots after a job with steps. Pass: "Worked for 8 seconds, 1 step", and tapping it opens the steps. A sheet on iPhone, a popover on the Mac.
2. An older reply on iPhone. Pass: no buttons. Touch and hold gives them, with the time and steps.
3. Stop a reply halfway. Pass: what Kip said stays, then "Stopped", then the buttons, with no nod.
4. Something that needs an OK. Pass: only the card, no boat. After Allow, the boat is back.
5. A table with four columns, then one with eight. Pass: four fit an iPhone. Eight scroll beside the first column.
6. Scroll a long chat, keyboard up and down, light and dark. Pass: no words show through the title bar, the field or the + button.
7. "Draft a long email to my landlord." Pass: it stays in the chat.
8. "Three gift ideas for my dad, around $100." Pass: its pick in a sentence or two, then the picks card.
9. A second person's plan (their own account and device): their question goes to their plan, and the owner's plan still answers.

## Commits

- kip `482c5df3355993b30505fdddda1dd39f0bd7b4c2`, the commit before the one that added these lines
- planloop and exeat: nothing new on this branch since build 217

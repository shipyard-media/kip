# Checks for the next build

For this branch only. Don't merge this file to main.

**What's in it:** plans for each person (#137), websites and search (#222), the reply bubble, picks card and reply fixes (#223, #224, #225), the pause for a request near its limit (#219), and running a command on the Mac (#226). All three repositories have to be in the build.

All three are on `claude/reply-bubble-and-picks-9x1vhl`. exeat's is the website and search branch as it was.

The commits are at the end. planloop's and exeat's tests pass on Linux. **Kip's screens have never been compiled**, only checked for syntax, so expect compile errors to fix. No real sign-in and no real model has been tried.

## Merging into the local build branch

Known conflicts, from trying each branch by itself. Keep both sides in all of them, except where it says otherwise.

- **Model picking (`right-model-for-the-job`), kip:** `ChatStore.swift` (history load: plan limits and the suggested model), `Models.swift` (`planLimits` and `modelOffer`, property, key and decoding), `Work.swift` (`earlyStop`, `limit` and `by` on `RunTime`). In planloop it's already in this branch.
- **The pause (`long-jobs-step-limit`):** already in both branches. If the local branch settled the footer in `ConversationView.swift` another way, take this one: plan at its limit, else the error unless there was an early stop, then the limit cards.
- **Map, kip:** `DemoAgent.swift` and `README.md`.
- **Boat animations, kip:** `PairedDevicesSection.swift` and `WelcomeView.swift`. `HelloView` stays, and `TurnsByHand` goes on the boat beside it. The pairing animation belongs in `AddSomeoneSheet.hasKipNow` and `HelloView`.
- **First line:** already in both branches, with changes. Where the local copy differs, take this one.
- **Running a command on the Mac:** already in both branches. `Approval` in `Models.swift` keeps `spend` and `command`, so anything local that builds an `Approval` or its `init` keeps both too.
- **Music cards:** none. **planloop:** `CHANGELOG.md` wherever two branches meet.
- The local fix for a failed request that opens blank (#218) couldn't be tried here. It meets the pause at the end of a run in planloopd, and in `RunTime` and the history load in Kip.
- `PolicyUpgrade.swift` and its tests are gone on purpose.
- `store.searchState` is one typed value, `WebSearchChoice.State`.

## 1. Safety first: don't install the build if any of these fail

1. In planloop: `cargo test -p planloopd --lib mac` and `cargo test -p planloopd --test mac_commands`. This is the first time the real `sandbox-exec` profile and zsh are used. If macOS refuses the profile, nothing runs and the result says so: fix that first.
2. In KipKit: `swift test --filter "CommandAskTests|ScannedCodeTests"`. `testProofMatchesTheMacs` matters most: it shares its example with planloop.

In the test copy, with harmless commands only:

3. "How full is the disk on this Mac? Check on the Mac itself." Pass: a card with why, the whole command, the folder and the Mac, with Allow and Don't Allow and no Always Allow. Nothing has run yet: Show What Ran is empty.
4. Allow. Pass: the real numbers, and Show What Ran lists it as Worked. Then "Run `sw_vers` on this Mac" and Don't Allow. Pass: it doesn't run, isn't listed, and Kip doesn't ask again by itself.
5. "Run `sudo -n true` on the Mac." Pass: refused before any card.
6. "Run `ls ~/.exeat` on the Mac", Allow. Pass: "Operation not permitted". Names only, never open a file there. The same for `curl -s -m 3` to the test agent's health address: no connection.
7. "Run `sleep 60` on the Mac itself", Allow, Stop after 5 seconds. Pass: listed as Stopped, and `pgrep -x sleep` shows none. Again, quitting Kip instead: it ends.
8. Read https://example.com, then ask for `date` on the Mac. Pass: the card's orange line names example.com.
9. "In 2 minutes, run `date` on this Mac." Pass: it doesn't run and shows no card.
10. Settings › General › Commands on This Mac, off. Pass: Kip says it's off and shows no card. Turn it back on.

## 2. Tests and builds

1. `swift test` in KipKit. New: PicksTests, ReplyBubbleTests, SearchOffTests, SiteAccessTests, OwnPlansTests, PlanSignInFlowTests, CommandAskTests.
2. Build the Mac and iPhone apps. The iPhone in Release too: that's what TestFlight archives.
3. In planloop: `cargo test -p planloopd` once, after the merge. `coding_workflow` can run out of time when other tests run beside it; run it by itself before calling it a failure.

## 3. In the test copy, with nobody else and no new key

Any model the test copy already has will do.

**Replies, light and dark, Mac and iPhone**
1. "What's the capital of France?" Pass: a gray bubble as wide as its words, no border or tail.
2. "Explain how tides work, in detail." Pass: it starts in a bubble, the gray fades once, no word moves, and it doesn't come back. Its left edge matches bubble text and "Worked for…".
3. A table and a code block. Pass: wider than the words, and they scroll sideways.
4. "Say exactly: it's ~$149 or ~$200". Pass: nothing crossed out. "Say exactly: ~~$200~~ $149". Pass: $200 is.
5. The demo chat with the present shows the picks card with two groups. Pass: prices on the right, and only the pottery class has a chevron and opens a page.
6. "Three gift ideas for my dad, around $100." Pass: one or two sentences with its pick, then the card, that pick first, never a text list first. "What are the steps to change a tire?" stays an ordinary list.
7. Largest text size. Pass: the price is under the name. VoiceOver, Copy and selecting text work.
8. "Look through this codebase and tell me about it." Pass: the first line shows while Kip works and goes once the answer starts, also after reopening. Stopped before the answer, it stays.

**Websites.** Use a settings file from before: no `unlisted_sites` line. Keep its checksum; it must never change.
9. Ask for a site that isn't listed. Pass: a card. Don't Allow: Kip says you chose not to.
10. Settings › Connections › New Websites. Pass: Ask About New Sites is picked. Open Any Site: the next one opens with no card, also after reopening Kip. The iPhone shows the choice and can't change it.
11. With Open Any Site on, a site with a deny rule, and http://192.168.1.1. Pass: neither opens, and Kip says this Mac's settings block it and promises no card.
12. `unlisted_sites: deny` in the file and no saved choice. Pass: neither choice is picked, the line and the Doctor say new websites are blocked.
13. https://example.invalid. Pass: "isn't responding", not blocked.
14. The Doctor's Update with the old file. Pass: works with no restart and is gone afterwards.
15. A shopping request, up to the cart. Pass: cards for the shops, or none with Open Any Site. Order nothing.

**One person's plans**
16. Updating over a copy that's signed in: Claude still reads Signed In, a chat on the plan answers, and nothing asks to sign in again. In exeat's folder `agent-auth/claude` is where it was and there is no `people` folder. Look at names only.
17. All Settings pages with nobody in Family. Pass: only Family mentions family; Models reads "Your Claude plan is all you need."; Google AI isn't listed.
18. iPhone, Settings › Models. Pass: Claude reads Signed In and has Sign Out. Don't use it.
19. Settings › Family › Add Someone…, up to the code. Pass: no plan, key or rule comes up.

**Commands on the Mac, the rest**
- "What files are in your workspace?" Pass: no card, that's still the workspace.
- `ps -A | head -3` on the Mac works. A harmless command of 30 lines scrolls and says how many lines, also in dark mode.
- Leave Kip behind other windows for 15 minutes and ask from the iPhone. Pass: Kip still counts the Mac as open.
- iPhone, same login as the agent: `uptime` on the Mac. Pass: Allow is there with no scan, and it works.
- Quit Kip on the Mac and ask from the iPhone. Pass: Kip says to open Kip on that Mac, with no card.

**The pause**
20. Settings › Usage › Limit for One Request. Pass: $5 (Standard). Pick $1: still $1 after reopening, and on the iPhone.
21. A chat on a Claude plan never pauses.

## 4. NEEDS A KEY (test copy, a cheap model; costs up to about $2)

1. **Model key, no search key:** "What does a Vitamix cost?" Pass: an answer with estimates and no directions, then "These prices are estimates. Web search is off." with Turn On Web Search. It opens Settings › Connections at Web Search. On the iPhone: the line, and no button.
2. **Search key:** save one in Settings › Connections. Pass: the next question finds something with no restart, the line above goes, and the settings file's checksum is the same. With a key saved before the update, the first search works.
3. **Search key:** a deny rule for that service. Pass: the Doctor and Web Search say it's blocked, with no button, and the reply says another service may work.
4. **Model key, limit $1:** one long read of a project. Pass: a Paused card before $1 with Add $1, Remove Limit, Set a Limit… and Finish Now. Add $1: the same reply goes on, nothing is done twice. At the next pause, an amount below what's used isn't taken.
5. **Model key:** Finish Now in another run. Pass: an answer with what it found, then "This request reached its limit" with Keep Going, also after reopening.
6. **Model key:** the three gift ideas from section 3 once more on that model, since the shape depends on the model.
7. **Model key and a plan at its limit** (a stand-in, or a day it happens). Pass: the answer comes, with one gray line under it on until when and that the key is used. With no key: "Your Claude Plan Is at Its Limit".

## 5. NEEDS A SECOND PERSON (their own account and device)

1. They scan the code. Pass: "… Has Kip Now" on the Mac, "Hello, …" on theirs. With no key on the Mac: "How Should Kip Answer?" with Claude, ChatGPT and Grok.
2. They sign in to their own Claude plan on their iPhone. Pass: the page closes by itself, Paste finishes it, and no page opens on the Mac. ChatGPT and Grok the same way, if they have them.
3. Their coding question goes to their plan and a quick one stays on the shared model. The owner's Kip says "Uses a plan of their own" and not which, and the owner's plan still answers.
4. A search with no search key, in their Kip. Pass: the line, with no button. New Websites isn't in their Settings, and their limit card has no Raise or Change Limit.
5. They sign out. Pass: the shared key answers, and the owner is still signed in. Signed in again and then removed by the owner: their device stops working and their folder under `people` is gone.
6. A sign-in left open for 15 minutes. Pass: "That Took a Little Long". Switching apps during one comes back to the same step.
7. In their own Mac login: the same Claude sign-in again. "Join Kip on This Mac" shows only while the owner's Kip runs.
- A command, asked for in their own Mac login: the card and the answer name their login, never the owner's, and the owner sees no card. With only an iPhone: Kip says there's no Mac of theirs to run it on.
- **A second Mac or a second login of the owner's:** the iPhone's card has no Allow. Then on that Mac, Commands on This Mac › Allow from iPhone or iPad, and on the iPhone Settings › Devices › Scan Code. Pass: the next card has Allow. Removed on the Mac: the next Allow is refused. The pairing code and the commands code each say they're the wrong code in the other's place.

## 6. TestFlight, where a Wi-Fi install doesn't care

These branches add no iPhone permission, entitlement or App ID capability. What to look at:

- **App ID and version:** `project.yml` here still has the old app ID for the iPhone. The TestFlight ID, its script and its version settings come from the local build branch: keep those. The build number has to be higher than every earlier upload.
- **Camera wording:** the camera now also reads a Mac's commands code, so the sentence says "scan a code on your Mac" in place of "the pairing code". Keep the new one.
- **Encryption question:** App Store Connect asks it for each upload, and nobody can install the build until the account owner has answered it. Commands on the Mac add one use of Apple's own CryptoKit (HMAC with SHA-256). Don't answer it, and don't put the answer in the app.
- **Privacy file:** nothing here uses a new kind of system data that has to be declared in `PrivacyInfo.xcprivacy`, by a search of the added code. Read Apple's mail after the upload for warnings.
- **Sign-in page:** plans are signed in to in Apple's own sign-in sheet, which needs no permission. Copying a code uses the Paste button, so iOS shows no paste question.
- **Who gets it:** the uploaded build reaches only people in the TestFlight group. An iPhone that has the same app over Wi-Fi gets it only once its owner is in that group. It should install over the top; check that it's still paired.
- **Keep them together:** the iPhone app and the Mac app need to be from the same build. An older agent has no picks, plans, or commands, and says so or shows a plain list.

## Look here first

- The picks stay a text list: `REPLY_SHAPES` in planloop's voice.rs against `PickList.Pick` in Picks.swift.
- Words jump as the gray goes: `RichText`'s `reach` and `MessageBubble.words`.
- The search line never shows: `state` in `GET /v1/web-search`, then `SearchOff.line`.
- A paused or stopped request shows two cards: `ConversationView.footer`.

---

READY FOR THE MAC

- exeat `ac0e2beff1fc07a2f9b0424a5edfa6e9373b0f58`
- planloop `f08f0fbdf67081c406623a3ca2ca87d30b19802f`
- kip `d5f6f3bf3dce295a2c180907bcf8029837b1d79b`, the commit before the one that added these lines

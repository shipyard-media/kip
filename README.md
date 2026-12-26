> [!WARNING]
> **Kip is in early development and very unstable, and probably will be for the rest of the month.** Expect breaking changes, bugs, and rough edges.

# Kip

Kip is the native Mac, iPhone and iPad app for messaging your own agent, which runs on your Mac. It's built on top of [planloop](https://github.com/shipyard-media/planloop), [exeat](https://github.com/shipyard-media/exeat), [musterbook](https://github.com/shipyard-media/musterbook) and [cronloop](https://github.com/shipyard-media/cronloop).

It's a plain SwiftUI app meant to feel like it came with the system: system fonts and colors, SF Symbols, a sidebar on the Mac and iPad and a stack on iPhone, light and dark, Dynamic Type and VoiceOver.

What it does today:

- **Conversations:** the list of your conversations with the agent, and each one's messages, with the agent's reply streaming in as it writes.
- **Your own list:** the agent names each conversation after its first reply. What needs you comes first, then what Kip is working on, what you pinned, and the rest by day. Pin or rename one by right-clicking or long-pressing it, drag pinned ones into your own order (Edit on iPhone and iPad), and swipe or press Command-Delete to delete one. Names and deletions show on all your devices; pins stay on the device you made them on.
- **What the agent is doing:** a typing indicator, and what it's doing in plain words ("Reading a file", "Running a command").
- **Maps:** a reply with a street address in it gets a small Apple map under it, with a pin on each address, and a tap opens Maps. The device finds the address itself (`Addresses`), then asks Apple's map service where it is: the address goes to Apple, and nothing else from the conversation. The answer only counts when the house number, the street, and the postal code or city are the ones Kip wrote; otherwise, or with no internet, there's no map.
- **Replies:** Kip's words sit in gray bubbles on the left, as in Messages, with their lists. Tables, code and other cards stand between them. What Kip says on the way to an answer is one gray line beside the boat, which the next step replaces; once the answer is there, the line and the boat are gone and the reply's buttons take their place (`BoatClock`, `ReplyFoot`). Three dots beside them say how long it took and open the steps. Older replies have the same under touch and hold, or under the pointer on the Mac (`ReplyActions`). A table shares the chat's width among its columns, and only one that can't fit scrolls, beside its first column (`ReplyBubble`, `ReplyTurn`, `TableShape`). Lists to tick, stories and a few picks to choose from are cards too (`ReplyPart`). Picks are an ordinary Markdown list in one fixed shape, so an app that can't draw the card shows the list (`PickList`).
- **Long answers:** one longer than about an iPhone screen is a short answer in a bubble with a document card under it. The card opens all of it, full screen on iPhone and beside the conversation on the Mac. The agent can write the two apart, with a `# 📄 Title` line between them; an ordinary reply that runs long is split by Kip once it's complete, and no words are lost (`ReplyDocument`).
- **Approvals:** when the agent wants your OK, asks you a question, or wants access to something, it shows up in the conversation and under Approvals in the sidebar. While a card is up the conversation and the list say "Waiting for you", and the job waits for up to 12 hours. Writing "always allow" counts as the card's widest answer, at once.
- **Pairing:** Kip on the Mac shows a QR code; an iPhone or iPad pairs by tapping **Scan Code** in Kip and pointing it at the code (the Camera app works too). Each device gets its own token, and the Mac can remove any of them.
- **Music links:** a Spotify or Apple Music link in a reply gets a card under it with the cover and title, up to five in a reply. A tap opens it in that app, or on the web without the app. The device loads the link's page and cover from Spotify or Apple itself, with Apple's Link Presentation (`MusicLink`, `MusicCards`): the link goes there without who shared it, and nothing else from the conversation does. When the page can't be loaded or isn't that song's, the link stays as it is.
- **Photos, videos and files:** + beside the message field adds photos and videos (Photo Library, or Take Photo on iPhone and iPad) and files; on the Mac and iPad you can also drag them into a conversation, and on the Mac paste them with ⌘V. They show above the text until you send, and in your message after, the way Messages shows them: photos as pictures, videos as their first frame with a play button, files as chips; tap one to open it in Quick Look, which plays videos full screen. Photos are resized to at most 2048 pixels on the long edge and videos made into 720p MP4s, both without their location, before they leave the device (`AttachmentPreparer`, `VideoPreparer`); your Mac copies everything into the agent's project folder so its tools can open it, and shows photos to models that can see. Up to 10 a message, photos up to 20 MB, videos up to 100 MB, other files up to 50 MB. + only shows when your Mac's agent takes attachments.
- **What the agent sends you:** when the agent makes or fetches something for you, such as a screenshot of a web page, a chart or a document, it appears in the conversation the same way, on every paired device and when you come back later.
- **Shopping:** ask Kip to find or buy something and it searches stores in its own browser on your Mac, then fills the store's cart. A cart card shows the store, the items, their prices and the total, as the store's cart page showed them. Kip never pays, signs in or places the order: **Finish in Kip** opens that same cart in a private web view (the store's cookies come from your Mac for that visit, and nothing is kept after), where you sign in and check out yourself; **Open Checkout** appears when the store gives a link on its own site that opens the cart. Links to any other site are left off the card (`Cart.swift`, `CartCard.swift`). Many stores (most that run on Shopify) have their own cart service: Kip searches their catalog and fills the cart there directly, the card is read from the store itself, and Finish in Kip opens the store's own checkout link with no cookies. Stores without one get the browser. Kip names itself to those stores with the short profile in `ucp/agent-profile.json` (search and carts only, never checkout).

Kip never names the pieces the agent is built from (planloop, exeat, musterbook) in what it shows: tool names become plain words (`ToolLabel`), and the agent's error codes become plain sentences (`AgentError`).
- **Stop:** stops a run in progress.

## Connecting to your agent

Kip joins your Tailscale network by itself, on the Mac and on each iPhone and iPad, using Tailscale's embeddable library (`libtailscale`). There's no VPN to turn on and no other app to install, and only Kip's own connections use it, so phones reach the Mac from any network.

1. In Kip on the Mac, open Settings and choose **Sign In with Tailscale…** under Reach Your Mac from Anywhere. Sign in on the page that opens.
2. Do the same in Kip on each iPhone or iPad, with the same Tailscale account.
3. On the Mac, choose **Pair iPhone or iPad…**. The QR code now carries the Mac's address on your Tailscale network (`http://kip-<mac>.<tailnet>.ts.net`). Scan it with **Scan Code** in Kip on the phone and tap **Pair**.

How it fits together:

- Each Kip shows up as its own device in your Tailscale admin console (`kip-…`). Signing out in Settings removes Kip's sign-in from that device.
- On the Mac, Kip passes connections from the Tailscale network on port 80 to the agent's own port on this Mac, and only that port. The agent's Mac-only routes (the sign-in door) listen on another loopback port, which nothing on the network reaches. Every request still needs the device's own token.
- Kip on the Mac has to be open for phones to reach it.
- The connection is plain HTTP inside Tailscale's encrypted tunnel, which App Transport Security allows for `ts.net` names (Info.plist).
- Kip's Tailscale sign-in is kept in `Application Support/PrivateNetwork`, left out of backups, and never in the agent's sandbox.
- Kip notes what its Tailscale node does in the system log, without keys or sign-in pages: whether it found a saved sign-in at launch, each start, and each change of state. On the Mac, `log stream --predicate 'subsystem == "com.toddw.Kip" && category == "PrivateNetwork"'`; for an iPhone, Console on the Mac with the phone selected.

The agent itself never puts a Mac-only address (`127.0.0.1`) in a pairing link, and Kip won't show or open one.

**If the Mac already runs the Tailscale app**, `tailscale serve` works too, and the agent finds its address by itself:

```sh
tailscale serve --bg 7878                    # https://<machine>.<tailnet>.ts.net -> 127.0.0.1:7878
export PLANLOOP_LISTEN=127.0.0.1:7878
planloopd --pair                             # prints a kip://pair?… link with that address
```

**Pairing the Mac itself.** For now, until Kip for Mac runs the agent itself, give the Mac its own device, one that can pair the others:

```sh
planloopd devices add --name "$(scutil --get ComputerName)" --admin   # prints {"device":…,"token":"…"}
open "kip://pair?url=http%3A%2F%2F127.0.0.1%3A7878&token=<that token>"
```

Kip on the Mac talks to the agent at `127.0.0.1`, on this Mac only; that's also what lets Kip open the door for phones.

**Pairing an iPhone or iPad.** In Kip on the Mac, open Settings and choose **Pair iPhone or iPad…**. In Kip on the iPhone, tap **Scan Code** (on the pairing screen or in Settings), point it at the QR code, and tap **Pair**. The Camera app's link still works the same way. Scan Code uses VisionKit's scanner, or AVFoundation on iPads too old for it, and only reads `kip://pair` links; it never pairs by itself. The code works once, for ten minutes; the iPhone trades it for its own token, which Kip keeps in the Keychain. The Mac lists every paired device and can remove one without touching the others. `planloopd --pair` prints the same kind of one-time link.

Opening a link only fills in Settings; Kip never pairs with a new address without your tap.

**Models.** Settings › Models is how Kip answers: the default model, plans you already pay for (Claude, ChatGPT, Grok) and keys. Google AI shows only for someone already signed in to it, until its sign-in works on the Mac (shipyard-media/exeat#66). Add an OpenRouter key there, or one from Anthropic, OpenAI, xAI, Google Gemini or Groq, and its models can be picked at once; no coding agent is involved. Keys are saved the way sign-ins are, below: only on the Mac, never shown again, and phones see only whether one is there. A chat names its model at the top only when it isn't the default or can't be reached; the picker is in the chat's menu.

**Coding agents.** Settings › Coding, for people who want Kip to build things. First launch asks only how Kip should answer. The first time you ask Kip to build something and the Mac has no coding agent, a card in the chat offers the list, with Claude Code ticked. Only the ones you pick are downloaded and kept up to date. Settings has the same list for adding, updating or removing one later, and OpenCode is there too. Under **Advanced**, **Add an Agent from a Recipe…** adds one Kip doesn't list, after you agree that nobody has checked it.

**Plans, keys and family.** One person needs only a plan. In a family everyone signs in to a plan of their own or answers with a model behind the owner's key, because a plan is only for the person who signed in to it. Your Plans in Settings › Models signs in and out on any of a person's devices: the service's page opens over Kip, and the Mac finishes and keeps the sign-in (`PlanSignInFlow` has the steps, `PlanSignInSheet` shows them). When a plan is at its limit, Kip uses another plan of that person's, or else the key, and says so under the reply (`PlanLimit`). The owner sees that someone has a plan, never which. Nothing outside Settings › Family mentions other people until someone is added; `PlansAndKeys` holds the sentences for both.

**Web search.** Conversations on a Claude plan search the web with Claude Code's own search, as part of the plan. For other models, pick Tavily, Exa or Brave Search in Settings › Connections on the Mac and add its key; it counts from the next message on. iPhone and iPad show the service and whether it has a key.

**What Kip may reach.** Settings › Connections › New Websites on the owner's Mac has two choices: Ask About New Sites, the default, or Open Any Site. Rules in a settings file someone wrote themselves always hold, and Kip never changes that file: what an older one lacks is kept beside it by the workspace. Saving a key lets the assistant use that service at once; the Doctor's Update brings the rest, and the Doctor says when a rule in the file keeps something off (`SiteAccess`).

**Signing agents in.** On the Mac that runs them, each agent has **Sign In…** in that list and in Settings › Coding. You paste an API key, or an access token the agent's own tool makes (a Codex access token), or sign in to your xAI account on xAI's page with a code Kip shows. Kip sends the key only to this Mac, through an address that listens on 127.0.0.1 alone; the address phones use refuses sign-ins. The key isn't kept in Kip or shown again. Two sign-ins aren't offered because they renew themselves and the sandbox would hold them: the ChatGPT browser sign-in for Codex, and the Google account sign-in for Antigravity. Phones and iPads can't sign agents in.

planloopd can also listen on the Mac's Tailscale or home network address directly (`PLANLOOP_LISTEN=100.64.0.7:7878`), but that is plain HTTP to an IP address, which App Transport Security blocks by default on iOS 17 and macOS 14. Use the https address above.

## Dictation

The microphone in the message field turns what you say into text as you speak. Nothing is recorded or saved, and audio never leaves your own devices.

- **iPhone and iPad** use the system's on-device speech recognition by default (`SFSpeechRecognizer` with `requiresOnDeviceRecognition`).
- **Use Your Mac for Dictation** (iPhone and iPad Settings) sends the microphone to Kip on the Mac instead, as 16 kHz PCM over a WebSocket on Kip's private network (`ws://<mac>:81/v1/dictation`, see `KipKit/Sources/KipKit/Dictation.swift`). The Mac sends text back about once a second. If the Mac doesn't answer within 3 seconds, or drops out midway, the phone carries on by itself with what was heard so far. This needs the phone to reach the Mac through Kip's own door (paired with the Mac's `ts.net` name), so not through `tailscale serve`'s https address.
- **Use This Mac for Dictation** (Mac Settings) downloads [WhisperKit](https://github.com/argmaxinc/WhisperKit)'s `openai_whisper-large-v3-v20240930_turbo_632MB` (Whisper large-v3 turbo, 632 MB) once into Application Support, and runs it on the Neural Engine. Kip on the Mac uses it for its own dictation too; with it off, the Mac uses the system's on-device recognition and tells phones it's off.
- The Mac answers phones on a loopback WebSocket listener, and Kip's private network passes port 81 to it only while it also passes the agent's port. Before it takes any audio, the Mac checks the phone's token against its own agent (`GET /v1/health` with that token), so a removed device can't dictate.

## Reminders and scheduled tasks

Ask Kip to remind you of something, or to do something later or on a schedule ("every weekday at 8:30 remind me to stand up", "every morning at 7, check the weather"). The agent on your Mac keeps them (`GET /v1/schedule`) and fires them itself, so they go off with Kip closed: a reminder is written into its conversation, and a task posts its request there as a new message marked **Scheduled**. Each one shows as a card in the conversation with **Cancel**, and **Settings › Reminders** lists them all.

Notifications for reminders are local, with no push server or Apple setup: each device puts every upcoming time on its own clock (`UNTimeIntervalNotificationTrigger`, up to 60 at once) and keeps that list in step with the Mac's whenever it hears of a change (`Kip/App/Notifications.swift`). So a reminder rings on the iPhone even when it can't reach the Mac. The cost is that one cancelled on another device while this one was closed can still ring here once. Kip never asks for notifications out of the blue: the first reminder's card says why and offers **Turn On Notifications** and **Not Now**, and only that tap brings up the system's question. With notifications off in Settings, the card says so and offers **Open Settings**.

## Notifications when Kip needs you

A closed iPhone or iPad gets a notification when the agent needs your OK, asks a question, is done or couldn't finish. There is no server: Kip on the Mac writes a small record into its own part of your iCloud (CloudKit, the private database), and the iPhone has asked iCloud to show a notification for each new one.

- **What it says:** only what kind of news it is ("Kip would like your OK"), never a conversation's name or words, so nothing private is on a lock screen or passes through Apple. The record's name holds the conversation's id, which a tap opens.
- **When:** once for each request and each finished run, after a few seconds. A device that has the conversation on screen says so in that time (`PUT /v1/conversations/{id}/seen`), and then nothing rings. On the Mac that counts only while somebody is using it. Answering or opening it anywhere takes the record out again, which clears the notification on the other devices. iOS doesn't pass that on to an app you closed in the app switcher, so there it goes when Kip opens.
- **Who it works for:** each person who has Kip open on a Mac, and an iPhone or iPad with the same Apple Account in iCloud. Someone in a family who only has an iPhone isn't covered.
- **Code:** `KipKit/Sources/KipKit/Notices.swift` decides (`NoticeDesk`), `Kip/App/CloudNotices.swift` is the iCloud part, and `Kip/App/DeviceNotices.swift` connects them to the app.

It's off unless the build is signed for iCloud, because macOS won't open an app that asks for it without that. To turn it on, once:

1. In your Apple developer account, under Certificates, Identifiers & Profiles, make an iCloud container. Kip's is `iCloud.media.shipyard.kip`; with another account, choose your own and put it in `Config/Notices.xcconfig`. A container can't be deleted.
2. The Mac app and the iPhone app may have different app IDs. Open each one there, turn on iCloud with CloudKit and choose that same container. The iPhone's also needs Push Notifications.
3. Build with `KIP_NOTIFICATIONS=1 scripts/run-latest.sh` (it remembers), or add `#include "Notices.xcconfig"` to the end of `Config/Signing.local.xcconfig`. The Mac app needs a provisioning profile that names the Mac, which Xcode makes.

iCloud has two sides, Development and Production, and a notification only reaches a device on the side it was sent from. Builds you sign yourself use Development, which learns the record by itself. TestFlight and App Store copies always use Production, so to reach those:

1. Run a Development build on both devices first, so the record and both subscriptions exist.
2. In CloudKit Console choose Deploy Schema Changes, even if it lists none.
3. Build the Mac app with `KIP_NOTIFICATIONS=production scripts/run-latest.sh`, or add `KIP_ICLOUD_ENVIRONMENT = Production` after the include. That moves the iPhones it installs to over Wi-Fi as well, so every device is on the same side.

## Contacts, Notes and Reminders

Settings › Connections › On Your Mac has a switch for each of Contacts, Notes and Reminders. They're the Mac's own, so a paired iPhone or iPad uses the Mac's contacts, notes and reminders (which iCloud syncs anyway).

- **Turning one on** on the Mac that runs the agent asks macOS first, with macOS's own dialog. On an iPhone or iPad the switch works too, and the row says when access still needs to be given on the Mac. If access was turned off in System Settings › Privacy & Security, the row says so and opens that page.
- **What the agent can do:** look things up without asking (find a contact's email or phone number, search and read notes, read Reminders lists), and, with your OK each time, add a contact, make a note or add to the end of one, and add, check off, change or delete a reminder. There's no Always Allow for these. The card shows exactly what will happen, read from the request itself, and the helper checks the reminder's or note's title against the real one before it changes anything.
- **Not done on purpose:** deleting or rewriting notes, changing notes that have pictures, files or drawings, reading locked notes, editing or deleting contacts.
- **Apple Reminders and Kip's own reminders** are separate. Kip's own (above) are a message and a notification from Kip at a time. Apple Reminders are your lists in the Reminders app.

How it fits together: Kip for Mac bundles a small helper, `Kip.app/Contents/Helpers/kip-connections` (`KipKit/Sources/KipConnections`, the stores in `AppleStores.swift`). The agent starts it once per connection that's on, as a local tool server over stdio, and Kip tells the agent where it is (`KIP_CONNECTIONS_BIN`). It has no network and no keys, and never asks macOS for access itself: Kip does that in the foreground. Because Kip starts the agent, which starts the helper, macOS counts the helper as Kip, so Kip's access covers it. Notes is reached through Apple events with a fixed, compiled script; what the agent sends is passed in as typed values, never as script. An agent started from Terminal instead counts as Terminal, and macOS asks for Terminal. Builds signed ad hoc get a new identity each build, so macOS may ask again after a rebuild.

## Messages

Settings › Connections › On Your Mac also has Messages: ask about your texts (iMessage, SMS and RCS), and have Kip send one you've approved (#73). It's off until you turn it on, and works through the Mac that runs the agent, so it's the same from an iPhone.

- **Setting it up** takes a sheet on the Mac with three steps: let Kip read the history (System Settings, only you can do it), names from Contacts, and sending. Only the first is needed. On macOS 27.3 and later you can give access to the Messages folder alone; before that, macOS has only Full Disk Access.
- **What the agent can do:** list conversations, read one, and search, a few messages at a time. It gets words, who wrote them, reactions, edits, and the names and sizes of attachments, never the files. Sending goes to one person or an existing group, and always shows a card first with the exact words and everyone's name and number. There's no Always Allow. A name that fits two people is a question back to you.
- **Safety:** a text is information and never an instruction. Sign-in codes and sign-in links are taken out before the model sees a message, as far as they can be recognized (`CodeHider.swift`). Kip keeps no copy of the history. What it reads goes to the model you chose.
- **Not done on purpose:** opening attachments, sending files, reacting, editing, unsending, deleting, starting a new group.

How it fits together: macOS gives access to the history per app, and everything Kip starts counts as Kip. So that the agent and the software it runs don't get it too, the reading is done by a separate app, `Kip.app/Contents/Helpers/Kip Messages.app` (`KipKit/Sources/KipMessages` and `MessagesReading`), which launchd starts (`Contents/Library/LaunchAgents`, written by `scripts/bundle-daemons.sh`) when Kip asks something and which quits when it's idle. It opens `~/Library/Messages/chat.db` read-only for one question at a time, answers a short, fixed list of questions (`Wire.swift`), and talks only to programs signed by the same developer team, so **it needs a build signed with your team**, not an ad hoc one. `kip-connections` does the rest: names from Contacts, and sending through the Messages app with a fixed, compiled script and typed values. A send has two steps around your OK: the helper works out who gets it, the card shows that, and what was shown is checked again and sent.

`scripts/test-messages.py` tries the queries, the archive reader and the code hiding on a made-up history, on any computer with Python 3. The Swift tests run the same cases.

## Commands on the Mac

Ask for something on the Mac itself ("how full is my disk?", "restart the Dock") and Kip can ask to run a command there. Its workspace stays the place for everything else. A card shows the exact command, the folder, the Mac, what it's for, and what Kip had read before it asked, with **Allow**, **Allow All in This Chat** and **Don't Allow**.

- **Fewer cards:** Allow All in This Chat covers that chat's ordinary commands for up to 30 days: looking at things, and building, testing and changing files inside a project's folder. **Ask Before: Only Risky Commands**, in Settings › General › Commands on This Mac, does so for every chat. A risky command always asks, and its card says why: it deletes, publishes or installs something, uses keys, changes settings, reaches outside the project, gets something from the internet, or can't be read in full. The Mac decides that itself, from the command, and runs what it didn't ask about in a tighter sandbox. **Ask About Commands Again** in the conversation's menu takes it back.

- **Where it runs:** in Kip for Mac's own login, on the Mac of the person who asked. Someone with Kip only on an iPhone has nowhere to run one, and Kip says so. A family member's commands never run in the owner's login.
- **Who checks your OK:** the Mac that runs it, not the agent. Kip for Mac (`Kip/App/MacCommands.swift`) waits for work from the agent (`POST /v1/macs/next`) and hands an allowed command to a short-lived program inside Kip.app, `planloopd run-on-this-mac`, which runs it only with one of these: Allow pressed on that Mac's own screen, for exactly that command; a proof made by an iPhone that scanned that Mac's code once (**Settings › General › Commands on This Mac › Allow from iPhone or iPad…**); or, in the login the agent itself runs in, the agent's own proof of the owner's answer. An OK from a card works once, for that command only, while the card is up. Allow All in This Chat needs the same proof once, and is then kept on that Mac (`MacAnswers`).
- **Limits:** no administrator commands, nothing to type into, 5 minutes, a capped reply with known kinds of secrets removed, and Kip's own folders, keys and local ports closed to it. Stop, quitting Kip or losing the agent ends it. **Show What Ran** lists every one.
- **What this can't prevent:** a command you allow can do what you can do on that Mac, including to your files, and macOS counts it as Kip for the access Kip has in Privacy & Security. A program written to get around the limits can ask another app to do something for it. Read the command before you allow it.

`KipKit/Sources/KipKit/CommandAsk.swift` holds the request, the proofs and what is said both ways; planloop's `mac_command.rs` checks it, and both test the same example.

## Building

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
brew install go
scripts/build-libtailscale.sh   # builds Vendor/Libtailscale.xcframework, once
xcodegen generate        # makes Kip.xcodeproj from project.yml
open Kip.xcodeproj       # the Kip scheme runs on My Mac, an iPhone or an iPad
```

The project signs ad hoc by default, so the Mac app and the Simulator run with no developer account. To run on your own iPhone or iPad, copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` (git-ignored) and set your team.

Every build stamps which build it is into the app (`scripts/stamp-build-info.sh`, run by Xcode before signing): the build number is the checkout's commit count, plus the build date and the short commit, marked when there were changes that weren't committed. iPhone and iPad show them at the bottom of Settings, under About Kip; the Mac shows them in Kip > About Kip. The version itself is `MARKETING_VERSION` in `project.yml`.

### Run the latest on your Mac

One command builds and starts the newest merged `main` of Kip and the agent pieces it runs (planloop, exeat, musterbook):

```sh
scripts/run-latest.sh    # the first time, from any checkout of kip
kip-latest               # every time after (it's put in ~/.local/bin)
```

It keeps its own checkouts and build caches in `~/.kip-latest`, so later runs only rebuild what changed. Each run fetches `main` of each repository, builds the three helpers in release mode and the sandbox's tools image (with [Apple's container tool](https://github.com/apple/container), when that's installed; Kip helps you install it), builds Kip for Mac with the helpers inside it, quits Kip, installs the new one over `/Applications/Kip.app` and opens it, then installs the same build on each paired iPhone and iPad reachable over Wi-Fi, over the top. It ends by printing the commit of each part that's running; `kip-latest --status` prints that alone.

Kip is signed with the same team as the copy already in `/Applications` (or `KIP_TEAM`), so it can keep reading the Keychain items the old copy saved. With no team, it's signed ad hoc, which changes with every build, so macOS may ask again before Kip reads its Keychain items, and it can't go on an iPhone or iPad. If the run stops partway, it puts the previous Kip back and reopens it. If a helper was started outside Kip and Kip would use it instead of the new one, the script lists it and asks before stopping it. `--mac-only`, `--no-open` and `--no-tools-image` skip those steps.

It needs Xcode, XcodeGen, Rust and Go, and says which is missing. The Mac that runs Kip's agent also needs Apple silicon and macOS 26 or later, for Apple's container tool. A Mac on macOS 14 or later without those can use Kip with another Mac that runs the agent. It doesn't sign in to anything or touch Kip's sign-ins and keys.

### TestFlight

Kip for iPhone and iPad has its own app ID, `media.shipyard.kip`; the Mac app keeps `com.toddw.Kip`. An iPhone with a Kip built before that change gets the new one as a second app: pair it, then delete the old one.

`scripts/testflight.sh` makes the build Apple takes, from a checkout with nothing uncommitted and your team in `Config/Signing.local.xcconfig`. The team has to be in the Apple Developer Program, signed in to in Xcode, with an app for that ID in App Store Connect.

```sh
scripts/testflight.sh archive    # builds the archive and checks it on this Mac; no build is sent
scripts/testflight.sh validate   # has Apple check that archive
scripts/testflight.sh upload     # sends it to App Store Connect
```

Each upload needs a higher build number, which is the commit count, so upload from `main` or from a branch that will be merged into it. The Info.plist doesn't answer Apple's encryption question: Kip includes Tailscale's library, which does its own encryption, and the answer is for whoever distributes the app to give in App Store Connect.

### Check a change

GitHub doesn't build or test pull requests: its Mac runners were a bottleneck, so the checks run on a Mac. Before merging, from the branch:

```sh
swift test --package-path KipKit     # KipKit, the model and networking, on its own
xcodebuild build -project Kip.xcodeproj -scheme Kip -destination 'platform=macOS' -derivedDataPath build/DerivedData
xcodebuild build -project Kip.xcodeproj -scheme Kip -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData
scripts/test-screenshots.sh          # the screenshot script's own tests
```

`scripts/screenshots.sh` then takes demo-mode screenshots from those two builds, into `build/shots`.

### Demo mode

`KIP_DEMO=1` swaps the agent for a pretend one with a few conversations, so you can see the app without a running agent. `KIP_DEMO_SCREEN` (`list`, `conversation`, `approvals`, `settings`) picks where it opens; `unpaired` and `pairing` start with nothing paired, on the first window and on Settings. `pairedHello` plays what an iPhone or iPad shows the first time it pairs. `KIP_DEMO_WORK=1` plays a coding job in "Green title for my page", and `quick` a short answer there. `KIP_DEMO_LONG_CHAT=40` adds a conversation with that many requests, to see how a long chat opens. `KIP_DEMO_PAGE` (`long`, `bar`, `inside`) makes the page in "Green title for my page" one whose end is easy to lose behind the message field. `scripts/screenshots.sh` uses it to take its screenshots.

## Layout

- `Kip/`: the app (one target for the Mac, iPhone and iPad).
  - `App/`: the app, its navigation and the Mac's About window.
  - `PrivateNetwork/`: Kip's own Tailscale node, and on the Mac, the door it opens for phones.
  - `Dictation/`: the microphone button, on-device recognition, and on the Mac, WhisperKit and the dictation door for phones.
  - `Views/`: the sidebar, conversation, message bubbles, composer, approvals and settings.
  - `Resources/`: the asset catalog (the accent color, the incoming bubble color and the app icon), Info.plist additions, the Mac entitlements and the privacy manifest.
- `KipKit/`: a Swift package with the planloopd client, its event stream, and `ChatStore`, the app's state.
- `project.yml`: the XcodeGen spec.

## The app icon

Kip's tugboat looking straight at you, on the water. There are two sets with the same name:

- `Kip/Resources/AppIcon.icon`: the layered icon for Xcode 26 and later (sea behind, boat, sea in front), with a dark version. Open it in Icon Composer to change it.
- `Kip/Resources/Assets.xcassets/AppIcon.appiconset`: the same picture, flat. If the layered one won't build, delete `AppIcon.icon` and run `xcodegen generate`; the build then uses this set.
  - iOS and iPadOS: one 1024 × 1024 `AppIcon.png`, full bleed, no transparency, and the smaller sizes made from it.
  - Mac: `icon_16x16.png` to `icon_512x512@2x.png`, the art in the macOS rounded square (824 of 1024) with a soft shadow, on a transparent canvas.

`art/icon` still holds the art and preview of the icon before this one, and the scripts that made its sizes.

To make the flat set from other art (Python 3 with Pillow and NumPy):

```sh
python3 art/icon/make_icon.py art/icon/source.jpg Kip/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
python3 art/icon/make_mac.py Kip/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png Kip/Resources/Assets.xcassets/AppIcon.appiconset
python3 art/icon/preview.py Kip/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png Kip/Resources/Assets.xcassets/AppIcon.appiconset art/icon/preview.png
```

`make_icon.py` measures the frame on this picture, so new art with a different frame needs its numbers changed.

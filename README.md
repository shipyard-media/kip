# Kip

Kip is the native Mac, iPhone and iPad app for messaging your own agent, which runs on your Mac. Under the hood that's Shipyard's [planloop](https://github.com/shipyard-media/planloop); people using Kip never need to know.

It's a plain SwiftUI app meant to feel like it came with the system: system fonts and colors, SF Symbols, a sidebar on the Mac and iPad and a stack on iPhone, light and dark, Dynamic Type and VoiceOver.

What it does today:

- **Conversations:** the list of your conversations with the agent, and each one's messages, with the agent's reply streaming in as it writes.
- **What the agent is doing:** a typing indicator, and what it's doing in plain words ("Reading a file", "Running a command").
- **Approvals:** when the agent wants your OK, asks you a question, or wants access to something, it shows up in the conversation and under Approvals in the sidebar.
- **Pairing:** Kip on the Mac shows a QR code; an iPhone or iPad pairs by pointing its Camera at it. Each device gets its own token, and the Mac can remove any of them.
- **Photos, videos and files:** + beside the message field adds photos and videos (Photo Library, or Take Photo on iPhone and iPad) and files; on the Mac and iPad you can also drag them into a conversation, and on the Mac paste them with ⌘V. They show above the text until you send, and in your message after, the way Messages shows them: photos as pictures, videos as their first frame with a play button, files as chips; tap one to open it in Quick Look, which plays videos full screen. Photos are resized to at most 2048 pixels on the long edge and videos made into 720p MP4s, both without their location, before they leave the device (`AttachmentPreparer`, `VideoPreparer`); your Mac copies everything into the agent's project folder so its tools can open it, and shows photos to models that can see. Up to 10 a message, photos up to 20 MB, videos up to 100 MB, other files up to 50 MB. + only shows when your Mac's agent takes attachments.
- **What the agent sends you:** when the agent makes or fetches something for you, such as a screenshot of a web page, a chart or a document, it appears in the conversation the same way, on every paired device and when you come back later.

Kip never names the pieces the agent is built from (planloop, exeat, musterbook) in what it shows: tool names become plain words (`ToolLabel`), and the agent's error codes become plain sentences (`AgentError`).
- **Stop:** stops a run in progress.

## Connecting to your agent

Kip joins your Tailscale network by itself, on the Mac and on each iPhone and iPad, using Tailscale's embeddable library (`libtailscale`). There's no VPN to turn on and no other app to install, and only Kip's own connections use it, so phones reach the Mac from any network.

1. In Kip on the Mac, open Settings and choose **Sign In with Tailscale…** under Reach Your Mac from Anywhere. Sign in on the page that opens.
2. Do the same in Kip on each iPhone or iPad, with the same Tailscale account.
3. On the Mac, choose **Pair iPhone or iPad…**. The QR code now carries the Mac's address on your Tailscale network (`http://kip-<mac>.<tailnet>.ts.net`). Scan it with the phone's Camera and tap **Pair**.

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

**Pairing an iPhone or iPad.** In Kip on the Mac, open Settings and choose **Pair iPhone or iPad…**. Point the iPhone's Camera at the QR code, tap the link, and tap **Pair** in Kip. The code works once, for ten minutes; the iPhone trades it for its own token, which Kip keeps in the Keychain. The Mac lists every paired device and can remove one without touching the others. `planloopd --pair` prints the same kind of one-time link.

Opening a link only fills in Settings; Kip never pairs with a new address without your tap.

planloopd can also listen on the Mac's Tailscale or home network address directly (`PLANLOOP_LISTEN=100.64.0.7:7878`), but that is plain HTTP to an IP address, which App Transport Security blocks by default on iOS 17 and macOS 14. Use the https address above.

## Building

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
brew install go
scripts/build-libtailscale.sh   # builds Vendor/Libtailscale.xcframework, once
xcodegen generate        # makes Kip.xcodeproj from project.yml
open Kip.xcodeproj       # the Kip scheme runs on My Mac, an iPhone or an iPad
```

The project signs ad hoc by default, so the Mac app and the Simulator run with no developer account. To run on your own iPhone or iPad, copy `Config/Signing.local.xcconfig.example` to `Config/Signing.local.xcconfig` (git-ignored) and set your team.

KipKit, the model and networking, builds and tests on its own:

```sh
swift test --package-path KipKit
```

### Demo mode

`KIP_DEMO=1` swaps the agent for a pretend one with a few conversations, so you can see the app without a running agent. `KIP_DEMO_SCREEN` (`list`, `conversation`, `approvals`, `settings`) picks where it opens; `unpaired` and `pairing` start with nothing paired, on the first window and on Settings. `scripts/screenshots.sh` uses it to take the screenshots CI keeps.

## Layout

- `Kip/`: the app (one target for the Mac, iPhone and iPad).
  - `App/`: the app and its navigation.
  - `PrivateNetwork/`: Kip's own Tailscale node, and on the Mac, the door it opens for phones.
  - `Views/`: the sidebar, conversation, message bubbles, composer, approvals and settings.
  - `Resources/`: the asset catalog (the accent color, the incoming bubble color and the app icon), Info.plist additions, the Mac entitlements and the privacy manifest.
- `KipKit/`: a Swift package with the planloopd client, its event stream, and `ChatStore`, the app's state.
- `project.yml`: the XcodeGen spec.

## The app icon

Todd's tugboat. `art/icon/source.jpg` is the art as drawn, inside a rounded glass frame; the system masks app icons itself, so the frame is taken out and the sky painted in to the edges. The same layout as Hashmark's catalog:

- iOS and iPadOS: one 1024 × 1024 `AppIcon.png`, full bleed, no transparency.
- Mac: `icon_16x16.png` to `icon_512x512@2x.png`, the art in the macOS rounded square (824 of 1024) with a soft shadow, on a transparent canvas.

To make them again from new art (Python 3 with Pillow and NumPy):

```sh
python3 art/icon/make_icon.py art/icon/source.jpg Kip/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
python3 art/icon/make_mac.py Kip/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png Kip/Resources/Assets.xcassets/AppIcon.appiconset
python3 art/icon/preview.py Kip/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png Kip/Resources/Assets.xcassets/AppIcon.appiconset art/icon/preview.png
```

`make_icon.py` measures the frame on this picture, so new art with a different frame needs its numbers changed.

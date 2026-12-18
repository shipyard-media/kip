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

Kip talks to `planloopd` over your tailnet, through `tailscale serve`, so the connection is HTTPS with a real certificate and works away from home. On the Mac that runs the agent:

1. In the Tailscale admin console, on the DNS page, turn on MagicDNS and HTTPS Certificates.
2. Put Tailscale in front of planloopd, and keep planloopd on this Mac only:

   ```sh
   tailscale serve --bg 7878                    # https://<machine>.<tailnet>.ts.net -> 127.0.0.1:7878
   export PLANLOOP_LISTEN=127.0.0.1:7878
   export PLANLOOP_PUBLIC_URL=https://studio.tail1234.ts.net   # what `tailscale serve status` shows
   planloopd --pair                             # prints a kip://pair?… link
   ```

Then start `planloopd` with the same settings.

**Pairing the Mac itself.** For now, until Kip for Mac runs the agent itself, give the Mac its own device, one that can pair the others:

```sh
planloopd devices add --name "$(scutil --get ComputerName)" --admin   # prints {"device":…,"token":"…"}
open "kip://pair?url=https%3A%2F%2Fstudio.tail1234.ts.net&token=<that token>"
```

**Pairing an iPhone or iPad.** In Kip on the Mac, open Settings and choose **Pair iPhone or iPad…**. Point the iPhone's Camera at the QR code, tap the link, and tap **Pair** in Kip. The code works once, for ten minutes; the iPhone trades it for its own token, which Kip keeps in the Keychain. The Mac lists every paired device and can remove one without touching the others. `planloopd --pair` prints the same kind of one-time link.

Opening a link only fills in Settings; Kip never pairs with a new address without your tap.

planloopd can also listen on the Mac's Tailscale or home network address directly (`PLANLOOP_LISTEN=100.64.0.7:7878`), but that is plain HTTP to an IP address, which App Transport Security blocks by default on iOS 17 and macOS 14. Use the https address above.

## Building

You need Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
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

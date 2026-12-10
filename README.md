# VNCChat

A modern VNC (Remote Framebuffer) client for iPhone, iPad and Mac, built with SwiftUI and Liquid Glass. Its main feature is an **on-device AI assistant** powered by Apple's Foundation Models framework: you can ask it about the remote screen, or ask it to **operate the remote computer for you**.

<p align="center">
  <img src="docs/screenshots/mac/07-agent-done.webp" width="49%" alt="Mac: the agent finished a task and verified the result">
  <img src="docs/screenshots/mac-dark/08-ask.webp" width="49%" alt="Mac: asking about the remote screen (dark)">
</p>
<p align="center">
  <img src="docs/screenshots/iphone-duo/06-agent-running.webp" width="49%" alt="iPhone Duo: agent at work, side by side">
  <img src="docs/screenshots/iphone-duo/09-approval.webp" width="49%" alt="iPhone Duo: approval before a risky action">
</p>
<p align="center">
  <img src="docs/screenshots/ipad/07-agent-done.webp" width="24%" alt="iPad: agent finished">
  <img src="docs/screenshots/iphone/05-assistant-agent.webp" width="18%" alt="iPhone: assistant docked under the screen">
  <img src="docs/screenshots/iphone/09-approval.webp" width="18%" alt="iPhone: approval">
  <img src="docs/screenshots/iphone/15-quick-connect.webp" width="18%" alt="iPhone: quick connect">
  <img src="docs/screenshots/ipad-dark/01-library.webp" width="18%" alt="iPad: library (dark)">
</p>

More in the [screenshot gallery](docs/screenshots/README.md) (Mac light / dark, iPhone Duo, iPad light / dark, iPhone).

## Features

### Remote desktop
- RFB 3.3 / 3.7 / 3.8 (including Apple's `003.889`) over TCP using `Network.framework`.
- Security: None, VNC password (DES) and **Apple Remote Desktop** (Diffie-Hellman + AES, used by macOS Screen Sharing).
- Encodings: ZRLE, Tight (with JPEG), Hextile, Zlib, RRE, CopyRect, Raw, plus the DesktopSize, ExtendedDesktopSize, LastRect and Cursor pseudo-encodings. Lossless, balanced and low-bandwidth presets are available.
- Input:
  - Direct-touch and trackpad modes, pinch zoom, two-finger scroll.
  - iPad pointer and trackpad support with the remote cursor shape.
  - Hardware keyboard and software keyboard.
  - A glass key bar with sticky ⇧⌃⌥⌘, esc, tab, arrows and F-keys.
  - Full mouse and keyboard on macOS; shortcuts are forwarded to the remote.
- Clipboard sync, view-only mode, fit / zoom.
- Connection library (SwiftData) with Keychain passwords, Bonjour discovery of `_rfb._tcp` servers, `vnc://` links, thumbnails, favorites and search.
- A built-in **demo desktop** (an interactive fake sign-up app) that works offline.

### AI assistant (Apple Intelligence, iOS / macOS 27)
- **Ask** – questions about the current screen. The screenshot and the text recognised by Vision are sent to the on-device model, and the answer is streamed.
- **Agent** – describe a task; the agent clicks and types for you through VNC, following an *Observe → Reason → Act → Verify* loop:
  - **Observe** – Vision OCR turns the screen into numbered elements (set-of-marks) with positions on a 0–1000 grid, and the screenshot is attached as an image prompt.
  - **Reason** – a `@Generable` decision per step from `SystemLanguageModel` (or, opt-in, Private Cloud Compute). Each step uses a fresh session, so the context stays small.
  - **Act** – the app, not the model, validates each action and enforces the policy before sending input. The target is highlighted on screen first.
  - **Verify** – completion is checked against the visible text after every change. The agent never reports success without evidence.
- **Safety**:
  - Clicks on delete / buy / send / install-like targets and destructive shortcuts need your approval.
  - The agent refuses to type passwords you didn't hand over.
  - Text on the screen is treated as untrusted (prompt injection).
  - Stale actions are rejected after a resolution change; step and time limits and loop detection apply.
- **Voice input** – tap the microphone (⇧⌘D) and speak; speech is transcribed on device with `SpeechAnalyzer` + `DictationTranscriber` (English, Japanese and more), stops by itself when you pause, and can send automatically.
- **Human takeover** – touch, click or type at any time and the agent pauses instantly; resume from the pill or the run card.
- The agent run card shows a live timeline with each step's reasoning and outcome.

### Built for large screens
- Automatic layouts:
  - **side by side** on iPad landscape, the unfolded iPhone Duo and Mac;
  - **top / bottom** on iPad portrait;
  - a **sheet** on compact iPhones.
- **iPhone Duo / foldables**: `onHingeChange` (iOS 27.1) switches to top / bottom in laptop posture, and the divider aligns with the hinge using `reservedRegions(kind: .division)`.
- Draggable divider, a layout picker in the session toolbar, and multiple windows (Mac, and iPad via "Open in New Window").

## Download (Mac)

Get the latest **VNCChat-x.y.z-macOS.dmg** from [GitHub Releases](https://github.com/uakihir0/vncchat/releases/latest), open it and drag VNCChat to Applications. It needs macOS 27 or later on Apple silicon.

If a release is ad-hoc signed (not notarized), macOS can't verify the developer on first launch: open **System Settings → Privacy & Security** and click **Open Anyway** (or run `xattr -dr com.apple.quarantine /Applications/VNCChat.app`). Each release lists SHA-256 checksums.

## Requirements

- Xcode 27.2 or later
- iOS / iPadOS 27.0+, macOS 27.0+
- The assistant needs a device with Apple Intelligence turned on (the vision-capable on-device model). Without it, VNCChat works as a normal VNC client.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) only when changing `project.yml`.

## Getting started

```sh
open VNCChat.xcodeproj        # run the VNCChat scheme on an iPad, iPhone or "My Mac"
```

Tap **Demo Desktop** to try everything without a server. In the assistant, try *"Create an account with the name Alice and the email alice@example.com"*.

To connect to a Mac, enable **System Settings → General → Sharing → Screen Sharing** on that Mac, then add it (or pick it under *Nearby*) and sign in with that Mac's user name and password.

### Demo VNC server

A small server that serves the same demo desktop over TCP, handy for testing other clients or real networking:

```sh
swift run --package-path Packages/VNCKit vnc-demo-server --port 5901 --password demo123
# then open vnc://127.0.0.1:5901 in VNCChat (or launch it with -OpenSession vnc://127.0.0.1:5901)
```

## Project layout

| Path | Description |
| --- | --- |
| `VNCChat/App` | App entry, scenes, launch arguments and `vnc://` links |
| `VNCChat/Features/Home` | Connection library, glass cards, editor |
| `VNCChat/Features/Session` | Session model, remote screen views (UIKit / AppKit), key bar, adaptive layouts |
| `VNCChat/Features/Assistant` | Chat panel, agent run timeline, approvals |
| `Packages/VNCKit/Sources/RFB` | RFB client: transports, handshake, security, decoders, input |
| `Packages/VNCKit/Sources/ScreenAgent` | OCR observations, action policy, agent runner, Foundation Models integration |
| `Packages/VNCKit/Sources/RFBDemoServer` | Demo desktop and server (all encodings, VNC / ARD auth) |
| `Packages/VNCKit/Sources/vnc-demo-server` | Command line demo server |

`ScreenAgent` talks to the remote computer only through the `RemoteDesktop` protocol, so the agent loop is unit tested with scripted models against the demo server.

## Testing

```sh
# Protocol, decoders, security, demo server, agent loop (scripted models): 79 tests
swift test --package-path Packages/VNCKit

# Live on-device model: the agent signs up on the demo desktop by itself
VNCCHAT_LIVE_MODEL=1 swift test --package-path Packages/VNCKit --filter LiveModelTests

# UI tests (home → demo session, assistant panel / sheet and modes, quick connect, gesture guide)
xcodebuild test -scheme VNCChat -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)'
```

Launch arguments for automation: `-OpenSession demo` or `-OpenSession vnc://host:port`, `-HideTips YES`.

Mac screenshots without touching the mouse or keyboard (Debug build; the app navigates itself):

```sh
Scripts/capture-mac-windows.sh mac &
open -g build/…/VNCChat.app --args -ScreenshotTour YES -ScreenshotPrefix mac -app.appearance light
```

Regenerate the iOS screenshots (needs `vnc-demo-server --port 5901 --password demo123` running for the sign-in shot):

```sh
TEST_RUNNER_SCREENSHOT_DIR=/tmp/shots TEST_RUNNER_SCREENSHOT_PREFIX=ipad \
  xcodebuild test -scheme VNCChat -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' \
  -only-testing:VNCChatUITests/ScreenshotTests
```

## Signing with your own account

Account details never go into git. Personal signing material lives in the git-ignored `local/` folder. `Config/Signing.xcconfig` signs macOS builds ad hoc by default and then includes `local/Signing.xcconfig` if it exists:

```sh
mkdir -p local
cp Config/Signing.local.xcconfig.example local/Signing.xcconfig   # optional: DEVELOPMENT_TEAM for local builds
cp Config/release.local.env.example local/release.env             # TEAM_ID + notary profile name
xcrun notarytool store-credentials vncchat-notary --apple-id <your Apple ID> --team-id <TEAMID>
```

With `TEAM_ID` set, the release script exports with your team's Developer ID through the account signed in to Xcode (a cloud-managed certificate, created on first use). The notarization password stays in your keychain; only the profile name is in `local/release.env`.

## Releasing the Mac app

```sh
Scripts/release-mac.sh 0.2.0 --dry-run   # build + DMG/ZIP into build/release
Scripts/release-mac.sh 0.2.0             # …and publish GitHub release v0.2.0
```

With `local/release.env` (or `TEAM_ID` / `DEVELOPER_ID` / `NOTARY_PROFILE` in the environment) the app is signed with your Developer ID, and the app and DMG are notarized and stapled; otherwise it is ad-hoc signed. Re-running for an existing version replaces its assets.

## Known limitations

- The macOS Screen Sharing server does not accept connections from the same Mac (loopback); test with another device or the demo server.
- VeNCrypt / TLS security types and the extended (UTF-8) clipboard are not implemented yet. Non-Latin text is typed with Unicode keysyms.
- Screenshots sometimes trip the model's safety guardrails; the assistant then falls back to the recognised text.
- Private Cloud Compute requires the corresponding entitlement and is opt-in in Settings.

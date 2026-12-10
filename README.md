# VNCChat

A modern VNC (Remote Framebuffer) client for iOS, iPadOS and macOS, built with SwiftUI and Liquid Glass,
featuring an on-device AI copilot powered by Apple's Foundation Models framework.

> Work in progress.

## Requirements

- Xcode 27.2 or later
- iOS / iPadOS 27.0+, macOS 27.0+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (only when changing `project.yml`)

## Project layout

| Path | Description |
| --- | --- |
| `VNCChat/` | SwiftUI app (shared by iOS, iPadOS and macOS) |
| `Packages/VNCKit/Sources/RFB` | RFB protocol client (handshake, security, encodings, input) |
| `Packages/VNCKit/Sources/ScreenAgent` | Foundation Models powered screen chat and automation |
| `Scripts/` | Developer utilities |

## Building

```sh
xcodegen generate          # regenerate VNCChat.xcodeproj after editing project.yml
open VNCChat.xcodeproj
```

Run package tests:

```sh
swift test --package-path Packages/VNCKit
```

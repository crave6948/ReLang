# ⌨️ ReLang

> **Instant Thai ↔ English keyboard layout fixer on macOS.**  
> Forgot to switch languages before typing? Double-tap `Caps Lock` to turn `"อรกำน"` into `"video"` — without touching your clipboard.

[![Platform: macOS 13.0+](https://img.shields.io/badge/Platform-macOS%2013.0%2B-black?logo=apple&style=flat-square)](https://apple.com)
[![Language: Swift 6](https://img.shields.io/badge/Language-Swift%206.4%2B-F05138?logo=swift&style=flat-square)](https://swift.org)
[![Build: SPM](https://img.shields.io/badge/Build-SwiftPM%20%2F%20App%20Bundle-orange?style=flat-square)](Package.swift)
[![Tests: Swift Testing](https://img.shields.io/badge/Tests-Swift%20Testing-brightgreen?style=flat-square)](Tests/ReLangTests/)

---

A lightweight native macOS menu bar utility that converts recently typed text between English and Thai keyboard layouts and switches your active input source on demand.

![ReLang Demo](assets/demo.gif)

## Features

- **Double-Tap Caps Lock Trigger**: Double-tap `Caps Lock` to open the conversion HUD without interrupting normal single-tap behavior.
- **Floating Conversion HUD**: Non-activating floating panel that lets you select individual or multiple word groups with a live before/after preview. Press `Enter` to confirm, `Esc` to cancel, or resume typing to dismiss.
- **Clipboard-Free Keystroke Replay**: Records raw physical keystrokes (`keyCode` + `Shift` state), deletes the affected characters, switches the macOS input source (`EN ↔ TH`) via Carbon TIS, and replays the keystrokes natively — preserving your clipboard and working across installed system layouts (Kedmanee, Pattachote, ABC, US, etc.).
- **Menu Bar & Buffer Inspector**: Runs quietly in the menu bar (`LSUIElement`) with pause/resume controls, Accessibility permission status, and a built-in Buffer Inspector window for live keystroke/group inspection.

## Requirements

- macOS 13.0 (Ventura) or later
- Swift toolchain (Swift 6.4+ / Xcode Command Line Tools)
- **Accessibility** permission (required for global `CGEventTap` monitoring and synthetic keystroke replay)
- Recommended: disable *"Use the Caps Lock key to switch to and from ABC"* in **System Settings → Keyboard → Input Sources** to avoid conflicts with double-tap detection

## Build & Run

Build a standalone `build/ReLang.app` bundle (includes generated app icon and ad-hoc signing):

```bash
./scripts/build-app.sh
```

Or run directly with SwiftPM:

```bash
swift run ReLang
```

Run the test suite:

```bash
swift test
```

## Project Layout

- `Sources/ReLang` — Menu bar app, global `CGEventTap` event monitor, Caps Lock double-tap detector, word-grouped typing buffer, Carbon TIS input source switcher, keystroke replayer, floating conversion HUD, and buffer inspector.
- `Tests/ReLangTests` — Swift Testing unit test suite for `DoubleTapDetector`, `TypingBuffer`, `ConversionHUD`, and `BufferInspector`.
- `scripts/build-app.sh` — Builds the release binary, generates `AppIcon.icns`, assembles `build/ReLang.app`, and ad-hoc codesigns the bundle.

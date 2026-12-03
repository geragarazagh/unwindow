# AGENTS.md — Winmin

One shortcut (⌃⌥Esc by default) hides every app on every Space, takes full-screen windows out of full screen and leaves
only the desktop; apps come back by a Dock click or ⌘Tab. Plain Swift + AppKit + Carbon `RegisterEventHotKey`. No Xcode
project; `./build` compiles directly with `swiftc`.

## Architecture

- `main.swift` — `Clear.run` (one press), `FullScreen` (the two undocumented calls, looked up with `dlsym`), Finder's
  windows minimized by AppleScript, the `App` delegate.
- `cli.swift` — `winmin-cli` (`clear`, `status`, `--version`, `--help`) with the `answersForItself()` guard.
- `window.swift` — the fixed 340 × 306 pt settings window shared with #HEX and OCR: shortcut recorder, Open at Login.
- `updates.swift` — Sparkle 2.10.1 updater.
- `icon.swift` — draws the icon picture (light and dark) for Icon Composer.
- `test/probe.swift`, `test/stage.sh` — run inside a test machine only: stage windows and full-screen apps, post the
  shortcut, count what is left.

## Build

- `./build` — builds ad-hoc signed `Winmin.app` in this folder (`-target arm64-apple-macos13.0`). Works with Xcode Command
  Line Tools alone (`iconutil` fallback). Full Xcode is used for `Assets.car` (required when `SIGN_ID` is set).

## Invariants

- **Permissions**: the shortcut needs none (Carbon hot key, not an event tap). Accessibility is used only to take
  full-screen windows out of full screen; without it everything else is still hidden. Automation (Finder) only to
  minimize Finder's windows, because Finder refuses `hide()` as the last app; the hardened runtime needs the
  `com.apple.security.automation.apple-events` entitlement for it (`./build` adds it).
- **Undocumented calls**: `CGSCopyManagedDisplaySpaces`, `_AXUIElementCreateWithRemoteToken`, `_AXUIElementGetWindow`
  live only in `FullScreen`; a missing symbol turns the full-screen step off, nothing else.
- **Nothing comes back by the shortcut**: one press hides; apps return the usual macOS ways.
- **Testing**: never press the shortcut on a working Mac; it hides everything. Use a test machine (`test/stage.sh`,
  `test/probe`).

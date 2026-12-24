# AGENTS.md — Unwindow

One shortcut (⌃⌥Esc by default), or a ⌃⇧-click on any window's yellow minimise button, hides every app on every Space,
takes full-screen windows out of full screen and leaves only the desktop; apps come back by a Dock click or ⌘Tab. Plain Swift + AppKit + Carbon `RegisterEventHotKey`. No Xcode
project; `./build` compiles directly with `swiftc`.

A windowless edition with the same function, every setting an `unwindow-cli` command and silent updates, is a separate
repo (geragarazagh/unwindow-cli, a copy of this source with window.swift cut out); a fix to `Clear`, `FullScreen`,
Finder's route or `yellow.swift` goes into both.

## Architecture

- `main.swift` — `Clear.run` (one press), `FullScreen` (the two undocumented calls, looked up with `dlsym`), `Reach` (asks the
  windows in view for their element ids, without which a full-screen window cannot be found from another Space), Finder's
  windows minimized (its Minimize All through Accessibility, else AppleScript), the `App` delegate with the Minimize
  Button row.
- `yellow.swift` — the yellow-button click: an active `CGEventTap` on the mouse on its own thread, Accessibility
  hit-testing for `AXMinimizeButton`, the click swallowed; the modifiers (default ⌃⇧, «Off» possible) in UserDefaults
  `clickMods`.
- `cli.swift` — `unwindow-cli` (`clear`, `status`, `--version`, `--help`) with the `answersForItself()` guard.
- `window.swift` — the fixed settings window shared with #HEX and OCR (340 × 306 pt): shortcut recorder, Open at Login;
  here 340 pt tall, with one extra row (Minimize Button) right under the shortcut (`extraNearShortcut`).
- `updates.swift` — Sparkle 2.10.1 updater.
- `icon/` — the icon pictures (light.png, dark.png, tinted.png: macOS 27's yellow minimise button as a piece of glass) for Icon Composer; `icon/src/go.sh` traces them (a small path tracer, bead.cpp; not needed to build).

## Build

- `./build` — builds ad-hoc signed `Unwindow.app` in this folder (`-target arm64-apple-macos13.0`). Works with Xcode Command
  Line Tools alone (`iconutil` fallback). Full Xcode is used for `Assets.car` (required when `SIGN_ID` is set).

## Invariants

- **Permissions**: the shortcut needs none (Carbon hot key, not an event tap). Accessibility (asked on demand: when the
  Minimize Button modifiers are picked, once, at the first press that needs it) runs the yellow-button tap,
  takes full-screen windows out of full screen, asks the apps in view for their window lists (`Reach`) and presses Finder's Minimize All; without it everything else is still
  hidden and a yellow-button click minimizes as usual. No Input Monitoring. Automation (Finder) only as the fallback for
  Finder's windows, without Accessibility or when Minimize All did not work (Finder can't be hidden: it comes forward and shows its windows again); the
  hardened runtime needs the `com.apple.security.automation.apple-events` entitlement for it (`./build` adds it).
- **Undocumented calls**: `CGSMainConnectionID`, `CGSCopyManagedDisplaySpaces`, `_AXUIElementCreateWithRemoteToken`, `_AXUIElementGetWindow`
  live only in `FullScreen`; a missing symbol turns off the full-screen step and the one for Finder's windows on other desktops, nothing else. `cli.swift` looks up one more,
  `responsibility_get_pid_responsible_for_pid`, to tell a terminal from a double-click.
- **Nothing comes back by the shortcut**: every press only hides; apps return the usual macOS ways. A return by a second press
  was built and taken out before any release (2026-12-24).
- **Testing**: never press the shortcut on a working Mac; it hides everything. Use a test machine.

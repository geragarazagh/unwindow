---
name: unwindow
description: "Clears the Mac screen with Unwindow (every app hidden, full screen left, only the desktop) via unwindow-cli, checks its status and shortcut, or customizes it from source. Use when asked to hide all windows, show a bare desktop, check Unwindow's state, or change how it works."
license: MIT
compatibility: "Apple silicon Mac with Unwindow installed (brew install geragarazagh/tap/unwindow or /Applications/Unwindow.app)."
---

# Unwindow

Hides every app on every Space, takes full-screen windows out of full screen, and leaves only the desktop: on its shortcut (⌃⌥Esc by default) or a ⌃⇧-click on any window's yellow minimise button. The same shortcut on the bare desktop brings back what the last press hid (after `clear` too); one app alone returns by a Dock click or ⌘Tab.

## Locate the CLI

Check in order; use the first that exits 0. Use `--help`, never `--version`, as the probe.

```sh
unwindow-cli --help
/Applications/Unwindow.app/Contents/MacOS/Unwindow --help
```

If `unwindow-cli --help` lists `shortcut`, `yellow-button`, `login`, `start`, `stop` and `update`, it is Unwindow's CLI edition (no window, github.com/geragarazagh/unwindow-cli, its own skill `unwindow-cli`): `clear` answers the same, `status` adds `accessibility`, and its other commands replace this app's window.

If none works, tell the user how to install it (`brew install geragarazagh/tap/unwindow`) and stop.

## Common tasks

1. **Clear the screen now** (hides the user's windows: do it only when asked):
   ```sh
   unwindow-cli clear --json
   ```
   Prints what was hidden and what is left (`windowsLeft`, `fullScreenWindowsLeft`): read these two, since with `--json` the exit code is always 0 (without it, 1 when something is left). It runs in the calling process, so full-screen windows are taken out only if the terminal (or the app running the command) has Accessibility; `accessibility: false` means full-screen windows were found and it had not (with none found it reads `true` either way). Without Accessibility macOS may also ask once to let the terminal control Finder, whose windows are then minimized by AppleScript.
2. **Status** (version, running, shortcut, yellow-button modifiers, Open at Login):
   ```sh
   unwindow-cli status --json
   ```

## Customizing & rebuilding from source

Clone `https://github.com/geragarazagh/unwindow`, read `AGENTS.md`, change `Clear.run` or the default shortcut (in `main.swift` and, for `status`, in `cli.swift`), and run `./build` (Xcode Command Line Tools are enough for ad-hoc builds).

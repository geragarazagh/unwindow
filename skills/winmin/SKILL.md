---
name: winmin
description: "Clears the Mac screen with Winmin (every app hidden, full screen left, only the desktop) via winmin-cli, checks its status and shortcut, or customizes it from source. Use when asked to hide all windows, show a bare desktop, check Winmin's state, or change how it works."
license: MIT
compatibility: "macOS 13 or later (Apple Silicon) with Winmin installed (brew install geragarazagh/tap/winmin or /Applications/Winmin.app)."
---

# Winmin

Hides every app on every Space, takes full-screen windows out of full screen, and leaves only the desktop: on its shortcut (⌃⌥Esc by default) or a ⌃⇧-click on any window's yellow minimise button. Apps come back by a Dock click or ⌘Tab, not by Winmin.

## Locate the CLI

Check in order; use the first that exits 0. Use `--help`, never `--version`, as the probe.

```sh
winmin-cli --help
/Applications/Winmin.app/Contents/MacOS/Winmin --help
```

If none works, tell the user how to install it (`brew install geragarazagh/tap/winmin`) and stop.

## Common tasks

1. **Clear the screen now** (hides the user's windows: do it only when asked):
   ```sh
   winmin-cli clear --json
   ```
   Prints what was hidden and what is left (`windowsLeft`, `fullScreenWindowsLeft`); exit 0 when nothing is left. It runs in the calling process, so full-screen windows are taken out only if the terminal (or the app running the command) has Accessibility; `accessibility: false` in the output means it had not.
2. **Status** (version, running, shortcut, yellow-button modifiers, Open at Login):
   ```sh
   winmin-cli status --json
   ```

## Customizing & rebuilding from source

Clone `https://github.com/geragarazagh/winmin`, read `AGENTS.md`, change `Clear.run` or the default shortcut in `main.swift`, and run `./build` (Xcode Command Line Tools are enough for ad-hoc builds).

// Command line interface for Unwindow: clear the screen once, or inspect the app's state.
// Run as unwindow-cli (symlink to Unwindow.app/Contents/MacOS/Unwindow) or as Unwindow with subcommands:
//
//   unwindow-cli clear [--json]    hides every app now, as one press of the shortcut does, and prints what it did
//   unwindow-cli status [--json]   prints version, running state, the shortcut, the yellow-button modifiers, Open at Login
//   unwindow-cli --version | --help
//
// `clear` runs in the command's own process, so the Accessibility it needs for full-screen windows is the terminal's
// (or whatever app runs the command), not Unwindow's; without it everything else is still hidden.

import AppKit
import Carbon.HIToolbox
import ServiceManagement

private let unwindowCliName = "unwindow-cli"

private let wmAppBundle: Bundle = {
    // executableURL, not argv[0]: run by name from PATH (the Homebrew symlink) argv[0] is the bare name, and the bundle
    // three levels above it is the current folder's, not the app's (measured 2026-11-23 in HoldQ: version 0, settings unread).
    let real = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    let appURL = real.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return Bundle(url: appURL) ?? .main
}()

// True when the app was started as an app (Finder, Dock, launchd), not from a terminal or a script.
private func wmAnswersForItself() -> Bool {
    typealias Lookup = @convention(c) (pid_t) -> pid_t
    let me = getpid()
    if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") {
        let r = unsafeBitCast(f, to: Lookup.self)(me)
        if r > 0 { return r == me }
    }
    return getppid() == 1
}

private func wmFail(_ s: String) -> Never {
    FileHandle.standardError.write(Data((s + "\n").utf8))
    exit(1)
}

private func wmJSON(_ obj: Any) -> Never {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
          let text = String(data: data, encoding: .utf8) else { wmFail("Could not encode JSON.") }
    print(text)
    exit(0)
}

private func wmRunning() -> Bool {
    guard let id = wmAppBundle.bundleIdentifier else { return false }
    return NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { $0.processIdentifier != getpid() }
}

// The shortcut as the app's window shows it, read from the app's own settings (suite = bundle id, so it is right through
// a symlink too).
private func wmShortcut() -> String {
    // Run from inside the bundle the app's own defaults are .standard; a suite named after one's own id is refused.
    let id = wmAppBundle.bundleIdentifier ?? "com.geragaraza.unwindow"
    let d = id == Bundle.main.bundleIdentifier ? .standard : UserDefaults(suiteName: id) ?? .standard
    let set = d.object(forKey: "key") != nil
    let key = set ? d.integer(forKey: "key") : kVK_Escape
    let mods = set ? d.integer(forKey: "mods") : controlKey | optionKey
    return shortcutTitle(Shortcut(key: key, mods: mods))
}

// The yellow-button modifiers as the window's menu shows them («⌃⇧», or «off»).
private func wmClickMods() -> String {
    let id = wmAppBundle.bundleIdentifier ?? "com.geragaraza.unwindow"
    let d = id == Bundle.main.bundleIdentifier ? .standard : UserDefaults(suiteName: id) ?? .standard
    let m = d.object(forKey: "clickMods") == nil ? controlKey | shiftKey : d.integer(forKey: "clickMods")
    if m == 0 { return "off" }
    return (m & controlKey != 0 ? "⌃" : "") + (m & optionKey != 0 ? "⌥" : "") + (m & shiftKey != 0 ? "⇧" : "") + (m & cmdKey != 0 ? "⌘" : "")
}

@MainActor func runUnwindowCLI(_ rawArgs: [String]) -> Bool {
    let exe = wmAppBundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String ?? "Unwindow"
    let named = URL(fileURLWithPath: rawArgs[0]).lastPathComponent != exe
    let rest = Array(rawArgs.dropFirst())
    let usage = """
    Usage: \(unwindowCliName) clear [--json]     hides every app now, as the shortcut does, and prints what it did
           \(unwindowCliName) status [--json]    prints version, running state, shortcut, yellow-button
                                         modifiers and Open at Login
           \(unwindowCliName) --version | --help
    """
    let guiFlags: Set<String> = ["--login", "--background"]
    guard let cmd = rest.first else {
        if named { print(usage); exit(0) }
        return false
    }
    switch cmd {
    case "--help", "-h":
        print(usage); exit(0)
    case "--version", "-V":
        let v = wmAppBundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        print("Unwindow \(v)"); exit(0)
    case "clear", "status":
        break
    default:
        if named || (cmd.hasPrefix("--") && !guiFlags.contains(cmd)) { wmFail(usage) }
        return false
    }
    if wmAnswersForItself() {
        wmFail("\(unwindowCliName) runs from a terminal or script, not launched as an app or launchd job.")
    }
    let tail = Array(rest.dropFirst())
    let json = tail == ["--json"]
    guard tail.isEmpty || json else { wmFail(usage) }

    if cmd == "status" {
        let version = wmAppBundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let running = wmRunning()
        let shortcut = wmShortcut()
        let login = SMAppService.agent(plistName: "\(wmAppBundle.bundleIdentifier ?? "com.geragaraza.unwindow").login.plist").status == .enabled
        let click = wmClickMods()
        if json { wmJSON(["version": version, "running": running, "shortcut": shortcut, "yellowButton": click, "openAtLogin": login]) }
        print("version: \(version)")
        print("running: \(running ? "yes" : "no")")
        print("shortcut: \(shortcut)")
        print("yellowButton: \(click)")
        print("openAtLogin: \(login ? "yes" : "no")")
        exit(0)
    }

    // clear: the same code as a press, then a look at what is left on screen.
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    DispatchQueue.main.async {
        Clear.run(prompt: false) { r in
            // Hiding is asynchronous on the window server's side: the count is taken a moment later, off the main
            // thread (both lists wait for the window server).
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.5) {
                let left = visibleWindowCount(), fsLeft = FullScreen.windows().values.reduce(0) { $0 + $1.count }
                if json {
                    wmJSON(["hiddenApps": r.hiddenApps, "fullScreenWindows": r.fullScreenWindows, "leftFullScreen": r.leftFullScreen,
                            "finderWindows": r.finderWindows, "accessibility": r.accessibility, "milliseconds": r.milliseconds,
                            "windowsLeft": left, "fullScreenWindowsLeft": fsLeft])
                }
                print("hidden apps: \(r.hiddenApps)")
                print("full-screen windows: \(r.fullScreenWindows), taken out: \(r.leftFullScreen)\(r.accessibility ? "" : " (no Accessibility)")")
                print("Finder windows minimized: \(r.finderWindows ? "yes" : "no")")
                print("time: \(r.milliseconds) ms")
                print("windows left: \(left), full-screen windows left: \(fsLeft)")
                exit(left == 0 && fsLeft == 0 ? 0 : 1)
            }
        }
    }
    app.run()
    exit(1)
}

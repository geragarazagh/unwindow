// Unwindow: one shortcut (⌃⌥Esc by default) and every window is gone, on every Space, full screen included; only the
// desktop is left. Pressed again on the bare desktop, it brings back what it took away (back.swift). One app alone
// returns the usual way, by a click in the Dock or ⌘Tab.
//
// Why it is built this way (macOS 27.2, measured on a Mac with about 30 apps, 27 windows and 2 desktops):
// - Apps are hidden (NSRunningApplication.hide, the same as ⌘H), not minimized: hiding is instant (about 70 ms for
//   every app together), has no animation, piles nothing up in the Dock, and an app comes back whole with all its
//   windows. macOS's own Show Desktop only slides windows aside and brings them back on the next click.
// - The shortcut is a Carbon hot key (RegisterEventHotKey): no Input Monitoring.
// - Finder can't be hidden: hidden, it is the app macOS brings forward once every other app is hidden, and that shows
//   its windows again (measured on 27: 3 of 3 back at once), and a click on the desktop would show them anyway. So its
//   windows are minimized, all at once, by Finder's own Window > Minimize All (⌥⌘M) pressed through Accessibility, off
//   the main thread: 10 windows in 0.8-1.5 s, where one minimize per window (AppleScript or Accessibility alike) takes
//   0.6 s a window because the Dock animates them one by one (10 windows: 6-7 s; measured 2026-12-04 on 27).
//   Without Accessibility, AppleScript in a child osascript minimizes them one by one (one Automation
//   prompt, «Unwindow wants to control Finder»); Finder drops a minimize sent while another is animating, hence its loop.
// - A full-screen window keeps its own Space when its app is hidden. Those windows are first taken out of full screen,
//   which needs Accessibility, and two calls Apple does not document (see FullScreen below). Without Accessibility
//   everything else is still hidden and full-screen windows stay where they are.
// - Extra desktops (Desktop 2 and so on) stay, empty: macOS gives apps no way to remove a Space.
// - A modal alert an app shows while it launches (Music's «Choose Library») can't be hidden.
//
// No network except Sparkle's daily update check, no logs, no files; the app keeps only its shortcut, the yellow-button
// modifiers, whether it asked for Accessibility and the "launched" flag of its window, in UserDefaults.

import AppKit
import ApplicationServices
import Carbon.HIToolbox

let me = getpid()

// What one press did, for the command line and for tests.
struct ClearResult {
    var hiddenApps = 0
    var fullScreenWindows = 0     // full-screen windows found on other Spaces
    var leftFullScreen = 0        // of those, the ones taken out of full screen
    var finderWindows = false     // Finder had windows on screen and was asked to minimize them
    var accessibility = true      // false: full-screen windows were found but the app may not use Accessibility
    var milliseconds = 0
}

// PIDs of regular apps with a normal (layer 0) window on the current Space; menu bar, Dock, overlays excluded.
// The window list is asked for in a detached task and `then` gets it on the main thread: the call waits for the
// window server, which held the main thread up to 888 ms when it was busy (monkey matrix 2026-12-04, r26 and soak).
@MainActor func windowOwners(then: @escaping @MainActor (Set<pid_t>) -> Void) {
    let regular = regularPIDs()
    Task { @MainActor in
        then(Set(await Task.detached(priority: .userInitiated) { ownersFrontToBack(regular) }.value))
    }
}

func regularPIDs() -> Set<pid_t> {
    Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { $0.processIdentifier })
}

// The same apps in the order their front windows lie: the list of on-screen windows goes from front to back (CGWindow.h).
func ownersFrontToBack(_ regular: Set<pid_t>) -> [pid_t] {
    var out = [pid_t]()
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
        if let pid = w[kCGWindowOwnerPID as String] as? pid_t, regular.contains(pid), pid != me, !out.contains(pid) { out.append(pid) }
    }
    return out
}

// Normal windows of other regular apps on the current Space: what a person still sees after a press.
func visibleWindowCount() -> Int {
    let regular = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { $0.processIdentifier })
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return 0 }
    return list.filter {
        ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? pid_t).map { regular.contains($0) && $0 != me } == true
    }.count
}

// Full screen: the two undocumented calls, kept in one place. Both are looked up at run time (dlsym), so a macOS that
// drops or renames one leaves full-screen windows alone instead of crashing the app.
enum FullScreen {
    // CGSCopyManagedDisplaySpaces (CoreGraphics, read-only): every display's Spaces; a full-screen Space is type 4 and
    // names its owner (pid) and its window (fs_wid). Hidden apps keep their full-screen Space, so they are found here.
    static func windows() -> [pid_t: [UInt32]] {
        typealias Conn = @convention(c) () -> Int32
        typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
        guard let h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let c = dlsym(h, "CGSMainConnectionID"), let f = dlsym(h, "CGSCopyManagedDisplaySpaces"),
              let arr = unsafeBitCast(f, to: Copy.self)(unsafeBitCast(c, to: Conn.self)())?.takeRetainedValue() as? [[String: Any]]
        else { return [:] }
        var out = [pid_t: [UInt32]]()
        for d in arr { for sp in (d["Spaces"] as? [[String: Any]]) ?? [] where (sp["type"] as? Int) == 4 {
            if let pid = sp["pid"] as? Int, let wid = sp["fs_wid"] as? Int, pid_t(pid) != me { out[pid_t(pid), default: []].append(UInt32(wid)) }
        } }
        return out
    }

    // Accessibility lists only the windows of the current Space, so a full-screen window elsewhere is reached through
    // a remote token (pid, 0, 'coco', element id) made by _AXUIElementCreateWithRemoteToken, scanning element ids until
    // every wanted window is found (about 0.6 s at worst for one app; the way yabai does it, with SIP on).
    // _AXUIElementGetWindow maps an element to its window id. Setting the public AXFullScreen attribute to false
    // removes the window's Space. Returns how many windows were taken out.
    typealias MakeEl = @convention(c) (CFData) -> Unmanaged<AXUIElement>?
    typealias GetWid = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> AXError
    nonisolated(unsafe) static let ax = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW)
    static let makeEl = ax.flatMap { dlsym($0, "_AXUIElementCreateWithRemoteToken") }.map { unsafeBitCast($0, to: MakeEl.self) }
    static let getWid = ax.flatMap { dlsym($0, "_AXUIElementGetWindow") }.map { unsafeBitCast($0, to: GetWid.self) }

    static func leave(pid: pid_t, windows: [UInt32]) -> Int {
        guard let makeEl, let getWid else { return 0 }
        var left = Set(windows)
        // An app that does not answer Accessibility would make each of up to 32,767 lookups wait for macOS's default
        // limit, and the press (`busy`) with it: every lookup is limited to 0.25 s and the whole scan to 3 s (a normal
        // scan takes 0.6 s at worst). Found by the security pass before 0.1 (2026-12-04).
        let deadline = CACurrentMediaTime() + 3
        for eid in UInt64(0)..<0x7fff where !left.isEmpty {
            if CACurrentMediaTime() > deadline { break }
            var d = Data(count: 20)
            d.withUnsafeMutableBytes { p in
                p.storeBytes(of: Int32(pid), toByteOffset: 0, as: Int32.self)
                p.storeBytes(of: Int32(0), toByteOffset: 4, as: Int32.self)
                p.storeBytes(of: Int32(0x636f636f), toByteOffset: 8, as: Int32.self)   // 'coco'
                p.storeBytes(of: eid, toByteOffset: 12, as: UInt64.self)
            }
            guard let el = makeEl(d as CFData)?.takeRetainedValue() else { continue }
            AXUIElementSetMessagingTimeout(el, 0.25)
            var role: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role) == .success,
                  (role as? String) == "AXWindow" else { continue }
            var wid: UInt32 = 0
            guard getWid(el, &wid) == .success, left.contains(wid) else { continue }
            AXUIElementSetAttributeValue(el, "AXFullScreen" as CFString, kCFBooleanFalse)
            left.remove(wid)
        }
        return windows.count - left.count
    }
}

@MainActor enum Clear {
    static var busy = false
    static var asked = false
    // Temporary observer that catches an app macOS rebounds into the foreground right after all regular apps hide
    // (measured on macOS 27.2: 11/24 recorded presses and 5/15 unrecorded; rebound lands ~87 ms after the press,
    // after a 0 ms rehide has already finished). Removed when the 0.25 s settle window ends or a new press starts.
    private static var settleObservers: [NSObjectProtocol] = []
    private static var settleGeneration = 0

    private static func stopSettle() {
        let nc = NSWorkspace.shared.notificationCenter
        for o in settleObservers { nc.removeObserver(o) }
        settleObservers.removeAll()
    }

    private static func watchRebounds(_ others: [NSRunningApplication], generation: Int) {
        stopSettle()
        // Not uniqueKeysWithValues: it traps on a repeated key, and an app without a pid answers -1 (NSRunningApplication
        // documentation), so two such entries would crash the press. The first entry per pid is kept.
        let byPID = Dictionary(others.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let nc = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didUnhideApplicationNotification] {
            let obs = nc.addObserver(forName: name, object: nil, queue: .main) { n in
                MainActor.assumeIsolated {
                    guard settleGeneration == generation,
                          let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                          let target = byPID[app.processIdentifier] else { return }
                    target.hide()
                }
            }
            settleObservers.append(obs)
        }
    }

    // What the last press took away, for the press on a bare desktop (back.swift), and Finder's windows it minimized.
    private static var cleared = Cleared()
    private static var finderWindows: [AXUIElement] = []

    private static func unhiddenApps() -> Set<pid_t> {
        Set(NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isHidden && $0.processIdentifier != me && $0.bundleIdentifier != "com.apple.finder"
        }.map { $0.processIdentifier })
    }

    // Unhidden from the back to the front, so the front app comes last and gets the keyboard. Windows that were in full
    // screen come back as ordinary ones. Finder's windows are taken out of the Dock through Accessibility, off the main
    // thread: each waits for the Dock's animation.
    private static func bringBack() {
        settleGeneration += 1
        stopSettle()   // it hides every app that comes up
        let (pids, front) = cleared.take(), windows = finderWindows
        finderWindows = []
        for pid in pids.reversed() {
            if let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, app.isHidden { app.unhide() }
        }
        if let front, let app = NSRunningApplication(processIdentifier: front), !app.isTerminated { app.activate(options: []) }
        if windows.isEmpty { return }
        DispatchQueue.global(qos: .userInitiated).async {
            for w in windows.reversed() {
                AXUIElementSetMessagingTimeout(w, 1)
                AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            }
        }
    }

    // One press. `done` gets what happened once everything is hidden (at once, or after the full-screen exits).
    // `mayReturn`: false when there was a window to get rid of that the lists don't count (Unwindow's own, or one of a
    // menu bar app whose yellow button was clicked).
    // The Spaces list (CGSCopyManagedDisplaySpaces) waits for the window server like the window list does, so it is
    // asked for in a detached task and the press goes on with it on the main thread; `busy` covers the wait, since a
    // second press meanwhile would only repeat this one.
    static func run(prompt: Bool, mayReturn: Bool = true, done: ((ClearResult) -> Void)? = nil) {
        let same = cleared.pressed(at: CACurrentMediaTime())
        if busy { return }   // a second press during the full-screen exit would only cut it short
        busy = true
        settleGeneration += 1
        stopSettle()
        let start = CACurrentMediaTime()
        let others = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != me && $0.bundleIdentifier != "com.apple.finder"
        }
        let regular = regularPIDs()
        Task { @MainActor in
            let (full, seen) = await Task.detached(priority: .userInitiated) { (FullScreen.windows(), ownersFrontToBack(regular)) }.value
            busy = false
            if mayReturn, cleared.returns(same: same, onScreen: Set(seen), unhidden: unhiddenApps(), fullScreen: Set(full.values.joined())) {
                bringBack()
                done?(ClearResult())
                return
            }
            press(Array(full), others, seen: seen, same: same, start: start, prompt: prompt, done: done)
        }
    }

    static func press(_ fs: [(key: pid_t, value: [UInt32])], _ others: [NSRunningApplication], seen: [pid_t], same: Bool,
                      start: CFTimeInterval, prompt: Bool, done: ((ClearResult) -> Void)?) {
        var r = ClearResult()
        r.fullScreenWindows = fs.reduce(0) { $0 + $1.value.count }
        func finish(_ r: ClearResult) {
            var r = r
            settleGeneration += 1
            let gen = settleGeneration
            watchRebounds(others, generation: gen)
            let hidden = hideApps(others, &r)
            if cleared.hid(hidden, seen: seen, fullScreen: Set(fs.flatMap { $0.value }), same: same) { finderWindows = [] }
            // A window can show again after its app was hidden: either macOS promotes another just-hidden app when the
            // frontmost app hides (~87 ms on macOS 27.2), or a full-screen exit was still animating. Wait 0.25 s
            // (0.3 s after full-screen) while watchRebounds catches any immediate rebound, then re-hide every app
            // that still owns a window on screen before and after Finder's windows are minimized.
            DispatchQueue.main.asyncAfter(deadline: .now() + (r.leftFullScreen > 0 ? 0.3 : 0.25)) {
                MainActor.assumeIsolated {
                    if settleGeneration == gen { stopSettle() }
                    rehide(others, retries: 2) {
                        minimizeFinder { had in
                            r.finderWindows = had
                            rehide(others, retries: 1) {
                                r.milliseconds = Int((CACurrentMediaTime() - start) * 1000)
                                let finder = finderWindows.isEmpty ? nil : NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }
                                cleared.finished(at: CACurrentMediaTime(), unhidden: unhiddenApps(), finder: finder?.processIdentifier)
                                done?(r)
                            }
                        }
                    }
                }
            }
        }
        if fs.isEmpty { finish(r); return }
        guard AXIsProcessTrusted() else {
            r.accessibility = false
            // Apple's own prompt, once per launch, the first time a full-screen window is met: the rest is hidden anyway.
            if prompt && !asked {
                asked = true
                YellowButton.shared.ask()
            }
            finish(r); return
        }
        busy = true
        // All exits are sent at once; macOS animates them (about 0.7 s on a Mac), and an app hidden mid-animation keeps
        // its Space, so the hiding waits 0.9 s (bare's measured value). The Space leaves CoreGraphics' list at once
        // (0-2 ms, measured on macOS 13), so it can't tell when the animation is over; a window that shows again after
        // the hide is caught by the re-check in finish().
        DispatchQueue.global(qos: .userInteractive).async {
            let counts = UnsafeMutableBufferPointer<Int>.allocate(capacity: fs.count)
            counts.initialize(repeating: 0)
            DispatchQueue.concurrentPerform(iterations: fs.count) { i in counts[i] = FullScreen.leave(pid: fs[i].key, windows: fs[i].value) }
            let n = counts.reduce(0, +)
            counts.deallocate()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                MainActor.assumeIsolated {
                    var r = r
                    r.leftFullScreen = n
                    busy = false
                    finish(r)
                }
            }
        }
    }

    // Returns the apps it hid: the ones that were hidden already are not this press's to bring back.
    static func hideApps(_ others: [NSRunningApplication], _ r: inout ClearResult) -> [pid_t] {
        var hidden = [pid_t]()
        // Hide non-frontmost apps first, then the frontmost app: if the frontmost app hides first, macOS often
        // promotes and unhides one of the other apps as it is hiding.
        let front = NSWorkspace.shared.frontmostApplication
        let frontPID = front?.processIdentifier
        for app in others where !app.isHidden && app.processIdentifier != frontPID {
            app.hide()
            hidden.append(app.processIdentifier)
        }
        if let front, others.contains(where: { $0.processIdentifier == front.processIdentifier }), !front.isHidden {
            front.hide()
            hidden.append(front.processIdentifier)
        }
        r.hiddenApps = hidden.count
        return hidden
    }

    static func rehide(_ others: [NSRunningApplication], retries: Int = 0, then: @escaping @MainActor () -> Void) {
        windowOwners { still in
            let remaining = others.filter { still.contains($0.processIdentifier) }
            if remaining.isEmpty { then(); return }
            for app in remaining { app.hide() }
            if retries > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    MainActor.assumeIsolated { rehide(others, retries: retries - 1, then: then) }
                }
            } else {
                then()
            }
        }
    }

    // Finder's windows: Minimize All through Accessibility when the app has it (one menu press for every window, fast,
    // no Automation prompt), else a child osascript; never on the main thread. An Apple event to Finder waits for the
    // Automation prompt (or for ever, where nobody can answer it), and in-process NSAppleScript held the main thread 120 s
    // in the monkey matrix (2026-12-03) and leaked an AEDesc. The child is stopped after 20 s; a missing or denied grant
    // just leaves Finder's windows, everything else is already hidden. The prompt still names Unwindow: macOS asks on
    // behalf of the responsible app. `then` runs on the main thread.
    static var finderRunning = false

    // Finder's Minimize All, found by its key (⌥⌘M), not by its title, which follows the language. Pressed on a
    // background thread; caps the menu walk at 2 s so a wedged Finder cannot hang, then waits until Finder shows no
    // window (at most 4 s). Returns the windows that were open before; nil when it is not there or did not work.
    nonisolated static func minimizeAllFinder(_ pid: pid_t) -> [AXUIElement]? {
        let deadline = CACurrentMediaTime() + 2
        let app = AXUIElementCreateApplication(pid)
        func get(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
            let left = deadline - CACurrentMediaTime()
            guard left > 0.01 else { return nil }
            AXUIElementSetMessagingTimeout(el, Float(left))
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
        }
        guard let raw = get(app, kAXMenuBarAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let bar = unsafeDowncast(raw, to: AXUIElement.self)
        var item: AXUIElement?
        search: for top in (get(bar, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            if CACurrentMediaTime() >= deadline { break search }
            for menu in (get(top, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                if CACurrentMediaTime() >= deadline { break search }
                for it in (get(menu, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                    if CACurrentMediaTime() >= deadline { break search }
                    // AXMenuItemCmdModifiers: 0 = ⌘ alone, bit 1 (2) = ⌥ as well.
                    if (get(it, kAXMenuItemCmdCharAttribute) as? String) == "M", (get(it, kAXMenuItemCmdModifiersAttribute) as? Int) == 2,
                       (get(it, kAXEnabledAttribute) as? Bool) == true { item = it; break search }
                }
            }
        }
        guard let item, CACurrentMediaTime() < deadline else { return nil }
        let open = ((get(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []).filter { (get($0, kAXMinimizedAttribute) as? Bool) == false }
        // The item has its own limit (the app element's does not carry over). A reply later than that is not a failed
        // press: the message went out, so the windows themselves are watched below before the script fallback is tried.
        AXUIElementSetMessagingTimeout(item, 1)
        let pressed = AXUIElementPerformAction(item, kAXPressAction as CFString)
        guard pressed == .success || pressed == .cannotComplete else { return nil }
        let waitUntil = CACurrentMediaTime() + 4
        while CACurrentMediaTime() < waitUntil {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            if !list.contains(where: { ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? pid_t) == pid }) { return open }
            usleep(20_000)
        }
        return nil
    }

    // `then` gets whether Finder had windows on screen (and was asked to minimize them).
    static func minimizeFinder(then: @escaping @MainActor (Bool) -> Void) {
        windowOwners { owners in
            let finder = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }
            guard let f = finder, owners.contains(f.processIdentifier), !finderRunning else { then(false); return }
            finderRunning = true
            let pid = f.processIdentifier
            if AXIsProcessTrusted() {
                DispatchQueue.global(qos: .userInitiated).async {
                    let open = minimizeAllFinder(pid)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            finderRunning = false
                            if let open { finderWindows += open; then(true) } else { minimizeFinderByScript { then(true) } }
                        }
                    }
                }
                return
            }
            finderRunning = false
            minimizeFinderByScript { then(true) }
        }
    }

    static func minimizeFinderByScript(then: @escaping @MainActor () -> Void) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", """
            tell application "Finder"
                repeat 12 times
                    set ids to {}
                    try
                        set ids to id of every window whose collapsed is false
                    end try
                    if ids is {} then exit repeat
                    repeat with i in ids
                        try
                            set collapsed of window id i to true
                        end try
                    end repeat
                    delay 0.1
                end repeat
            end tell
            """]
        p.standardInput = FileHandle.nullDevice   // never the terminal of a `unwindow-cli clear`
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { _ in DispatchQueue.main.async { MainActor.assumeIsolated { finderRunning = false; then() } } }
        do { try p.run() } catch { then(); return }
        finderRunning = true
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { if p.isRunning { p.terminate() } }
    }
}

@MainActor final class App: NSObject, NSApplicationDelegate {
    var window: AppWindow?
    let clickPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    // The modifier pairs offered for the yellow button, ⌃⇧ first (the default; yellow.swift says why). The ones with ⌥
    // are offered last: ⌥-click already minimises all of an app's windows, and Unwindow would take that click over.
    let clickChoices: [(String, Int)] = [("⌃⇧", controlKey | shiftKey), ("⌃⌘", controlKey | cmdKey), ("⇧⌘", shiftKey | cmdKey),
                                         ("⌃⇧⌘", controlKey | shiftKey | cmdKey), ("⌃", controlKey), ("⇧", shiftKey), ("⌘", cmdKey),
                                         ("⌃⌥", controlKey | optionKey), ("⌥⇧", optionKey | shiftKey), ("⌥⌘", optionKey | cmdKey)]

    func press(click: Bool = false) {
        // The app's own window goes too: after a press only the desktop is left. Only when it shows: an orderOut asks the
        // window server synchronously who is key next, and a press hammered while it was busy held the main thread up to
        // 4 s on 27 (monkey matrix 2026-12-04).
        var mayReturn = !click
        if let p = window?.panel, p.isVisible { p.orderOut(nil); mayReturn = false }
        Clear.run(prompt: true, mayReturn: mayReturn)
        YellowButton.shared.start()   // Accessibility given since the last look: the click works from now on
        // The yellow button needs Accessibility: asked once, at the first press (the window says so until it is given).
        let d = UserDefaults.standard
        if YellowButton.shared.mods != 0 && !AXIsProcessTrusted() && !d.bool(forKey: "askedAccessibility") {
            d.set(true, forKey: "askedAccessibility")
            YellowButton.shared.ask()
        }
    }

    // The row under the shortcut: «Minimize Button» and the modifiers that make its click clear the screen.
    func clickRow() -> NSView {
        let W: CGFloat = 340, M: CGFloat = 20
        let row = NSView(frame: NSRect(x: 0, y: 0, width: W, height: 34))
        let label = NSTextField(labelWithString: L("Minimize Button"))
        label.font = .systemFont(ofSize: 13)
        label.frame = NSRect(x: M, y: 8, width: 150, height: 18)
        row.addSubview(label)
        for (t, m) in clickChoices { clickPopup.addItem(withTitle: "\(t) + " + L("Click")); clickPopup.lastItem?.tag = m }
        clickPopup.menu?.addItem(.separator())
        clickPopup.addItem(withTitle: L("Off")); clickPopup.lastItem?.tag = 0
        clickPopup.frame = NSRect(x: W - M - 160, y: 3, width: 160, height: 28)
        clickPopup.target = self; clickPopup.action = #selector(clickChanged)
        clickPopup.refusesFirstResponder = true
        clickPopup.toolTip = L("Hold these keys and click any window’s yellow button to clear the screen")
        clickPopup.selectItem(withTag: YellowButton.shared.mods)
        row.addSubview(clickPopup)
        return row
    }

    @objc func clickChanged() {
        YellowButton.shared.mods = clickPopup.selectedTag()
        if YellowButton.shared.mods != 0 && !AXIsProcessTrusted() { YellowButton.shared.ask() }
        window?.refresh()
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        let y = YellowButton.shared
        y.action = { [weak self] in self?.press(click: true) }
        y.windowShown = { [weak self] in self?.window?.panel.isVisible == true }
        window = AppWindow(name: "Unwindow", github: "https://github.com/geragarazagh/unwindow",
                           defaultShortcut: Shortcut(key: kVK_Escape, mods: controlKey | optionKey),
                           extra: clickRow(), extraNearShortcut: true,
                           hint: { YellowButton.shared.mods != 0 && !YellowButton.shared.running ? L("The yellow button needs Accessibility") : "" }) { [weak self] in
            self?.press()
        }
        y.changed = { [weak self] in
            guard let w = self?.window, !w.recording, w.status.stringValue.isEmpty || w.status.stringValue == L("The yellow button needs Accessibility") else { return }
            w.status.stringValue = w.hint?() ?? ""
        }
        y.start()
    }

    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool {
        YellowButton.shared.start()   // Accessibility may have been given since
        window?.show()
        return false
    }
}

if CommandLine.arguments.dropFirst() == ["--has-access"] { exit(AXIsProcessTrusted() ? 0 : 1) }   // yellow.swift, seeGrant

startInBackgroundIfAtLogin()

let args = CommandLine.arguments
_ = MainActor.assumeIsolated { runUnwindowCLI(args) }

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

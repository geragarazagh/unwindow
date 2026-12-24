// Unwindow: one shortcut (⌃⌥Esc by default) and every window is gone, on every Space, full screen included; only the
// desktop is left. Nothing comes back by the shortcut: apps return the usual way, by a click in the Dock or ⌘Tab.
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

// On the main thread, from its run loop and not from a block of the main queue: an alert opened from such a block
// (Sparkle's own too) holds that queue until it is closed, and every step of a press with it: the shortcut looked dead
// and the screen cleared by itself at OK (HoldQ's way, 2026-12-17).
func onMain(after seconds: Double = 0, _ act: @escaping @MainActor () -> Void) {
    if seconds > 0 { DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + seconds) { onMain(act) }; return }
    CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { MainActor.assumeIsolated { act() } }
    CFRunLoopWakeUp(CFRunLoopGetMain())
}

// What one press did, for the command line and for tests.
struct ClearResult {
    var hiddenApps = 0
    var fullScreenWindows = 0     // full-screen windows found on other Spaces
    var leftFullScreen = 0        // of those, the ones taken out of full screen
    var finderWindows = false     // Finder had windows on screen and they were minimized
    var accessibility = true      // false: full-screen windows were found but the app may not use Accessibility
    var milliseconds = 0
}

// PIDs of regular apps with a normal (layer 0) window on the current Space; menu bar, Dock, overlays excluded.
// The window list is asked for off the main thread and `then` gets it there: the call waits for the
// window server, which held the main thread up to 888 ms when it was busy (monkey matrix 2026-12-04, r26 and soak).
@MainActor func windowOwners(then: @escaping @MainActor (Set<pid_t>) -> Void) {
    let regular = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { $0.processIdentifier })
    DispatchQueue.global(qos: .userInitiated).async {
        var out = Set<pid_t>()
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
            if let pid = w[kCGWindowOwnerPID as String] as? pid_t, regular.contains(pid), pid != me { out.insert(pid) }
        }
        onMain { [out] in then(out) }
    }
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
    // names its owner (pid) and its window (fs_wid). A Split View is one such Space, whose halves stand in its TileSpaces
    // (dumped on 27.2, 2026-12-22): the Space itself names only one of them. Hidden apps keep their full-screen Space, so
    // they are found here.
    static func windows() -> [pid_t: [UInt32]] {
        typealias Conn = @convention(c) () -> Int32
        typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
        guard let h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let c = dlsym(h, "CGSMainConnectionID"), let f = dlsym(h, "CGSCopyManagedDisplaySpaces"),
              let arr = unsafeBitCast(f, to: Copy.self)(unsafeBitCast(c, to: Conn.self)())?.takeRetainedValue() as? [[String: Any]]
        else { return [:] }
        var out = [pid_t: [UInt32]]()
        for d in arr { for sp in (d["Spaces"] as? [[String: Any]]) ?? [] where (sp["type"] as? Int) == 4 {
            let tiles = (sp["TileLayoutManager"] as? [String: Any])?["TileSpaces"] as? [[String: Any]] ?? []
            for t in tiles + [sp] {
                guard let pid = (t["pid"] as? Int).flatMap(pid_t.init(exactly:)), let wid = (t["fs_wid"] as? Int).flatMap(UInt32.init(exactly:)),
                      pid != me, out[pid]?.contains(wid) != true else { continue }
                out[pid, default: []].append(wid)
            }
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
        var taken = 0
        find(pid: pid, windows: windows) { el in
            // A reply later than the limit is no refusal: the message went out.
            let set = AXUIElementSetAttributeValue(el, "AXFullScreen" as CFString, kCFBooleanFalse)
            if set == .success || set == .cannotComplete { taken += 1 }
        }
        return taken
    }

    static func id(_ el: AXUIElement) -> UInt32? {
        var wid: UInt32 = 0
        return getWid?(el, &wid) == .success ? wid : nil
    }

    // Calls `act` with each of these windows of the app, on whatever Space; false when the time ran out or the app was too
    // busy to answer: a window not found then may still be there.
    @discardableResult static func find(pid: pid_t, windows: [UInt32], _ act: (AXUIElement) -> Void) -> Bool {
        guard let makeEl, let getWid else { return true }
        // The app's main window gets its id by this question on whatever Space it is; the others: Reach.
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        for name in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] { var v: CFTypeRef?; AXUIElementCopyAttributeValue(app, name as CFString, &v) }
        var left = Set(windows)
        // An app that does not answer Accessibility would make each of up to 32,767 lookups wait for macOS's default
        // limit, and the press (`busy`) with it: every lookup is limited to 0.25 s and the whole scan to 3 s (a normal
        // scan takes 0.6 s at worst). Found by the security pass before 0.1 (2026-12-04).
        let deadline = CACurrentMediaTime() + 3
        var sure = true
        for eid in UInt64(0)..<0x7fff where !left.isEmpty {
            if CACurrentMediaTime() > deadline { return false }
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
            let said = AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &role)
            if said == .cannotComplete { sure = false }
            guard said == .success, (role as? String) == "AXWindow" else { continue }
            var wid: UInt32 = 0
            guard getWid(el, &wid) == .success else { sure = false; continue }
            guard left.contains(wid) else { continue }
            left.remove(wid)
            act(el)
        }
        return sure
    }
}

// A window has the element id FullScreen.find looks for only after somebody has asked for it through Accessibility while it
// was on the Space in view (AppKit gives the ids out then; 27.2, 2026-12-24). One nobody had asked about could not be found from
// another Space: a window put in full screen by hand stayed there, and so did Finder's windows on other desktops. So the
// windows in view are asked about whenever the Space or the front app changes, and once more when the animation or the launch
// is over: asked in the middle of it an app answers with no windows (27.2). Only the list is asked for, nothing is kept.
// Not reached: of an app's several full-screen windows from before our start, those not in view since.
@MainActor enum Reach {
    nonisolated private static let queue = DispatchQueue(label: "reach", qos: .utility)
    nonisolated(unsafe) private static var finder: (pid: pid_t, observer: AXObserver)?   // touched on `queue` only

    static func start() {
        let nc = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: nil) { _ in MainActor.assumeIsolated { all() } }
        nc.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier != me else { return }
            let pid = app.processIdentifier, isFinder = app.bundleIdentifier == "com.apple.finder"
            for s in [0, 1.5] { queue.asyncAfter(deadline: .now() + s) { ask(pid, isFinder: isFinder); if isFinder { watch(pid) } } }
        }
        all()
    }

    // Accessibility was given or taken: what was asked or listened for without it counts for nothing.
    static func again() { queue.async { drop() }; all() }

    // Every app with a window in view: a Split View has two.
    private static func all() { look(); onMain(after: 1.5) { look() } }
    private static func look() {
        let pid = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }?.processIdentifier
        windowOwners { owners in queue.async { for p in owners { ask(p, isFinder: p == pid) }; if let pid { watch(pid) } } }
    }

    nonisolated private static func ask(_ pid: pid_t, isFinder: Bool) {
        guard AXIsProcessTrusted() else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v)
        guard isFinder else { return }
        let ids = ((v as? [AXUIElement]) ?? []).compactMap(FullScreen.id)
        onMain { Clear.foundAfterAll.formUnion(ids) }
    }

    nonisolated private static func drop() {
        if let old = finder { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(old.observer), .commonModes) }
        finder = nil
    }

    // A new Finder window left behind by a swipe to another desktop: Finder names it itself while somebody listens for it.
    nonisolated private static func watch(_ pid: pid_t) {
        guard finder?.pid != pid, AXIsProcessTrusted() else { return }
        drop()
        var made: AXObserver?
        guard AXObserverCreate(pid, { _, _, _, _ in }, &made) == .success, let made else { return }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        guard AXObserverAddNotification(made, app, kAXWindowCreatedNotification as CFString, nil) == .success else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(made), .commonModes)
        finder = (pid, made)
    }
}

@MainActor enum Clear {
    static var busy = false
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
            let obs = nc.addObserver(forName: name, object: nil, queue: nil) { n in   // posted on the main thread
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

    private static var returned: Set<pid_t> = []   // apps brought to the front after the settle window: by the person
    private static var lastHide: CFTimeInterval = 0
    private static func watchReturns(generation: Int) {
        returned = []; lastHide = CACurrentMediaTime() - 0.2
        settleObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { n in
            let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            // Within a moment of a hide of ours it is macOS's own choice of the next app (about 90 ms, see above).
            MainActor.assumeIsolated { if settleGeneration == generation, CACurrentMediaTime() - lastHide > 0.3, let pid { returned.insert(pid) } }
        })
    }

    static var running = false   // a press is under way, Finder's windows included
    static var atWork: Bool { running || finderRunning }   // no time to quit (yellow.swift)

    // One press. `done` gets what happened once everything is hidden (at once, or after the full-screen exits).
    // The Spaces list (CGSCopyManagedDisplaySpaces) waits for the window server like the window list does, so it is
    // asked for off the main thread and the press goes on with it there; `busy` covers the wait, since a
    // second press meanwhile would only repeat this one.
    static func run(prompt: Bool, done: ((ClearResult) -> Void)? = nil) {
        if busy { return }   // a second press during the full-screen exit would only cut it short
        busy = true; running = true
        settleGeneration += 1
        stopSettle()
        let start = CACurrentMediaTime()
        let others = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != me && $0.bundleIdentifier != "com.apple.finder"
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let fs = Array(FullScreen.windows())
            onMain {
                busy = false
                press(fs, others, start: start, prompt: prompt, done: done)
            }
        }
    }

    static func press(_ fs: [(key: pid_t, value: [UInt32])], _ others: [NSRunningApplication], start: CFTimeInterval,
                      prompt: Bool, done: ((ClearResult) -> Void)?) {
        var r = ClearResult()
        var asking = false   // macOS's question about Accessibility is up: the one about Finder waits for another press
        r.fullScreenWindows = fs.reduce(0) { $0 + $1.value.count }
        func finish(_ r: ClearResult) {
            var r = r
            settleGeneration += 1
            let gen = settleGeneration
            watchRebounds(others, generation: gen)
            hideApps(others, &r)
            // A window can show again after its app was hidden: either macOS promotes another just-hidden app when the
            // frontmost app hides (~87 ms on macOS 27.2), or a full-screen exit was still animating. Wait 0.25 s
            // (0.3 s after full-screen) while watchRebounds catches any immediate rebound, then re-hide every app
            // that still owns a window on screen before and after Finder's windows are minimized.
            onMain(after: r.leftFullScreen > 0 ? 0.3 : 0.25) {
                guard settleGeneration == gen else { return }   // a new press has taken over
                stopSettle()
                watchReturns(generation: gen)
                rehide(others, gen, retries: 2) {
                    minimizeFinder(mayAsk: !asking) { gone in
                        r.finderWindows = gone
                        rehide(others, gen, retries: 1) {
                            stopSettle()
                            running = false
                            r.milliseconds = Int((CACurrentMediaTime() - start) * 1000)
                            done?(r)
                        }
                    }
                }
            }
        }
        if fs.isEmpty {
            // The yellow button needs it too: asked at the first press.
            asking = prompt && YellowButton.shared.mods != 0 && askOnce()
            finish(r); return
        }
        guard AXIsProcessTrusted() else {
            r.accessibility = false
            // Apple's own prompt, once and not at every login, the first time a full-screen window is met: the rest is hidden anyway.
            asking = prompt && askOnce()
            finish(r); return
        }
        busy = true
        // The other apps go at once: with one window in full screen the whole screen stayed as it was for a second and more.
        let owners = Set(fs.map(\.key))
        hideApps(others.filter { !owners.contains($0.processIdentifier) }, &r)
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
            onMain(after: 0.9) {
                var r = r
                r.leftFullScreen = n
                busy = false
                finish(r)
            }
        }
    }

    // True when the question is shown now.
    private static func askOnce() -> Bool {
        let d = UserDefaults.standard
        guard !AXIsProcessTrusted(), !d.bool(forKey: "askedAccessibility") else { return false }
        d.set(true, forKey: "askedAccessibility")
        YellowButton.shared.ask()
        return true
    }

    static func hideApps(_ others: [NSRunningApplication], _ r: inout ClearResult) {
        // Hide non-frontmost apps first, then the frontmost app: if the frontmost app hides first, macOS often
        // promotes and unhides one of the other apps as it is hiding.
        let front = NSWorkspace.shared.frontmostApplication
        let frontPID = front?.processIdentifier
        for app in others where !app.isHidden && app.processIdentifier != frontPID {
            app.hide()
            r.hiddenApps += 1
        }
        if let front, others.contains(where: { $0.processIdentifier == front.processIdentifier }), !front.isHidden {
            front.hide()
            r.hiddenApps += 1
        }
    }

    // Finder's windows take a second or more, up to 20 s with its question unanswered, and an app the person opened again
    // meanwhile vanished under their hands: such an app is left alone, and a new press ends the old one's steps.
    static func rehide(_ others: [NSRunningApplication], _ generation: Int, retries: Int = 0, then: @escaping @MainActor () -> Void) {
        windowOwners { still in
            guard settleGeneration == generation else { return }
            let remaining = others.filter { still.contains($0.processIdentifier) && !returned.contains($0.processIdentifier) }
            if remaining.isEmpty { then(); return }
            lastHide = CACurrentMediaTime()
            for app in remaining { app.hide() }
            if retries > 0 {
                onMain(after: 0.25) { rehide(others, generation, retries: retries - 1, then: then) }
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
    // window (at most 4 s). `.failed` when it is not there or did not work.
    enum FinderResult { case gone, some, failed }
    nonisolated static func minimizeAllFinder(_ pid: pid_t) -> FinderResult {
        let deadline = CACurrentMediaTime() + 2
        let app = AXUIElementCreateApplication(pid)
        func windowIDs() -> Set<Int> {
            let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            return Set(list.filter { ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? pid_t) == pid }
                .compactMap { $0[kCGWindowNumber as String] as? Int })
        }
        let before = windowIDs()
        func get(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
            let left = deadline - CACurrentMediaTime()
            guard left > 0.01 else { return nil }
            AXUIElementSetMessagingTimeout(el, Float(left))
            var v: CFTypeRef?
            return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
        }
        guard let raw = get(app, kAXMenuBarAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return .failed }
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
        guard let item, CACurrentMediaTime() < deadline else { return .failed }
        // The item has its own limit (the app element's does not carry over). A reply later than that is not a failed
        // press: the message went out, so the windows themselves are watched below before the script fallback is tried.
        AXUIElementSetMessagingTimeout(item, 1)
        let pressed = AXUIElementPerformAction(item, kAXPressAction as CFString)
        guard pressed == .success || pressed == .cannotComplete else { return .failed }
        // The windows that were there at the press: one opened since is the person's, and one that will not go (a question
        // Finder asks) is no reason for the script, which asks for a permission more and can do no better.
        let waitUntil = CACurrentMediaTime() + 4
        while CACurrentMediaTime() < waitUntil {
            if before.isDisjoint(with: windowIDs()) { return .gone }
            usleep(20_000)
        }
        return pressed == .success || !before.isSubset(of: windowIDs()) ? .some : .failed
    }

    // Finder's Minimize All reaches the windows of this Space only (27.2, four desktops); the ones on other desktops are found
    // like the full-screen ones and minimized one by one, unseen. The list of windows tells whether there may be any: Finder's
    // minimized ones and its own helpers (30 and 64 pt high) stand in it too, so what a search has shown to be none is not searched for again
    // unless it comes into view after all (Reach).
    nonisolated(unsafe) static var noWindows: Set<UInt32> = []   // touched by one press at a time (finderRunning)
    static var foundAfterAll: Set<UInt32> = []
    // True when it minimized any.
    nonisolated static func minimizeElsewhere(_ pid: pid_t) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        var known: CFTypeRef?
        AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &known)
        let here = Set(((known as? [AXUIElement]) ?? []).compactMap(FullScreen.id))   // this Space's and the minimized ones
        let maybe = list.compactMap { w -> UInt32? in
            guard (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowOwnerPID as String] as? pid_t) == pid, (w[kCGWindowIsOnscreen as String] as? Bool) != true,
                  (w[kCGWindowAlpha as String] as? Double ?? 0) > 0, (w[kCGWindowBounds as String] as? [String: Double])?["Height"] ?? 0 > 70, let id = (w[kCGWindowNumber as String] as? Int).flatMap(UInt32.init(exactly:)) else { return nil }
            return here.contains(id) || noWindows.contains(id) ? nil : id
        }
        if maybe.isEmpty { return false }
        var found = Set<UInt32>(), any = false
        let whole = FullScreen.find(pid: pid, windows: maybe) { el in
            guard let id = FullScreen.id(el) else { return }
            found.insert(id)
            var v: CFTypeRef?
            // Minimized already: not this press's.
            guard AXUIElementCopyAttributeValue(el, kAXMinimizedAttribute as CFString, &v) == .success, (v as? Bool) == false else { return }
            let set = AXUIElementSetAttributeValue(el, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
            if set == .success || set == .cannotComplete { any = true }
        }
        if whole { noWindows.formUnion(Set(maybe).subtracting(found)) }
        return any
    }

    // `then` gets whether Finder had windows, here or on another desktop, and they were minimized.
    static func minimizeFinder(mayAsk: Bool, then: @escaping @MainActor (Bool) -> Void) {
        windowOwners { owners in
            let finder = NSWorkspace.shared.runningApplications.first { $0.bundleIdentifier == "com.apple.finder" }
            guard let f = finder else { then(false); return }
            // The press before this one is still at Finder's windows: one opened since would stay, so its end is waited for.
            if finderRunning {
                guard AXIsProcessTrusted() else { then(false); return }
                let gen = settleGeneration
                onMain(after: 0.1) { if settleGeneration == gen { minimizeFinder(mayAsk: mayAsk, then: then) } }
                return
            }
            let pid = f.processIdentifier, here = owners.contains(pid)
            if AXIsProcessTrusted() {
                finderRunning = true
                noWindows.subtract(foundAfterAll); foundAfterAll = []
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = here ? minimizeAllFinder(pid) : .some
                    let elsewhere = minimizeElsewhere(pid)
                    onMain {
                        finderRunning = false
                        if result == .failed { minimizeFinderByScript(pid, then: then) } else { then(here ? result == .gone : elsewhere) }
                    }
                }
                return
            }
            guard here, mayAsk else { then(false); return }
            minimizeFinderByScript(pid, then: then)
        }
    }

    // `then` gets whether it worked: refused («Don't Allow») or stopped, Finder's windows are still there.
    static func minimizeFinderByScript(_ pid: pid_t, then: @escaping @MainActor (Bool) -> Void) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", """
            tell application "Finder"
                repeat 12 times
                    set ids to id of every window whose collapsed is false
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
        p.terminationHandler = { _ in
            onMain { finderRunning = false; windowOwners { then(!$0.contains(pid)) } }   // the script swallows its errors: looked at
        }
        do { try p.run() } catch { then(false); return }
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

    func press() {
        // The app's own window goes too: after a press only the desktop is left. Only when it shows: an orderOut asks the
        // window server synchronously who is key next, and a press hammered while it was busy held the main thread up to
        // 4 s on 27 (monkey matrix 2026-12-04).
        if let p = window?.panel, p.isVisible { p.orderOut(nil) }
        Clear.run(prompt: true) { [weak self] _ in if NSApp.isActive { self?.window?.leave() } }
        YellowButton.shared.start()   // Accessibility given since the last look: the click works from now on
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
        clickPopup.setAccessibilityLabel(L("Minimize Button"))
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
        y.action = { [weak self] in self?.press() }
        y.windowShown = { [weak self] in self?.window?.panel.isVisible == true }
        window = AppWindow(name: "Unwindow", github: "https://github.com/geragarazagh/unwindow",
                           defaultShortcut: Shortcut(key: kVK_Escape, mods: controlKey | optionKey),
                           extra: clickRow(), extraNearShortcut: true,
                           hint: { YellowButton.shared.missing }) { [weak self] in
            self?.press()
        }
        window?.onHint = { YellowButton.shared.ask() }
        y.changed = { [weak self] in
            guard let w = self?.window, !w.recording, w.status.stringValue.isEmpty else { return }
            w.showHint()
        }
        y.start()
        Reach.start()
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
handOverToRunningCopy()

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}

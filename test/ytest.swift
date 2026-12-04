// Test helper for Unwindow's yellow-button click and Finder routes, run inside a test machine over ssh (never on a
// person's screen). Coordinates are global, points, origin top left (as CGEvent and Accessibility use them).
//   ytest btn APP                 centre of the minimise button of APP's focused (else first) window: "x y"
//   ytest click X Y MODS [bg]     one left click there holding MODS (none, ctrl, opt, cmd, shift, or a,b pairs)
//   ytest restore                 unhides every app, unminimises every window
//   ytest activate APP            brings APP forward
//   ytest state                   per app: AX windows, minimised, hidden, on-screen; and the frontmost app
//   ytest finder N                closes Finder's windows, then opens N (each a different folder)
//   ytest froute ROUTE [LIMIT]    one Finder route, polled every 10 ms until Finder shows 0 windows; prints the time
//                                 ROUTE: loop (the draft's osascript), every (one `set collapsed of every window`),
//                                 ax (AXMinimized on every window, at once), axloop (ax + re-check), hide (hide Finder
//                                 while another app is still visible), close (close every window: a reference only)
import AppKit
import Carbon.HIToolbox

func axWindows(_ pid: pid_t) -> [AXUIElement] {
    let el = AXUIElementCreateApplication(pid)
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &v) == .success else { return [] }
    return (v as? [AXUIElement]) ?? []
}
func attr(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success ? v : nil
}
func app(_ name: String) -> NSRunningApplication? { NSWorkspace.shared.runningApplications.first { $0.localizedName == name } }
func onScreen() -> [String: Int] {
    let reg = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { $0.processIdentifier })
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    var out = [String: Int]()
    for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
        guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, reg.contains(pid) else { continue }
        out[(w[kCGWindowOwnerName as String] as? String) ?? "?", default: 0] += 1
    }
    return out
}
func finderOnScreen() -> Int { onScreen()["Finder"] ?? 0 }

func modFlags(_ s: String) -> [(CGKeyCode, CGEventFlags)] {
    var out: [(CGKeyCode, CGEventFlags)] = []
    for m in s.split(separator: ",") {
        switch m {
        case "ctrl": out.append((CGKeyCode(kVK_Control), .maskControl))
        case "opt": out.append((CGKeyCode(kVK_Option), .maskAlternate))
        case "cmd": out.append((CGKeyCode(kVK_Command), .maskCommand))
        case "shift": out.append((CGKeyCode(kVK_Shift), .maskShift))
        default: break
        }
    }
    return out
}

// As a person does it: the modifier keys go down, the pointer moves there, a click, the keys come up.
func click(_ p: CGPoint, _ mods: String) {
    let src = CGEventSource(stateID: .hidSystemState)
    var flags: CGEventFlags = []
    let keys = modFlags(mods)
    for (k, f) in keys { flags.insert(f); let e = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: true)!; e.flags = flags; e.post(tap: .cghidEventTap); usleep(30_000) }
    for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
        let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!
        e.flags = flags
        if t != .mouseMoved { e.setIntegerValueField(.mouseEventClickState, value: 1) }
        e.post(tap: .cghidEventTap)
        usleep(t == .mouseMoved ? 150_000 : 80_000)
    }
    for (k, f) in keys.reversed() { flags.remove(f); let e = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: false)!; e.flags = flags; e.post(tap: .cghidEventTap); usleep(30_000) }
    usleep(100_000)
}

func osa(_ s: String, _ limit: Double = 25) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    p.arguments = ["-e", s]
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try? p.run()
    let t0 = Date()
    while p.isRunning && Date().timeIntervalSince(t0) < limit { usleep(10_000) }
    if p.isRunning { p.terminate(); return -9 }
    return p.terminationStatus
}

let loopScript = """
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
    """

let a = CommandLine.arguments
switch a.count > 1 ? a[1] : "state" {
case "btn":
    guard a.count > 2, let ap = app(a[2]) else { print("no app"); exit(1) }
    let el = AXUIElementCreateApplication(ap.processIdentifier)
    let w = (attr(el, kAXFocusedWindowAttribute) as! AXUIElement?) ?? axWindows(ap.processIdentifier).first
    guard let w, let b = attr(w, kAXMinimizeButtonAttribute) else { print("no button"); exit(1) }
    let btn = b as! AXUIElement
    var pos = CGPoint.zero, size = CGSize.zero
    AXValueGetValue(attr(btn, kAXPositionAttribute) as! AXValue, .cgPoint, &pos)
    AXValueGetValue(attr(btn, kAXSizeAttribute) as! AXValue, .cgSize, &size)
    print(Int(pos.x + size.width / 2), Int(pos.y + size.height / 2))
case "restore":   // every regular app unhidden, every minimised window back
    for ap in NSWorkspace.shared.runningApplications where ap.activationPolicy == .regular {
        if ap.isHidden { ap.unhide() }
        for w in axWindows(ap.processIdentifier) where (attr(w, kAXMinimizedAttribute) as? Bool) == true {
            AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
    }
    usleep(1_200_000)
case "hideall":   // Finder hidden first (while others still show), then every other regular app, as Unwindow would
    let t0 = Date()
    app("Finder")?.hide()
    for ap in NSWorkspace.shared.runningApplications where ap.activationPolicy == .regular && ap.localizedName != "Finder" { ap.hide() }
    var ms = -1.0
    while Date().timeIntervalSince(t0) < 3 { if onScreen().values.reduce(0, +) == 0 && ms < 0 { ms = Date().timeIntervalSince(t0) * 1000 }; usleep(10_000) }
    print(String(format: "all gone at %.0f ms; after 3 s: %@ finder hidden %@ front %@", ms, onScreen().description, app("Finder")!.isHidden ? "yes" : "no", NSWorkspace.shared.frontmostApplication?.localizedName ?? "-"))
case "menu":   // the items of APP's menu MENU as Accessibility lists them (alternates included or not)
    guard let ap = app(a[2]) else { exit(1) }
    let bar = attr(AXUIElementCreateApplication(ap.processIdentifier), kAXMenuBarAttribute) as! AXUIElement
    for top in (attr(bar, kAXChildrenAttribute) as? [AXUIElement]) ?? [] where (attr(top, kAXTitleAttribute) as? String) == a[3] {
        for m in (attr(top, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            for it in (attr(m, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                print((attr(it, kAXTitleAttribute) as? String) ?? "-", (attr(it, "AXMenuItemCmdChar") as? String) ?? "", (attr(it, "AXMenuItemCmdModifiers") as? Int) ?? -1, (attr(it, kAXEnabledAttribute) as? Bool) ?? false)
            }
        }
    }
case "press":   // AXPress on APP's menu item TITLE in menu MENU, timed until Finder shows no window
    guard let ap = app(a[2]) else { exit(1) }
    let bar = attr(AXUIElementCreateApplication(ap.processIdentifier), kAXMenuBarAttribute) as! AXUIElement
    let t0 = Date()
    let before = finderOnScreen()
    for top in (attr(bar, kAXChildrenAttribute) as? [AXUIElement]) ?? [] where (attr(top, kAXTitleAttribute) as? String) == a[3] {
        for m in (attr(top, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            for it in (attr(m, kAXChildrenAttribute) as? [AXUIElement]) ?? [] where (attr(it, kAXTitleAttribute) as? String) == a[4] {
                print("press", AXUIElementPerformAction(it, kAXPressAction as CFString).rawValue)
            }
        }
    }
    var n = before
    while n > 0 && Date().timeIntervalSince(t0) < 15 { usleep(10_000); n = finderOnScreen() }
    print(String(format: "before %d ms %.0f left %d", before, Date().timeIntervalSince(t0) * 1000, n))
case "axbutton":   // AXPress on the button titled TITLE in any window of the process named APP; prints every button title
    guard let ap = app(a[2]) else { print("no app"); exit(1) }
    func walk(_ el: AXUIElement) {
        if (attr(el, kAXRoleAttribute) as? String) == "AXButton" || ["AXPopUpButton", "AXCheckBox"].contains((attr(el, kAXRoleAttribute) as? String) ?? "") {
            let t = (attr(el, kAXTitleAttribute) as? String) ?? (attr(el, kAXValueAttribute) as? String) ?? ""
            print("button:", t)
            var size = CGSize.zero
            if let v = attr(el, kAXSizeAttribute) { AXValueGetValue(v as! AXValue, .cgSize, &size) }
            if t == a[3] || (a[3] == "keybutton" && (attr(el, kAXRoleAttribute) as? String) == "AXCheckBox" && Int(size.width) == 160) { print("pressed", AXUIElementPerformAction(el, kAXPressAction as CFString).rawValue) }
        }
        for c in (attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(c) }
    }
    for w in axWindows(ap.processIdentifier) { walk(w) }
case "key":   // KEYCODE MODS(Carbon bits): one key press as a keyboard sends it
    let key = CGKeyCode(Int(a[2])!), mods = Int(a[3])!
    let src = CGEventSource(stateID: .hidSystemState)
    var fl: CGEventFlags = []
    if mods & controlKey != 0 { fl.insert(.maskControl) }; if mods & optionKey != 0 { fl.insert(.maskAlternate) }
    if mods & cmdKey != 0 { fl.insert(.maskCommand) }; if mods & shiftKey != 0 { fl.insert(.maskShift) }
    for down in [true, false] { let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down)!; e.flags = fl; e.post(tap: .cghidEventTap); usleep(60_000) }
    usleep(200_000)
case "activate":
    app(a[2])?.activate(options: [.activateAllWindows]); usleep(700_000)
case "click":
    click(CGPoint(x: Double(a[2])!, y: Double(a[3])!), a.count > 4 ? a[4] : "none")
case "state":
    var parts: [String] = []
    let os = onScreen()
    for ap in NSWorkspace.shared.runningApplications where ap.activationPolicy == .regular {
        let ws = axWindows(ap.processIdentifier)
        let mini = ws.filter { (attr($0, kAXMinimizedAttribute) as? Bool) == true }.count
        let name = ap.localizedName ?? "?"
        if ws.isEmpty && os[name] == nil && !ap.isHidden { continue }
        parts.append("\(name):ax\(ws.count)/min\(mini)/scr\(os[name] ?? 0)\(ap.isHidden ? "/HIDDEN" : "")")
    }
    print("front=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "-") " + parts.sorted().joined(separator: " "))
case "finder":
    let n = Int(a[2])!
    _ = osa("tell application \"Finder\" to close every window")
    let dirs = ["/Applications", "/Library", "/System", "/Users", "/usr", "/private", "/opt", "/bin", "/sbin", "/var", "/etc", "/tmp"]
    var made = 0
    for d in dirs.prefix(n) {
        _ = osa("tell application \"Finder\" to make new Finder window to (POSIX file \"\(d)\" as alias)")
        made += 1
    }
    usleep(800_000)
    print("finder windows on screen \(finderOnScreen()) of \(made)")
case "froute":
    let route = a[2], limit = a.count > 3 ? Double(a[3])! : 20
    guard let f = app("Finder") else { print("no finder"); exit(1) }
    let before = finderOnScreen()
    let t0 = Date()
    var done = false
    let worker = Thread {
        switch route {
        case "loop": _ = osa(loopScript, limit)
        case "every": _ = osa("tell application \"Finder\" to set collapsed of every window to true", limit)
        case "close": _ = osa("tell application \"Finder\" to close every window", limit)
        case "ax", "axloop":
            for pass in 0..<(route == "ax" ? 1 : 12) {
                let ws = axWindows(f.processIdentifier).filter { (attr($0, kAXMinimizedAttribute) as? Bool) != true && (attr($0, kAXSubroleAttribute) as? String) == "AXStandardWindow" }
                if ws.isEmpty { break }
                if pass > 0 { usleep(100_000) }
                for w in ws { AXUIElementSetAttributeValue(w, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
                if route == "axloop" { usleep(150_000) }
            }
        case "hide": f.hide()
        default: print("route?")
        }
        done = true
    }
    worker.start()
    var n = before
    while n > 0 && Date().timeIntervalSince(t0) < limit { usleep(10_000); n = finderOnScreen() }
    let ms = Date().timeIntervalSince(t0) * 1000
    while !done && Date().timeIntervalSince(t0) < limit + 1 { usleep(10_000) }
    usleep(1_500_000)
    print(String(format: "route %@ before %d ms %.0f left %d after1.5s %d hidden %@ cmd_ms %.0f", route, before, ms, n, finderOnScreen(), f.isHidden ? "yes" : "no", Date().timeIntervalSince(t0) * 1000 - 1500))
default: print("?"); exit(2)
}

// Test helper for Winmin, run inside a test machine over ssh (never on a person's screen).
//   probe count              normal windows on screen (layer 0, regular apps) and full-screen windows (all Spaces)
//   probe unhide             unhides every regular app
//   probe press [KEY MODS]   posts the shortcut (default ⌃⌥Esc) as a keyboard sends it
//   probe watch [TIMEOUT]    posts the shortcut, then polls every 10 ms until nothing is left; prints the time
//   probe fs NAME            puts the first window of the app named NAME into full screen (Accessibility of the caller)
import AppKit
import Carbon.HIToolbox

func regular() -> Set<pid_t> {
    Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != "com.geragaraza.winmin" }.map { $0.processIdentifier })
}
func windows() -> [(String, Int)] {
    let reg = regular()
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    return list.compactMap { w in
        guard (w[kCGWindowLayer as String] as? Int) == 0, let pid = w[kCGWindowOwnerPID as String] as? pid_t, reg.contains(pid) else { return nil }
        return ((w[kCGWindowOwnerName as String] as? String) ?? "?", (w[kCGWindowNumber as String] as? Int) ?? 0)
    }
}
func fullScreen() -> Int {
    typealias Conn = @convention(c) () -> Int32
    typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
    guard let h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
          let c = dlsym(h, "CGSMainConnectionID"), let f = dlsym(h, "CGSCopyManagedDisplaySpaces"),
          let arr = unsafeBitCast(f, to: Copy.self)(unsafeBitCast(c, to: Conn.self)())?.takeRetainedValue() as? [[String: Any]] else { return -1 }
    var n = 0
    for d in arr { for sp in (d["Spaces"] as? [[String: Any]]) ?? [] where (sp["type"] as? Int) == 4 { n += 1 } }
    return n
}
nonisolated(unsafe) var downAt: Date?
func post(_ key: Int, _ mods: Int) {
    let src = CGEventSource(stateID: .hidSystemState)
    var flags: CGEventFlags = []
    var modKeys: [(CGKeyCode, CGEventFlags)] = []
    if mods & controlKey != 0 { modKeys.append((CGKeyCode(kVK_Control), .maskControl)) }
    if mods & optionKey != 0 { modKeys.append((CGKeyCode(kVK_Option), .maskAlternate)) }
    if mods & cmdKey != 0 { modKeys.append((CGKeyCode(kVK_Command), .maskCommand)) }
    if mods & shiftKey != 0 { modKeys.append((CGKeyCode(kVK_Shift), .maskShift)) }
    for (k, f) in modKeys { flags.insert(f); let e = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: true)!; e.flags = flags; e.post(tap: .cghidEventTap); usleep(20_000) }
    let d = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: true)!; d.flags = flags; d.post(tap: .cghidEventTap)
    downAt = Date()
    usleep(60_000)
    let u = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(key), keyDown: false)!; u.flags = flags; u.post(tap: .cghidEventTap)
    usleep(20_000)
    for (k, f) in modKeys.reversed() { flags.remove(f); let e = CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: false)!; e.flags = flags; e.post(tap: .cghidEventTap); usleep(20_000) }
    usleep(100_000)   // the poster must not exit before the events are delivered (bare's testing trap)
}
let a = CommandLine.arguments
switch a.count > 1 ? a[1] : "count" {
case "count":
    let w = windows()
    let by = Dictionary(grouping: w, by: { $0.0 }).map { "\($0.key)=\($0.value.count)" }.sorted().joined(separator: " ")
    print("windows \(w.count) fullscreen \(fullScreen()) [\(by)]")
case "unhide":
    for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app.isHidden { app.unhide() }
    usleep(300_000)
case "press":
    post(a.count > 3 ? Int(a[2])! : kVK_Escape, a.count > 3 ? Int(a[3])! : controlKey | optionKey)
case "watch":
    let limit = a.count > 2 ? Double(a[2])! : 6
    let t0 = Date()
    let poster = Thread { post(kVK_Escape, controlKey | optionKey) }
    poster.start()
    while downAt == nil && Date().timeIntervalSince(t0) < 2 { usleep(1_000) }
    let start = downAt ?? t0
    var w = windows().count, f = fullScreen()
    var othersMs = -1.0   // the moment only Finder's windows (or nothing) are left
    while (w > 0 || f > 0) && Date().timeIntervalSince(start) < limit {
        usleep(10_000)
        let ws = windows(); w = ws.count; f = fullScreen()
        if othersMs < 0 && f == 0 && !ws.contains(where: { $0.0 != "Finder" }) { othersMs = Date().timeIntervalSince(start) * 1000 }
    }
    let ms = Date().timeIntervalSince(start) * 1000
    print(String(format: "apps_ms %.0f", othersMs), terminator: " ")
    // Steady state: look again a second later, something may come back.
    usleep(1_000_000)
    let rest = windows().map { $0.0 }.joined(separator: ",")
    print(String(format: "ms %.0f windows %d fullscreen %d after1s_windows %d after1s_fullscreen %d", ms, w, f, windows().count, fullScreen()), rest)
case "fs":
    guard a.count > 2, let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == a[2] }) else { print("no app"); exit(1) }
    let el = AXUIElementCreateApplication(app.processIdentifier)
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &v) == .success, let ws = v as? [AXUIElement], let w = ws.first else { print("no window"); exit(1) }
    print(AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, kCFBooleanTrue).rawValue)
default: print("?"); exit(2)
}

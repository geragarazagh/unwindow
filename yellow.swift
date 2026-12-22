// The yellow button: holding the chosen modifiers (⌃⇧ by default) and clicking any window's minimise button clears the
// screen as one press of the shortcut does, and that window is not minimised on its own. The same click on the green
// button clears it too, but leaves the app of that window, with the window in front.
//
// Why it is built this way (measured 2026-12-04 in test machines, macOS 27.2 and 13.7.4, every single modifier and
// every pair clicked on TextEdit's yellow button, the window in front and behind):
// - Only ⌥ has a meaning there: ⌥-click (and any pair with ⌥) minimises every window of that app. ⇧, ⌃, ⌘, ⌃⇧, ⌃⌘
//   and ⇧⌘ minimise the one window, exactly as a plain click; a window behind is minimised without being brought
//   forward with or without ⌘. So the default is a pair without ⌥: ⌃⇧, not ⇧⌘, because people still hold ⇧⌘ when
//   they click after ⇧⌘4 or ⇧⌘5 (a screenshot), and not a single key, which a hand holds by accident more often.
//   ⌃⇧⌘4 does not match: the modifiers must be exactly the chosen ones.
// - The click is seen by an event tap on the mouse (CGEventTap, public), and what is under the pointer is asked of
//   Accessibility (AXUIElementCopyElementAtPosition, public): the button's subrole is AXMinimizeButton in every app
//   that uses the standard window buttons. The tap has to be an active one (it drops the click so the window is not
//   minimised too), and an active tap, like the hit test, needs Accessibility; no Input Monitoring (that is for
//   listening to the keyboard). Without Accessibility the tap can't be made and a click minimises as usual.
// - The tap lives on a thread of its own: Accessibility is asked only when the modifiers match (a normal click costs
//   a flag comparison), but that call waits for the app under the pointer, at most 0.25 s, and must never hold the
//   main thread or the whole system's mouse.

import AppKit
import ApplicationServices
import Carbon.HIToolbox

@MainActor final class YellowButton {
    static let shared = YellowButton()

    // Carbon modifier bits (as the shortcut stores them); 0 = off.
    nonisolated static let defaultMods = controlKey | shiftKey
    nonisolated static func loadMods(from d: UserDefaults = .standard) -> Int {
        guard d.object(forKey: "clickMods") != nil else { return defaultMods }
        guard let m = defaultsInt(d, "clickMods"), m >= 0, (m & ~shortcutModifierMask) == 0 else { return defaultMods }
        return m
    }
    var mods: Int {
        get { Self.loadMods() }
        set { UserDefaults.standard.set(newValue, forKey: "clickMods"); YellowTap.wanted.store(Self.flags(newValue)); start() }
    }
    var action: ((Clicked) -> Void)?
    var changed: (() -> Void)?   // the window redraws its row when the tap starts or stops
    private var watch: Timer?
    private var lastAsk = Date.distantPast   // a press can ask for two reasons at once (full screen, this): one prompt

    var running: Bool { YellowTap.port != nil }

    static func flags(_ m: Int) -> UInt64 {
        var f: CGEventFlags = []
        if m & controlKey != 0 { f.insert(.maskControl) }
        if m & optionKey != 0 { f.insert(.maskAlternate) }
        if m & shiftKey != 0 { f.insert(.maskShift) }
        if m & cmdKey != 0 { f.insert(.maskCommand) }
        return f.rawValue
    }

    // Starts the tap when it is wanted and allowed; quietly does nothing otherwise (a click then minimises as usual).
    func start() {
        YellowTap.wanted.store(Self.flags(mods))
        // Set once, before the tap's thread exists: the tap thread reads it, and a later write would race that read.
        if YellowTap.onClick == nil {
            YellowTap.onClick = { [weak self] c in DispatchQueue.main.async { MainActor.assumeIsolated { self?.action?(c) } } }
        }
        if mods != 0 && !running { if AXIsProcessTrusted() { YellowTap.start() } else { seeGrant() } }
        changed?()
    }

    // On macOS 27 a running process keeps the answer it got first: AXIsProcessTrusted stays false after the grant, and
    // only a process started after it sees it (measured on Copia and Fully in a 27.2 test machine, 2026-11-15). So a
    // fresh copy of the app is asked (main.swift, --has-access), and once it says yes this one starts again. Never in
    // its first minute: should the fresh copy and a restarted one ever disagree, it would restart for good.
    private var asking = false
    private func seeGrant() {
        guard !asking, ProcessInfo.processInfo.systemUptime - Self.launched > 60 || askedHere, let exe = Bundle.main.executableURL else { return }
        asking = true
        DispatchQueue.global(qos: .utility).async {
            let p = Process()
            p.executableURL = exe; p.arguments = ["--has-access"]; p.environment = [:]
            let yes = (try? p.run()) != nil && { p.waitUntilExit(); return p.terminationStatus == 0 }()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.asking = false
                    if yes && !AXIsProcessTrusted() { self.restart() }
                }
            }
        }
    }
    private static let launched = ProcessInfo.processInfo.systemUptime
    private var askedHere = false   // macOS's question was shown by this process: its answer was no, so the two can't just disagree
    var windowShown: () -> Bool = { false }

    // `open` waits for this process to be gone: two copies would hold the shortcut at once.
    private func restart() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 $0 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open -g \"$@\"", "\(getpid())", Bundle.main.bundlePath]
            + (windowShown() ? [] : ["--args", "--background"])
        guard (try? p.run()) != nil else { return }
        NSApp.terminate(nil)
    }

    // Apple's own Accessibility prompt, asked on demand: when the person picks the modifiers in the window, or at the
    // first press that could use it. After the prompt the app looks every 2 s, for 10 minutes, whether it was allowed,
    // so the click works without a relaunch; then it stops looking (a later grant is seen at the next press).
    func ask() {
        guard !AXIsProcessTrusted() else { start(); return }
        guard Date().timeIntervalSince(lastAsk) > 10 else { return }
        lastAsk = Date()
        _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary)
        askedHere = true
        watch?.invalidate()
        let until = Date().addingTimeInterval(600)
        watch = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { t in
            MainActor.assumeIsolated {
                if AXIsProcessTrusted() { YellowButton.shared.start() } else { YellowButton.shared.seeGrant() }
                if YellowButton.shared.running || Date() > until { t.invalidate() }
            }
        }
    }
}

// What a click with the modifiers was on. The green button is AXFullScreenButton, or AXZoomButton in windows that can't go
// full screen and while ⌥ is held (AXRoleConstants.h has both).
enum TitleButton {
    case minimize, green
    init?(subrole: String) {
        switch subrole {
        case "AXMinimizeButton": self = .minimize
        case "AXFullScreenButton", "AXZoomButton": self = .green
        default: return nil
        }
    }
}

struct Clicked: @unchecked Sendable {   // an AXUIElement is a constant reference, passed on once
    let button: TitleButton
    let pid: pid_t
    let element: AXUIElement
}

// The tap itself, off the main actor: its callback is a C function on the tap's own thread.
enum YellowTap {
    final class Flags: @unchecked Sendable {   // one word read by the tap's thread, written by the main thread
        private var v: UInt64 = 0
        private let lock = NSLock()
        func store(_ x: UInt64) { lock.lock(); v = x; lock.unlock() }
        func load() -> UInt64 { lock.lock(); defer { lock.unlock() }; return v }
    }
    static let wanted = Flags()
    nonisolated(unsafe) static var port: CFMachPort?
    nonisolated(unsafe) static var thread: Thread?   // runs for the app's life
    nonisolated(unsafe) static var onClick: ((Clicked) -> Void)?
    nonisolated(unsafe) static var swallowing = false   // the rest of a click whose mouse-down was taken
    static let mask: UInt64 = CGEventFlags([.maskControl, .maskAlternate, .maskShift, .maskCommand]).rawValue

    // A Thread subclass, not Thread { }: the closure form hands its block to the new thread, where `leaks` no longer
    // finds a reference to it and reports 64 bytes (monkey matrix 2026-12-04, on 13, also with the Thread kept).
    final class TapThread: Thread {
        let ready = DispatchSemaphore(value: 0)
        override func main() {
            let types: [CGEventType] = [.leftMouseDown, .leftMouseUp, .leftMouseDragged]
            let m = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
            YellowTap.port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                               eventsOfInterest: m, callback: YellowTap.callback, userInfo: nil)
            ready.signal()
            guard let port = YellowTap.port else { return }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
            CGEvent.tapEnable(tap: port, enable: true)
            CFRunLoopRun()
        }
    }

    static func start() {
        let t = TapThread()
        t.name = "Unwindow yellow button"
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
        t.ready.wait()
    }

    static let callback: CGEventTapCallBack = { _, type, event, _ in
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // macOS switches a tap off when a callback was slow; the next click must work again.
            if let port = YellowTap.port { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        case .leftMouseDown:
            YellowTap.swallowing = false
            let want = YellowTap.wanted.load()
            guard want != 0, event.flags.rawValue & YellowTap.mask == want, let clicked = YellowTap.titleButton(at: event.location) else {
                return Unmanaged.passUnretained(event)
            }
            YellowTap.swallowing = true
            YellowTap.onClick?(clicked)
            return nil
        case .leftMouseDragged, .leftMouseUp:
            if YellowTap.swallowing {
                if type == .leftMouseUp { YellowTap.swallowing = false }
                return nil
            }
            return Unmanaged.passUnretained(event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    // The window of a clicked button to the front of its app, off the main thread and the tap's: it waits for the app.
    static func raiseWindow(of c: Clicked) {
        DispatchQueue.global(qos: .userInitiated).async {
            AXUIElementSetMessagingTimeout(c.element, 1)
            var v: CFTypeRef?
            guard AXUIElementCopyAttributeValue(c.element, kAXWindowAttribute as CFString, &v) == .success, let v,
                  CFGetTypeID(v) == AXUIElementGetTypeID() else { return }
            let window = unsafeDowncast(v, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(window, 1)
            AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        }
    }

    // What is under the pointer, asked of Accessibility with a short limit: an app that does not answer costs 0.25 s.
    // AXUIElementSetMessagingTimeout on the system-wide element sets the process-wide default, so reset it to 0
    // immediately after the hit test and scope the 0.25 s limit to the returned element.
    static func titleButton(at p: CGPoint) -> Clicked? {
        let sys = AXUIElementCreateSystemWide()
        var el: AXUIElement?
        AXUIElementSetMessagingTimeout(sys, 0.25)
        let err = AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &el)
        AXUIElementSetMessagingTimeout(sys, 0)
        guard err == .success, let el else { return nil }
        AXUIElementSetMessagingTimeout(el, 0.25)
        var pid: pid_t = 0
        guard AXUIElementGetPid(el, &pid) == .success, pid != getpid() else { return nil }
        var sub: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &sub) == .success,
              let button = (sub as? String).flatMap(TitleButton.init(subrole:)) else { return nil }
        return Clicked(button: button, pid: pid, element: el)
    }
}

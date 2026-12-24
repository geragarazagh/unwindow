// The app's whole interface: one small window of a fixed size. Opening the app shows it, closing it
// leaves the hot key working in the background, with nothing in the Dock or the menu bar.
// The same file is used by every app that works through a hot key.
//
// - The hot key is a Carbon RegisterEventHotKey: it needs no Accessibility permission. It is stored
//   as a virtual key code, a physical key, so it works in every keyboard layout.
// - macOS does not report a key held by another app (RegisterEventHotKey answered noErr with the key
//   already taken) and acts on its own keys before an app hears them; turning them off during
//   recording needs Accessibility, which isn't worth asking for. So only what reaches the app is checked.

import AppKit
import Carbon.HIToolbox
import ServiceManagement

struct Shortcut: Equatable {
    var key: Int    // virtual key code
    var mods: Int   // Carbon modifiers: cmdKey, optionKey, controlKey, shiftKey
}

private let functionKeys: [Int: String] = [
    kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
    kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14",
    kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20"]

private let namedKeys: [Int: String] = [
    kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘",
    kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ForwardDelete: "⌦", kVK_Delete: "⌫", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Escape: "Esc",
    kVK_ANSI_KeypadEnter: "⌤", kVK_ANSI_KeypadClear: "⌧", kVK_Help: "Help"]

let shortcutModifierMask = cmdKey | optionKey | controlKey | shiftKey

func defaultsInt(_ d: UserDefaults, _ key: String) -> Int? {
    guard let obj = d.object(forKey: key) else { return nil }
    if let n = obj as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return Int(exactly: n) }
    if let s = obj as? String { return Int(s) }
    return nil
}

func loadShortcut(from d: UserDefaults = .standard, keyName: String = "key", modsName: String = "mods",
                  default defaultShortcut: Shortcut, allowEscapeOnly: Bool = false) -> Shortcut {
    guard d.object(forKey: keyName) != nil else { return defaultShortcut }
    guard let key = defaultsInt(d, keyName), (0...0x7F).contains(key) else { return defaultShortcut }
    let mods = d.object(forKey: modsName) == nil ? 0 : (defaultsInt(d, modsName) ?? -1)
    guard mods >= 0, (mods & ~shortcutModifierMask) == 0 else { return defaultShortcut }
    guard mods & (cmdKey | optionKey | controlKey) != 0 || functionKeys[key] != nil || (allowEscapeOnly && key == kVK_Escape) else {
        return defaultShortcut
    }
    return Shortcut(key: key, mods: mods)
}

// The Latin character of a key, whatever layout is on: a shortcut reads ⌘K, not ⌘Л.
private func keyName(_ key: Int) -> String {
    if let name = functionKeys[key] ?? namedKeys[key] { return name }
    guard (0...0x7F).contains(key), let vk = UInt16(exactly: key),
          let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
          let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "?" }
    let data = unsafeBitCast(raw, to: CFData.self)
    let layout = unsafeBitCast(CFDataGetBytePtr(data), to: UnsafePointer<UCKeyboardLayout>.self)
    var dead: UInt32 = 0, count = 0
    var chars = [UniChar](repeating: 0, count: 4)
    guard UCKeyTranslate(layout, vk, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                         OptionBits(kUCKeyTranslateNoDeadKeysBit), &dead, 4, &count, &chars) == noErr,
          count > 0 else { return "?" }
    // Keypad Enter and its like give control characters; ß in capitals would be two letters.
    let c = String(utf16CodeUnits: chars, count: count), up = c.uppercased()
    if c.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) { return "?" }
    return up.count == c.count && up.lowercased() == c ? up : c
}

// The command line prints the shortcut the same way.
func shortcutTitle(_ s: Shortcut) -> String { title(s) }

private func title(_ s: Shortcut) -> String {
    (s.mods & controlKey != 0 ? "⌃" : "") + (s.mods & optionKey != 0 ? "⌥" : "")
        + (s.mods & shiftKey != 0 ? "⇧" : "") + (s.mods & cmdKey != 0 ? "⌘" : "") + keyName(s.key)
}

// Shortcuts every app has: taken, they would clear the screen where a copy or a quit was meant.
// With one modifier alone nearly every key is somebody's (⌘R, ⌘←, ⌃C in a terminal, ⌥2 a character), but for the function keys.
private func usedByApps(_ s: Shortcut) -> Bool {
    if [cmdKey, optionKey, controlKey].contains(s.mods) && functionKeys[s.key] == nil { return true }
    guard s.mods == cmdKey || s.mods == cmdKey | shiftKey else { return false }
    return s.key == kVK_Return || "CVXZASQWNOPFTHM,`".contains(keyName(s.key))   // by the letter in the Latin layout, as on Dvorak or AZERTY
}

// Keys macOS lists as its own. Most never reach the app; the ones that do are named as a conflict.
private func takenByMacOS(_ s: Shortcut) -> Bool {
    var list: Unmanaged<CFArray>?
    guard CopySymbolicHotKeys(&list) == noErr, let all = list?.takeRetainedValue() as? [[String: Any]] else { return false }
    let mask = cmdKey | optionKey | controlKey | shiftKey
    return all.contains {
        ($0[kHISymbolicHotKeyEnabled] as? Bool) == true && ($0[kHISymbolicHotKeyCode] as? Int) == s.key
            && (($0[kHISymbolicHotKeyModifiers] as? Int) ?? -1) & mask == s.mods
    }
}

// Open at Login is a launchd agent (Contents/Library/LaunchAgents in the bundle) that passes --login:
// an app started as a login item can't otherwise tell that from being opened by hand, and only the
// second should show the window. The agent's copy only starts the app through `open` and exits,
// because launchd kills what it started when the agent is unregistered, and that would take the
// running app down with the switch.
func startInBackgroundIfAtLogin() {
    guard Array(CommandLine.arguments.dropFirst()) == ["--login"] else { return }   // exactly what the LaunchAgent passes: `unwindow-cli clear --login` must not start the app instead
    let me = ProcessInfo.processInfo.processIdentifier
    // At login macOS may still be too busy to open anything: asked again, since nobody would see that the app is missing.
    for i in 0..<5 {
        if i > 0 { sleep(2) }
        // Opened meanwhile by somebody else: another `open` would only bring up its window.
        if NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "").contains(where: { $0.processIdentifier != me }) { exit(0) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-g", Bundle.main.bundlePath, "--args", "--background"]
        if (try? p.run()) != nil { p.waitUntilExit(); if p.terminationStatus == 0 { exit(0) } }
    }
    exit(1)
}

// A second copy (the binary run by its path, the app in another folder) would clear the screen by an old shortcut of its own: it has the running
// one show its window and exits. Whether a window came up is looked at, not guessed from its files: the CLI edition has
// none, a copy whose bundle was moved can't be opened, a hung one shows nothing. Such a copy is quit and this one goes on.
func handOverToRunningCopy() {
    // An app opened as one is launchd's child; a command run in a terminal is the shell's.
    func launched(_ pid: pid_t) -> Bool {
        var i = proc_bsdinfo()
        return proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &i, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 && i.pbi_ppid == 1
    }
    let me = ProcessInfo.processInfo.processIdentifier
    let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        .filter { $0.processIdentifier != me && !$0.isTerminated && kill($0.processIdentifier, 0) == 0 && launched($0.processIdentifier) }
    guard !others.isEmpty else { return }
    if CommandLine.arguments.contains("--background") { exit(0) }   // nobody opened it: the one that runs is enough
    let mine = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    func shows(_ pid: pid_t) -> Bool {   // an ordinary window on screen; owner and layer need no permission
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.contains { ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0 }
    }
    for running in others {
        // An older one is not shown to somebody who has just opened the newer.
        let its = running.bundleURL.flatMap { Bundle(url: $0) }?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? mine
        if let path = running.bundleURL?.path, mine.compare(its, options: .numeric) != .orderedDescending {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            p.arguments = [path]
            p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil {
                p.waitUntilExit()
                for _ in 0..<30 where p.terminationStatus == 0 { if shows(running.processIdentifier) { exit(0) }; usleep(100_000) }
            }
        }
        running.terminate()
        for _ in 0..<50 where kill(running.processIdentifier, 0) == 0 { usleep(100_000) }
        if kill(running.processIdentifier, 0) == 0 { running.forceTerminate() }
        for _ in 0..<20 where kill(running.processIdentifier, 0) == 0 { usleep(100_000) }
    }
}

// The interface is in English only (2026-11-15; ru and uk from 2026-11-08 to then): L() returns its English key.
// Wording of macOS's own terms (Open at Login, Quit, Privacy & Security) is copied from its .loctable files.
func L(_ s: String) -> String { NSLocalizedString(s, comment: "") }

// Carbon's handler is a C function and can capture nothing.
private var onHotKey: (() -> Void)?
private var onHotKeyUp: (() -> Void)?

func report(_ title: String, _ details: String) {
    NSApp.activate(ignoringOtherApps: true)
    let a = NSAlert()
    a.messageText = title
    let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 120))
    field.string = details; field.isEditable = false; field.isSelectable = true
    field.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
    let scroll = NSScrollView(frame: field.frame); scroll.documentView = field; scroll.hasVerticalScroller = true
    a.accessoryView = scroll
    a.addButton(withTitle: "OK")
    a.addButton(withTitle: L("Copy"))
    if a.runModal() == .alertSecondButtonReturn {
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString("\(title)\n\(details)", forType: .string)
    }
}

// The app's own icon, as Finder shows it now: on macOS 26+ the icon follows the theme (Assets.car), so it is fetched
// again whenever the window's appearance changes; NSApp.applicationIconImage keeps the one from launch.
final class AppIconView: NSImageView {
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refresh() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); refresh() }
    // NSWorkspace hands the icon over at 32 x 32 pt and NSImageView only scales down, so it would show at half the
    // view's size: the image is given the view's size (the icon is multi-resolution, so it stays sharp).
    private func refresh() {
        let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        icon.size = bounds.size
        image = icon
    }
}

@MainActor final class AppWindow: NSObject, NSWindowDelegate {
    let name: String
    let github: String
    var shortcut: Shortcut
    var hotKey: EventHotKeyRef?
    var cancelKey: Shortcut? // a second recorded key, for an app that has something to cancel
    var recordingCancel = false
    var tapOwnsKeys = false  // an app with its own event tap hears macOS's keys too, so they are allowed
    let extra: NSView?       // an app's own row, between Open at Login and the links (or under the shortcut)
    let extraNearShortcut: Bool   // the row sits right under the shortcut, above Open at Login
    let hint: (() -> String)?     // what the status line says when nothing else is to be said
    var recording = false
    let panel: NSPanel
    let keyButton = NSButton(title: "", target: nil, action: nil)
    let cancelButton = NSButton(title: "", target: nil, action: nil)
    let loginSwitch = NSSwitch()
    private let loginQueue = DispatchQueue(label: "login", qos: .userInitiated)
    private var loginClicks = 0   // a status read begun before a click is stale
    let status = NSTextField(labelWithString: "")
    let hintLink = NSButton(title: "", target: nil, action: nil)
    var onHint: (() -> Void)?
    // The monitor's token is kept: thrown away, AppKit's observer is unreachable and `leaks` reports it (stress matrix
    // 2026-11-27). The window lives as long as the app, so it is never removed.
    private var keyMonitor: Any?

    init(name: String, github: String, defaultShortcut: Shortcut, defaultCancel: Shortcut? = nil, extra: NSView? = nil, extraNearShortcut: Bool = false, hint: (() -> String)? = nil, release: (() -> Void)? = nil, action: @escaping () -> Void) {
        self.extra = extra
        self.extraNearShortcut = extraNearShortcut
        self.hint = hint
        self.name = name
        self.github = github
        let d = UserDefaults.standard
        shortcut = loadShortcut(from: d, default: defaultShortcut)
        cancelKey = defaultCancel.map { loadShortcut(from: d, keyName: "cancelKey", modsName: "cancelMods", default: $0, allowEscapeOnly: true) }
        // Non-activating: it takes the keys even when macOS declines to bring a background app forward.
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 306 + (defaultCancel == nil ? 0 : 34) + (extra?.frame.height ?? 0)), styleMask: [.titled, .closable, .nonactivatingPanel], backing: .buffered, defer: false)
        super.init()

        onHotKey = action
        onHotKeyUp = release
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            onMain { if pressed { onHotKey?() } else { onHotKeyUp?() } }
            return noErr
        }, 2, &specs, nil, nil)

        build()
        _ = Updates.shared   // starts the daily check
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return e }
            return self.keyDown(e)
        }

        let registered = register(shortcut) == noErr
        // Open at Login stays off until a person turns it on: an app adds nothing to their login items by itself.
        // The switch is in this window, which the first launch shows.
        let first = !d.bool(forKey: "launched")
        if first { d.set(true, forKey: "launched") }
        if first || !registered || !CommandLine.arguments.contains("--background") { show() }
        if !registered { startRecording(); say(L("This shortcut can’t be used")) }
    }

    // MARK: window

    func build() {
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.title = name   // for VoiceOver; the window itself shows the name under the icon
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        let v = panel.contentView!
        let W: CGFloat = 340, M: CGFloat = 20
        let up = extra?.frame.height ?? 0   // everything above the links moves up by the extra row
        let loginUp = extraNearShortcut ? 0 : up   // except Open at Login when the row sits above it
        let top = up + (cancelKey == nil ? 0 : 34)   // and everything above the shortcuts by the second one
        if let extra { extra.frame.origin = NSPoint(x: 0, y: extraNearShortcut ? 84 : 50); v.addSubview(extra) }

        func text(_ s: String, _ font: NSFont, _ color: NSColor, _ frame: NSRect, _ align: NSTextAlignment) -> NSTextField {
            let l = NSTextField(labelWithString: s)
            l.font = font; l.textColor = color; l.alignment = align; l.frame = frame
            v.addSubview(l)
            return l
        }

        let icon = AppIconView(frame: NSRect(x: (W - 64) / 2, y: 216 + top, width: 64, height: 64))
        icon.setAccessibilityElement(false)
        v.addSubview(icon)
        _ = text(name, .boldSystemFont(ofSize: 15), .labelColor, NSRect(x: M, y: 190 + top, width: W - 2 * M, height: 20), .center)
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        _ = text(version, .systemFont(ofSize: 11), .secondaryLabelColor, NSRect(x: M, y: 174 + top, width: W - 2 * M, height: 14), .center)
        let updates = NSButton(title: L("Check for Updates…"), target: Updates.shared, action: #selector(Updates.check))
        updates.bezelStyle = .rounded
        updates.controlSize = .small
        updates.font = .systemFont(ofSize: 11)
        updates.sizeToFit()
        updates.frame.origin = NSPoint(x: (W - updates.frame.width) / 2, y: 142 + top)
        v.addSubview(updates)

        func keyRow(_ label: String, _ button: NSButton, _ y: CGFloat, _ action: Selector) {
            let l = text(label, .systemFont(ofSize: 13), .labelColor, NSRect(x: M, y: y + 5, width: 136, height: 18), .left)
            button.frame = NSRect(x: W - M - 160, y: y, width: 160, height: 28)
            button.bezelStyle = .rounded
            button.setButtonType(.pushOnPushOff)
            button.target = self; button.action = action
            button.setAccessibilityTitleUIElement(l)
            v.addSubview(button)
        }
        // With a second key the first one needs its own name: «Сочетание клавиш» beside «Отмена записи» said nothing.
        keyRow(cancelKey != nil ? L("Recording") : L("Shortcut"), keyButton, 106 + top, #selector(keyButtonClicked))
        if cancelKey != nil { keyRow(L("Cancel Recording"), cancelButton, 106 + up, #selector(cancelButtonClicked)) }

        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.alignment = .right
        status.frame = NSRect(x: M, y: 88 + up, width: W - 2 * M, height: 14)
        v.addSubview(status)
        hintLink.isBordered = false; hintLink.alignment = .right; hintLink.frame = status.frame; hintLink.isHidden = true
        hintLink.target = self; hintLink.action = #selector(hintClicked); hintLink.setAccessibilityRole(.link)
        v.addSubview(hintLink)

        _ = text(L("Open at Login"), .systemFont(ofSize: 13), .labelColor, NSRect(x: M, y: 59 + loginUp, width: 236, height: 18), .left)
        loginSwitch.controlSize = .small
        loginSwitch.sizeToFit()
        loginSwitch.frame.origin = NSPoint(x: W - M - loginSwitch.frame.width + 5, y: 58 + loginUp)   // the switch draws 5 pt inside its frame
        loginSwitch.target = self; loginSwitch.action = #selector(loginChanged)
        loginSwitch.setAccessibilityLabel(L("Open at Login"))
        v.addSubview(loginSwitch)

        var x = M
        for (label, url) in [(L("Herman Harazha"), "https://geragaraza.com"), (L("GitHub"), github)] {
            let b = NSButton(title: label, target: self, action: #selector(openLink(_:)))
            b.isBordered = false
            b.attributedTitle = NSAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.linkColor])
            b.toolTip = url
            b.setAccessibilityRole(.link)
            b.sizeToFit()
            b.frame.origin = NSPoint(x: x, y: 20)
            v.addSubview(b)
            x += b.frame.width + 12
        }
        // A background app with no menu has no other way to be stopped.
        let quit = NSButton(title: L("Quit"), target: NSApp, action: #selector(NSApplication.terminate(_:)))
        quit.bezelStyle = .rounded
        quit.controlSize = .small
        quit.font = .systemFont(ofSize: 11)
        quit.sizeToFit()
        quit.frame.origin = NSPoint(x: W - M - quit.frame.width, y: 16)
        v.addSubview(quit)
    }

    func show() {
        refresh()
        if !panel.isVisible { panel.center() }
        panel.orderFrontRegardless()
        panel.makeKey()
        panel.makeFirstResponder(nil)   // no control is marked until Tab is pressed
        NSApp.activate(ignoringOtherApps: true)
        Updates.shared.appOpened()
    }

    /// The line under the shortcut, spoken too: a refused key was told in small grey letters only.
    func say(_ s: String) {
        status.stringValue = s; hintLink.isHidden = true
        guard !s.isEmpty else { return }
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [.announcement: s, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    func refresh() {
        if recording { return }   // the menu below or a second opening of the app must not end it half way
        keyButton.title = hotKey == nil && !tapOwnsKeys ? L("None") : title(shortcut)
        keyButton.state = .off
        if let cancelKey { cancelButton.title = title(cancelKey); cancelButton.state = .off }
        showHint()
        refreshLogin()
    }

    /// What is missing, as a link: the click opens the place in System Settings where it is given.
    func showHint() {
        let h = hint?() ?? ""
        status.stringValue = ""
        hintLink.isHidden = h.isEmpty
        let right = NSMutableParagraphStyle(); right.alignment = .right
        hintLink.attributedTitle = NSAttributedString(string: h, attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.linkColor, .paragraphStyle: right])
    }
    @objc func hintClicked() {
        onHint?()   // macOS's own question puts the app into the list this opens, and the app starts looking for the answer
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(u) }
    }

    func windowDidBecomeKey(_ n: Notification) { refreshLogin() }

    /// `status` is a synchronous XPC call to smd: on the main thread it held the window up to 7.7 s in a test machine
    /// each time it showed or became key (stress matrix 2026-11-27; the same fault in HoldQ, STT and Retyper). Asked off
    /// the main thread, the switch set after.
    func refreshLogin() {
        let plist = "\(Bundle.main.bundleIdentifier ?? "").login.plist", clicks = loginClicks
        loginQueue.async { [weak self] in
            let on = SMAppService.agent(plistName: plist).status == .enabled
            onMain { if let self, self.loginClicks == clicks { self.loginSwitch.state = on ? .on : .off } }
        }
    }
    func windowDidResignKey(_ n: Notification) { cancelRecording() }
    /// Closing gives the front back to the app before: with only a hidden panel left this app stayed frontmost, and typing
    /// went nowhere until a click (measured on HoldQ's same window, 13 and 27, 2026-12-17). An open alert or Sparkle's
    /// window keeps it.
    func windowWillClose(_ n: Notification) {
        cancelRecording()
        leave()
    }

    /// Where every other app is hidden, as after a press, hiding this one too makes macOS bring one of them up: then Finder,
    /// the desktop, comes to the front instead.
    func leave() {
        if NSApp.windows.contains(where: { $0.isVisible && $0 !== panel && $0.styleMask.contains(.titled) }) { return }
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
        let finder = apps.first { $0.bundleIdentifier == "com.apple.finder" }
        if let finder, !apps.contains(where: { $0 != finder && !$0.isHidden }) { finder.activate(options: []) } else { NSApp.hide(nil) }
    }

    @objc func openLink(_ b: NSButton) {
        if let s = b.toolTip, let u = URL(string: s) { NSWorkspace.shared.open(u) }
    }

    /// Off the main thread like the status: register and unregister are calls to the same smd, and the shortcut waits on main.
    /// When macOS wants the person's approval, its own list in System Settings opens, where that is given.
    @objc func loginChanged() {
        loginClicks += 1
        let clicks = loginClicks, want = loginSwitch.state == .on, plist = "\(Bundle.main.bundleIdentifier ?? "").login.plist"
        loginQueue.async { [weak self] in
            let login = SMAppService.agent(plistName: plist)
            var failure: String?
            do {
                if !want { try login.unregister() } else if login.status != .requiresApproval { try login.register() }
            } catch { failure = "\(error.localizedDescription)\n\n\(error)" }   // the second for a report
            let status = login.status
            onMain { [failure] in
                guard let self, self.loginClicks == clicks else { return }
                self.loginSwitch.state = status == .enabled ? .on : .off
                if want && status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                else if let failure { report("\(self.name): \(L("Open at Login"))", failure) }
            }
        }
    }

    // MARK: hot key

    func register(_ s: Shortcut) -> OSStatus {
        unregister()
        // With the window in front a Carbon key fires even though the tap took the key, and one press would count twice.
        if tapOwnsKeys { return noErr }
        guard (0...0x7F).contains(s.key), s.mods >= 0, (s.mods & ~shortcutModifierMask) == 0,
              let vk = UInt32(exactly: s.key), let vm = UInt32(exactly: s.mods) else { return OSStatus(paramErr) }
        let id = EventHotKeyID(signature: OSType(0x4B45_5931), id: 1)
        return RegisterEventHotKey(vk, vm, id, GetApplicationEventTarget(), 0, &hotKey)
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
    }

    // MARK: recording

    @objc func keyButtonClicked() {
        let same = recording && !recordingCancel
        cancelRecording()
        if !same { startRecording() }
    }

    @objc func cancelButtonClicked() {
        let same = recording && recordingCancel
        cancelRecording()
        if !same { recording = true; recordingCancel = true; cancelButton.title = L("Press a shortcut"); cancelButton.state = .on; status.stringValue = "" }
    }

    // The current key is unregistered first: a registered hot key never reaches the app as a key
    // press, so pressing the same key again could not be recorded.
    func startRecording() {
        recording = true
        unregister()
        keyButton.title = L("Press a shortcut")
        keyButton.state = .on
        say("")
    }

    func cancelRecording() {
        guard recording else { return }
        recording = false
        if !recordingCancel { _ = register(shortcut) }
        recordingCancel = false
        refresh()
    }

    // Esc leaves the recording of the main key. For the cancel key Esc is a value people want, and the button leaves it.
    func recorded(key: Int, mods: Int) {
        if key == kVK_Escape && mods == 0 && !recordingCancel { cancelRecording() } else { record(key: key, mods: mods) }
    }

    func keyDown(_ e: NSEvent) -> NSEvent? {
        guard e.window === panel else { return e }
        let f = e.modifierFlags
        var mods = 0
        if f.contains(.command) { mods |= cmdKey }
        if f.contains(.option) { mods |= optionKey }
        if f.contains(.control) { mods |= controlKey }
        if f.contains(.shift) { mods |= shiftKey }
        let key = Int(e.keyCode)

        // By the letter the key has with ⌘ in the layout in use: on AZERTY ⌘W and ⌘Q are other keys than on QWERTY.
        let letter = mods == cmdKey ? e.characters(byApplyingModifiers: .command)?.lowercased() : nil
        if letter == "w" { panel.performClose(nil); return nil }   // pressed to get away, so a recording ends too
        if letter == "q" && !recording { NSApp.terminate(nil); return nil }   // recorded, it is refused with a word
        guard recording else {
            if key == kVK_Escape && mods == 0 { panel.performClose(nil); return nil }
            return e
        }
        recorded(key: key, mods: mods)
        return nil
    }

    func record(key: Int, mods: Int) {
        let new = Shortcut(key: key, mods: mods)
        // A plain letter or Shift + letter would stop typing that letter everywhere. F-keys type nothing.
        if mods & (cmdKey | optionKey | controlKey) == 0 && functionKeys[key] == nil && !(recordingCancel && key == kVK_Escape) {
            say(L("Needs ⌘, ⌥ or ⌃"))
            return
        }
        if recordingCancel {
            if new == shortcut { status.stringValue = L("Already in use"); return }
            cancelKey = new
            UserDefaults.standard.set(key, forKey: "cancelKey")   // nosemgrep (a shortcut key code in the app's own defaults, not a secret)
            UserDefaults.standard.set(mods, forKey: "cancelMods")
            recording = false; recordingCancel = false
            refresh()
            return
        }
        if new == cancelKey { status.stringValue = L("Already in use"); return }
        if usedByApps(new) { say(L("Apps use this shortcut")); return }
        if !tapOwnsKeys && takenByMacOS(new) { say(L("Conflicts with macOS")); return }
        if register(new) != noErr && !tapOwnsKeys { say(L("This shortcut can’t be used")); return }
        shortcut = new
        UserDefaults.standard.set(key, forKey: "key")   // nosemgrep (a shortcut key code in the app's own defaults, not a secret)
        UserDefaults.standard.set(mods, forKey: "mods")
        recording = false
        refresh()
    }
}

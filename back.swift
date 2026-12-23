// The way back: the shortcut pressed on a desktop that is already bare brings back what the last press took away. Before,
// such a press did nothing. A press with anything to hide always hides, so the shortcut never shows a window that a
// person wanted gone, and never has to be thought about: something there, it goes; nothing there, it returns.
//
// Only the decision is here, over plain numbers (a process, a full-screen window, seconds); main.swift acts on it.
//
// - What comes back is what the last press hid and no more: apps that were hidden before it stay hidden.
// - Several quick presses are one press: people hammer a key that must clear the screen now, and the second press must
//   not undo the first. So a press sooner than `quick` after the last one only hides. Counted from press to press: the
//   steps after the hiding (Finder's windows, a second look) take 2-3 s that a person does not see, and a press on the
//   desktop he sees bare did nothing (test machine 2026-12-23). bringBack ends those steps.
// - «Bare» means no window of a regular app on this Space, with no exception. Only what can't be seen from here is allowed
//   for, when it was so after the last press too: a full-screen window left without Accessibility, a windowless app that
//   doesn't take the hiding.

struct Cleared {
    static let quick = 1.0

    private(set) var apps: [Int32] = []            // hidden by the last press, front to back
    private(set) var fullScreen: Set<UInt32> = []  // full-screen windows it met
    private var order: [Int32] = []                // windows as they lay before it, front to back
    private var leftUnhidden: Set<Int32> = []      // apps not hidden when it was over
    private var last = -Double.infinity
    private var over = true                        // the last press has done all its steps

    // A press begins; true when it belongs to the one before.
    mutating func pressed(at now: Double) -> Bool {
        let same = now - last < Self.quick
        last = now
        return same
    }

    // Whether this press returns the windows. Asked with what is there now; `onScreen` has every regular app with a
    // window on this Space, Finder too.
    func returns(same: Bool, onScreen: Set<Int32>, unhidden: Set<Int32>, fullScreen now: Set<UInt32>) -> Bool {
        !same && !apps.isEmpty && onScreen.isEmpty && unhidden.isSubset(of: leftUnhidden)
            && now.isSubset(of: fullScreen)
    }

    // A press hid `hid`; `seen` are the apps whose windows lay on this Space, front to back, Finder too. True when what was
    // remembered before is forgotten.
    @discardableResult
    mutating func hid(_ hid: [Int32], seen: [Int32], fullScreen fs: Set<UInt32>, same: Bool) -> Bool {
        // A repeated press meets only what came up again, and a press on a bare desktop with some windowless app started
        // since hides nothing a person can see: both add to what the press before them hid. So does a press that meets
        // only what the last one is still at (Finder's windows go a second or two after the rest).
        let adds = same || seen.isEmpty && fs.isEmpty || !over && hid.isEmpty && seen.allSatisfy(order.contains)
        over = false
        if !adds { apps = []; order = []; fullScreen = [] }
        fullScreen.formUnion(fs)
        order += seen.filter { !order.contains($0) }
        add(hid)
        return !adds
    }

    // The press is over: `finder` when Finder's windows were minimized and can be put back.
    mutating func finished(unhidden: Set<Int32>, finder: Int32?) {
        over = true
        leftUnhidden = unhidden
        if let finder { add([finder]) }
    }

    private mutating func add(_ new: [Int32]) {
        let all = apps + new.filter { !apps.contains($0) }
        apps = order.filter(all.contains) + all.filter { !order.contains($0) }
    }

    // Everything of it is about to be brought back, and is forgotten. `front` had the front window on this Space; none when
    // the windows were all on others, where bringing an app forward would take the person along.
    mutating func take() -> (apps: [Int32], front: Int32?) {
        defer { apps = []; order = []; fullScreen = [] }
        return (apps, order.first(where: apps.contains))
    }
}

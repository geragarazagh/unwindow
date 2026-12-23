// The decision of back.swift, with no Mac needed: swiftc -parse-as-library -o test/backtest back.swift test/backtest.swift
@main struct BackTest {
    static func main() {
        var bad = 0
        func check(_ name: String, _ ok: Bool) { if !ok { bad += 1 }; print(ok ? "ok  " : "FAIL", name) }
        let finder: Int32 = 1
        // One whole press: true when it returned.
        func press(_ c: inout Cleared, _ t: Double, seen: [Int32] = [], unhidden: [Int32] = [], fs: Set<UInt32> = [], left: Set<Int32> = [], finder f: Int32? = nil) -> Bool {
            let same = c.pressed(at: t)
            if c.returns(same: same, onScreen: Set(seen), unhidden: Set(unhidden), fullScreen: fs) { return true }
            c.hid(unhidden, seen: seen, fullScreen: fs, same: same)
            c.finished(unhidden: left, finder: f)
            return false
        }
        var c = Cleared()
        check("bare desktop, nothing remembered: hides", !press(&c, 0))
        check("windows: hides", !press(&c, 10, seen: [5, finder, 7], unhidden: [7, 9, 5], finder: finder))
        check("order is front to back, windowless last", c.apps == [5, finder, 7, 9])
        check("a second quick press does not return", !press(&c, 10.8))
        check("nor a third, hammered", !press(&c, 11.6))
        check("it keeps what the first hid", c.apps == [5, finder, 7, 9])
        check("later on the bare desktop: returns", press(&c, 20))
        let t = c.take()
        check("all of it, 5 in front", t.apps == [5, finder, 7, 9] && t.front == 5)
        check("and then nothing is left to return", !press(&c, 30))

        c = Cleared(); _ = press(&c, 0, seen: [5, 7], unhidden: [5, 7])
        check("one app opened since: hides", !press(&c, 10, seen: [7], unhidden: [7]))
        check("only that one is remembered", c.apps == [7])
        check("returns it", press(&c, 20))

        c = Cleared(); _ = press(&c, 0, seen: [5, 7], unhidden: [5, 7])
        check("a windowless app started since: hides", !press(&c, 10, unhidden: [8]))
        check("and adds to the rest", c.apps == [5, 7, 8])
        check("next press returns", press(&c, 20))

        c = Cleared(); _ = press(&c, 0, seen: [5], unhidden: [5], fs: [100])
        check("full-screen window that stayed: returns", c.returns(same: false, onScreen: [], unhidden: [], fullScreen: [100]))
        check("a new full-screen window: hides", !c.returns(same: false, onScreen: [], unhidden: [], fullScreen: [100, 101]))

        c = Cleared(); _ = press(&c, 0, seen: [5], unhidden: [5, 6], left: [6])
        check("windowless app that did not take the hiding: returns", c.returns(same: false, onScreen: [], unhidden: [6], fullScreen: []))
        check("its window on screen: hides", !c.returns(same: false, onScreen: [6], unhidden: [6], fullScreen: []))

        c = Cleared(); _ = press(&c, 0, seen: [finder], finder: finder)
        check("Finder alone: returns", press(&c, 10) && c.take().front == finder)

        c = Cleared(); _ = press(&c, 0, unhidden: [5, 7])
        check("windows only on other Spaces: no app in front", c.take() == ([5, 7], nil))

        c = Cleared(); _ = c.pressed(at: 0); c.hid([5], seen: [5], fullScreen: [], same: false)
        check("the last one still at Finder's windows, all gone from sight: returns", !c.pressed(at: 3) && c.returns(same: false, onScreen: [], unhidden: [], fullScreen: []))
        c = Cleared(); _ = c.pressed(at: 0); c.hid([5], seen: [5, finder], fullScreen: [], same: false)
        c.hid([], seen: [finder], fullScreen: [], same: false); c.finished(unhidden: [], finder: finder)
        check("pressed again while Finder's windows were still going: nothing is forgotten", c.apps == [5, finder])
        check("Finder's still there: hides", !c.returns(same: false, onScreen: [finder], unhidden: [], fullScreen: []))
        print(bad == 0 ? "ALL OK" : "\(bad) FAILED")
    }
}

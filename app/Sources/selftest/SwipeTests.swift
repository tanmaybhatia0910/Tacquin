// Window swipes (2026-12-27): the recogniser alone. SAFETY: pure values; no pad, no window read or moved.
import Darwin
import InputCore
import ShellCore
import TapCore

enum SwipeTests {
    /// Two fingers 20 mm apart, `b` going its own way when given, over `seconds`; then one lifts, then the other.
    static func swipe(_ s: inout WindowSwipe, _ dx: Float, _ dy: Float, b: (Float, Float)? = nil, seconds: Double = 0.2, third: Bool = false, armed: Bool = true) -> SnapPlace? {
        let n = max(Int(seconds * 100), 1), o = b ?? (dx, dy)
        var got: SnapPlace? = nil
        for k in 0...n {
            let u = Float(k) / Float(n)
            var p: [(Int32, Float, Float)] = [(1, 50 + dx * u, 40 + dy * u), (2, 70 + o.0 * u, 40 + o.1 * u)]
            if k == 0 { p.removeLast() }                                  // they land one after the other
            if third, k == n / 2 { p.append((3, 90, 20)) }
            if let g = s.feed(EdgeTests.frame(Double(k) / 100, p), armed: armed) { got = g }
        }
        if let g = s.feed(EdgeTests.frame(seconds + 0.01, [(2, 70 + o.0, 40 + o.1)]), armed: armed) { got = g }
        if let g = s.feed(EdgeTests.frame(seconds + 0.02, []), armed: armed) { got = g }
        return got
    }

    static func run(_ t: Checker) {
        t.section("window swipes: a two-finger flick names a place when it lifts; everything else names none")
        var s = WindowSwipe()
        let q: Float = 18
        let eight: [(Float, Float, SnapPlace)] = [(0, 25, .maximize), (q, q, .topRight), (25, 0, .right), (q, -q, .bottomRight), (0, -25, .restore),
                                                  (-q, -q, .bottomLeft), (-25, 0, .left), (-q, q, .topLeft)]
        let got = eight.map { swipe(&s, $0.0, $0.1) }
        t.check(got == eight.map { $0.2 }, "left, right and the corners go there, up fills the screen, down puts it back", "\(got)")
        t.check(swipe(&s, 8, 0) == nil && swipe(&s, 25, 0, seconds: 1.3) == nil, "a short nudge or a slow scroll: nothing")
        t.check(swipe(&s, 30, 0, b: (-30, 0)) == nil && swipe(&s, 30, 0, b: (4, 0)) == nil, "a pinch, or one finger parked: nothing")
        t.check(swipe(&s, 25, 0, third: true) == nil && swipe(&s, 25, 0, armed: false) == nil, "a third finger at any moment, or not armed: nothing")
        var one: SnapPlace? = nil
        for k in 0...20 { one = s.feed(EdgeTests.frame(Double(k) / 100, [(1, 50 + Float(k), 40)]), armed: true) ?? one }
        one = s.feed(EdgeTests.frame(0.21, []), armed: true) ?? one
        t.check(one == nil, "one finger pointing: nothing")
        _ = s.feed(EdgeTests.frame(0, [(1, 50, 40), (2, 70, 40)]), armed: true)
        _ = s.feed(EdgeTests.frame(0.1, [(1, .nan, 40), (2, 1e30, 40)]), armed: true)
        t.check(s.feed(EdgeTests.frame(0.2, []), armed: true) == nil && swipe(&s, 25, 0) == .right, "a broken position: nothing, and the next swipe works")
        let w = Rect(x: 100, y: 50, width: 800, height: 600)
        t.check(WindowSwipe.onTitleBar(Point(x: 300, y: 60), w) && !WindowSwipe.onTitleBar(Point(x: 300, y: 200), w)
                && !WindowSwipe.onTitleBar(Point(x: 90, y: 60), w) && !WindowSwipe.onTitleBar(Point(x: 300, y: 40), w), "only the strip at a window's top is its title bar")
        t.check(swipe(&s, 12, 0) == .right && swipe(&s, 25, 0, seconds: 0.9) == .right, "an unhurried or a short swipe counts (the owner's did not, 2026-12-28)")
        func takes(_ to: SnapPlace, _ y: Double, _ u: WindowSwipe.Under) -> Bool { WindowSwipe.takes(to, at: Point(x: 300, y: 50 + y), w, over: u) }
        t.check(takes(.left, 45, .nothing) && takes(.left, 20, .scroller) && takes(.left, 20, .unread) && !takes(.left, 45, .scroller) && !takes(.left, 45, .unread)
                && !takes(.left, 60, .nothing), "the plain bar's strip is always the window's; below it, only where nothing scrolls")
        t.check(!takes(.left, 20, .tabs) && !takes(.right, 20, .tabs) && takes(.maximize, 20, .tabs) && takes(.restore, 45, .tabs) && takes(.topLeft, 20, .tabs),
                "over tabs a sideways swipe stays theirs; up, down and corners are the window's")
    }
}

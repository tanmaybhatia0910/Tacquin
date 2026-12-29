// Pointer hold (owner report 2026-11-21: with the ring open the hidden cursor still moved with the finger, hovered things and
// revealed the Dock). InputCore.PointerHold decides, on the Input thread, whether a pointer move is dropped and the cursor
// warped back to the frozen point. The tap wiring that calls it (EventTapThread's move tap) cannot run here. No reducer
// steps (registered after MenuWiringTests). SAFETY: pure; nothing here touches the OS.
import InputCore

enum PointerHoldTests {
    static func run(_ t: Checker) {
        keyedToTheGate(t)
        frozenPoint(t)
    }

    static let p = (x: 812.5, y: 433.25)

    static func keyedToTheGate(_ t: Checker) {
        t.section("pointer hold: a move is dropped and the cursor put back only while the gate is open and the pointer frozen")
        let frozen = PointerHold.pack(x: p.x, y: p.y)
        var held: [String] = []
        for open in [false, true] {
            for bits in [UInt64(0), frozen] {
                for tripped in [false, true] where PointerHold.holds(gateOpen: open, frozenAt: bits, tripped: tripped) {
                    held.append("open=\(open) frozen=\(bits != 0) tripped=\(tripped)")
                }
            }
        }
        t.check(held == ["open=true frozen=true tripped=false"],
                "of the 8 cases only gate open, frozen at a point and no safety restore holds", "\(held)")
        t.check(!PointerHold.holds(gateOpen: false, frozenAt: frozen, tripped: false),
                "gate closed: a move passes even while the frozen point is still set (Main closes the gate before it releases)")
        t.check(!PointerHold.holds(gateOpen: true, frozenAt: 0, tripped: false),
                "gate open before the freeze, or after a release by the Input thread: a move passes")
        t.check(!PointerHold.holds(gateOpen: true, frozenAt: frozen, tripped: true), "after a safety restore: a move passes")
        // One open as RunMode and the Input thread order it: gate opens, Main freezes, Main (or the watchdog) closes the
        // gate, then the pointer is released.
        let steps: [(Bool, UInt64)] = [(false, 0), (true, 0), (true, frozen), (false, frozen), (false, 0)]
        let life = steps.map { PointerHold.holds(gateOpen: $0.0, frozenAt: $0.1, tripped: false) }
        t.check(life == [false, false, true, false, false], "one open: held only from the freeze until the gate closes", "\(life)")
    }

    static func frozenPoint(_ t: Checker) {
        t.section("pointer hold: the frozen point in one atomic word")
        let points = [p, (x: -1440.0, y: 900.75), (x: 5119.5, y: 2879.25), (x: 0.5, y: 0.0), (x: 15999.75, y: -15999.5)]
        let worst = points.map { q -> Double in
            let r = PointerHold.unpack(PointerHold.pack(x: q.x, y: q.y))
            return max(abs(r.x - q.x), abs(r.y - q.y))
        }.max() ?? .infinity
        t.check(worst <= 0.002, "a point round-trips within 0.002 px, negative (left or above the main display) included",
                "worst \(worst)")
        t.check(points.allSatisfy { PointerHold.pack(x: $0.x, y: $0.y) != 0 }, "no real point packs to 0 (none)")
        t.check(PointerHold.pack(x: 0, y: 0) == 0 && !PointerHold.holds(gateOpen: true, frozenAt: PointerHold.pack(x: 0, y: 0), tripped: false),
                "a point at exactly (0, 0) reads as none: never held (fail open)")
        let a = PointerHold.unpack(PointerHold.pack(x: p.x, y: p.y)), b = PointerHold.unpack(PointerHold.pack(x: p.x, y: p.y))
        t.check(a.x == b.x && a.y == b.y && a.x == p.x && a.y == p.y,
                "the same point always unpacks to the same doubles, so Main's drift from it reads 0 px when the cursor is there")
    }
}

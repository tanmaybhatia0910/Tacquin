// Wheel slice 3a (docs/11 §15, owner bug 2026-11-22: two fingers on the pad closed the ring at once), owner ruling A
// (2026-11-26): on a wheel ring a trackpad scroll is dropped and the ring stays; a mouse wheel and any scroll on another ring
// pass and close (11 §2). InputCore.ScrollOwnership decides on the Input thread; ShellState.wheelRing is what Main publishes
// for it. The tap wiring that calls them (EventTapThread's move tap) cannot run here. Registered after MenuWiringTests (it
// opens HUDs). SAFETY: pure; nothing here touches the OS.
import InputCore
import ShellCore

enum ScrollTests {
    static func run(_ t: Checker) {
        rule(t)
        stream(t)
        ringFlag(t)
        reducer(t)
        rulingA(t)
    }

    // CGScrollPhase / CGMomentumScrollPhase raw values.
    static let mayBegin: Int64 = 128, began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4, cancelled: Int64 = 8
    static let phases: [Int64] = [0, began, changed, ended, cancelled, mayBegin]
    static let momenta: [Int64] = [0, 1, 2, 3]

    /// Feeds (phase, momentum, wheelRing) in one open (generation 1, gate open); returns which were dropped.
    static func feed(_ o: inout ScrollOwnership, _ events: [(Int64, Int64, Bool)], gen: UInt64 = 1) -> [Bool] {
        events.map { o.drops(phase: $0.0, momentum: $0.1, wheelRing: $0.2, gateOpen: true, tripped: false, generation: gen) }
    }

    static func rule(_ t: Checker) {
        t.section("scroll rule (ruling A): dropped only on a wheel ring with the gate open; otherwise unchanged (closes)")
        var never = 0, starts = 0, firstDropped: [Int64] = []
        for p in phases {
            for m in momenta {
                var o = ScrollOwnership()
                if o.drops(phase: p, momentum: m, wheelRing: false, gateOpen: true, tripped: false, generation: 1) { never += 1 }
                var q = ScrollOwnership()
                if q.drops(phase: p, momentum: m, wheelRing: true, gateOpen: true, tripped: false, generation: 1) {
                    starts += 1
                    if !firstDropped.contains(p) { firstDropped.append(p) }
                }
            }
        }
        t.check(never == 0, "not a wheel ring and nothing owned: every phase and momentum passes and closes, as before (11 §2)", "\(never) dropped")
        // Ruling A changed this check (it was: every phase and momentum dropped while a pair is down).
        t.check(starts == 2 * momenta.count && firstDropped == [began, mayBegin],
                "a wheel ring, first scroll of the open: a trackpad gesture's start (may-begin, began) is dropped; a mouse wheel "
                + "(neither phase) and the rest of a gesture begun before the open pass and close",
                "\(starts) of \(phases.count * momenta.count), \(firstDropped)")
        var shut = 0
        for (open, tripped) in [(false, false), (true, true), (false, true)] {
            for p in phases {
                for m in momenta {
                    var o = ScrollOwnership()
                    if o.drops(phase: p, momentum: m, wheelRing: true, gateOpen: open, tripped: tripped, generation: 1) { shut += 1 }
                }
            }
        }
        t.check(shut == 0, "gate closed or after a safety restore: never dropped, even with the ring flag still set (fail open)",
                "\(shut) dropped")
    }

    static func stream(_ t: Checker) {
        t.section("scroll rule: a dropped gesture owns its later phases and momentum, never the next gesture or the next open")
        do {
            var o = ScrollOwnership()
            // A swipe: may-begin, began, changed on a wheel ring; the ring stops being one (a descend into a spatial ring)
            // before macOS's ended and momentum arrive; then a fresh two-finger scroll there.
            let swipe = feed(&o, [(mayBegin, 0, true), (began, 0, true), (changed, 0, true), (changed, 0, false), (ended, 0, false),
                                  (0, 1, false), (0, 2, false), (0, 2, false), (0, 3, false)])
            let owned = o.owner
            let next = feed(&o, [(began, 0, false)])
            t.check(swipe.allSatisfy { $0 } && owned == 1 && next == [false] && o.owner == 0,
                    "a swipe's late changed, ended and momentum are dropped after the flag clears; the next gesture's began closes",
                    "\(swipe) owner \(owned) next \(next)")
        }
        do {
            var o = ScrollOwnership()
            let late = feed(&o, [(mayBegin, 0, true), (began, 0, false), (changed, 0, false)])
            t.check(late == [true, true, true], "a began right after a dropped may-begin is the same gesture: dropped with the flag cleared",
                    "\(late)")
        }
        do {
            var o = ScrollOwnership()
            let tap = feed(&o, [(mayBegin, 0, false), (cancelled, 0, false)])
            t.check(tap == [false, false] && o.owner == 0,
                    "not a wheel ring: a two-finger tap's may-begin and cancel close, as before", "\(tap)")
        }
        do {
            var o = ScrollOwnership()
            let mouse = feed(&o, [(began, 0, true), (0, 0, false)])
            let fresh = feed(&o, [(mayBegin, 0, false)])
            var p = ScrollOwnership()
            let again = feed(&p, [(began, 0, true), (cancelled, 0, false), (mayBegin, 0, false)])
            t.check(mouse == [true, false] && fresh == [false] && again == [true, true, false],
                    "a scroll with neither phase (a mouse wheel) or a new may-begin after a dropped gesture closes",
                    "\(mouse) \(fresh) \(again)")
        }
        do {
            var o = ScrollOwnership()
            _ = feed(&o, [(began, 0, true), (ended, 0, false)])
            let tail = feed(&o, [(0, 2, false), (0, 3, false)], gen: 2)
            t.check(tail == [false, false] && o.owner == 0,
                    "ownership never outlives its open: the momentum tail reaching the next open (generation 2) closes", "\(tail)")
        }
        do {
            var o = ScrollOwnership()
            _ = feed(&o, [(began, 0, true)])
            let shut = o.drops(phase: changed, momentum: 0, wheelRing: false, gateOpen: false, tripped: false, generation: 1)
            let after = feed(&o, [(changed, 0, false)])
            var p = ScrollOwnership()
            _ = feed(&p, [(began, 0, true)])
            let trip = p.drops(phase: changed, momentum: 0, wheelRing: false, gateOpen: true, tripped: true, generation: 1)
            let after2 = feed(&p, [(changed, 0, false)])
            t.check(!shut && after == [false] && !trip && after2 == [false],
                    "a closed gate or a safety restore passes the owned gesture and forgets it (it is not dropped again)",
                    "\(shut) \(after) \(trip) \(after2)")
        }
    }

    static func ringFlag(_ t: Checker) {
        // Ruling A replaced the pair flag (ShellState.wheelPair, deleted) with the ring flag: these checks keep the old ones'
        // wheelRing halves; the pair halves (two or three eligible contacts, a contact down before the open) went with it.
        t.section("wheel ring flag (ShellState.wheelRing, ruling A): the ring shown takes the wheel, whatever is on the pad")
        let open = Session.open()   // built-in 8-node ring, opened at 10
        let s = open.s
        t.check(s.wheelRing, "the open built-in ring is a wheel ring from the open on (published before the tap is enabled)")
        var off = s
        off.wheelMode = false
        t.check(!off.wheelRing, "wheel mode off: no wheel ring, scrolls close as before")
        let closed = ShellState(config: F.config)
        t.check(!closed.wheelRing, "no HUD: no wheel ring")
        let snap = (try? CompiledMenu.compile(MenuTree(menu: MenuRing(SnapPlace.compass.enumerated().map {
            MenuNode.leaf("s\($0.offset)", .snapWindow(to: $0.element.rawValue))
        }))).get()) ?? .builtin
        let spatial = MenuNTests.opened(snap).s
        t.check(snap != .builtin && spatial.hud != nil && spatial.wheelRing,
                "a snap ring too, since 2026-12-27: the dial no longer turns the ring, so every ring has it")
    }

    static func reducer(_ t: Checker) {
        t.section("reducer: every scroll it receives closes (the Input thread closed the gate first), wheel ring or not")
        var x = Session.open()
        x.send(.pad(PadSnapshot(touching: 2, active: [F.contact(0, 15, id: 1, downAt: 10.1), F.contact(180, 15, id: 2, downAt: 10.1)])), at: 10.2)
        let paired = x.s.wheelRing
        let fx = x.send(.scroll, at: 10.25)
        t.check(paired && x.hud == nil && fx.contains(.closeGate) && fx.contains(.hideHUD(.scroll, afterimageSector: nil)),
                "a .scroll during a pair still closes: a HUD left drawn over a closed gate would pass clicks under a visible ring")
    }

    static func rulingA(_ t: Checker) {
        t.section("ruling A (2026-11-26): a wheel ring blocks trackpad scrolls from the open on; a mouse wheel still closes")
        do {
            // The 21:45 run log: opens 1 and 2 closed on a may-begin after the pair lifted, 4 and 5 on the pair's first
            // scroll (may-begin, then a began) before Main had published the pair. With the ring flag every one is dropped.
            var o = ScrollOwnership()
            let swipe = feed(&o, [(mayBegin, 0, true), (began, 0, true), (changed, 0, true), (ended, 0, true), (0, 1, true),
                                  (0, 2, true), (0, 3, true), (mayBegin, 0, true), (cancelled, 0, true), (began, 0, true)])
            t.check(swipe.allSatisfy { $0 }, "a whole swipe, its momentum, a later may-begin and cancel, and a began with no may-begin: all dropped",
                    "\(swipe)")
        }
        do {
            // The lift that switches the ring comes first; macOS's ended and up to seconds of momentum come while the new ring is up.
            let set = WheelTests.menus(["default": WheelTests.ownerNodes, "web": WheelTests.webNodes])
            var x = WheelTests.opened(set), o = ScrollOwnership()
            let gen = x.hud?.generation ?? 0
            let during = feed(&o, [mayBegin, began, changed, changed].map { ($0, 0, x.s.wheelRing) }, gen: gen)
            let r = WheelTests.swipe(&x, 180), up = x.s.wheelRing
            let after = feed(&o, [(ended, 0, up), (0, 1, up)] + Array(repeating: (0, 2, up), count: 250) + [(0, 3, up)], gen: x.hud?.generation ?? 0)
            x.send(.pad(.empty), at: r.end + 2)
            t.check((during + after).allSatisfy { $0 } && gen == x.hud?.generation && !r.fx.contains(.closeGate) && x.hud?.menuKey == "web" && x.hud?.wheel == nil,
                    "a swipe that switched the ring: its end and all its momentum are dropped, in the same open; the new ring neither closes nor switches",
                    "\(after.filter { !$0 }.count) passed, \(r.fx)")
        }
        do {
            // Open 4 closed on a may-begin; open 5's first scroll was a began. The may-begin of the last open must not make it
            // a continuation (`last` belonged to the old open).
            var o = ScrollOwnership()
            let four = feed(&o, [(mayBegin, 0, false)], gen: 4)
            let five = feed(&o, [(began, 0, true), (changed, 0, true)], gen: 5)
            t.check(four == [false] && five == [true, true], "a new open forgets the last one's may-begin: its first began starts a gesture and is dropped",
                    "\(four) \(five)")
        }
        do {
            var o = ScrollOwnership()
            let mouse = feed(&o, [(0, 0, true)])
            let pad = feed(&o, [(mayBegin, 0, true), (began, 0, true)])
            let mouseMid = feed(&o, [(0, 0, true)])
            t.check(mouse == [false] && pad == [true, true] && mouseMid == [false],
                    "a mouse wheel (neither phase) on a wheel ring passes and closes, before or during a trackpad gesture", "\(mouse) \(pad) \(mouseMid)")
        }
        do {
            var o = ScrollOwnership()
            let tail = feed(&o, [(changed, 0, true), (ended, 0, true), (0, 2, true)], gen: 7)
            t.check(tail == [false, false, false] && o.owner == 0,
                    "a gesture not seen starting in this open (begun before it: the app has its beginning) passes and closes, as before",
                    "\(tail)")
        }
    }
}

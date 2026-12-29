// D13 selftests: the hide count behind Platform.CursorVisibility (InputCore.CursorLedger), the policy (only
// --keep-cursor turns hiding off), and the backstop that undoes a cursor hidden with the gate closed.
// SAFETY: pure. Nothing here hides, shows or moves the cursor: the Platform check below only reads an unconfigured
// state and calls no OS function.
import InputCore
import Platform

enum CursorTests {
    static func run(_ t: Checker) {
        t.section("cursor hidden while the ring is open: counted and idempotent (D13)")
        policy(t)
        ledger(t)
        property(t)
        backstop(t)
    }

    static func policy(_ t: Checker) {
        t.check(CursorPolicy.wantsHide(keepCursor: false) && !CursorPolicy.wantsHide(keepCursor: true),
                "only --keep-cursor turns hiding off (--dry and the debug flags still hide: they are not inputs)")
        var unconfigured = CursorLedger()
        t.check(unconfigured.mode == .unavailable && !unconfigured.beginHide() && unconfigured.beginShow() == 0,
                "an unconfigured ledger never hides (observe, check, restore and selftest never configure it)")
        let platform = CursorVisibility.ledger
        t.check(platform.mode == .unavailable && platform.hides == 0 && !CursorVisibility.isHidden && !PointerFreeze.isHeld,
                "Platform: CursorVisibility unconfigured in this process reports unavailable, nothing hidden or held",
                "mode \(platform.mode), hides \(platform.hides), hidden \(CursorVisibility.isHidden), frozen \(PointerFreeze.isFrozen)")
    }

    static func ledger(_ t: Checker) {
        do {
            var l = CursorLedger(mode: .on)
            let first = l.beginHide()
            let second = l.beginHide()
            let hidden = l.isHidden
            let s1 = l.beginShow()
            let s2 = l.beginShow()
            t.check(first && !second && hidden && s1 == 1 && s2 == 0 && !l.isHidden && l.hides == 1 && l.shows == 1,
                    "on: one hide while open (a second is a no-op); one show undoes it; a second show is a no-op")
            let again = l.beginHide()
            t.check(again && l.beginShow() == 1 && l.hides == 2 && l.shows == 2 && l.consistent,
                    "the next open hides again; hides == shows after every close")
        }
        do {
            var l = CursorLedger(mode: .keepCursor)
            t.check(!l.beginHide() && !l.beginHide() && l.beginShow() == 0 && l.hides == 0,
                    "--keep-cursor: never hidden, nothing to show")
        }
        do {
            var l = CursorLedger(mode: .on)
            _ = l.beginHide()
            let logFirst = l.hideFailed()
            let compensating = l.beginShow()
            let retry = l.beginHide()
            _ = l.beginHide()
            let logSecond = l.hideFailed()
            t.check(logFirst && compensating == 1 && !retry && !logSecond && l.mode == .failed && l.hides == l.shows
                    && !l.isHidden,
                    "a failed hide: logged once, a compensating show forces it visible, never tried again in the run")
            l.configure(.on)
            t.check(l.mode == .failed && !l.beginHide(), "a failed ledger stays failed whatever is configured later")
        }
        do {
            var l = CursorLedger(mode: .on)
            _ = l.beginHide()
            let shows = l.trip()
            let after = l.beginHide()
            l.configure(.on)
            let afterConfigure = l.beginHide()
            t.check(shows == 1 && !after && !afterConfigure && !l.isHidden && l.hides == l.shows && l.tripped,
                    "a safety restore shows an outstanding hide and nothing hides again in this process")
            var idle = CursorLedger(mode: .on)
            t.check(idle.trip() == 0 && idle.shows == 0, "a safety restore with nothing hidden issues no show")
        }
    }

    /// 20 000 pseudo-random steps. The simulated OS hide count (what this process holds in the window server) must
    /// always equal `outstanding`, never exceed 1, never go negative, and be 0 after every show or restore.
    static func property(_ t: Checker) {
        var seed: UInt64 = 0xC0_250_D13
        func next(_ n: UInt64) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % n)
        }
        var violations = 0
        var hidesSeen = 0
        var hiddenAfterTrip = 0
        for run in 0..<200 {
            var l = CursorLedger(mode: run % 7 == 0 ? .keepCursor : .on)
            var os = 0
            var tripped = false
            for _ in 0..<100 {
                switch next(6) {
                case 0, 1:
                    if l.beginHide() {
                        os += 1
                        hidesSeen += 1
                        if tripped { hiddenAfterTrip += 1 }
                        if next(20) == 0 {            // the OS call failed: compensating show at once
                            _ = l.hideFailed()
                            os -= l.beginShow()
                        }
                    }
                case 2, 3:
                    os -= l.beginShow()
                    if os != 0 || l.isHidden || l.hides != l.shows { violations += 1 }
                case 4:
                    if next(10) == 0 {
                        os -= l.trip()
                        tripped = true
                        if os != 0 || l.isHidden { violations += 1 }
                    }
                default:
                    l.configure(next(2) == 0 ? .on : .keepCursor)
                }
                if os != l.outstanding || os < 0 || os > 1 || !l.consistent { violations += 1 }
            }
            os -= l.beginShow()                        // the close at the end of every run
            if os != 0 || l.hides != l.shows { violations += 1 }
        }
        t.check(violations == 0 && hiddenAfterTrip == 0 && hidesSeen > 500,
                "property: never more than one hide held, never more hides than shows after a close, none after a restore (20 000 steps)",
                "\(violations) violations, \(hiddenAfterTrip) hides after a restore, \(hidesSeen) hides")
    }

    /// Platform's watchdog feeds FrozenWhileClosed `PointerFreeze.isHeld` (frozen OR hidden): a cursor hidden with
    /// the gate closed is shown again within 250 ms, exactly like a frozen pointer.
    static func backstop(_ t: Checker) {
        var b = FrozenWhileClosed()
        let frozen = false, hidden = true
        let a = b.check(frozen: frozen || hidden, gateOpen: false, now: 10.000)
        let c = b.check(frozen: frozen || hidden, gateOpen: false, now: 10.200)
        let d = b.check(frozen: frozen || hidden, gateOpen: false, now: 10.250)
        var open = FrozenWhileClosed()
        let e = open.check(frozen: frozen || hidden, gateOpen: true, now: 10.0)
        let f = open.check(frozen: frozen || hidden, gateOpen: true, now: 11.0)
        t.check(!a && !c && d && !e && !f,
                "backstop: hidden (not frozen) with the gate closed for 250 ms is undone; hidden while open is not")
    }
}

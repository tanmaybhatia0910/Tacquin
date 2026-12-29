// Hold and release (owner ruling 2026-11-15, docs/11 §3.3): a single eligible touch down at least `holdCommit`
// commits the sector lit when it lifts, exactly like a click there; a shorter touch stays on the tap-to-click path;
// one touch commits once. Replay fixtures with explicit timestamps through the pure reducer, plus the pad mirror's
// model (armed cue, dot position) and the pick record. SAFETY: pure; nothing here touches the OS.
import Foundation
import InputCore
import ShellCore
import TapCore

enum HoldReleaseTests {
    static func run(_ t: Checker) {
        eachSector(t)
        shortAndBoundary(t)
        doubleFire(t)
        ineligible(t)
        inertLifts(t)
        levelTwo(t)
        timersAndFreeze(t)
        mirrorModel(t)
        mirrorLayout(t)
        pickAndReplay(t)
    }

    static let hold = Timing.m1.holdCommit

    /// The pad as read for the frame in which a contact lifted: nothing active, the lifted record.
    static func lift(_ theta: Double, _ r: Double = 25, id: Int32 = 1, downAt: Double, liftedAt: Double,
                     _ c: ShellConfig = F.config) -> PadSnapshot {
        let (x, y) = F.pos(theta, r, c)
        return PadSnapshot(touching: 0, active: [], lifted: LiftedContact(id: id, xMM: x, yMM: y, downAt: downAt, liftedAt: liftedAt))
    }

    /// A finger lands at `downAt` on `theta`, is seen 40 ms later (preview on) and in its last frame down at
    /// `lastFrame` (default 8 ms before the lift), and lifts at `liftAt`. Returns the effects of the lift.
    @discardableResult
    static func holdRelease(_ x: inout Session, _ theta: Double, r: Double = 25, id: Int32 = 1, downAt: Double, liftAt: Double,
                            lastFrame: Double? = nil, liftTheta: Double? = nil, liftR: Double? = nil,
                            _ c: ShellConfig = F.config) -> [Effect] {
        x.send(.pad(F.one(theta, r, id: id, downAt: downAt, c)), at: downAt + 0.040)
        x.send(.pad(F.one(theta, r, id: id, downAt: downAt, c)), at: lastFrame ?? liftAt - 0.008)
        return x.send(.pad(lift(liftTheta ?? theta, liftR ?? r, id: id, downAt: downAt, liftedAt: liftAt, c)), at: liftAt)
    }

    /// What a step did, in words: the verb fired, else the phase it left the HUD in.
    static func outcome(_ x: Session, _ fx: [Effect]) -> String {
        if let a = fired(fx) { return "fire \(a)" }
        return "\(x.phase)"
    }

    // MARK: each sector

    static func eachSector(_ t: Checker) {
        t.section("hold and release (owner ruling 2026-11-15): each of the 8 sectors, the same as a click there")
        var same = true, nonTrivial = true
        var log: [String] = []
        for sector in 0..<8 {
            var a = Session.open()
            var fa = holdRelease(&a, F.axis(sector), downAt: 10.1, liftAt: 10.5)
            if a.pendingID != nil { fa = a.answer(F.object(), at: 10.51) }
            var b = Session.open()
            var fb = b.click(sector: sector, at: 10.5, r: 25)
            if b.pendingID != nil { fb = b.answer(F.object(), at: 10.51) }
            let oa = outcome(a, fa), ob = outcome(b, fb)
            if oa != ob { same = false }
            if oa == "\(Phase.l1Compass)" { nonTrivial = false }
            log.append("\(PadMap.sectorNames[sector]): \(oa.prefix(28))")
        }
        t.check(same && nonTrivial, "N, NE, E, SE, S, SW, W, NW: a 400 ms hold lifted on the sector does what a click on it does",
                log.joined(separator: " | "))
        do {
            var x = Session.open()
            let fx = holdRelease(&x, F.axis(1), downAt: 10.1, liftAt: 10.5)
            let ig = index(fx, { $0 == .closeGate }), ip = index(fx, { $0 == .releasePointer })
            let ih = index(fx, { if case .hideHUD(.fired, 1) = $0 { return true } else { return false } })
            let iF = index(fx, { if case .fire = $0 { return true } else { return false } })
            t.check(fired(fx) == .openPin(bundleID: "com.apple.finder") && ig >= 0 && ig < ip && ip < ih && ih < iF && x.phase == .closed,
                    "a release on NE fires pin 1 like a click: gate closed, pointer released, afterimage NE, then the verb", "\(fx)")
        }
        do {
            var x = Session.open(object: nil)
            let fx = holdRelease(&x, F.axis(2), downAt: 10.1, liftAt: 10.5)
            t.check(x.phase == .l2Ring(.apps) && fired(fx) == nil && fx.contains(.render) && !fx.contains(.closeGate),
                    "a release on E opens the apps ring (pins 5-12) and keeps the gate shut")
        }
    }

    // MARK: short touches and the threshold

    static func shortAndBoundary(_ t: Checker) {
        t.section("a touch shorter than holdCommit (250 ms) is not a release-commit; it stays tap to click")
        t.check(near(hold, 0.250), "Timing.holdCommit starts at 250 ms (owner ruling, assumption)")
        do {
            var x = Session.open()
            let fx = holdRelease(&x, F.axis(1), downAt: 10.1, liftAt: 10.22)
            let after = x.phase
            let click = x.send(.leftMouseDown(lift(F.axis(1), downAt: 10.1, liftedAt: 10.22)), at: 10.25)
            t.check(fired(fx) == nil && !fx.contains(.pulseHub) && after == .l1Compass && x.phase == .closed
                    && fired(click) == .openPin(bundleID: "com.apple.finder"),
                    "a 120 ms touch on NE: the lift does nothing; the system's tap-click 30 ms later fires NE once")
        }
        do {
            var x = Session.open()
            let fx = holdRelease(&x, F.axis(1), downAt: 10.1, liftAt: 10.358, lastFrame: 10.35)
            t.check(fired(fx) == .openPin(bundleID: "com.apple.finder"), "seen held at exactly 250 ms, lifted at 258 ms: fires")
        }
        do {
            var x = Session.open()
            let fx = holdRelease(&x, F.axis(1), downAt: 10.1, liftAt: 10.357, lastFrame: 10.349)
            t.check(fired(fx) == nil && x.phase == .l1Compass && !fx.contains(.pulseHub),
                    "last seen at 249 ms (cue never shown), lifted at 257 ms: inert (SPEC NOTE: what is shown is what fires)")
        }
        do {
            var x = Session.open()
            x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.349)
            let young = x.hud?.preview?.held
            x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.35)
            t.check(young == false && x.hud?.preview?.held == true, "the preview turns held at 250 ms, not at 249 ms")
        }
    }

    // MARK: one touch commits once

    static func doubleFire(_ t: Checker) {
        t.section("one touch never commits twice (click after release, release after click)")
        do {
            var x = Session.open(object: nil)
            holdRelease(&x, F.axis(2), downAt: 10.1, liftAt: 10.5)
            let tapClick = x.send(.leftMouseDown(lift(F.axis(2), downAt: 10.1, liftedAt: 10.5)), at: 10.53)
            t.check(x.phase == .l2Ring(.apps) && fired(tapClick) == nil && tapClick.contains(.pulseHub),
                    "released on E (apps ring), then the same touch's tap-click arrives: inert, nothing at level 2 fires")
        }
        do {
            var x = Session.open()
            holdRelease(&x, F.axis(1), downAt: 10.1, liftAt: 10.5)
            let late = x.send(.leftMouseDown(lift(F.axis(1), downAt: 10.1, liftedAt: 10.5)), at: 10.53)
            t.check(x.phase == .closed && late.isEmpty, "released on NE (fired, closed): a tap-click after it does nothing in the reducer")
        }
        do {
            var x = Session.open(object: nil)
            x.send(.pad(F.one(F.axis(2), 25, downAt: 10.1)), at: 10.14)
            x.send(.pad(F.one(F.axis(2), 25, downAt: 10.1)), at: 10.4)
            let press = x.send(.leftMouseDown(F.one(F.axis(2), 25, downAt: 10.1)), at: 10.42)
            let lit = RingModel.make(x.s, pinNames: PrototypeTests.names())
            x.send(.pad(F.one(F.axis(4), 25, downAt: 10.1)), at: 10.5)
            let still = x.hud?.preview
            let up = x.send(.pad(lift(F.axis(4), downAt: 10.1, liftedAt: 10.6)), at: 10.6)
            t.check(x.phase == .l2Ring(.apps) && fired(press) == nil && press.contains(.render) && lit?.litSector == nil
                    && lit?.dotOnPad == nil && still == nil && fired(up) == nil && !up.contains(.pulseHub),
                    "pressed E with a held finger (apps ring); that finger then lights nothing and its release is inert")
        }
        do {
            var x = Session.open(object: nil)
            x.send(.pad(F.one(F.axis(2), 25, downAt: 10.1)), at: 10.14)
            x.send(.leftMouseDown(F.one(F.axis(2), 25, downAt: 10.1)), at: 10.2)
            let again = x.send(.leftMouseDown(F.one(F.axis(4), 25, downAt: 10.1)), at: 10.4)
            t.check(x.phase == .l2Ring(.apps) && fired(again) == nil && again.contains(.pulseHub),
                    "a second press by the same finger, still down: inert (SPEC NOTE: one touch, one commit)")
        }
        do {
            var x = Session.open(object: nil)
            holdRelease(&x, F.axis(2), downAt: 10.1, liftAt: 10.5)
            let fx = holdRelease(&x, F.axis(4), id: 1, downAt: 10.6, liftAt: 11.0)
            t.check(fired(fx) == .openPin(bundleID: F.bundleIDs[8]),
                    "a new touch (same contact id, new touch-down) at level 2 commits normally: S fires pin 9")
        }
    }

    // MARK: F3 eligibility

    static func ineligible(_ t: Checker) {
        t.section("an ineligible touch never release-commits (F3, 16 §4)")
        do {
            var x = Session.open()   // opened at 10.0
            x.send(.pad(F.one(F.axis(1), 25, downAt: 9.5)), at: 10.1)
            x.send(.pad(F.one(F.axis(1), 25, downAt: 9.5)), at: 10.6)
            let shown = RingModel.make(x.s, pinNames: PrototypeTests.names())
            let fx = x.send(.pad(lift(F.axis(1), downAt: 9.5, liftedAt: 10.7)), at: 10.7)
            t.check(shown?.litSector == nil && shown?.dotOnPad == nil && fired(fx) == nil && x.phase == .l1Compass,
                    "a finger down before the open, held 1.2 s and lifted on NE: no dot, nothing lit, nothing fires")
        }
        do {
            var x = Session(ShellState(config: F.config))
            x.send(.accessibilityChanged(granted: true), at: 8)
            x.send(.pinsChanged(F.pins()), at: 9)
            x.send(.pad(F.one(F.axis(1), 25, downAt: 9.6)), at: 9.9)
            x.send(.threeFingerTap(F.ctx(1)), at: 10.0)
            let fx = x.send(.pad(lift(F.axis(1), downAt: 9.6, liftedAt: 10.0)), at: 10.0)
            t.check(fired(fx) == nil && x.phase == .l1Compass, "the opening tap's own finger (down 400 ms, lifted at the open): inert")
        }
    }

    // MARK: inert lifts

    static func inertLifts(_ t: Checker) {
        t.section("dead slots, dead zone, off the lit sector, two contacts: the lift is inert and the ring stays")
        do {
            var all = true
            for sector in [0, 4, 6] {
                var x = Session.open(object: nil)
                let fx = holdRelease(&x, F.axis(sector), downAt: 10.1, liftAt: 10.5)
                if fired(fx) != nil || x.phase != .l1Compass || x.pendingID != nil || fx.contains(.pulseHub) { all = false }
            }
            t.check(all, "N, S, W while unresolved (dimmed): held and lifted, nothing commits, no pulse")
        }
        do {
            var x = Session.open(pins: F.pins(4), object: nil)
            let fx = holdRelease(&x, F.axis(2), downAt: 10.1, liftAt: 10.5)
            let m = RingModel.make(x.s, pinNames: PrototypeTests.names(4))
            t.check(fired(fx) == nil && x.phase == .l1Compass && m?.slots[2].liveness == .dimmed,
                    "E dimmed (4 pins): a release on it stays at level 1")
        }
        do {
            var x = Session.open()
            let fx = holdRelease(&x, F.axis(1), r: 5, downAt: 10.1, liftAt: 10.5)
            t.check(fired(fx) == nil && x.phase == .l1Compass && !fx.contains(.pulseHub), "held and lifted in the dead zone (5 mm): inert")
        }
        do {
            var x = Session.open()
            let fx = holdRelease(&x, F.axis(1), downAt: 10.1, liftAt: 10.5, liftR: 5)
            t.check(fired(fx) == nil && x.phase == .l1Compass,
                    "lit NE, but the lift's last position is in the dead zone: inert (SPEC NOTE)")
        }
        do {
            var a = Session.open(), b = Session.open()
            let fa = holdRelease(&a, F.axis(1), downAt: 10.1, liftAt: 10.5, liftTheta: 67.5 + 2.9)
            let fb = holdRelease(&b, F.axis(1), downAt: 10.1, liftAt: 10.5, liftTheta: 67.5 + 3.1)
            t.check(fired(fa) == .openPin(bundleID: "com.apple.finder") && fired(fb) == nil && b.phase == .l1Compass,
                    "lit NE, lift skewed 2.9° into E: NE fires (hysteresis); 3.1° into E: inert, neither fires")
        }
        do {
            var x = Session.open()
            x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.14)
            x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.4)
            x.send(.pad(PadSnapshot(touching: 2, active: [F.contact(F.axis(1), 25, downAt: 10.1),
                                                           F.contact(F.axis(5), 25, id: 2, downAt: 10.41)])), at: 10.45)
            var one = lift(F.axis(1), downAt: 10.1, liftedAt: 10.5)
            one.active = [F.contact(F.axis(5), 25, id: 2, downAt: 10.41)]
            one.touching = 1
            let fx = x.send(.pad(one), at: 10.5)
            t.check(fired(fx) == nil && x.phase == .l1Compass, "two contacts down, the held one lifts: no release-commit")
        }
        do {
            var x = Session.open()
            x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.4)
            var both = lift(F.axis(1), downAt: 10.1, liftedAt: 10.45)
            both.active = [F.contact(F.axis(5), 25, id: 2, downAt: 10.44)]
            let fx = x.send(.pad(both), at: 10.45)
            t.check(fired(fx) == nil && x.phase == .l1Compass,
                    "the held finger lifts in the same frame a second one lands: no release-commit (SPEC NOTE)")
        }
    }

    // MARK: level 2 and Quit

    static func levelTwo(_ t: Checker) {
        t.section("level 2 by release; Quit only at level 2 (11 §4.2)")
        do {
            var x = Session.open(object: nil)
            holdRelease(&x, F.axis(2), downAt: 10.1, liftAt: 10.5)
            let m = RingModel.make(x.s, pinNames: PrototypeTests.names())
            let fx = holdRelease(&x, F.axis(4), id: 2, downAt: 10.6, liftAt: 11.0)
            t.check(m?.level == .two(.apps) && fired(fx) == .openPin(bundleID: F.bundleIDs[8]) && x.phase == .closed,
                    "E by release, then S by release at level 2: pin 9 fires")
        }
        do {
            var quits = 0
            for sector in 0..<8 {
                var x = Session.open()
                var fx = holdRelease(&x, F.axis(sector), downAt: 10.1, liftAt: 10.5)
                if x.pendingID != nil { fx = x.answer(F.object(), at: 10.51) }
                if case .quit = fired(fx) { quits += 1 }
            }
            t.check(quits == 0, "no level-1 release ever fires Quit")
        }
        do {
            // CHANGED again by D13 (2026-11-14): slice 5 (D12) made a release on Quit inert; D13 restores the original
            // check: the release on Quit re-resolves and quits, like every other level-2 slot.
            var x = Session.open()
            holdRelease(&x, F.axis(6), downAt: 10.1, liftAt: 10.5)
            let pendingW = x.pendingID != nil
            x.answer(F.object(), at: 10.51)
            let more = x.phase
            let fx = holdRelease(&x, F.axis(4), id: 2, downAt: 10.6, liftAt: 11.0)
            let reResolve = fx.contains { if case .reResolve = $0 { return true } else { return false } }
            let q = x.answer(F.object(), at: 11.01)
            t.check(pendingW && more == .l2Ring(.more) && reResolve && fired(fx) == nil && fired(q) == .quit(F.app().identity)
                    && x.phase == .closed,
                    "W by release (re-resolve) opens More; a release on S (Quit) there re-resolves, then quits (D13)")
        }
        do {
            // CHANGED by D13: a release on Quit now waits for its re-resolve; if the cursor's app is no longer the one the
            // open resolved (another pid, bundle id or launch date), it is inert and More stays open.
            var x = Session.open()
            x.click(sector: 6, at: 10.3)
            x.answer(F.object(), at: 10.31)
            let fx = holdRelease(&x, F.axis(4), id: 2, downAt: 10.4, liftAt: 10.8)
            let late = x.answer(F.object(identity: AppIdentity(pid: 999, bundleID: "com.x.other", launchDate: 5)), at: 10.81)
            t.check(fired(fx) == nil && fired(late) == nil && late.contains(.pulseHub) && x.phase == .l2Ring(.more),
                    "a release on Quit whose re-resolve finds another app: inert with a hub pulse; More stays open")
        }
    }

    // MARK: timers and the pointer freeze

    static func timersAndFreeze(_ t: Checker) {
        t.section("hold and release: idleClose, the 10 s cap and the pointer freeze still behave")
        do {
            var x = Session.open()
            let fx = holdRelease(&x, F.axis(1), downAt: 10.1, liftAt: 10.2)
            t.check(near(started(fx, .idleClose), 10.2 + 4) && x.hud?.idleSince == 10.2 && !fx.contains(.releasePointer),
                    "a short touch's lift starts idleClose (4 s) and leaves the pointer frozen")
        }
        do {
            var x = Session.open(object: nil)
            let fx = holdRelease(&x, F.axis(2), downAt: 10.1, liftAt: 10.5)
            t.check(near(started(fx, .maxOpenWithoutInput), 10.5 + 10) && x.hud?.lastInputAt == 10.5 && x.hud?.idleSince == 10.5
                    && !fx.contains(.releasePointer) && !fx.contains(.freezePointer),
                    "a release on E restarts the 10 s cap (re-acks the gate), keeps idleClose counting from the lift, pointer stays frozen")
        }
        do {
            var x = Session.open()
            x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.14)
            x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 15.0)
            let idleHeld = x.send(.timerFired(.idleClose), at: 15.0)
            let cap = x.send(.timerFired(.maxOpenWithoutInput), at: 20.0)
            let up = x.send(.pad(lift(F.axis(1), downAt: 10.1, liftedAt: 20.1)), at: 20.1)
            t.check(idleHeld.isEmpty && x.phase == .closed && hidden(cap) == .maxOpenWithoutInput && cap.contains(.releasePointer)
                    && up.isEmpty,
                    "a finger held 10 s pauses idleClose, but the cap still closes and frees the pointer; its later lift does nothing")
        }
        do {
            var x = Session.open()
            holdRelease(&x, F.axis(1), downAt: 10.1, liftAt: 10.5)
            let ok = x.phase == .closed
            let stale = x.send(.timerFired(.idleClose), at: 14.5)
            t.check(ok && stale.isEmpty, "after a release fires, the idleClose stopped at close is stale")
        }
    }

    // MARK: the pad mirror's model

    static func mirrorModel(_ t: Checker) {
        t.section("pad mirror model: the dot where the finger is, the lit tile, the 'fires on release' cue")
        let names = PrototypeTests.names()
        do {
            var x = Session.open(pins: F.pins(12), object: nil)
            x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.2)
            let early = RingModel.make(x.s, pinNames: names)
            x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.35)
            let late = RingModel.make(x.s, pinNames: names)
            let (px, py) = F.pos(F.axis(1), 25)
            let dot = late?.dotOnPad
            t.check(early?.slots[1].lit == true && early?.slots[1].armed == false && late?.slots[1].armed == true
                    && late?.slots.filter(\.armed).count == 1,
                    "NE lit at 100 ms without the cue; at 250 ms the cue shows on NE only")
            t.check(dot.map { abs($0.x - px / F.config.padWidthMM) < 1e-9 && abs($0.y - py / F.config.padHeightMM) < 1e-9 } == true,
                    "the dot is at the finger's own place on the pad (fractions of width and height)")
        }
        do {
            var x = Session.open(pins: F.pins(12), object: nil)
            x.send(.pad(F.one(F.axis(1), 4, downAt: 10.1)), at: 10.4)
            let m = RingModel.make(x.s, pinNames: names)
            t.check(m?.litSector == nil && m?.dotOnPad != nil && m?.dotDegrees == nil,
                    "in the dead zone the dot still shows (over the hub) and nothing is lit")
        }
        do {
            var x = Session.open(pins: F.pins(12), object: nil)
            x.send(.pad(F.one(F.axis(0), 25, downAt: 10.1)), at: 10.4)
            let m = RingModel.make(x.s, pinNames: names)
            t.check(m?.litSector == nil && m?.slots[0].armed == false && m?.dotOnPad != nil,
                    "held on dimmed N: dot, no accent, no cue (a dimmed slot never fires)")
        }
        do {
            var x = Session.open(pins: F.pins(12), object: nil)
            x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.2)
            let a = x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.35)
            let b = x.send(.pad(F.one(F.axis(1), 25, downAt: 10.1)), at: 10.40)
            t.check(a == [.render] && b.isEmpty, "the cue turning on is one render; a still held finger after it renders nothing")
        }
    }

    // MARK: the pad mirror's layout (pure)

    static func mirrorLayout(_ t: Checker) {
        t.section("pad mirror layout: a literal pad map; each 3x3 tile inside its own sector (maps A and B)")
        for kind in MapKind.allCases {
            let c = ShellConfig(mapKind: kind)
            let l = PadMirror.layout(RingLayout(count: 8, c))
            let map = c.padMap, b = map.boundaries
            let hw = c.padWidthMM / 2, hh = c.padHeightMM / 2
            var inside = true, margin = 360.0, clear = true, inCard = true
            var bad: [String] = []
            for (i, r) in l.tilesMM.enumerated() {
                let corners = [(r.x, r.y), (r.x + r.width, r.y), (r.x, r.y + r.height), (r.x + r.width, r.y + r.height)]
                for (x, y) in corners {
                    let px = x + hw, py = y + hh
                    if map.sector(xMM: px, yMM: py) != i { inside = false; bad.append("\(PadMap.sectorNames[i])") }
                    let th = map.angle(xMM: px, yMM: py)
                    let a0 = b[(i + 7) % 8], a1 = b[i]
                    func norm(_ d: Double) -> Double { let x = d.truncatingRemainder(dividingBy: 360); return x < 0 ? x + 360 : x }
                    let inner = min(norm(th - a0), norm(a1 - th))
                    margin = min(margin, inner)
                    if map.radius(xMM: px, yMM: py) < c.deadZoneMM + 4 { clear = false }
                    if abs(x) > hw - PadMirror.edgeInsetMM + 1e-9 || abs(y) > hh - PadMirror.edgeInsetMM + 1e-9 { inCard = false }
                }
            }
            t.check(inside && margin >= c.timing.hysteresisDegrees, "map \(kind): every tile corner lies in its own sector, " +
                    "at least \(fmt(margin, 1))° from its edges (>= the 3° hysteresis)", bad.joined(separator: " "))
            t.check(clear && inCard, "map \(kind): tiles clear the dead-zone hub by 4 mm and stay inside the card")
            let corner = [1, 3, 5, 7].map { l.tilesMM[$0].width * l.tilesMM[$0].height }.min() ?? 0
            let edge = [0, 4].map { l.tilesMM[$0].width * l.tilesMM[$0].height }.max() ?? 1
            t.check(corner > 1.5 * edge && l.tilesMM.allSatisfy { $0.width > 8 && $0.height > 8 },
                    "map \(kind): corner app tiles are the large ones; N and S are small slots")
            let centroidsOK = l.regions.enumerated().allSatisfy { i, poly in
                let n = Double(poly.count)
                let cx = poly.map(\.x).reduce(0, +) / n / l.scale, cy = poly.map(\.y).reduce(0, +) / n / l.scale
                return map.sector(xMM: cx, yMM: cy) == i
            }
            t.check(centroidsOK && l.boundaryEnds.count == 8, "map \(kind): each drawn region is its sector's own wedge")
        }
        let l = PadMirror.layout(RingLayout(count: 8, F.config))
        t.check(abs(l.cardWidth / l.cardHeight - 121.94 / 74.08) < 1e-9 && near(l.hubRadius, 8 * l.scale)
                && near(PadMirror.cardPoint(fraction: Point(x: 0.5, y: 0.5), l).x, l.centre.x),
                "the card has the pad's aspect (1.65:1), the hub is the dead zone to scale, the pad centre is the card centre")
    }

    // MARK: pick record and replay

    static func pickAndReplay(_ t: Checker) {
        t.section("pick record and replay of a hold-and-release session")
        do {
            var x = Session.open(pins: F.pins(12), object: nil)
            x.send(.pad(F.one(F.axis(5), 25, downAt: 10.1)), at: 10.2)
            x.send(.pad(F.one(F.axis(5), 25, downAt: 10.1)), at: 10.4)
            let before = x.s
            let fx = x.send(.pad(lift(F.axis(5), downAt: 10.1, liftedAt: 10.45)), at: 10.45)
            let p = Pick.from(before: before, effects: fx, eventTime: 10.45, via: .release)
            t.check(p?.sector == 5 && p?.pin == 3 && p?.lit == true && p?.via == .release && p?.fields["via"] as? String == "release",
                    "a release on SW: pick SW, pin 3, lit, via release")
        }
        do {
            var x = Session.open(pins: F.pins(12), object: nil)
            holdRelease(&x, F.axis(2), downAt: 10.1, liftAt: 10.5)
            x.send(.leftMouseDown(lift(F.axis(2), downAt: 10.1, liftedAt: 10.5)), at: 10.53)
            holdRelease(&x, F.axis(1), r: 30, id: 2, downAt: 10.7, liftAt: 10.9)
            holdRelease(&x, F.axis(6), id: 3, downAt: 11.0, liftAt: 11.5)
            let enc = JSONEncoder(), dec = JSONDecoder()
            enc.outputFormatting = [.sortedKeys]
            let data = try enc.encode(x.records)
            let records = try dec.decode([ShellRecord].self, from: data)
            let first = ShellReducer.run(ShellState(config: F.config), x.records)
            let second = ShellReducer.run(ShellState(config: F.config), records)
            let same = first.count == second.count && zip(first, second).allSatisfy { $0.state == $1.state && $0.effects == $1.effects }
            let fires = first.compactMap { fired($0.effects) }
            t.check(same && first.last?.state == x.s && fires == [.openPin(bundleID: F.bundleIDs[10])],
                    "E released, a stray tap-click (inert), NE held 200 ms (no commit), W released at level 2: replays identically, fires pin 11 once",
                    "\(fires)")
        } catch {
            t.check(false, "hold-and-release replay", "\(error)")
        }
    }
}

extension F {
    static func object(identity: AppIdentity) -> ObjectSnapshot {
        let a = AppRef(identity: identity, name: "Other", bundleURL: "/Applications/Other.app", isRegular: true, isOwnProcess: false)
        return ObjectSnapshot(noun: .window, app: a, window: F.windows.first, windows: F.windows)
    }
}

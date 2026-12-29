// Release rule (advisor ruling 2026-11-16, docs/11 §3.3): a release commits only for a contact that was the sole active
// contact for its whole touch; clicks and the lit preview are unchanged. Stationary finger (owner ruling 2026-11-16,
// docs/11 §3.4): a contact down at or after the open is never resting. Its steps are not in the M3 trace (registered
// after MenuWiringTests). SAFETY: pure; nothing here touches the OS.
import Foundation
import InputCore
import ShellCore
import TapCore

enum ReleaseRuleTests {
    static func run(_ t: Checker) {
        slowTaps(t)
        clicksUnchanged(t)
        stationary(t)
    }

    static let finder = Action.openPin(bundleID: "com.apple.finder")

    static func reResolves(_ fx: [Effect]) -> Bool { fx.contains { if case .reResolve = $0 { return true } else { return false } } }

    static func model(_ x: Session) -> RingModel? { RingModel.make(x.s, pinNames: PrototypeTests.names()) }

    /// The owner's live shape: `more ▸` (Reveal, Hide, Quit: 0°, 120°, 240°) at 120° on a 6-node root.
    static let ownerMenu: CompiledMenu = {
        let tree = MenuTree(menu: MenuRing([
            .leaf("dock-1", .openApp(dock: 1)), .leaf("dock-4", .openApp(dock: 4)),
            .branch("more", label: "more", [.leaf("reveal", .reveal, label: "Reveal"), .leaf("hide", .hide, label: "Hide"),
                                             .leaf("quit", .quit, label: "Quit")]),
            .leaf("dock-2", .openApp(dock: 2)), .leaf("dock-5", .openApp(dock: 5)), .leaf("dock-3", .openApp(dock: 3)),
        ]))
        return (try? CompiledMenu.compile(tree).get()) ?? .builtin
    }()

    /// Opened on `ownerMenu` at 10, then `more ▸` clicked at 10.1.
    static func inMore() -> Session {
        var x = MenuNTests.opened(ownerMenu)
        x.click(degrees: 120, at: 10.1)
        x.answer(F.object(), at: 10.11)
        return x
    }

    /// A three-finger tap too slow to be a tap (`tooLong`) made while the HUD is open, shaped as in the owner's logs:
    /// fingers 1-3 land at `down` and lift `ms` later, one pad reading per landing and per lift. Finger 3 lifts last,
    /// on `theta`. Returns the ring as drawn while finger 3 was the only contact, and every effect.
    static func slowTap(_ x: inout Session, on theta: Double, down: [Double], ms: [Double]) -> (alone: RingModel?, fx: [Effect]) {
        let at = [200.0, 300.0, theta]
        let up = (0..<3).map { down[$0] + ms[$0] / 1000 }
        var fx: [Effect] = [], alone: RingModel? = nil
        for t in Set(down + up).sorted() {
            let active = (0..<3).filter { down[$0] <= t + 1e-9 && t < up[$0] - 1e-9 }
                .map { F.contact(at[$0], 25, id: Int32($0 + 1), downAt: down[$0]) }
            let last = (0..<3).filter { up[$0] <= t + 1e-9 }.max { (up[$0], down[$0]) < (up[$1], down[$1]) }
            let lifted = last.map { i in
                LiftedContact(id: Int32(i + 1), xMM: F.pos(at[i], 25).0, yMM: F.pos(at[i], 25).1, downAt: down[i], liftedAt: up[i])
            }
            fx += x.send(.pad(PadSnapshot(touching: active.count, active: active, lifted: lifted)), at: t)
            if active.count == 1, active[0].id == 3 { alone = model(x) }
        }
        return (alone, fx)
    }

    // MARK: the logged slow taps

    static func slowTaps(_ t: Checker) {
        t.section("release rule (advisor ruling 2026-11-16, 11 §3.3): a touch that shared the pad never commits by release")
        do {
            // run-20261115-231115 opens 14 and 20: picks by release on the first ring.
            var all = true
            for ms in [[298.0, 330, 338], [378.0, 370, 402]] {
                var x = Session.open()
                let (alone, fx) = slowTap(&x, on: F.axis(1), down: [10.2, 10.2, 10.2], ms: ms)
                let lone = HoldReleaseTests.holdRelease(&x, F.axis(1), id: 4, downAt: 10.8, liftAt: 11.2)
                if !(fired(fx) == nil && !reResolves(fx) && alone?.litSector == 1 && alone?.slots[1].armed == false
                     && fired(lone) == finder) { all = false }
            }
            t.check(all, "slow taps 298/330/338 and 378/370/402 ms, last finger on NE: lit alone, no cue, nothing fires; "
                    + "a lone hold-release after it still fires NE")
        }
        do {
            // run-20261115-225225 opens 59 and 68: Hide picked by release on a level-2 ring (the owner's more ▸).
            var all = true
            for (down, ms) in [([10.2, 10.2, 10.208], [499.0, 507, 507]), ([10.2, 10.2, 10.2], [427.0, 427, 459])] {
                var x = inMore()
                let ring = x.hud?.level.path
                let (alone, fx) = slowTap(&x, on: 120, down: down, ms: ms)
                let late = x.answer(F.object(), at: 10.8)
                let lone = HoldReleaseTests.holdRelease(&x, 120, id: 4, downAt: 10.9, liftAt: 11.3)
                let hid = x.answer(F.object(), at: 11.31)
                if !(ring == [2] && fired(fx) == nil && !reResolves(fx) && fired(late) == nil
                     && alone?.litSector == 1 && alone?.slots[1].armed == false
                     && reResolves(lone) && fired(hid) == .hide(F.app().identity)) { all = false }
            }
            t.check(all, "slow taps 499/507/507 and 427/427/459 ms, last finger on Hide (more ▸): no re-resolve, nothing hides; "
                    + "a lone hold-release on Hide still re-resolves and hides")
        }
        do {
            var x = inMore()
            let (alone, fx) = slowTap(&x, on: 240, down: [10.2, 10.2, 10.2], ms: [427, 427, 459])
            let late = x.answer(F.object(), at: 10.8)
            t.check(fired(fx) == nil && !reResolves(fx) && x.pendingID == nil && fired(late) == nil && x.hud?.level.path == [2]
                    && alone?.litSector == 2 && alone?.slots[2].armed == false,
                    "the same slow tap, last finger on Quit (more ▸): no re-resolve, nothing quits, the ring stays")
        }
        do {
            var x = Session.open()
            let (_, fx) = slowTap(&x, on: F.axis(1), down: [10.2, 10.2, 10.2], ms: [120, 130, 140])
            t.check(fired(fx) == nil && !reResolves(fx) && x.phase == .l1Compass, "a fast three-finger tap (120/130/140 ms): nothing, as before")
        }
    }

    // MARK: clicks unchanged, the cue

    static func clicksUnchanged(_ t: Checker) {
        t.section("release rule: clicks and the lit preview are unchanged; an accompanied touch shows no cue")
        let a1 = F.contact(F.axis(1), 25, id: 1, downAt: 10.1), b2 = F.contact(F.axis(6), 25, id: 2, downAt: 10.1)
        let (bx, by) = F.pos(F.axis(6), 25)
        let alone = PadSnapshot(touching: 1, active: [a1], lifted: LiftedContact(id: 2, xMM: bx, yMM: by, downAt: 10.1, liftedAt: 10.2))
        let lone = F.one(F.axis(1), 25, downAt: 10.1)
        do {
            var a = Session.open(), b = Session.open()
            a.send(.pad(PadSnapshot(touching: 2, active: [a1, b2])), at: 10.14)
            a.send(.pad(alone), at: 10.2)
            a.send(.pad(alone), at: 10.45)
            b.send(.pad(lone), at: 10.14)
            b.send(.pad(lone), at: 10.45)
            let ma = model(a), mb = model(b)
            let pa = a.send(.leftMouseDown(alone), at: 10.5), pb = b.send(.leftMouseDown(lone), at: 10.5)
            t.check(ma?.litSector == 1 && mb?.litSector == 1 && ma?.dotOnPad != nil && ma?.dotOnPad == mb?.dotOnPad
                    && ma?.slots[1].armed == false && mb?.slots[1].armed == true,
                    "a finger that shared the pad, alone again at 350 ms on NE: lit and dotted as a lone one, but no cue")
            t.check(fired(pa) == finder && pa == pb, "its press fires NE with exactly a lone finger's effects", "\(pa) | \(pb)")
        }
        do {
            var a = Session.open(), b = Session.open()
            let up = HoldReleaseTests.lift(F.axis(1), downAt: 10.1, liftedAt: 10.25)
            a.send(.pad(PadSnapshot(touching: 2, active: [a1, b2])), at: 10.14)
            a.send(.pad(alone), at: 10.2)
            let ua = a.send(.pad(up), at: 10.25)
            b.send(.pad(lone), at: 10.14)
            b.send(.pad(lone), at: 10.2)
            let ub = b.send(.pad(up), at: 10.25)
            let ca = a.send(.leftMouseDown(up), at: 10.28), cb = b.send(.leftMouseDown(up), at: 10.28)
            t.check(ua == ub && fired(ca) == finder && ca == cb,
                    "a fast tap (150 ms) that shared the pad, then the system's tap-click: fires NE exactly as a lone one", "\(ca) | \(cb)")
        }
    }

    // MARK: the stationary finger

    /// One still finger at `theta` from `down` to `end`, through TapCore's resting classifier (frozen M1 params) and the
    /// contact log in 8 ms frames on one clock, read into `x` as RunMode reads it (the open HUD's `openedAt`).
    static func stillFinger(_ x: inout Session, _ theta: Double, down: Double, end: Double)
        -> (tracker: ContactTracker, log: ContactLog, last: PadFrameState) {
        let tracker = ContactTracker(params: .frozenM1)
        var log = ContactLog(device: 0)
        var last = PadFrameState.blank
        let (px, py) = F.pos(theta, 25)
        for k in 0...Int(((end - down) / 0.008).rounded()) {
            let t = down + Double(k) * 0.008
            var f = Frame(timestamp: t)
            f.append(Contact(id: 1, down: true, xMM: Float(px), yMM: Float(py), size: 1))
            tracker.update(f)
            last = log.update(f, arrival: t, resting: { tracker.isResting($0) }, onLift: { _ in })
            if let o = x.hud?.openedAt, t >= o { x.send(.pad(PadRead.snapshot(last, openedAt: o)), at: t) }
        }
        return (tracker, log, last)
    }

    static func stationary(_ t: Checker) {
        t.section("stationary finger (owner ruling 2026-11-16, 11 §3.4): a finger down after the open never goes resting")
        do {
            var x = Session.open()   // opened at 10.0
            var (tracker, log, last) = stillFinger(&x, F.axis(1), down: 10.2, end: 12.2)
            let m = model(x)
            t.check(last.count == 1 && last[0].resting && PadRead.snapshot(last, openedAt: 10.0).active.count == 1
                    && m?.litSector == 1 && m?.dotOnPad != nil && m?.slots[1].armed == true,
                    "down at 10.2 s, still for 2 s: S5 §4 calls it resting, yet it stays active: lobe lit, dot shown, cue on")
            let f = Frame(timestamp: 12.208)
            tracker.update(f)
            let up = log.update(f, arrival: 12.208, resting: { tracker.isResting($0) }, onLift: { _ in })
            let release = x.send(.pad(PadRead.snapshot(up, openedAt: 10.0)), at: 12.208)
            var y = Session.open()
            let held = stillFinger(&y, F.axis(1), down: 10.2, end: 12.2).last
            let press = y.send(.leftMouseDown(PadRead.snapshot(held, openedAt: 10.0)), at: 12.205)
            let probe = ClickProbe.probe(held, eventArrival: 12.205, gateOpenedAt: 10.0, map: F.config.padMap)
            t.check(fired(release) == finder && fired(press) == finder && probe.contact == .down,
                    "lifted after 2 s still: the release fires NE; pressed instead: the press fires NE (the R16 probe reads it down)")
        }
        do {
            var x = Session.open()
            let last = stillFinger(&x, F.axis(1), down: 9.5, end: 12.2).last
            let snap = PadRead.snapshot(last, openedAt: 10.0)
            let probe = ClickProbe.probe(last, eventArrival: 12.205, gateOpenedAt: 10.0, map: F.config.padMap)
            t.check(last.count == 1 && last[0].resting && snap.active.isEmpty && snap.touching == 1 && probe.contact == .none
                    && model(x)?.dotOnPad == nil,
                    "the same still finger down before the open (9.5 s): resting after 500 ms, not active, as before")
        }
    }
}

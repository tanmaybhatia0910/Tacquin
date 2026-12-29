// Slice 2 self-tests: InputCore (pure) and the atomics-only parts of Platform (Gate, FrameRing, SPSCRing), and the Input side's key check.
// SAFETY: nothing here installs an event tap, freezes or moves the pointer (a release with nothing frozen or hidden changes two
// atomics and calls nothing), opens a window, loads MultitouchSupport or reads the keyboard (the key count is made up).
import Foundation
import InputCore
import Platform
import ShellCore
import Synchronization
import TapCore

enum InputTests {
    static func run(_ t: Checker) {
        routing(t)
        ownershipInvariant(t)
        watchdog(t)
        contactLog(t)
        padRead(t)
        clickProbe(t)
        endToEnd(t)
        safety(t)
        installedApp(t)
        stats(t)
        gate(t)
        tapOwnership(t)
        keys(t)
        frameRing(t)
    }

    // MARK: 13 §4 as changed by S7 F1

    static func routing(_ t: Checker) {
        t.section("gate routing (13 §4, S7 F1: mouse only in the active tap)")
        do {
            var o = ButtonOwnership()
            let d = TapRouter.route(.down, button: 0, gateOpen: true, owned: &o)
            let g = TapRouter.route(.dragged, button: 0, gateOpen: true, owned: &o)
            let u = TapRouter.route(.up, button: 0, gateOpen: true, owned: &o)
            t.check(d && g && u && !o.any, "gate open: down, drag and up of the left button are swallowed")
        }
        do {
            var o = ButtonOwnership()
            let all = [MouseKind.down, .dragged, .up].map { TapRouter.route($0, button: 0, gateOpen: false, owned: &o) }
            t.check(all == [false, false, false], "gate closed: everything passes")
        }
        do {
            var o = ButtonOwnership()
            _ = TapRouter.route(.down, button: 0, gateOpen: true, owned: &o)
            let g = TapRouter.route(.dragged, button: 0, gateOpen: false, owned: &o)
            let u = TapRouter.route(.up, button: 0, gateOpen: false, owned: &o)
            let next = TapRouter.route(.up, button: 0, gateOpen: false, owned: &o)
            t.check(g && u && !next, "C12: a swallowed down's drags and up stay swallowed after the gate closed; only once")
        }
        do {
            var o = ButtonOwnership()
            _ = TapRouter.route(.down, button: 0, gateOpen: false, owned: &o)
            let g = TapRouter.route(.dragged, button: 0, gateOpen: true, owned: &o)
            let u = TapRouter.route(.up, button: 0, gateOpen: true, owned: &o)
            t.check(!g && !u, "a down that passed keeps its drags and up even if the gate opens before the up")
        }
        do {
            var o = ButtonOwnership()
            _ = TapRouter.route(.down, button: 0, gateOpen: true, owned: &o)   // its up was missed (tap disabled)
            let d2 = TapRouter.route(.down, button: 0, gateOpen: false, owned: &o)
            let u2 = TapRouter.route(.up, button: 0, gateOpen: false, owned: &o)
            t.check(!d2 && !u2, "a passed down clears stale ownership: its up is never swallowed")
        }
        do {
            var o = ButtonOwnership()
            let r = TapRouter.route(.down, button: 1, gateOpen: true, owned: &o)
            let x3 = TapRouter.route(.down, button: 3, gateOpen: true, owned: &o)
            let u4 = TapRouter.route(.up, button: 4, gateOpen: false, owned: &o)
            let u3 = TapRouter.route(.up, button: 3, gateOpen: false, owned: &o)
            t.check(r && x3 && !u4 && u3 && o.owns(1), "right and other buttons own separately (button 4's up is not button 3's)")
        }
        do {
            var o = ButtonOwnership()
            let bad = [-1, 32, 99].map { TapRouter.route(.down, button: $0, gateOpen: true, owned: &o) }
            t.check(bad == [false, false, false] && !o.any, "invalid button numbers always pass")
        }
        do {
            var o = ButtonOwnership()
            _ = TapRouter.route(.down, button: 0, gateOpen: true, owned: &o)
            _ = TapRouter.route(.down, button: 1, gateOpen: true, owned: &o)
            o.forgetReleased { $0 == 1 }   // left was released while the tap was disabled; right is still down
            t.check(!o.owns(0) && o.owns(1), "after a tap disable, ownership of buttons no longer down is dropped")
        }
        t.check(ListenRouter.shellEvent(.keyDown) == .otherKeyDown && ListenRouter.shellEvent(.scroll) == .scroll && ListenRouter.escapeKeyCode == 53,
                "a key (Escape is one like any other) and a scroll map to the reducer's events (no key data carried)")
    }

    /// design notes as a property over 20 000 pseudo-random events: an up (or drag) is swallowed only if the
    /// down that started its press was swallowed, and every swallowed down's up is swallowed.
    static func ownershipInvariant(_ t: Checker) {
        var seed: UInt64 = 0x5EED_2026_1114
        func next(_ n: UInt64) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % n)
        }
        var o = ButtonOwnership()
        var pressSwallowed = [Bool?](repeating: nil, count: 6)   // per button: nil = not pressed
        var violations = 0
        var swallowedUps = 0
        for _ in 0..<20_000 {
            let b = next(6), open = next(3) != 0
            switch next(3) {
            case 0:
                let s = TapRouter.route(.down, button: b, gateOpen: open, owned: &o)
                if s != open { violations += 1 }
                pressSwallowed[b] = s
            case 1:
                let s = TapRouter.route(.dragged, button: b, gateOpen: open, owned: &o)
                if s != (pressSwallowed[b] ?? false) { violations += 1 }
            default:
                let s = TapRouter.route(.up, button: b, gateOpen: open, owned: &o)
                if s != (pressSwallowed[b] ?? false) { violations += 1 }
                if s { swallowedUps += 1 }
                pressSwallowed[b] = nil
            }
        }
        t.check(violations == 0 && swallowedUps > 100,
                "property: an up or drag is swallowed exactly when its press's down was (20 000 random events)",
                "\(violations) violations")
    }

    // MARK: 13 §5 rows 1–2

    static func watchdog(_ t: Checker) {
        t.section("watchdog rules (13 §5 rows 1-2)")
        let closed = GateView(open: false, generation: 1, openedAt: 10, acked: false, lastAckAt: 0)
        t.check(WatchdogRules.check(closed, now: 1000) == .none, "a closed gate is never acted on")
        let unacked = GateView(open: true, generation: 1, openedAt: 10, acked: false, lastAckAt: 0)
        t.check(WatchdogRules.check(unacked, now: 10.249) == .none && WatchdogRules.check(unacked, now: 10.250) == .closeNotAcknowledged,
                "row 1: not acknowledged, open at 249 ms, closed at 250 ms")
        let acked = GateView(open: true, generation: 1, openedAt: 10, acked: true, lastAckAt: 10.01)
        t.check(WatchdogRules.check(acked, now: 10.3) == .none && WatchdogRules.check(acked, now: 22.0) == .none
                && WatchdogRules.check(acked, now: 22.01) == .closeTooLong,
                "row 2: acknowledged at 10 ms: past 250 ms is fine; closed 12 s after the acknowledgement")
        let reacked = GateView(open: true, generation: 1, openedAt: 10, acked: true, lastAckAt: 19)
        t.check(WatchdogRules.check(reacked, now: 30.99) == .none && WatchdogRules.check(reacked, now: 31) == .closeTooLong,
                "row 2 counts from Main's last acknowledgement (a level change at 9 s), not from the open")
        let future = GateView(open: true, generation: 1, openedAt: 20, acked: false, lastAckAt: 0)
        t.check(WatchdogRules.check(future, now: 10) == .closeNotAcknowledged, "a gate time far in the future is doubt: close")
        t.check(WatchdogVerdict.closeNotAcknowledged.reason == .openNotAcknowledged
                && WatchdogVerdict.closeTooLong.reason == .openTooLong && WatchdogVerdict.none.reason == nil,
                "verdicts map to the reducer's gateForcedClosed reasons")
        var fz = FrozenWhileClosed()
        let a = fz.check(frozen: true, gateOpen: true, now: 1)
        let b = fz.check(frozen: true, gateOpen: false, now: 1.0)
        let c = fz.check(frozen: true, gateOpen: false, now: 1.249)
        let d = fz.check(frozen: true, gateOpen: false, now: 1.25)
        t.check(!a && !b && !c && d && fz.since == nil,
                "backstop: frozen with the gate closed for 250 ms is released by the Input thread")
        var fz2 = FrozenWhileClosed()
        _ = fz2.check(frozen: true, gateOpen: false, now: 1.0)
        let reopened = fz2.check(frozen: true, gateOpen: true, now: 1.1)
        let restart = fz2.check(frozen: true, gateOpen: false, now: 1.3)
        let free = fz2.check(frozen: false, gateOpen: false, now: 2.0)
        t.check(!reopened && !restart && !free && fz2.since == nil,
                "backstop: an open gate or a free pointer resets it; frozen while open is normal")
        t.check(Timing.ackLimit == 0.250 && Timing.gateOpenLimit == 12 && Timing.gateOpenLimit > Timing.m1.maxOpenWithoutInput,
                "limits: 250 ms, 12 s, and the watchdog is longer than the reducer's 10 s cap")
    }

    // MARK: ContactLog

    static func frame(_ contacts: [(Int32, Bool, Float, Float)]) -> Frame {
        var f = Frame(timestamp: 0)
        for c in contacts { f.append(Contact(id: c.0, down: c.1, xMM: c.2, yMM: c.3, size: 1)) }
        return f
    }

    static func contactLog(_ t: Checker) {
        t.section("contact log (arrival times, travel, last lift)")
        var log = ContactLog(device: 0)
        var lifted: [PadLift] = []
        let s1 = log.update(frame([(5, true, 60, 37)]), arrival: 1.0, resting: { _ in false }, onLift: { lifted.append($0) })
        let s2 = log.update(frame([(5, true, 63, 41)]), arrival: 1.01, resting: { _ in false }, onLift: { lifted.append($0) })
        let s3 = log.update(frame([(5, true, 62, 37)]), arrival: 1.02, resting: { _ in false }, onLift: { lifted.append($0) })
        t.check(s1.count == 1 && s1[0].downAt == 1.0 && s2[0].downAt == 1.0 && abs(s2[0].travelMM - 5) < 1e-4
                && abs(s3[0].travelMM - 5) < 1e-4 && s3[0].xMM == 62, "down time is the first frame's arrival; travel is the greatest distance from the first position")
        let s4 = log.update(frame([(5, false, 62, 37)]), arrival: 1.08, resting: { _ in false }, onLift: { lifted.append($0) })
        t.check(s4.count == 0 && s4.hasLift && s4.lastLift.id == 5 && s4.lastLift.liftedAt == 1.08
                && abs(s4.lastLift.duration - 0.08) < 1e-9 && lifted.count == 1,
                "a contact not down in a frame lifted at that frame's arrival (state 5 counts as lifted)")
        _ = log.update(frame([(6, true, 10, 10), (7, true, 30, 30)]), arrival: 2.0, resting: { _ in false }, onLift: { lifted.append($0) })
        _ = log.update(frame([(6, true, 10, 10), (7, true, 30, 30), (8, true, 50, 50)]), arrival: 2.05, resting: { $0 == 6 },
                       onLift: { lifted.append($0) })
        let s5 = log.update(frame([(6, true, 10, 10)]), arrival: 2.1, resting: { $0 == 6 }, onLift: { lifted.append($0) })
        t.check(s5.count == 1 && s5[0].resting && s5.lastLift.id == 8 && lifted.count == 3,
                "two lifts in one frame: the later touch-down is 'most recently lifted'; resting is carried")
        let s6 = log.update(frame([(6, true, 10, 10), (8, true, 50, 50)]), arrival: 2.2, resting: { _ in false }, onLift: { lifted.append($0) })
        t.check(s6.count == 2 && s6[1].downAt == 2.2, "a relanded id is a new contact with a new down time")
        var many: [(Int32, Bool, Float, Float)] = []
        for i in 0..<17 { many.append((Int32(100 + i), true, Float(i), 1)) }
        var log2 = ContactLog(device: 1)
        let s7 = log2.update(frame(many), arrival: 3, resting: { _ in false }, onLift: { _ in })
        t.check(s7.overflow && s7.device == 1, "more contacts than the frame holds: the state is marked overflow")
        log.reset()
        let s8 = log.update(frame([(6, true, 10, 10)]), arrival: 4, resting: { _ in false }, onLift: { _ in })
        t.check(s8[0].downAt == 4 && !s8.hasLift, "reset (wake): contacts already down count as new")
    }

    // MARK: PadRead

    static func state(_ arrival: Double, _ cs: [PadContact], lift: PadLift? = nil, device: Int32 = 0) -> PadFrameState {
        var s = PadFrameState(arrival: arrival, device: device)
        for c in cs { s.append(c) }
        if let lift { s.hasLift = true; s.lastLift = lift }
        return s
    }

    static func padRead(_ t: Checker) {
        t.section("pad snapshot for the reducer (11 §3.3)")
        let s = state(5, [PadContact(id: 1, xMM: 80, yMM: 50, downAt: 4.9, travelMM: 1, resting: false),
                          PadContact(id: 2, xMM: 10, yMM: 5, downAt: 1, travelMM: 0, resting: true)],
                      lift: PadLift(device: 0, id: 3, xMM: 20, yMM: 20, downAt: 4.5, liftedAt: 4.6, travelMM: 2))
        let p = PadRead.snapshot(s)
        t.check(p.touching == 2 && p.active.count == 1 && p.active[0].id == 1 && p.active[0].downAt == 4.9
                && p.lifted?.id == 3 && p.lifted?.liftedAt == 4.6,
                "resting contacts are not active but are touching; the last lift is passed with its times")
        var o = s
        o.overflow = true
        let q = PadRead.snapshot(o)
        t.check(q.active.isEmpty && q.lifted == nil, "an overflowing frame reads as no contact at all (inert, holds nothing open)")
    }

    // MARK: R16 probe (S7 F3)

    static func clickProbe(_ t: Checker) {
        t.section("click probe: R16 fields per swallowed mouse-down (S7 F3)")
        let map = ShellConfig().padMap
        let (nx, ny) = F.pos(45, 20)
        let down = state(10.30, [PadContact(id: 1, xMM: Float(nx), yMM: Float(ny), downAt: 10.2, travelMM: 1.5, resting: false)])
        let a = ClickProbe.probe(down, eventArrival: 10.31, gateOpenedAt: 10.0, map: map)
        t.check(a.contact == .down && a.eligible == true && near(a.touchDuration, 0.11) && near(a.travelMM, 1.5, 1e-6)
                && a.sector == 1 && near(a.frameGap, 0.01), "a press: down, eligible, 110 ms, 1.5 mm, NE, 10 ms gap", "\(a)")
        let b = ClickProbe.probe(down, eventArrival: 10.31, gateOpenedAt: 10.25, map: map)
        t.check(b.eligible == false, "a contact down before the gate opened is ineligible")
        let lift = PadLift(device: 0, id: 4, xMM: Float(nx), yMM: Float(ny), downAt: 10.4, liftedAt: 10.47, travelMM: 0.4)
        let c = ClickProbe.probe(state(10.48, [], lift: lift), eventArrival: 10.5, gateOpenedAt: 10.0, map: map)
        t.check(c.contact == .lifted && c.eligible == true && near(c.touchDuration, 0.07) && c.sector == 1,
                "a tap to click: lifted within 500 ms, touch duration is down to lift")
        let d = ClickProbe.probe(state(11.0, [], lift: lift), eventArrival: 11.0, gateOpenedAt: 10.0, map: map)
        t.check(d.contact == .none && d.sector == nil, "a lift 530 ms before the click is no click contact")
        let two = state(10.3, [PadContact(id: 1, xMM: 10, yMM: 10, downAt: 10.1, travelMM: 0, resting: false),
                               PadContact(id: 2, xMM: 90, yMM: 60, downAt: 10.1, travelMM: 0, resting: false)])
        t.check(ClickProbe.probe(two, eventArrival: 10.31, gateOpenedAt: 10, map: map).contact == .ambiguous,
                "two active contacts: ambiguous")
        let centre = state(10.3, [PadContact(id: 1, xMM: Float(map.centreX + 2), yMM: Float(map.centreY), downAt: 10.2,
                                             travelMM: 0, resting: false)])
        let e = ClickProbe.probe(centre, eventArrival: 10.31, gateOpenedAt: 10, map: map)
        t.check(e.deadZone && e.sector == nil && e.contact == .down, "a press in the dead zone: no sector")
        let f = ClickProbe.probe(nil, eventArrival: 10.31, gateOpenedAt: 10, map: map)
        t.check(f.contact == .none && f.frameGap == nil, "no frame: no contact, no gap")
        let fields = a.fields
        t.check(fields["contact"] as? String == "down" && fields["sector"] as? String == "NE" && fields["x"] == nil
                && fields["y"] == nil, "logged fields carry no screen position")
    }

    // MARK: ContactLog -> PadRead -> ShellReducer

    static func endToEnd(_ t: Checker) {
        t.section("end to end: contact log -> pad snapshot -> reducer")
        // The opening tap: three fingers down at 9.85, lifted at 9.95; the gate opens at 9.95 (fire at last lift).
        var log = ContactLog(device: 0)
        let tap: [(Int32, Bool, Float, Float)] = [(1, true, 40, 40), (2, true, 60, 42), (3, true, 80, 40)]
        _ = log.update(frame(tap), arrival: 9.85, resting: { _ in false }, onLift: { _ in })
        let afterTap = log.update(frame([]), arrival: 9.95, resting: { _ in false }, onLift: { _ in })
        var x = Session.open(at: 9.95)
        let fx = x.send(.leftMouseDown(PadRead.snapshot(afterTap)), at: 10.05)
        t.check(fired(fx) == nil && fx.contains(.pulseHub),
                "a mouse-down 100 ms after the open does not commit at the opening tap's lifted finger (F3)")
        let (nx, ny) = F.pos(F.axis(1), 20)
        let press = log.update(frame([(9, true, Float(nx), Float(ny))]), arrival: 10.2, resting: { _ in false }, onLift: { _ in })
        let idle = x.send(.pad(PadRead.snapshot(press)), at: 10.2)
        let fx2 = x.send(.leftMouseDown(PadRead.snapshot(press)), at: 10.3)
        t.check(idle.contains(.stopTimer(.idleClose)) && fired(fx2) == .openPin(bundleID: "com.apple.finder"),
                "a new finger after the open pauses idleClose (F2) and its press commits NE")
        // Slice 2's own configuration: no pins, nothing resolves. Every sector is inert; nothing can ever fire.
        var fires = 0
        for sector in 0..<8 {
            var y = Session.open(pins: .unreadable, object: nil)
            y.send(.timerFired(.resolve), at: 10.15)
            let r = y.click(sector: sector, at: 10.3)
            if fired(r) != nil { fires += 1 }
            if r.contains(where: { if case .reResolve = $0 { return true } else { return false } }) { fires += 100 }
        }
        t.check(fires == 0, "slice 2 state (Dock unreadable, object unreadable): all 8 sectors inert, no verb, no re-resolve")
    }

    // MARK: Safety limits and debug flags

    static func safety(_ t: Checker) {
        t.section("safety timeout and debug flags (design notes, 15 §6 test 12)")
        func ok(_ s: String?) -> Double? { if case .success(let v) = SafetyLimits.safetySeconds(s) { return v } else { return nil } }
        t.check(ok(nil) == 60 && ok("10") == 10 && ok("3600") == 3600 && ok("90.5") == 90.5,
                "default 60 s; 10 to 3600 s accepted")
        let refused = ["0", "-1", "9.9", "3601", "inf", "nan", "off", "", "1e9"].allSatisfy { ok($0) == nil }
        t.check(refused, "no spelling disables or escapes the timeout (0, -1, inf, nan, off, too large)")
        let none = DebugFlags()
        let all = DebugFlags(neverAck: true, noCloseTimers: true)
        let never: [Effect] = [.closeGate, .releasePointer, .hideHUD(.idle, afterimageSector: nil), .stopTimer(.idleClose),
                               .permissionNeeded]
        t.check(never.allSatisfy { e in [true, false].allSatisfy { d in !EffectPolicy.drops(e, flags: all, dry: d) && !EffectPolicy.drops(e, flags: none, dry: d) } },
                "closing, releasing, hiding and stopping timers are never dropped, whatever the flags or --dry")
        let id = AppIdentity(pid: 1, bundleID: nil, launchDate: nil)
        let objectVerbs: [Action] = [.quit(id), .hide(id), .revealInFinder(id, bundleURL: "/Applications/X.app"),
                                     .raiseWindow(app: id, window: F.win(1, "One"))]
        // CHANGED in slice 5: this check used to require every object verb dropped (slice 4 built none). Slice 5 builds
        // the four 12 §4 assigns; they run in a plain run and in no other (the dry and debug checks are in ObjectTests).
        t.check(objectVerbs.allSatisfy { a in !EffectPolicy.drops(.fire(a), flags: none, dry: false) && EffectPolicy.executes(a, dry: false) },
                "slice 5 executes raise window, hide, quit and reveal in a plain run (who they act on: VerbRules)")
        let pin = Action.openPin(bundleID: "com.apple.finder")
        t.check(!EffectPolicy.drops(.fire(pin), flags: none, dry: false) && EffectPolicy.executes(pin, dry: false),
                "slice 4 executes .openPin (switch or launch a pinned app) in a plain run")
        t.check(EffectPolicy.drops(.fire(pin), flags: none, dry: true) && !EffectPolicy.executes(pin, dry: true),
                "--dry executes no verb at all, .openPin included")
        t.check(EffectPolicy.drops(.fire(pin), flags: DebugFlags(neverAck: true), dry: false)
                && EffectPolicy.drops(.fire(pin), flags: DebugFlags(noCloseTimers: true), dry: false),
                "any debug flag implies --dry: test 12 runs never switch apps")
        let mechanics: [Effect] = [.showHUD(Placement.place(cursor: F.cursor, visibleFrame: F.screen)), .freezePointer, .render, .pulseHub,
                                   .resolve(generation: 1), .startTimer(.dwell, deadline: 1)]
        t.check(mechanics.allSatisfy { !EffectPolicy.drops($0, flags: none, dry: true) },
                "--dry keeps every mechanic: the ring shows, the pointer freezes, timers run")
        t.check(!EffectPolicy.drops(.ackOpen(generation: 1), flags: none, dry: false) && EffectPolicy.drops(.ackOpen(generation: 1), flags: all, dry: false),
                "--debug-never-ack drops only the acknowledgement")
        t.check(EffectPolicy.drops(.startTimer(.idleClose, deadline: 1), flags: DebugFlags(noCloseTimers: true), dry: false)
                && EffectPolicy.drops(.startTimer(.maxOpenWithoutInput, deadline: 1), flags: DebugFlags(noCloseTimers: true), dry: false)
                && !EffectPolicy.drops(.startTimer(.dwell, deadline: 1), flags: DebugFlags(noCloseTimers: true), dry: false)
                && !EffectPolicy.drops(.startTimer(.resolve, deadline: 1), flags: DebugFlags(noCloseTimers: true), dry: false),
                "--debug-no-close-timers drops only idleClose and the 10 s cap")
        let tm = Timing.m1
        t.check(EffectPolicy.reAckTime(.startTimer(.maxOpenWithoutInput, deadline: 29), timing: tm, flags: none) == 19
                && EffectPolicy.reAckTime(.startTimer(.maxOpenWithoutInput, deadline: 29), timing: tm, flags: DebugFlags(noCloseTimers: true)) == 19
                && EffectPolicy.reAckTime(.startTimer(.maxOpenWithoutInput, deadline: 29), timing: tm, flags: all) == nil
                && EffectPolicy.reAckTime(.startTimer(.dwell, deadline: 29), timing: tm, flags: none) == nil,
                "a cap restart re-acknowledges at the input's own time (deadline - 10 s); never under never-ack")
        // Re-acknowledgement follows the reducer: a level change at 19 s re-acks at 19; an early cap timer re-armed with
        // the same deadline re-acks at the same time (it never pushes the watchdog).
        var x = Session.open()
        x.send(.pad(PadSnapshot(touching: 1, active: [F.contact(0, 3, id: 9, downAt: 10.1)])), at: 10.1)
        let early = x.send(.timerFired(.maxOpenWithoutInput), at: 15)
        let reacks = early.compactMap { EffectPolicy.reAckTime($0, timing: tm, flags: none) }
        t.check(reacks == [10], "an early cap timer re-acks at the original input time, not at 'now'", "\(early)")
    }

    // MARK: Slice 9: Tacquin.app (stuck-state timeout, launch detection)

    static func installedApp(_ t: Checker) {
        t.section("slice 9: Tacquin.app stuck-state timeout and launch (SPEC NOTE)")
        var a = StuckState()
        let held = [0.0, 1, 15, 30].map { a.check(held: true, generation: 3, now: 100 + $0) }
        let tripped = a.check(held: true, generation: 3, now: 130.5)
        t.check(held.allSatisfy { !$0 } && tripped, "held (gate open, frozen or hidden) for over 30 s trips; 30 s exactly does not")
        var b = StuckState()
        _ = b.check(held: true, generation: 3, now: 100)
        let freed = b.check(held: false, generation: 3, now: 120)
        let again = b.check(held: true, generation: 3, now: 125)
        let notYet = b.check(held: true, generation: 3, now: 150)
        t.check(!freed && !again && !notYet && b.since == 125, "a break resets it: 25 s after the break is not stuck")
        var c = StuckState()
        _ = c.check(held: true, generation: 3, now: 100)
        _ = c.check(held: true, generation: 4, now: 120)     // a new open between two samples
        let newOpen = c.check(held: true, generation: 4, now: 145)
        let late = c.check(held: true, generation: 4, now: 150.1)
        t.check(!newOpen && late, "back-to-back opens never add up: a new gate generation restarts the count")
        var d = StuckState()
        _ = d.check(held: true, generation: 1, now: 100)
        t.check(d.check(held: true, generation: 1, now: 98.9),
                "a clock that runs backwards past the tolerance trips (doubt fails open)")
        t.check(StuckState.limit > Timing.gateOpenLimit && StuckState.limit > Timing.m1.maxOpenWithoutInput
                    && StuckState.limit <= 60,
                "30 s: longer than the 10 s cap and the 12 s watchdog (never cuts a healthy open), at most the dev default")
        t.check(InstalledApp.isLaunch(arguments: [], inAppBundle: true)
                    && InstalledApp.isLaunch(arguments: ["-psn_0_12345"], inAppBundle: true),
                "Tacquin.app with no command (or only a -psn_ argument) is the installed app")
        t.check(!InstalledApp.isLaunch(arguments: [], inAppBundle: false)
                    && !InstalledApp.isLaunch(arguments: ["run"], inAppBundle: true)
                    && !InstalledApp.isLaunch(arguments: ["restore"], inAppBundle: true)
                    && !InstalledApp.isLaunch(arguments: ["-psn_0_1", "run"], inAppBundle: true),
                "the CLI (no bundle) and any command from inside the bundle keep today's behaviour")
    }

    // MARK: Summaries

    static func stats(_ t: Checker) {
        t.section("run summaries (observe fires per hour, canary R16, callback budget)")
        t.check(Percentile.of(Array(1...100).map(Double.init), 0.95) == 95 && Percentile.of([], 0.95) == nil
                && Percentile.of([7], 0.95) == 7, "nearest-rank percentile")
        var h = HourlyCounter(start: 0)
        for s in [1800.0, 5400, 5800] { h.record(at: s) }
        t.check(h.buckets == [1, 2] && h.total == 3 && abs(h.rate(now: 7200) - 1.5) < 1e-9, "fires bucketed per hour; rate per hour")
        var eight = HourlyCounter(start: 0)
        for i in 0..<9 { eight.record(at: Double(i) * 3000 + 10) }
        t.check(eight.stopRule(now: 8 * 3600).hasPrefix("STOP RULE HIT") && h.stopRule(now: 7200).contains("not yet decidable"),
                "16 §3 stop rule: more than 1 fire per hour over the first 8 h")
        var eightOK = HourlyCounter(start: 0)
        for i in 0..<8 { eightOK.record(at: Double(i) * 3600 + 10) }
        t.check(!eightOK.stopRule(now: 9 * 3600).hasPrefix("STOP"), "8 fires in 8 h is within the rule")
        var m = ActivationMatcher()
        let none = m.activation(at: 5)
        m.mouseDown(at: 10)
        t.check(!none.within && m.activation(at: 10.5).within && !m.activation(at: 11.2).within,
                "an app activation is 'after a click' only within 1 s of the last mouse-down")
        let map = ShellConfig().padMap
        let (nx, ny) = F.pos(45, 20)
        let pressC = ClickProbe.probe(state(10.3, [PadContact(id: 1, xMM: Float(nx), yMM: Float(ny), downAt: 10.2, travelMM: 0, resting: false)]),
                                      eventArrival: 10.305, gateOpenedAt: 10, map: map)
        let tapLift = PadLift(device: 0, id: 2, xMM: Float(nx), yMM: Float(ny), downAt: 10.5, liftedAt: 10.56, travelMM: 0)
        let tapC = ClickProbe.probe(state(10.57, [], lift: tapLift), eventArrival: 10.6, gateOpenedAt: 10, map: map)
        let noneC = ClickProbe.probe(nil, eventArrival: 10.7, gateOpenedAt: 10, map: map)
        let lifts = [
            tapLift,                                                                            // clicked: excluded
            PadLift(device: 0, id: 3, xMM: 0, yMM: 0, downAt: 10.8, liftedAt: 10.845, travelMM: 0),  // 45 ms, no click
            PadLift(device: 0, id: 4, xMM: 0, yMM: 0, downAt: 10.9, liftedAt: 11.0, travelMM: 0),    // 100 ms, no click
            PadLift(device: 0, id: 5, xMM: 0, yMM: 0, downAt: 9.0, liftedAt: 10.01, travelMM: 0),    // down before the open
        ]
        let s = CanarySummary(clicks: [pressC, tapC, noneC], lifts: lifts, gateOpenTimes: [10])
        t.check(s.swallowedLeftDowns == 3 && s.presses == 1 && s.tapClicks == 1 && s.noContact == 1 && s.tapClickShare == 0.5
                && near(s.shortestNoClickTouch, 0.045) && near(s.maxFrameGap, 0.03),
                "canary: tap-click share 50%, shortest eligible touch with no click 45 ms, max gap 30 ms", "\(s)")
        var lh = LatencyHistogram()
        for _ in 0..<99 { lh.record(0.000_1) }
        lh.record(0.002)
        t.check(near(lh.quantile(0.99), 0.000_11) && near(lh.quantile(1.0), 0.002_01) && LatencyHistogram().quantile(0.99) == nil,
                "callback histogram: p99 from 10 µs buckets")
        var big = LatencyHistogram()
        big.record(0.5)
        t.check(big.quantile(0.99) == .infinity, "a callback over 5 ms reports as over budget (infinity), never as fast")
    }

    // MARK: Platform data structures (atomics only)

    static func gate(_ t: Checker) {
        t.section("Gate (13 §3 atomics)")
        let g = Gate()
        t.check(!g.isOpen && g.view.open == false, "starts closed")
        let g1 = g.openIfClosed(at: 10)
        let again = g.openIfClosed(at: 10.1)
        t.check(g1 == 1 && again == nil && g.isOpen(generation: 1) && g.openedAt == 10,
                "the Touch thread opens a new generation only when closed; a tap while open opens nothing")
        let v = g.view
        t.check(v.open && !v.acked && WatchdogRules.check(v, now: 10.3) == .closeNotAcknowledged,
                "an unacknowledged open is due for row 1 at 300 ms")
        t.check(!g.acknowledge(generation: 7, at: 10.01) && g.acknowledge(generation: 1, at: 10.01) && g.view.acked
                && g.view.lastAckAt == 10.01, "only the open generation can be acknowledged")
        t.check(!g.close(generation: 2) && g.isOpen && g.close(generation: 1) && !g.isOpen && !g.close(),
                "the watchdog closes only its own generation; closing is idempotent")
        let g2 = g.openIfClosed(at: 20)
        t.check(g2 == 2 && !g.view.acked && g.view.lastAckAt == 0 && !g.acknowledge(generation: 1, at: 20.01),
                "a new open starts unacknowledged; a stale acknowledgement is ignored")
        g.close()
        t.check(!g.acknowledge(generation: 2, at: 20.02), "a closed gate cannot be acknowledged")
    }

    /// Owner's report 2026-11-15 ("closes and immediately re-opens"; run log generations 2→4 and 20→22): a scroll closed
    /// the gate between a tap's first contact and its last lift, and that tap then opened a new HUD.
    static func tapOwnership(_ t: Checker) {
        t.section("Tap ownership: a tap begun before the gate closed opens nothing")
        t.check(TapOwnership.mayOpen(tapStart: 2.0, lastClose: 1.9) && !TapOwnership.mayOpen(tapStart: 1.9, lastClose: 2.0)
                && !TapOwnership.mayOpen(tapStart: 2.0, lastClose: 2.0),
                "a tap may open only if it began after the last close; a tie opens nothing")
        let g = Gate()
        let hud = g.openIfClosed(at: MachClock.now(), tapStart: MachClock.now())
        // Order 1: the fingers land on the open HUD, a scroll closes the gate, then the tap's last lift fires.
        let landed = MachClock.now()
        let byScroll = g.close()
        let stamp = g.closedAt
        let fire = g.openIfClosed(at: MachClock.now(), tapStart: landed)
        t.check(hud == 1 && byScroll && stamp >= landed && fire == nil && !g.isOpen && g.generation == 1,
                "scroll then fire: the tap begun on the closed HUD opens no new gate (no re-open)")
        t.check(!g.close() && g.closedAt == stamp, "closing a closed gate (Main's closeGate after Input's) keeps the stamp")
        // Order 2: a tap after that close opens; the next tap's fire comes while open (it is that HUD's), then a scroll.
        let next = g.openIfClosed(at: MachClock.now(), tapStart: stamp + 0.001)
        let fire2 = g.openIfClosed(at: MachClock.now(), tapStart: MachClock.now())
        let byScroll2 = g.close()
        t.check(next == 2 && fire2 == nil && byScroll2 && !g.isOpen && g.generation == 2,
                "fire then scroll: a tap begun after the close opens; one fired while open opens nothing; the scroll closes")
        t.check(!ListenRouter.scrollMoves(0, 0, 0, 0, 0, 0) && ListenRouter.scrollMoves(0, 0, 0, 0.25, 0, 0)
                && ListenRouter.scrollMoves(0, 0, 0, 0, 0, -1) && ListenRouter.scrollMoves(.nan),
                "scroll_close 'moved': any nonzero delta field; all zero is phase-only; NaN counts as moved")
    }

    /// Owner, 2026-12-29: no Input Monitoring. The real Input side without its taps: a made-up key count, a real gate, and Main never answering.
    static func keys(_ t: Checker) {
        t.section("keys: any press while the ring is open closes it, told from macOS's count of presses alone")
        t.check(!ListenRouter.keyPressed(count: 7, atOpen: 7) && ListenRouter.keyPressed(count: 8, atOpen: 7) && ListenRouter.keyPressed(count: 90, atOpen: 7),
                "a press is a count that is no longer the one at the open")
        t.check(ListenRouter.keyPressed(count: 0, atOpen: .max) && ListenRouter.keyPressed(count: 2, atOpen: .max - 1) && !ListenRouter.keyPressed(count: .max, atOpen: .max),
                "the count wraps round: still a press")

        final class Fake: Sendable {
            let count = Atomic<UInt32>(.max), reads = Atomic<Int>(0)
            let posted = Mutex<[ShellEvent]>([])
        }
        let f = Fake(), gate = Gate()
        let input = EventTapThread(gate: gate, ring: FrameRing(), engine: .shared, posts: .init(
            mouseDown: { _, _, _ in }, listened: { e in f.posted.withLock { $0.append(e) } }, forcedClose: { _ in }, dragEnded: {}),
            keyDowns: { f.reads.add(1, ordering: .relaxed); return f.count.load(ordering: .acquiring) })
        func press() { f.count.wrappingAdd(1, ordering: .releasing) }          // wraps, as the first one here does
        func posted() -> [ShellEvent] { f.posted.withLock { $0 } }
        /// As Touch and then Main do.
        func open() {
            let now = MachClock.now()
            if let g = gate.openIfClosed(at: now) { gate.acknowledge(generation: g, at: now) }
            input.setListening(true)
        }
        press()
        input.keyCheck()
        t.check(f.reads.load(ordering: .relaxed) == 0 && posted().isEmpty, "ring closed: the count is not even read")
        f.count.store(.max, ordering: .releasing)
        open()
        input.keyCheck()
        t.check(gate.isOpen && posted().isEmpty, "keys from before the open do not close it")
        press()
        input.keyCheck()
        t.check(!gate.isOpen, "a key: the gate is closed when the check returns, with Main not asked")
        t.check(posted() == [.otherKeyDown], "Main is told once, and only that it was a key", "\(posted())")
        press()
        input.keyCheck()
        t.check(posted().count == 1, "the next keys go unread")
        open()
        input.keyCheck()
        t.check(gate.isOpen && posted().count == 1, "the next open starts from the count as it is then")
        press()
        input.watchdogCheck(now: MachClock.now())
        t.check(!gate.isOpen && posted().count == 2, "the same look comes with every mouse event before it is routed, so a click after a key is the app's")

        // The timer alone, on a run loop of its own: it idles at 200 ms while the ring is closed, and an open must not wait for that.
        let ready = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            input.startWatchdogTimer(on: CFRunLoopGetCurrent())
            ready.signal()
            CFRunLoopRun()
        }
        ready.wait()
        var waits: [Double] = []
        for _ in 0..<5 {
            Thread.sleep(forTimeInterval: 0.21)                        // back on the slow cadence
            open()
            Thread.sleep(forTimeInterval: 0.04)                        // past the first look, into the 25 ms beat
            press()
            let from = MachClock.now()
            while gate.isOpen, MachClock.now() - from < 1 { usleep(500) }
            waits.append((MachClock.now() - from) * 1000)
        }
        input.stop()
        t.check(waits.sorted()[2] < 50, "a key soon after the open: closed by the timer within its 25 ms, not the closed ring's 200", "ms: \(waits)")
    }

    static func frameRing(_ t: Checker) {
        t.section("FrameRing (13 §3 seqlock ring) and SPSC rings")
        let r = FrameRing()
        t.check(r.read() == nil, "empty ring reads nothing")
        for i in 0..<40 { r.publish(PadFrameState(arrival: 1.0 + Double(i) * 0.01, device: 0)) }
        let newest = r.read()
        let before = r.read(atOrBefore: 1.305)
        let tooOld = r.read(atOrBefore: 1.0)
        t.check(near(newest?.arrival, 1.39) && near(before?.arrival, 1.30) && tooOld == nil,
                "newest state; newest at or before a time; nothing older than the ring holds")
        let s = SPSCRing<TouchFire>(capacity: 4, blank: .blank)
        for i in 0..<6 { s.push(TouchFire(device: 0, arrival: Double(i), openedGate: false, generation: 0, disarmed: false)) }
        var got: [Double] = []
        s.drain { got.append($0.arrival) }
        t.check(got == [0, 1, 2, 3] && s.dropped.load(ordering: .relaxed) == 2, "SPSC ring keeps order and drops when full, never blocks")
    }
}

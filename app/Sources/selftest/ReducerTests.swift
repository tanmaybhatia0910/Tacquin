// Scripted sessions through ShellReducer with explicit timestamps (seconds). Every session opens at t = 10.
import ShellCore
import TapCore

enum ReducerTests {
    static func run(_ t: Checker) {
        inputRules(t)
        diagram(t)
        degraded(t)
        dwell(t)
        idle(t)
        ackWindow(t)
        preview(t)
        deadZone(t)
        ambiguous(t)
        quitAtLevel2(t)
        reResolve(t)
        pins(t)
        cardsAndStale(t)
        robustness(t)
    }

    static let closeInputs: [(String, ShellEvent, CloseReason)] = [
        ("Escape", .escapeKey, .escape),
        ("other key", .otherKeyDown, .otherKey),
        ("scroll", .scroll, .scroll),
        ("app switch", .system(.appSwitch), .system(.appSwitch)),
        ("Space change", .system(.spaceChange), .system(.spaceChange)),
        ("sleep", .system(.sleep), .system(.sleep)),
        ("screen lock", .system(.screenLock), .system(.screenLock)),
    ]

    static func closedCleanly(_ x: Session, _ reason: CloseReason) -> Bool {
        x.phase == .closed && hidden(x.fx) == reason && x.fx.contains(.closeGate) && x.fx.contains(.releasePointer)
    }

    // MARK: 11 §2 rows (= 15 §5 C1–C12)

    static func inputRules(_ t: Checker) {
        t.section("11 §2 input rules (15 §5 C1-C12)")
        do {
            var x = Session.open()
            let fx = x.click(sector: 1, at: 10.3)
            let gate = index(fx) { $0 == .closeGate }, rel = index(fx) { $0 == .releasePointer }
            let fire = index(fx) { if case .fire = $0 { return true }; return false }
            t.check(fired(fx) == .openPin(bundleID: "com.apple.finder") && x.phase == .closed && hidden(fx) == .fired
                    && afterimage(fx) == 1 && gate >= 0 && rel >= 0 && gate < fire && rel < fire,
                    "C1 left click, one contact, live leaf (NE = pin 1): fires once, closes same step, afterimage NE",
                    "\(fx)")
        }
        do {
            var x = Session.open()
            let fx = x.click(sector: 2, at: 10.3)
            t.check(x.phase == .l2Ring(.apps) && fired(fx) == nil && hidden(fx) == nil && fx.contains(.render),
                    "C2 same on a branch (E): descends to level 2, HUD stays", "\(x.phase) \(fx)")
        }
        do {
            // C3, strictly: the pad already shows the same contact, so the click changes nothing at all.
            var x = Session.open()
            let pad = F.one(45, 4, downAt: 10.2)
            x.send(.pad(pad), at: 10.3)
            let before = x.s
            let fx = x.send(.leftMouseDown(pad), at: 10.31)
            t.check(fx == [.pulseHub] && x.s == before, "C3 click in the dead zone: inert, hub pulse, state unchanged", "\(fx)")
        }
        do {
            var x = Session.open(pins: F.pins(3))
            let pad = F.one(F.axis(7), downAt: 10.2)
            x.send(.pad(pad), at: 10.3)
            let before = x.s
            let fx = x.send(.leftMouseDown(pad), at: 10.31)
            t.check(x.s.slotLiveness[7] == .dimmed && fx == [.pulseHub] && x.s == before,
                    "C3 click on a dimmed sector (NW, only 3 pins): inert, state unchanged", "\(fx)")
        }
        do {
            var x = Session.open(object: nil)
            let pad = F.one(F.axis(4), downAt: 10.0)
            x.send(.pad(pad), at: 10.05)
            let before = x.s
            let fx = x.send(.leftMouseDown(pad), at: 10.06)
            t.check(x.s.slotLiveness[4] == .resolving && fx == [.pulseHub] && x.s == before,
                    "C3 click on a resolving sector (S at 60 ms): inert, state unchanged", "\(fx)")
        }
        do {
            var x = Session.open()
            let two = PadSnapshot(touching: 2, active: [F.contact(45, downAt: 10.1), F.contact(135, id: 2, downAt: 10.1)])
            x.send(.pad(two), at: 10.3)
            let before = x.s
            let fx = x.send(.leftMouseDown(two), at: 10.31)
            t.check(fx == [.pulseHub] && x.s == before, "C3 click with two active contacts: inert, state unchanged", "\(fx)")
        }
        do {
            var ok = true
            var states: [String] = []
            for setup in 0..<4 {
                var x = Session.open()
                if setup == 1 { x.click(sector: 2, at: 10.3) }                       // L2
                if setup == 2 { x.send(.timerFired(.dwell), at: 10.6) }              // bloomed
                if setup == 3 { x.send(.escapeKey, at: 10.3) }                       // closed
                for e in [ShellEvent.otherMouseDown, .mouseUp, .mouseDragged] {
                    let before = x.s
                    let fx = x.send(e, at: 10.7)
                    if !fx.isEmpty || x.s != before { ok = false }
                }
                states.append("\(x.phase)")
            }
            t.check(ok, "C4 right/other down, any up, any drag: no effect in L1, L2, bloomed, closed", states.joined(separator: " "))
        }
        do {
            var x = Session.open()
            let fx = x.send(.pad(F.one(45, downAt: 10.2)), at: 10.3)
            let p1 = x.hud?.preview?.sector
            let fx2 = x.send(.pad(F.one(90, downAt: 10.2)), at: 10.4)
            let pointer = (fx + fx2).contains { $0 == .freezePointer || $0 == .releasePointer }
            t.check(p1 == 1 && x.hud?.preview?.sector == 2 && fx.contains(.render) && !pointer && x.phase == .l1Compass,
                    "one finger resting, then sliding: preview lights NE then E; no pointer effect, state stays L1",
                    "\(String(describing: p1)) \(fx)")
        }
        do {
            var x = Session.open()
            x.click(sector: 2, at: 10.3)
            let fx = x.send(.threeFingerTap(F.ctx(9)), at: 10.5)
            t.check(x.phase == .l1Compass && near(started(fx, .dwell), 11.1) && hidden(fx) == nil,
                    "C5 three-finger tap at level 2: back to level 1, dwell restarts", "\(fx)")
        }
        do {
            var x = Session.open()
            x.send(.threeFingerTap(F.ctx(9)), at: 10.5)
            t.check(closedCleanly(x, .threeFingerTap), "C6 three-finger tap at level 1: closes", "\(x.fx)")
        }
        for (i, (name, e, reason)) in closeInputs.enumerated() {
            var x = Session.open()
            x.send(e, at: 10.4)
            let label = ["C7", "C8", "C9", "C10", "C10", "C10", "C10"][i]
            t.check(closedCleanly(x, reason), "\(label) \(name): closes", "\(x.fx)")
        }
        do {
            var x = Session.open()
            x.send(.timerFired(.idleClose), at: 14.0)
            t.check(closedCleanly(x, .idle), "C11 no contact for idleClose (4 s): closes", "\(x.fx)")
        }
        do {
            var x = Session.open()
            x.click(sector: 1, at: 10.3)
            let before = x.s
            let fx = x.send(.mouseUp, at: 10.38)
            t.check(fx.isEmpty && x.s == before && x.phase == .closed, "C12 mouse-up after the HUD closed: no effect, nothing reopens")
        }
        // The "Reaches the app behind?" column.
        let routes: [(ShellEvent, Routing)] = [
            (.leftMouseDown(.empty), .swallow), (.otherMouseDown, .swallow), (.mouseUp, .swallow), (.mouseDragged, .swallow),
            (.pad(.empty), .swallow), (.threeFingerTap(F.ctx(1)), .swallow), (.escapeKey, .pass),
            (.otherKeyDown, .pass), (.scroll, .pass), (.system(.appSwitch), .notAnInput), (.timerFired(.idleClose), .notAnInput),
        ]
        t.check(routes.allSatisfy { $0.0.routingWhileOpen == $0.1 },
                "routing column (S7 F1): clicks, ups, drags, touches and tap swallowed; Escape, other keys and scroll pass")
    }

    // MARK: 11 §10 arrows

    static func diagram(_ t: Checker) {
        t.section("11 §10 state diagram, every arrow")
        do {
            var x = Session(ShellState())
            x.send(.accessibilityChanged(granted: true), at: 9)
            let fx = x.send(.threeFingerTap(F.ctx(1)), at: 10)
            t.check(x.phase == .l1Compass && fx.contains(.freezePointer) && fx.contains(.ackOpen(generation: 1))
                    && fx.contains(.resolve(generation: 1)) && fx.contains(.fetchCards(generation: 1)),
                    "CLOSED -> L1 COMPASS on a three-finger tap (show, freeze, ack, resolve, cards)", "\(fx)")
        }
        let l1Closers: [(String, ShellEvent, CloseReason)] = [("tap", .threeFingerTap(F.ctx(5)), .threeFingerTap)] + closeInputs
        for (name, e, reason) in l1Closers {
            var x = Session.open()
            x.send(e, at: 10.4)
            t.check(closedCleanly(x, reason), "L1 COMPASS -> CLOSED on \(name)")
        }
        do {
            var x = Session.open()
            x.send(.timerFired(.idleClose), at: 14)
            t.check(closedCleanly(x, .idle), "L1 COMPASS -> CLOSED on idleClose")
        }
        do {
            var a = Session.open(), n = Session.open(), w = Session.open()
            a.click(sector: 2, at: 10.3)
            n.click(sector: 0, at: 10.3); n.answer(F.object(), at: 10.31)
            w.click(sector: 6, at: 10.3); w.answer(F.object(), at: 10.31)
            t.check(a.phase == .l2Ring(.apps) && n.phase == .l2Ring(.windows) && w.phase == .l2Ring(.more),
                    "L1 COMPASS -> L2 RING on a branch click (E apps, N windows, W more)", "\(a.phase) \(n.phase) \(w.phase)")
        }
        do {
            var x = Session.open()
            let fx = x.send(.timerFired(.dwell), at: 10.6)
            t.check(x.phase == .l1Bloomed && fx.contains(.render), "L1 COMPASS -> L1 BLOOMED after dwell with no commit")
        }
        do {
            var x = Session.open()
            x.click(sector: 2, at: 10.3)
            x.send(.threeFingerTap(F.ctx(5)), at: 10.5)
            let early = x.send(.timerFired(.dwell), at: 10.6)
            x.send(.timerFired(.dwell), at: 11.1)
            t.check(x.phase == .l1Bloomed && early == [.startTimer(.dwell, deadline: 11.1)],
                    "L2 RING -> L1 COMPASS on a tap; dwell restarts (blooms 600 ms after the step back)", "\(early)")
        }
        do {
            var x = Session.open()
            let fx = x.click(sector: 3, at: 10.2)
            t.check(x.phase == .closed && fired(fx) == .openPin(bundleID: "com.apple.Safari"), "L1 COMPASS -> FIRE -> CLOSED (SE leaf)")
        }
        do {
            var x = Session.open()
            x.send(.timerFired(.dwell), at: 10.6)
            let fx = x.click(sector: 5, at: 11.0)
            t.check(x.phase == .closed && fired(fx) == .openPin(bundleID: "com.apple.Notes"), "L1 BLOOMED -> FIRE -> CLOSED (SW leaf)")
        }
        do {
            var x = Session.open()
            x.click(sector: 2, at: 10.3)
            let fx = x.click(sector: 0, at: 10.5)
            t.check(x.phase == .closed && fired(fx) == .openPin(bundleID: "com.apple.mail") && afterimage(fx) == 0,
                    "L2 RING -> FIRE -> CLOSED (E ring, N = pin 5)", "\(fx)")
        }
        do {
            var x = Session.open()
            x.send(.timerFired(.dwell), at: 10.6)
            x.click(sector: 2, at: 11.0)
            t.check(x.phase == .l2Ring(.apps) && x.hud?.bloomed == false, "L1 BLOOMED -> L2 RING on a branch click")
        }
        for (name, e, reason) in l1Closers {
            var x = Session.open()
            x.send(.timerFired(.dwell), at: 10.6)
            x.send(e, at: 11.0)
            t.check(closedCleanly(x, reason), "L1 BLOOMED -> CLOSED on \(name)")
        }
        do {
            var x = Session.open()
            x.send(.timerFired(.dwell), at: 10.6)
            x.send(.timerFired(.idleClose), at: 20.0)
            t.check(closedCleanly(x, .idle), "L1 BLOOMED -> CLOSED on idleClose (10 s)")
        }
        for (name, e, reason) in closeInputs {
            var x = Session.open()
            x.click(sector: 2, at: 10.3)
            x.send(e, at: 10.5)
            t.check(closedCleanly(x, reason), "L2 RING -> CLOSED on \(name)")
        }
        do {
            var x = Session.open()
            x.click(sector: 2, at: 10.3)
            x.send(.pad(F.liftedPad), at: 10.35)
            x.send(.timerFired(.idleClose), at: 14.35)
            t.check(closedCleanly(x, .idle), "L2 RING -> CLOSED on idleClose (4 s after the last lift)")
        }
        do {
            var ok = true
            for setup in 0..<3 {
                var x = Session.open()
                if setup == 1 { x.send(.timerFired(.dwell), at: 10.6) }
                if setup == 2 { x.click(sector: 2, at: 10.3) }
                let pad = F.one(45, 3, downAt: 10.65)
                x.send(.pad(pad), at: 10.7)
                let before = x.s
                let fx = x.send(.leftMouseDown(pad), at: 10.71)
                if fx != [.pulseHub] || x.s != before { ok = false }
            }
            t.check(ok, "inert click in L1 COMPASS, L1 BLOOMED and L2 RING: state unchanged, hub pulse")
        }
        do {
            var x = Session.open()
            x.click(sector: 1, at: 10.3)
            let fx = x.send(.threeFingerTap(F.ctx(2)), at: 10.35)
            t.check(x.phase == .l1Compass && x.hud?.generation == 2 && fx.contains(.ackOpen(generation: 2)),
                    "FIRE holds no state: a tap during the 90 ms afterimage opens a fresh HUD at once")
        }
    }

    // MARK: degraded states

    static func degraded(_ t: Checker) {
        t.section("degraded states (11 §10)")
        do {
            var x = Session.open()
            var renders = 0
            for id in CardID.allCases {
                if x.send(.cardResult(generation: 1, id, .failed), at: 10.1).contains(.render) { renders += 1 }
            }
            let liveBefore = x.s.slotLiveness
            x.send(.timerFired(.dwell), at: 10.6)
            let allDead = CardID.allCases.allSatisfy { x.hud?.cards[$0] == .failed }
            t.check(x.phase == .l1Bloomed && allDead && renders == 0 && x.s.slotLiveness == liveBefore,
                    "ALL CARDS DEAD: L1 BLOOMED still shows (titles + empty state); compass liveness unaffected")
            var y = x
            let fx = y.click(sector: 7, at: 11.0)
            t.check(fired(fx) == .openPin(bundleID: "com.apple.TextEdit"), "ALL CARDS DEAD: a corner still fires")
            x.click(sector: 0, at: 11.0); x.answer(F.object(), at: 11.01)
            x.click(sector: 1, at: 11.3)
            let w = x.answer(F.object(), at: 11.31)
            t.check(fired(w) == .raiseWindow(app: F.app().identity, window: F.windows[1]),
                    "ALL CARDS DEAD: N then window 2 still raises its window", "\(w)")
        }
        do {
            var x = Session.open(object: nil)
            x.send(.objectResolved(generation: 1, .unreadable(.axError)), at: 10.03)
            let l = x.s.slotLiveness
            let nsw = [0, 4, 6].allSatisfy { l[$0] == .dimmed }
            let live = [1, 2, 3, 5, 7].allSatisfy { l[$0] == .live }
            var inert = true
            for s in [0, 4, 6] {
                var y = x
                let fx = y.click(sector: s, at: 10.3)
                if !fx.contains(.pulseHub) || fired(fx) != nil || y.phase != .l1Compass { inert = false }
            }
            var z = x
            let fx = z.click(sector: 1, at: 10.3)
            t.check(x.s.hub == .unreadable && nsw && live && l.count == 8 && inert && fired(fx) != nil,
                    "OBJECT UNREADABLE: N, S, W dimmed and inert; hub 'unreadable'; corners and E live; never an empty wheel",
                    "\(l)")
        }
        do {
            var x = Session.open(object: nil)
            x.send(.timerFired(.resolve), at: 10.15)
            let late = x.send(.objectResolved(generation: 1, F.object()), at: 10.16)
            t.check(x.hud?.resolution == .unreadable(.timeout) && late.isEmpty && x.s.hub == .unreadable,
                    "OBJECT UNREADABLE by deadline: not returned in 150 ms -> unreadable; the late answer is dropped")
            var y = Session.open(object: nil)
            y.send(.objectResolved(generation: 1, F.object()), at: 10.149)
            var z = Session.open(object: nil)
            z.send(.objectResolved(generation: 1, F.object()), at: 10.151)
            t.check(y.hud?.resolution == .resolved(F.object()) && z.hud?.resolution == .unreadable(.timeout),
                    "resolution at 149 ms is used; one processed at 151 ms (before the timer event) counts as late")
        }
        do {
            let own = Session.open(object: F.object(F.app(own: true)))
            let bg = Session.open(object: F.object(F.app(regular: false)))
            let ok = [own, bg].allSatisfy { x in [0, 4, 6].allSatisfy { x.s.slotLiveness[$0] == .dimmed } && x.s.hub == .unreadable }
            t.check(ok, "the HUD's own panel and a non-regular process: N, S, W dimmed, hub 'unreadable' (12 §2 steps 5, 7)")
        }
        do {
            let x = Session.open(object: .empty)
            let l = x.s.slotLiveness
            t.check(x.s.hub == .desktop && [0, 4, 6].allSatisfy { l[$0] == .dimmed } && [1, 2, 3, 5, 7].allSatisfy { l[$0] == .live },
                    "empty desktop (the rehearsed default): N, S, W dim; corners and E stay live", "\(l)")
        }
        do {
            var x = Session(ShellState())
            x.send(.pinsChanged(F.pins()), at: 9)
            let fx = x.send(.threeFingerTap(F.ctx(1)), at: 10)
            t.check(x.phase == .closed && fx == [.closeGate, .permissionNeeded],
                    "NO ACCESSIBILITY: the HUD does not open; the gate is closed again; the explanation is asked for", "\(fx)")
            x.send(.accessibilityChanged(granted: true), at: 11)
            x.send(.threeFingerTap(F.ctx(2)), at: 12)
            let opened = x.phase == .l1Compass
            let rv = x.send(.accessibilityChanged(granted: false), at: 12.5)
            let fx2 = x.send(.threeFingerTap(F.ctx(3)), at: 13)
            var z = Session(ShellState())
            let quiet = [z.send(.accessibilityChanged(granted: false), at: 1), z.send(.accessibilityChanged(granted: false), at: 6)]
            t.check(quiet.allSatisfy(\.isEmpty), "repeated 'not granted' reports while closed do nothing (no repeated prompt)")
            t.check(opened && hidden(rv) == .accessibilityRevoked && rv.contains(.closeGate) && rv.contains(.releasePointer)
                    && rv.contains(.permissionNeeded) && fx2 == [.closeGate, .permissionNeeded] && x.phase == .closed,
                    "NO ACCESSIBILITY: revoked while open -> closes at once, pointer freed; later taps do not open", "\(rv)")
        }
    }

    // MARK: dwell

    static func dwell(_ t: Checker) {
        t.section("dwell boundary (600 ms; one 1 ms tick either side)")
        do {
            var x = Session.open()
            let early = x.send(.timerFired(.dwell), at: 10.599)
            let wasCompass = x.phase == .l1Compass
            x.send(.timerFired(.dwell), at: 10.600)
            var y = Session.open()
            y.send(.timerFired(.dwell), at: 10.601)
            t.check(wasCompass && early == [.startTimer(.dwell, deadline: 10.6)] && x.phase == .l1Bloomed && y.phase == .l1Bloomed,
                    "599 ms: no bloom (timer re-armed); 600 ms: blooms; 601 ms: blooms", "\(early)")
        }
        do {
            var x = Session.open()
            x.click(sector: 1, at: 10.599)
            let fx = x.send(.timerFired(.dwell), at: 10.600)
            t.check(x.phase == .closed && fx.isEmpty, "a commit at 599 ms wins: the dwell timer at 600 ms does nothing")
        }
        do {
            var x = Session.open()
            x.send(.leftMouseDown(F.one(45, 3, downAt: 10.25)), at: 10.3)
            let deadline = x.hud?.dwellDeadline
            x.send(.timerFired(.dwell), at: 10.6)
            t.check(near(deadline, 10.6) && x.phase == .l1Bloomed, "an inert click is not a commit: bloom still at 600 ms")
        }
        do {
            var x = Session.open()
            x.click(sector: 2, at: 10.3)
            let fx = x.send(.timerFired(.dwell), at: 10.6)
            x.send(.threeFingerTap(F.ctx(4)), at: 11.0)
            let e = x.send(.timerFired(.dwell), at: 11.599)
            let wasCompass = x.phase == .l1Compass
            x.send(.timerFired(.dwell), at: 11.600)
            t.check(fx.isEmpty && !e.contains(.render) && wasCompass && x.phase == .l1Bloomed,
                    "level-2 rings do not bloom; back at level 1 the dwell runs again from the step back")
        }
        t.check(Timing.dwell(fromFastPathP95: 0.2) == 0.35 && near(Timing.dwell(fromFastPathP95: 0.5), 0.55)
                && Timing.dwell(fromFastPathP95: 1.2) == 0.9, "dwell rule: p95 + 50 ms, clamped to 350-900 ms (11 §5)")
    }

    // MARK: idleClose

    static func idle(_ t: Checker) {
        t.section("idleClose (4 s compass, 10 s bloomed, paused by a finger)")
        do {
            var x = Session.open()
            let early = x.send(.timerFired(.idleClose), at: 13.999)
            let open = x.phase != .closed
            x.send(.timerFired(.idleClose), at: 14.0)
            t.check(open && early == [.startTimer(.idleClose, deadline: 14.0)] && hidden(x.fx) == .idle,
                    "compass: open at 3.999 s, closed at 4.000 s", "\(early)")
        }
        do {
            var x = Session.open()
            let bloom = x.send(.timerFired(.dwell), at: 10.6)
            x.send(.timerFired(.idleClose), at: 14.0)
            let at4 = x.phase
            x.send(.timerFired(.idleClose), at: 19.999)
            let at9 = x.phase
            x.send(.timerFired(.idleClose), at: 20.0)
            t.check(near(started(bloom, .idleClose), 20.0) && at4 == .l1Bloomed && at9 == .l1Bloomed && hidden(x.fx) == .idle,
                    "bloomed: limit becomes 10 s; open at 4 s and 9.999 s, closed at 10 s", "\(bloom)")
        }
        do {
            var x = Session.open()
            let down = x.send(.pad(F.one(45, downAt: 13.0)), at: 13.0)
            let at4 = x.send(.timerFired(.idleClose), at: 14.0)
            x.send(.pad(F.one(60, downAt: 13.0)), at: 15.0)
            let lift = x.send(.pad(F.liftedPad), at: 16.0)
            let at7 = x.send(.timerFired(.idleClose), at: 17.0)
            let stillOpen = x.phase == .l1Compass
            x.send(.timerFired(.idleClose), at: 20.0)
            t.check(down.contains(.stopTimer(.idleClose)) && at4.isEmpty && near(started(lift, .idleClose), 20.0)
                    && at7 == [.startTimer(.idleClose, deadline: 20.0)] && stillOpen && hidden(x.fx) == .idle,
                    "pause: finger on at 3 s holds it open past 4 s; after the lift at 6 s it closes 4 s later (10 s)",
                    "\(down) \(at4) \(lift) \(at7)")
        }
        // S7 F2 (docs/16 §3 change 2): only an eligible contact (down at or after the open, not resting) pauses
        // idleClose. A parked thumb (touching, not active) or a finger down before the open does not.
        let thumb = PadSnapshot(touching: 1, active: [])
        // An eligible finger held in the dead zone (no preview, no commit): it holds idleClose off.
        let held = PadSnapshot(touching: 1, active: [F.contact(0, 3, id: 9, downAt: 10.1)])
        do {
            var x = Session.open()
            let fx = x.send(.pad(thumb), at: 10.0)
            x.send(.timerFired(.idleClose), at: 14)
            t.check(!fx.contains(.stopTimer(.idleClose)) && closedCleanly(x, .idle),
                    "F2: a parked contact (resting, not active) does not pause idleClose: closed at 4 s", "\(fx)")
        }
        do {
            var x = Session.open()
            let fx = x.send(.pad(F.one(90, downAt: 9.5)), at: 10.2)
            x.send(.timerFired(.idleClose), at: 14)
            t.check(!fx.contains(.stopTimer(.idleClose)) && closedCleanly(x, .idle),
                    "F2: an active contact that was down before the open does not pause idleClose", "\(fx)")
        }
        do {
            var x = Session.open()
            let fx = x.send(.pad(held), at: 10.1)
            let at4 = x.send(.timerFired(.idleClose), at: 14)
            let early = x.send(.timerFired(.maxOpenWithoutInput), at: 19.999)
            let open = x.phase == .l1Compass
            x.send(.timerFired(.maxOpenWithoutInput), at: 20.0)
            t.check(fx.contains(.stopTimer(.idleClose)) && at4.isEmpty && early == [.startTimer(.maxOpenWithoutInput, deadline: 20.0)]
                    && open && closedCleanly(x, .maxOpenWithoutInput),
                    "eligible contact held from just after open: idleClose paused, the 10 s cap closes at exactly 10 s (before the 12 s watchdog)")
        }
        do {
            var x = Session.open()
            x.send(.pad(held), at: 10.1)
            let fx = x.send(.leftMouseDown(F.one(F.axis(2), downAt: 18.99, resting: 1)), at: 19.0)
            x.send(.timerFired(.maxOpenWithoutInput), at: 20.0)
            x.send(.timerFired(.maxOpenWithoutInput), at: 28.999)
            let open = x.phase == .l2Ring(.apps)
            x.send(.timerFired(.maxOpenWithoutInput), at: 29.0)
            t.check(near(started(fx, .maxOpenWithoutInput), 29.0) && open && closedCleanly(x, .maxOpenWithoutInput),
                    "a level change at 9 s restarts the cap: open at 10 s and 18.999 s, closed at 19 s")
        }
        do {
            var x = Session.open()
            x.send(.pad(held), at: 10.1)
            let inert = x.send(.leftMouseDown(F.one(45, 3, downAt: 14.9, resting: 1)), at: 15.0)
            x.send(.timerFired(.maxOpenWithoutInput), at: 20.0)
            t.check(started(inert, .maxOpenWithoutInput) == nil && closedCleanly(x, .maxOpenWithoutInput),
                    "an inert click changes no state, so it does not restart the cap")
        }
        do {
            var x = Session.open()
            x.send(.timerFired(.dwell), at: 10.6)
            let click = x.click(sector: 2, at: 12.0)
            let lift = x.send(.pad(F.liftedPad), at: 12.05)
            x.send(.timerFired(.idleClose), at: 16.05)
            t.check(click.contains(.stopTimer(.idleClose)) && near(started(lift, .idleClose), 16.05) && hidden(x.fx) == .idle,
                    "level 2 after a bloom: 4 s from the lift that followed the branch click")
        }
        do {
            var x = Session.open()
            x.click(sector: 2, at: 10.3)
            x.send(.pad(F.liftedPad), at: 10.35)
            let fx = x.send(.threeFingerTap(F.ctx(3)), at: 12.0)
            t.check(near(started(fx, .idleClose), 16.0), "a step-back tap starts a new no-contact stretch", "\(fx)")
        }
        do {
            var x = Session.open()
            let (px, py) = F.pos(45, 3)  // dead zone: inert, but the contact is eligible
            let tapClick = PadSnapshot(touching: 0, active: [],
                                       lifted: LiftedContact(id: 4, xMM: px, yMM: py, downAt: 11.9, liftedAt: 11.95))
            let fx = x.send(.leftMouseDown(tapClick), at: 12.0)
            t.check(near(started(fx, .idleClose), 16.0) && fx.contains(.pulseHub),
                    "a click whose frame shows no contact but whose lifted contact is eligible (tap to click) counts as contact for idleClose",
                    "\(fx)")
        }
        do {
            var x = Session.open()
            let fx = x.send(.leftMouseDown(.empty), at: 12.0)
            x.send(.timerFired(.idleClose), at: 14.0)
            t.check(started(fx, .idleClose) == nil && fx.contains(.pulseHub) && closedCleanly(x, .idle),
                    "F2: a click with no eligible contact does not restart idleClose: closed at 4 s after the open", "\(fx)")
        }
        do {
            var x = Session.open()
            let fx = x.send(.leftMouseDown(F.one(45, downAt: 9.5)), at: 12.0)  // finger down since before the open
            x.send(.timerFired(.idleClose), at: 14.0)
            t.check(started(fx, .idleClose) == nil && closedCleanly(x, .idle),
                    "F2: a press by a contact that was down before the open does not hold the HUD open", "\(fx)")
        }
    }

    // MARK: the 250 ms before the open is acknowledged

    static func ackWindow(_ t: Checker) {
        t.section("click before the open is acknowledged (13 §4-§5)")
        do {
            var x = Session(ShellState())
            x.send(.accessibilityChanged(granted: true), at: 9)
            x.send(.pinsChanged(F.pins()), at: 9.5)
            let fx = x.send(.threeFingerTap(F.ctx(1)), at: 10)
            let show = index(fx) { if case .showHUD = $0 { return true }; return false }
            let freeze = index(fx) { $0 == .freezePointer }, ack = index(fx) { $0 == .ackOpen(generation: 1) }
            t.check(show == 0 && freeze == 1 && ack == 2, "open order: show panel, freeze pointer, ack gate (13 §8)", "\(fx)")
            let c = x.click(sector: 1, at: 10.1)
            t.check(Timing.ackLimit > 0.1 && fired(c) == .openPin(bundleID: "com.apple.finder"),
                    "a click 100 ms after the tap (inside the 250 ms ack window) is read normally")
        }
        do {
            var x = Session(ShellState())
            x.send(.accessibilityChanged(granted: true), at: 9)
            x.send(.pinsChanged(F.pins()), at: 9.5)
            var y = x
            let early = x.send(.leftMouseDown(F.one(45, downAt: 9.99)), at: 10.0)
            x.send(.threeFingerTap(F.ctx(1)), at: 10.001)
            y.send(.threeFingerTap(F.ctx(1)), at: 10.001)
            t.check(early.isEmpty && x.s == y.s,
                    "a swallowed click that reaches Main before the open: no effect, and the open is unaffected")
        }
        do {
            var x = Session.open(object: nil)
            x.send(.gateForcedClosed(.openNotAcknowledged), at: 10.25)
            let ok = closedCleanly(x, .gateForced(.openNotAcknowledged))
            let after = x.click(sector: 1, at: 10.3)
            t.check(ok && after.isEmpty, "no ack in 250 ms: Input closes the gate, the HUD closes, later clicks do nothing")
        }
    }

    // MARK: preview and hysteresis

    static func preview(_ t: Checker) {
        t.section("preview (30 ms onset) and 3° hysteresis; what is lit is what fires")
        do {
            var x = Session.open()
            x.send(.pad(F.one(45, downAt: 10.30)), at: 10.329)
            let before = x.hud?.preview
            x.send(.pad(F.one(45, downAt: 10.30)), at: 10.330)
            t.check(before == nil && x.hud?.preview?.sector == 1, "a contact down 29 ms is not previewed; at 30 ms it lights NE")
        }
        // Map A, boundary NE|E at 67.5°.
        do {
            var x = Session.open()
            x.send(.pad(F.one(45, downAt: 10.2)), at: 10.3)
            let p = F.one(67.5 + 2.9, downAt: 10.2)
            x.send(.pad(p), at: 10.4)
            let lit = x.hud?.preview?.sector
            let fx = x.send(.leftMouseDown(p), at: 10.41)
            t.check(lit == 1 && fired(fx) == .openPin(bundleID: "com.apple.finder"),
                    "map A, 2.9° past the NE|E boundary: NE stays lit, and the click fires NE (not E)", "lit \(String(describing: lit))")
        }
        do {
            var x = Session.open()
            x.send(.pad(F.one(45, downAt: 10.2)), at: 10.3)
            let p = F.one(67.5 + 3.1, downAt: 10.2)
            x.send(.pad(p), at: 10.4)
            let lit = x.hud?.preview?.sector
            x.send(.leftMouseDown(p), at: 10.41)
            t.check(lit == 2 && x.phase == .l2Ring(.apps), "map A, 3.1° past it: E lights, and the click opens E")
        }
        do {
            var x = Session.open()
            x.send(.pad(F.one(90, downAt: 10.2)), at: 10.3)
            x.send(.pad(F.one(67.5 - 2.9, downAt: 10.2)), at: 10.4)
            let a = x.hud?.preview?.sector
            x.send(.pad(F.one(67.5 - 3.1, downAt: 10.2)), at: 10.5)
            t.check(a == 2 && x.hud?.preview?.sector == 1, "coming back from E: 2.9° keeps E, 3.1° lights NE")
        }
        do {
            var x = Session.open()
            x.send(.pad(F.one(0, downAt: 10.2)), at: 10.3)
            x.send(.pad(F.one(337.5 - 2.9, downAt: 10.2)), at: 10.4)
            let a = x.hud?.preview?.sector
            x.send(.pad(F.one(337.5 - 3.1, downAt: 10.2)), at: 10.5)
            t.check(a == 0 && x.hud?.preview?.sector == 7, "across north (NW|N at 337.5°): 2.9° keeps N, 3.1° lights NW")
        }
        do {
            // The press itself skews the finger 3.1° across NE|E: the owner saw NE lit, so NE fires.
            var x = Session.open()
            x.send(.pad(F.one(45, downAt: 10.2)), at: 10.3)
            x.send(.pad(F.one(67.5 - 1, downAt: 10.2)), at: 10.4)
            let fx = x.send(.leftMouseDown(F.one(67.5 + 3.1, downAt: 10.2)), at: 10.41)
            var y = Session.open()
            y.send(.pad(F.one(45, downAt: 10.2)), at: 10.3)
            let other = y.send(.leftMouseDown(F.one(67.5 + 3.1, id: 2, downAt: 10.2)), at: 10.41)
            t.check(fired(fx) == .openPin(bundleID: "com.apple.finder") && fired(other) == nil && y.phase == .l2Ring(.apps),
                    "what is lit is what fires: a press that skews 3.1° into E fires the lit NE; a different contact uses raw geometry")
        }
        do {
            var x = Session.open()
            let fx = x.send(.leftMouseDown(F.one(67.5 + 2.9, downAt: 10.39)), at: 10.4)
            t.check(x.phase == .l2Ring(.apps) && fired(fx) == nil, "no preview showing (contact 10 ms old): raw geometry decides (E)")
        }
        do {
            let cB = ShellConfig(mapKind: .B)
            var x = Session.open(config: cB)
            let b = PadMap.boundariesB[1]
            x.send(.pad(F.one(F.axis(1, .B), downAt: 10.2, cB)), at: 10.3)
            x.send(.pad(F.one(b + 2.9, downAt: 10.2, cB)), at: 10.4)
            let a = x.hud?.preview?.sector
            x.send(.pad(F.one(b + 3.1, downAt: 10.2, cB)), at: 10.5)
            t.check(a == 1 && x.hud?.preview?.sector == 2, "map B, NE|E at \(b)°: 2.9° keeps NE, 3.1° lights E")
        }
        do {
            var x = Session.open()
            x.send(.pad(F.one(45, downAt: 10.2)), at: 10.3)
            x.send(.pad(F.one(67.5 + 2.9, id: 2, downAt: 10.39)), at: 10.4)
            let young = x.hud?.preview
            x.send(.pad(F.one(67.5 + 2.9, id: 2, downAt: 10.39)), at: 10.43)
            let grown = x.hud?.preview?.sector
            x.send(.pad(PadSnapshot(touching: 2, active: [F.contact(45, downAt: 10.2), F.contact(90, id: 3, downAt: 10.2)])), at: 10.5)
            t.check(young == nil && grown == 2 && x.hud?.preview == nil,
                    "a new contact starts its own 30 ms and lights by raw geometry (no hysteresis carried over); two contacts: no preview")
        }
    }

    // MARK: dead zone

    static func deadZone(_ t: Checker) {
        t.section("dead zone (8 mm): 7.9 mm inert, 8.0 mm selects")
        do {
            var a = Session.open(), b = Session.open()
            a.send(.pad(F.one(0, 7.9, downAt: 10.2)), at: 10.3)
            b.send(.pad(F.one(0, 8.0, downAt: 10.2)), at: 10.3)
            let pa = a.hud?.preview, pb = b.hud?.preview?.sector
            let fa = a.send(.leftMouseDown(F.one(0, 7.9, downAt: 10.2)), at: 10.31)
            let fb = b.send(.leftMouseDown(F.one(0, 8.0, downAt: 10.2)), at: 10.31)
            t.check(pa == nil && fa == [.pulseHub] && pb == 0 && fb.contains(.reResolve(generation: 1, commit: 1)),
                    "previewed: N at 7.9 mm is unlit and inert; at 8.0 mm N lights and commits", "\(fa) \(fb)")
        }
        do {
            var a = Session.open(), b = Session.open()
            let fa = a.click(sector: 0, at: 10.3, r: 7.9)
            let fb = b.click(sector: 0, at: 10.3, r: 8.0)
            t.check(fa.contains(.pulseHub) && fired(fa) == nil && a.phase == .l1Compass && fb.contains(.reResolve(generation: 1, commit: 1)),
                    "raw geometry: 7.9 mm inert, 8.0 mm N", "\(fa) \(fb)")
        }
        do {
            let exact = ShellConfig(padWidthMM: 120, padHeightMM: 74)
            var a = Session.open(config: exact), b = Session.open(config: exact)
            let fa = a.send(.leftMouseDown(F.one(90, 7.9, downAt: 10.29, exact)), at: 10.3)
            b.send(.leftMouseDown(F.one(90, 8.0, downAt: 10.29, exact)), at: 10.3)
            t.check(fa.contains(.pulseHub) && a.phase == .l1Compass && b.phase == .l2Ring(.apps),
                    "east on a 120 x 74 mm pad: 7.9 mm inert, 8.0 mm opens E")
        }
        t.check(ShellConfig(deadZoneMM: 3).deadZoneMM == 6 && ShellConfig(deadZoneMM: 20).deadZoneMM == 12,
                "r0 is clamped to 6-12 mm (11 §3.2)")
    }

    // MARK: ambiguous clicks

    static func ambiguous(_ t: Checker) {
        t.section("ambiguous and contact-less clicks (11 §3.3)")
        do {
            var x = Session.open()
            let fx = x.send(.leftMouseDown(PadSnapshot(touching: 2, active: [F.contact(45, downAt: 10.2),
                                                                               F.contact(50, id: 2, downAt: 10.2)])), at: 10.3)
            t.check(fx.contains(.pulseHub) && fired(fx) == nil && x.phase == .l1Compass, "two active contacts in NE: inert, nothing fires")
        }
        do {
            var x = Session.open()
            let fx = x.send(.leftMouseDown(F.one(45, downAt: 10.25, resting: 1)), at: 10.3)
            t.check(fired(fx) == .openPin(bundleID: "com.apple.finder"), "one active contact plus a resting thumb: the active one fires NE")
        }
        // Click contact (ruling on 11 §13.2): with no active contact, the last lifted one counts within 500 ms.
        func lifted(_ theta: Double, _ r: Double = 20, liftedAt: Double) -> PadSnapshot {
            let (x, y) = F.pos(theta, r)
            return PadSnapshot(touching: 0, active: [], lifted: LiftedContact(id: 1, xMM: x, yMM: y, downAt: liftedAt - 0.08,
                                                                              liftedAt: liftedAt))
        }
        do {
            var a = Session.open(), b = Session.open()
            let fa = a.send(.leftMouseDown(lifted(45, liftedAt: 10.3)), at: 10.33)
            let fb = b.send(.leftMouseDown(lifted(45, liftedAt: 10.3)), at: 10.8)
            t.check(fired(fa) == .openPin(bundleID: "com.apple.finder") && fired(fb) == .openPin(bundleID: "com.apple.finder"),
                    "tap to click: a contact lifted 30 ms (and exactly 500 ms) before the down commits its sector (NE)")
        }
        do {
            var x = Session.open()
            let fx = x.send(.leftMouseDown(lifted(45, liftedAt: 10.3)), at: 10.801)
            t.check(fx.contains(.pulseHub) && fired(fx) == nil && x.phase == .l1Compass, "a contact lifted 501 ms before: inert")
        }
        do {
            var x = Session.open()
            let fx = x.send(.leftMouseDown(lifted(45, 4, liftedAt: 10.3)), at: 10.33)
            t.check(fx.contains(.pulseHub) && fired(fx) == nil && x.phase == .l1Compass, "a lifted contact in the dead zone: inert")
        }
        do {
            var x = Session.open()
            x.send(.pad(F.one(45, downAt: 10.2)), at: 10.3)
            let fx = x.send(.leftMouseDown(.empty), at: 10.35)
            var y = Session.open()
            let none = y.send(.leftMouseDown(.empty), at: 10.35)
            t.check(fired(fx) == .openPin(bundleID: "com.apple.finder") && none.contains(.pulseHub) && fired(none) == nil,
                    "lit NE and an empty frame: the lit sector fires; nothing lit and no click contact: inert")
        }
        do {
            var x = Session.open()
            var two = PadSnapshot(touching: 2, active: [F.contact(45, downAt: 10.2), F.contact(50, id: 2, downAt: 10.2)])
            two.lifted = lifted(135, liftedAt: 10.29).lifted
            let fx = x.send(.leftMouseDown(two), at: 10.3)
            t.check(fx.contains(.pulseHub) && fired(fx) == nil, "two active contacts stay ambiguous whatever was lifted")
        }
        // S7 F3 (docs/16 §4): the opening tap's own fingers and contacts already resting are never eligible.
        do {
            var x = Session.open()  // opened at 10.0
            let tapFinger = lifted(45, liftedAt: 9.95)  // the opening tap lifted just before the open
            let fx = x.send(.leftMouseDown(tapFinger), at: 10.1)
            t.check(fx.contains(.pulseHub) && fired(fx) == nil && x.phase == .l1Compass,
                    "a mouse-down right after the open does not commit at the opening tap's lifted fingers")
        }
        do {
            var x = Session.open()
            let resting = F.one(45, downAt: 9.5)  // down before the open, still down
            let fx = x.send(.leftMouseDown(resting), at: 10.3)
            t.check(fx.contains(.pulseHub) && fired(fx) == nil, "a contact already down at the open is not the click contact")
        }
        do {
            var x = Session.open()
            x.send(.pad(F.one(45, downAt: 9.5)), at: 10.3)  // resting since before the open: no preview
            let fx = x.send(.leftMouseDown(F.one(45, downAt: 9.5)), at: 10.4)
            t.check(fired(fx) == nil && fx.contains(.pulseHub), "a contact down before the open lights no preview and cannot commit through it")
        }
    }

    // MARK: Quit only at level 2

    static func quitAtLevel2(_ t: Checker) {
        t.section("Quit only at level 2 (11 §4.2)")
        do {
            var quits = 0
            var outcomes: [String] = []
            for sector in 0..<8 {
                var x = Session.open()
                var fx = x.click(sector: sector, at: 10.3)
                if x.pendingID != nil { fx = x.answer(F.object(), at: 10.31) }
                if case .quit = fired(fx) { quits += 1 }
                outcomes.append("\(sector):\(fired(fx).map { String("\($0)".prefix(12)) } ?? "\(x.phase)")")
            }
            t.check(quits == 0, "no level-1 sector ever fires Quit (one click never quits)", outcomes.joined(separator: " "))
        }
        do {
            var x = Session.open()
            x.click(sector: 6, at: 10.3)
            let w = x.answer(F.object(), at: 10.31)
            let afterW = x.phase
            x.click(sector: 4, at: 10.6)
            let fx = x.answer(F.object(), at: 10.61)
            t.check(fired(w) == nil && afterW == .l2Ring(.more) && fired(fx) == .quit(F.app().identity) && x.phase == .closed,
                    "W then S: the first click only descends; the second (after re-resolve) quits", "\(fx)")
        }
        do {
            var x = Session.open(object: F.finderObject)
            x.click(sector: 6, at: 10.3)
            x.answer(F.finderObject, at: 10.31)
            let quitLive = x.s.slotLiveness[4]
            let fx = x.click(sector: 4, at: 10.6)
            var y = x
            y.click(sector: 0, at: 10.6)
            let rv = y.answer(F.finderObject, at: 10.61)
            t.check(quitLive == .dimmed && fx == [.pulseHub]
                    && fired(rv) == .revealInFinder(F.finderObject.app!.identity, bundleURL: "/System/Library/CoreServices/Finder.app"),
                    "Finder: W ▸ S (Quit) dimmed and inert; W ▸ N (Reveal) works")
        }
        do {
            var x = Session.open()
            x.click(sector: 6, at: 10.3)
            x.answer(F.object(), at: 10.31)
            x.click(sector: 0, at: 10.5)
            let fx = x.answer(F.object(), at: 10.51)
            let others = [1, 2, 3, 5, 6, 7].allSatisfy { SlotMap.slot(sector: $0, level: .two(.more)).kind == .empty }
            t.check(fired(fx) == .revealInFinder(F.app().identity, bundleURL: "/System/Applications/TextEdit.app") && others,
                    "W ▸ N reveals the bundle; the other six W ▸ slots are empty")
        }
        let irreversible = SlotMap.all.filter { $0.reversibility == .irreversible }
        t.check(irreversible.map(\.id) == [.quit] && irreversible.allSatisfy { $0.level == .two(.more) && $0.sector == 4 },
                "slot map: the only irreversible slot is Quit, at level 2 (W ▸ S)")
    }

    // MARK: re-resolve on commit (R5)

    static func reResolve(_ t: Checker) {
        t.section("commit re-resolve (11 §4.4, 12 §4)")
        do {
            var x = Session.open()
            let fx = x.click(sector: 4, at: 10.3)
            var retitled = F.object()
            retitled.window?.title = "Renamed"
            let ok = x.answer(retitled, at: 10.32)
            t.check(fx.contains(.reResolve(generation: 1, commit: 1)) && near(started(fx, .reResolve), 10.45)
                    && fired(ok) == .hide(F.app().identity),
                    "S: re-resolve with the frozen point; same app with a new window title still hides", "\(fx)")
        }
        do {
            var x = Session.open()
            x.click(sector: 4, at: 10.3)
            let fx = x.answer(F.object(F.app(launch: 2000)), at: 10.32)
            t.check(fx.contains(.pulseHub) && fired(fx) == nil && x.phase == .l1Compass,
                    "S: the app was relaunched (new launch date): inert, HUD stays")
        }
        do {
            var x = Session.open()
            x.click(sector: 4, at: 10.3)
            let to = x.send(.timerFired(.reResolve), at: 10.45)
            let late = x.send(.reResolved(generation: 1, commit: 1, F.object()), at: 10.46)
            var y = Session.open()
            y.click(sector: 4, at: 10.3)
            let lateFirst = y.answer(F.object(), at: 10.451)
            t.check(to == [.pulseHub] && late.isEmpty && lateFirst.contains(.pulseHub) && fired(lateFirst) == nil,
                    "re-resolve timeout at 150 ms: inert; the late answer is ignored, or is inert if it arrives first")
        }
        do {
            var x = Session.open()
            x.click(sector: 4, at: 10.3)
            let wrong1 = x.send(.reResolved(generation: 1, commit: 9, F.object()), at: 10.31)
            let wrong2 = x.send(.reResolved(generation: 7, commit: 1, F.object()), at: 10.31)
            let again = x.click(sector: 1, at: 10.32)
            t.check(wrong1.isEmpty && wrong2.isEmpty && again == [.pulseHub] && x.pendingID == 1,
                    "answers for another commit or open are ignored; a click while a commit is pending is inert")
            let esc = x.send(.escapeKey, at: 10.33)
            t.check(esc.contains(.stopTimer(.reResolve)) && x.phase == .closed, "Escape while a commit is pending closes and drops it")
        }
        do {
            var x = Session.open()
            x.click(sector: 0, at: 10.3); x.answer(F.object(), at: 10.31)
            let l = x.s.slotLiveness
            x.click(sector: 1, at: 10.5)
            let fx = x.answer(F.object(windows: [F.windows[1], F.windows[2]]), at: 10.51)
            t.check([0, 1, 2].allSatisfy { l[$0] == .live } && (3..<8).allSatisfy { l[$0] == .dimmed }
                    && fired(fx) == .raiseWindow(app: F.app().identity, window: F.windows[1]),
                    "N ▸ window 2 after window 1 closed: raised by id (12), never by index; slots past the list dim", "\(fx)")
        }
        do {
            var x = Session.open()
            x.click(sector: 0, at: 10.3); x.answer(F.object(), at: 10.31)
            x.click(sector: 1, at: 10.5)
            let fx = x.answer(F.object(windows: [F.windows[0], F.windows[2]]), at: 10.51)
            t.check(fx.contains(.pulseHub) && fired(fx) == nil && x.phase == .l2Ring(.windows), "N ▸ a window that is gone: inert")
        }
        do {
            let noID = [F.win(nil, "A", x: 100), F.win(nil, "B", x: 300)]
            func run(_ fresh: [WindowRef]) -> [Effect] {
                var x = Session.open(object: F.object(windows: noID))
                x.click(sector: 0, at: 10.3); x.answer(F.object(windows: noID), at: 10.31)
                x.click(sector: 1, at: 10.5)
                return x.answer(F.object(windows: fresh), at: 10.51)
            }
            var shifted = noID[1]; shifted.frame.x += 1.5
            var far = noID[1]; far.frame.x += 3
            let ok = fired(run([noID[0], shifted])) == .raiseWindow(app: F.app().identity, window: shifted)
            let gone = fired(run([noID[0], far])) == nil
            let twice = fired(run([noID[0], noID[1], noID[1]])) == nil
            t.check(ok && gone && twice, "no window id: title + frame within 2 pt matches; 3 pt does not; two matches are inert")
        }
        do {
            var x = Session.open()
            x.click(sector: 0, at: 10.3)
            let fx = x.answer(F.object(windows: []), at: 10.31)
            t.check(fx.contains(.pulseHub) && x.phase == .l1Compass, "N: the app now has no windows at commit: inert")
        }
        do {
            var x = Session.open()
            x.click(sector: 0, at: 10.3); x.answer(F.object(), at: 10.31)
            x.click(sector: 1, at: 10.5)
            let fx = x.send(.threeFingerTap(F.ctx(3)), at: 10.52)
            t.check(fx.contains(.stopTimer(.reResolve)) && x.phase == .l1Compass && x.pendingID == nil,
                    "a step-back tap drops a pending window commit")
        }
        do {
            var x = Session.open()
            let fx = x.click(sector: 1, at: 10.3)
            t.check(!fx.contains { if case .reResolve = $0 { return true }; return false } && fired(fx) != nil,
                    "corners skip re-resolve: one hop, fires at once")
        }
    }

    // MARK: pins

    static func pins(_ t: Checker) {
        t.section("pinned apps (12 §5, 15 §3)")
        do {
            let x = Session.open(pins: F.pins(3))
            let l = x.s.slotLiveness
            t.check(l[1] == .live && l[3] == .live && l[5] == .live && l[7] == .dimmed && l[2] == .dimmed,
                    "3 pins: NE, SE, SW live; NW dimmed in place; E dimmed (n <= 4)", "\(l)")
        }
        do {
            var x = Session.open(pins: F.pins(5))
            x.click(sector: 2, at: 10.3)
            let l = x.s.slotLiveness
            t.check(l[0] == .live && (1..<8).allSatisfy { l[$0] == .dimmed }, "5 pins: E live; on its ring only N (pin 5) is live")
        }
        do {
            guard case .list(var l) = F.pins() else { return }
            l[1]?.installed = false
            var x = Session.open(pins: .list(l))
            let se = x.s.slotLiveness[3]
            let fx = x.click(sector: 5, at: 10.3)
            l[1] = nil
            let y = Session.open(pins: .list(l))
            t.check(se == .dimmed && fired(fx) == .openPin(bundleID: "com.apple.Notes") && y.s.slotLiveness[3] == .dimmed,
                    "pin 2 uninstalled (or a gap): SE dims, and pin 3 stays on SW (nothing shifts)")
        }
        do {
            let x = Session.open(pins: .unreadable)
            let l = x.s.slotLiveness
            t.check(x.phase == .l1Compass && x.s.dockUnreadable && [1, 2, 3, 5, 7].allSatisfy { l[$0] == .dimmed }
                    && [0, 4, 6].allSatisfy { l[$0] == .live }, "Dock unreadable: HUD still opens; pins and E dim; N, S, W follow the object")
        }
        do {
            var x = Session.open(pins: .unreadable, object: .empty)
            var inert = true
            for s in 0..<8 {
                var y = x
                let fx = y.click(sector: s, at: 10.3)
                if !fx.contains(.pulseHub) || fired(fx) != nil || y.phase != .l1Compass { inert = false }
            }
            x.send(.timerFired(.dwell), at: 10.6)
            t.check(x.s.slotLiveness.count == 8 && !x.s.slotLiveness.contains(.live) && x.s.hub == .desktop && x.s.dockUnreadable && inert,
                    "nothing live (Dock unreadable, empty desktop): still opens with 8 dimmed slots and a reason; all clicks inert")
        }
        do {
            var x = Session(ShellState())
            let fx = x.send(.pinsChanged(F.pins(14)), at: 1)
            var count = 0
            if case .list(let l) = x.s.pins { count = l.count }
            t.check(count == 12 && fx == [.render] && x.phase == .closed,
                    "14 Dock apps: the first 12 are kept; a change while closed only re-renders the existing views")
        }
    }

    // MARK: cards, generations, stale events

    static func cardsAndStale(_ t: Checker) {
        t.section("cards, generations and events after close")
        do {
            var x = Session.open()
            let pre = x.send(.cardResult(generation: 1, .windows, .ready(["One", "Two", "Three"])), at: 10.1)
            let wrong = x.send(.cardResult(generation: 2, .apps, .ready(["x"])), at: 10.1)
            x.send(.timerFired(.dwell), at: 10.6)
            let post = x.send(.cardResult(generation: 1, .apps, .ready(["Mail"])), at: 10.7)
            t.check(pre.isEmpty && wrong.isEmpty && x.hud?.cards.apps == .ready(["Mail"]) && post == [.render]
                    && x.hud?.cards.more == .loading, "cards fill silently before bloom, re-render after; other opens' results ignored")
        }
        do {
            var x = Session.open(object: nil)
            x.send(.escapeKey, at: 10.05)
            let before = x.s
            var all: [Effect] = []
            all += x.send(.objectResolved(generation: 1, F.object()), at: 10.06)
            for id in TimerID.allCases { all += x.send(.timerFired(id), at: 30) }
            all += x.send(.cardResult(generation: 1, .hub, .failed), at: 10.07)
            all += x.send(.reResolved(generation: 1, commit: 1, F.object()), at: 10.08)
            all += x.send(.pad(F.one(45, downAt: 10)), at: 10.09)
            for (_, e, _) in closeInputs { all += x.send(e, at: 10.1) }
            t.check(all.isEmpty && x.s == before, "after close: resolution, timers, cards, re-resolve, touches and close inputs do nothing")
        }
        do {
            var x = Session.open(object: nil, generation: 1)
            x.send(.escapeKey, at: 10.05)
            x.send(.threeFingerTap(F.ctx(2)), at: 11)
            let fx = x.send(.objectResolved(generation: 1, F.object()), at: 11.01)
            t.check(fx.isEmpty && x.hud?.resolution == .resolving, "a resolution from an earlier open is dropped (generation)")
        }
    }

    // MARK: ids, stale timers, time order (verifier's list)

    static func robustness(_ t: Checker) {
        t.section("commit ids across opens, stale timers, time order")
        do {
            var x = Session.open(generation: 1)
            x.click(sector: 4, at: 10.3)
            let old = x.pendingID ?? -1
            x.send(.escapeKey, at: 10.35)
            x.send(.threeFingerTap(F.ctx(1)), at: 11)
            x.send(.objectResolved(generation: 1, F.object()), at: 11.02)
            x.click(sector: 4, at: 11.3)
            let new = x.pendingID ?? -1
            let fx = x.send(.reResolved(generation: 1, commit: old, F.object()), at: 11.31)
            t.check(old == 1 && new == 2 && fx.isEmpty && x.pendingID == new && x.phase == .l1Compass,
                    "commit ids never reset: open N's answer arriving in open N+1 (same generation number) is ignored",
                    "old \(old) new \(new) \(fx)")
        }
        do {
            var x = Session.open()
            x.send(.escapeKey, at: 10.3)
            x.send(.threeFingerTap(F.ctx(2)), at: 10.4)
            let dwell = x.send(.timerFired(.dwell), at: 10.6)
            let idle = x.send(.timerFired(.idleClose), at: 14.0)
            let res = x.send(.timerFired(.resolve), at: 10.45)
            t.check(x.phase == .l1Compass && dwell == [.startTimer(.dwell, deadline: 11.0)]
                    && idle == [.startTimer(.idleClose, deadline: 14.4)] && res == [.startTimer(.resolve, deadline: 10.55)]
                    && x.hud?.resolution == .resolving,
                    "timers from an earlier open firing into a later one: no bloom, no close, no timeout; re-armed to this open's deadlines",
                    "\(dwell) \(idle) \(res)")
        }
        do {
            var x = Session(ShellState())
            x.send(.accessibilityChanged(granted: true), at: 10)
            x.send(.pinsChanged(F.pins()), at: 10)
            x.send(.threeFingerTap(F.ctx(1)), at: 10)
            let d = x.send(.timerFired(.dwell), at: 10)
            let fx = x.send(.leftMouseDown(F.one(F.axis(3, .A), 20, downAt: 10, x.s.config)), at: 10)  // S7 F3: contact lands at/after open
            t.check(d == [.startTimer(.dwell, deadline: 10.6)] && fired(fx) == .openPin(bundleID: "com.apple.Safari"),
                    "equal timestamps: a timer stamped at the open does not fire; a click at the same instant commits")
        }
        do {
            var x = Session.open()
            x.click(sector: 2, at: 10.3)
            let lift = x.send(.pad(F.liftedPad), at: 10.1)
            let early = x.send(.timerFired(.idleClose), at: 9.0)
            let back = x.send(.threeFingerTap(F.ctx(3)), at: 9.5)
            let cap = x.send(.timerFired(.maxOpenWithoutInput), at: 12.0)
            t.check(near(started(lift, .idleClose), 14.3) && early == [.startTimer(.idleClose, deadline: 14.3)]
                    && near(started(back, .dwell), 10.9) && near(started(back, .maxOpenWithoutInput), 20.3)
                    && cap == [.startTimer(.maxOpenWithoutInput, deadline: 20.3)] && x.phase == .l1Compass,
                    "time going backwards inside an open counts as no time passing: no deadline moves earlier, nothing fires early",
                    "\(lift) \(early) \(back) \(cap)")
        }
        do {
            var x = Session.open()
            var all: [Effect] = []
            all += x.click(sector: 4, at: 10.3)
            let id = x.pendingID
            all += x.click(sector: 1, at: 10.32)
            all += x.send(.escapeKey, at: 10.34)
            all += x.send(.reResolved(generation: 1, commit: id ?? 0, F.object()), at: 10.36)
            all += x.send(.timerFired(.reResolve), at: 10.45)
            t.check(fired(all) == nil && x.phase == .closed && hidden(all) == .escape,
                    "a click while a commit is pending, then a close: nothing fires, before or after the late answer")
        }
    }
}

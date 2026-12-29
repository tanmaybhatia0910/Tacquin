// Wheel mode (docs/11 §15, owner rulings 2026-11-22 and 2026-11-26): the pure two-finger wheel model, its reducer wiring and
// the ring model fields the HUD reads. Its steps are not in the M3 trace (registered after MenuWiringTests and after
// StrokeWiring's zero-drawing check). SAFETY: pure; scripted pad readings only, nothing here touches the OS. Reads the
// owner's app/Fixtures/orbits takes if found (read-only; skipped on a checkout without them).
import Foundation
import InputCore
import ShellCore

enum WheelTests {
    static func run(_ t: Checker) {
        pure(t)
        ends(t)
        recorded(t)
        unchanged(t)
        view(t)
        thumb(t)
        switches(t)
        edges(t)
        spent(t)
        order(t)
        list(t)
        notes(t)
        circle(t)
        engage(t)
        shapes(t)
        replay(t)
    }

    static let openedAt = 10.0

    /// The owner's orbit: two contacts side by side, 2 x `r` mm apart, circling TOGETHER: their centroid at `theta` (degrees
    /// clockwise from north) on a circle of radius `on` round the pad centre. The line between them never turns.
    static func pair(_ theta: Double, r: Double = 15, on: Double = 18, a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1) -> [ActiveContact] {
        let (x, y) = F.pos(theta, on)
        return [ActiveContact(id: a, xMM: x - r, yMM: y, downAt: downAt), ActiveContact(id: b, xMM: x + r, yMM: y, downAt: downAt)]
    }

    static func both(_ theta: Double, r: Double = 15, on: Double = 18, a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1) -> PadSnapshot {
        PadSnapshot(touching: 2, active: pair(theta, r: r, on: on, a: a, b: b, downAt: downAt))
    }

    /// Contact a lifts at `theta`, b stays down.
    static func firstLift(_ theta: Double, r: Double = 15, a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1, at t: Double) -> PadSnapshot {
        let p = pair(theta, r: r, a: a, b: b, downAt: downAt)
        return PadSnapshot(touching: 1, active: [p[1]], lifted: LiftedContact(id: a, xMM: p[0].xMM, yMM: p[0].yMM, downAt: downAt, liftedAt: t))
    }

    /// Then b lifts: nothing is down.
    static func lastLift(_ theta: Double, r: Double = 15, a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1, at t: Double) -> PadSnapshot {
        let p = pair(theta, r: r, a: a, b: b, downAt: downAt)
        return PadSnapshot(touching: 0, active: [], lifted: LiftedContact(id: b, xMM: p[1].xMM, yMM: p[1].yMM, downAt: downAt, liftedAt: t))
    }

    /// The pair landing one 10° step early, then 0, 10, 20 ... `to` (or down to a negative `to`): on the 18 mm circle each step
    /// is a 3.14 mm segment and the first one gives the starting heading, so `to` (a multiple of 10) is exactly the wheel's
    /// turn; it engages at 40°, so another menu is reached from 70° on (40 + 22.5 + 3), a second step from 120°. With `from`, the way on from there (no landing).
    static func sweep(_ to: Double, from: Double? = nil) -> [Double] {
        let s = to >= (from ?? 0) ? 10.0 : -10.0
        return Array(stride(from: from ?? -s, to: to, by: s)) + [to]
    }

    @discardableResult
    static func turn(_ w: inout Wheel, _ angles: [Double], r: Double = 15) -> [Int?] {
        angles.map { w.feed(both($0, r: r), openedAt: openedAt) }
    }

    static func model(_ x: Session) -> RingModel? { RingModel.make(x.s, pinNames: PrototypeTests.names()) }
    static func reResolves(_ fx: [Effect]) -> Bool { ReleaseRuleTests.reResolves(fx) }

    // MARK: The pure model

    static func pure(_ t: Checker) {
        t.section("menu dial (docs/11 §15): opens on the open's own menu, one menu per 45° from there, 3° hysteresis, unlimited")
        func at(_ n: Int, _ to: Double, current: Int = 0) -> Int? {
            var w = Wheel(count: n, current: current)
            turn(&w, sweep(to))
            return w.index
        }
        var w = Wheel(count: 4, current: 2)
        turn(&w, sweep(20))
        let twenty = (w.engaged, w.index, w.phase, w.pair.map(\.id))
        t.check(twenty.0 == false && twenty.1 == nil && twenty.2 == .turning && twenty.3 == [1, 2] && abs(w.degrees - 20) < 1e-9,
                "a 20° turn follows the pair but opens nothing", "\(twenty) \(w.degrees)")
        t.check((2...6).allSatisfy { n in (0..<n).allSatisfy { at(n, 40, current: $0) == $0 && at(n, -40, current: $0) == $0 } },
                "40° either way opens it on the open's own menu, whichever that is, for 2 to 6 menus")
        t.check((2...6).allSatisfy { n in at(n, 80) == 1 && at(n, -80) == n - 1 && at(n, 130) == 2 % n && at(n, 40 + 45 * Double(n)) == 0 },
                "clockwise steps to the next menu, counter-clockwise to the last; a whole round is back at the first")
        // Circles of 8 to 11 mm: each reads its own set of turns, so between them they fall close to either side of every boundary.
        var wrong: [String] = [], seen: Set<Int> = []
        for on in stride(from: 8.0, through: 11, by: 0.25) {
            var w = Wheel(count: 6), held = 0, opened: Double? = nil
            for d in Array(stride(from: 0.0, through: 150, by: 1)) + Array(stride(from: 149.0, through: 0, by: -1)) {
                _ = w.feed(both(d, on: on), openedAt: openedAt)
                guard w.engaged else { continue }
                if opened == nil { opened = w.degrees }
                let at = w.degrees - (opened ?? 0)
                held = switch held {
                case 0: at >= 70.5 ? 2 : at >= 25.5 ? 1 : at <= -25.5 ? 5 : 0
                case 1: at >= 70.5 ? 2 : at <= -25.5 ? 5 : at <= 19.5 ? 0 : 1
                case 2: at <= 19.5 ? 0 : at <= 64.5 ? 1 : 2
                default: at >= -19.5 ? 0 : 5
                }
                seen.insert(held)
                if w.index != held { wrong.append("\(on) mm at \(fmt(at, 1)): \(String(describing: w.index))") }
            }
        }
        t.check(wrong.isEmpty && seen.isSuperset(of: [0, 1, 2]), "hysteresis 3°: a menu is left 25.5° from its own middle, not before", "\(wrong) \(seen)")
        var none = Wheel(count: 0), one = Wheel(count: 1), over = Wheel(count: 7)
        turn(&none, sweep(90)); turn(&one, sweep(90)); turn(&over, sweep(90))
        t.check([none, one, over].allSatisfy { $0.phase == .idle && !$0.engaged && $0.index == nil }, "no menu, a single one or 7: no dial")
    }

    static func ends(_ t: Checker) {
        t.section("menu dial: a release is proven by lifts; anything else ends the pair with nothing opened")
        // Drops the pad reading's result: these readings are fed for the state they leave.
        func feed(_ w: inout Wheel, _ p: PadSnapshot) { _ = w.feed(p, openedAt: openedAt) }
        func engaged(_ to: Double = 100) -> Wheel {
            var w = Wheel(count: 6)
            turn(&w, sweep(to))
            return w
        }
        do {
            var w = engaged()   // 100° = 60° past opening = menu 1
            let first = w.feed(firstLift(100, at: 10.8), openedAt: openedAt), phase = w.phase
            let again = w.feed(firstLift(100, at: 10.8), openedAt: openedAt)
            let last = w.feed(lastLift(100, at: 10.82), openedAt: openedAt)
            t.check(first == nil && phase == .lifting && again == nil && last == 1 && w.phase == .idle && w.end == .released,
                    "first finger lifts: frozen, nothing yet; the other lifts: the release names menu 1",
                    "\(String(describing: first)) \(phase) \(String(describing: last)) \(w.phase)")
            // The release proof with the centroid jump: a lifted, so the readings are b's alone, 15 mm from the pair's centroid, and
            // b goes on round for 60°. Then b lifts: still menu 1, not one degree more.
            var j = engaged()
            feed(&j, firstLift(100, at: 10.8))
            for d in sweep(160, from: 100) { feed(&j, PadSnapshot(touching: 1, active: [pair(d)[1]], lifted: firstLift(100, at: 10.8).lifted)) }
            let alone = (j.phase, j.degrees, j.index), named = j.feed(lastLift(160, at: 10.9), openedAt: openedAt)
            t.check(alone.0 == .lifting && abs(alone.1 - 100) < 1e-6 && alone.2 == 1 && named == 1,
                    "one finger lifted, the other goes on alone for 60°: a one-contact reading turns nothing; its lift names menu 1",
                    "\(alone) \(String(describing: named))")
            var v = engaged()
            let a = pair(100)[0]
            let together = v.feed(PadSnapshot(touching: 0, active: [],
                                              lifted: LiftedContact(id: 1, xMM: a.xMM, yMM: a.yMM, downAt: 10.1, liftedAt: 10.8)), openedAt: openedAt)
            t.check(together == 1, "both lift in one reading: the release names menu 1")
        }
        do {
            var w = engaged()
            turn(&w, [100], r: 15)
            feed(&w, PadSnapshot(touching: 2, active: [pair(100)[0], F.contact(280, 15, id: 3, downAt: 10.5)]))
            t.check(w.phase == .turning && w.pair.map(\.id) == [1, 3] && !w.engaged && w.degrees == 0,
                    "a pair change (b lifts as c lands) restarts: new pair, not engaged, no turn")
            var three = engaged(), over = engaged()
            let r3 = three.feed(PadSnapshot(touching: 3, active: pair(100) + [F.contact(10, 30, id: 3, downAt: 10.5)]), openedAt: openedAt)
            let ro = over.feed(PadSnapshot(touching: 4, active: []), openedAt: openedAt)
            let bad: [Double] = [.nan, .infinity, 1e300, -1e6]
            let broken = bad.flatMap { v -> [Bool] in
                var p = pair(110), q = pair(110)
                p[0].xMM = v
                q[1].yMM = v
                return [p, q].map { pads in
                    var w = engaged(), first = Wheel(count: 6)
                    let r = w.feed(PadSnapshot(touching: 2, active: pads), openedAt: openedAt)
                    feed(&first, PadSnapshot(touching: 2, active: pads))   // on a pair's first reading: no pair, nothing to log
                    return r == nil && w.phase == .idle && w.end == .broken && first.phase == .idle && first.end == nil
                }
            }
            t.check(r3 == nil && three.phase == .idle && ro == nil && over.phase == .idle && broken.allSatisfy { $0 },
                    "three contacts, an overflowing frame (none active, no lift) or a NaN or runaway position: the pair ends, nothing fires",
                    "\(broken)")
        }
        do {
            var tap = Wheel(count: 6), mixed = Wheel(count: 6)
            for d in sweep(90) {
                feed(&tap, both(d, downAt: 9.9))
                feed(&mixed, PadSnapshot(touching: 2, active: [pair(d, downAt: 9.9)[0], pair(d)[1]]))
            }
            var lifting = engaged()
            feed(&lifting, firstLift(100, at: 10.8))
            let landed = lifting.feed(PadSnapshot(touching: 2, active: [pair(100)[1], F.contact(0, 20, id: 3, downAt: 10.81)]), openedAt: openedAt)
            var stale = engaged()
            feed(&stale, firstLift(100, at: 10.8))
            let wrong = stale.feed(PadSnapshot(touching: 0, active: [], lifted: firstLift(100, at: 10.8).lifted), openedAt: openedAt)
            var gone = engaged()   // a finger leaves the reading with no lift record (not provably lifted)
            feed(&gone, PadSnapshot(touching: 1, active: [pair(100)[1]]))
            let goneThen = gone.feed(lastLift(100, at: 10.82), openedAt: openedAt)
            t.check(tap.phase == .idle && !tap.engaged && mixed.phase == .idle && !mixed.engaged && landed == nil && lifting.pair.map(\.id) == [2, 3] && !lifting.engaged
                    && wrong == nil && stale.phase == .idle && goneThen == nil && gone.phase == .idle,
                    "contacts down before the open, both or one of the two, never turn it; a contact landing while lifting restarts; a lift record of the wrong "
                    + "finger, or a finger gone with no lift record, cancels")
        }
        do {
            var small = Wheel(count: 6)
            turn(&small, sweep(5))
            let s1 = small.feed(firstLift(5, at: 10.8), openedAt: openedAt)
            var back = engaged()
            turn(&back, sweep(40, from: 100))
            feed(&back, firstLift(40, at: 10.8))
            let own = back.feed(lastLift(40, at: 10.82), openedAt: openedAt)
            t.check(s1 == nil && small.phase == .idle && small.end == .unengaged && own == 0 && back.end == .released,
                    "a pair that never engaged ends at its first lift; turned back to where it opened, the release names the open's own menu")
        }
    }

    // MARK: The owner's recorded take

    static func folder() -> String? {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let cwd = FileManager.default.currentDirectoryPath
        for path in [app.appendingPathComponent("Fixtures/orbits").path, cwd + "/Fixtures/orbits", cwd + "/app/Fixtures/orbits"] {
            var dir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue { return path }
        }
        return nil
    }

    /// Every recorded take, oldest file first; nil (said once per caller) on a checkout without the folder.
    static func recordedTakes() -> [OrbitTrace]? {
        guard let dir = folder() else {
            print("  SKIP app/Fixtures/orbits not found from the source path or the working directory")
            return nil
        }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".jsonl") }.sorted()
        var takes: [OrbitTrace] = []
        for name in names {
            let text = (try? String(contentsOfFile: dir + "/" + name, encoding: .utf8)) ?? ""
            for line in text.split(separator: "\n") { if case .success(let tr) = OrbitTrace.decode(Data(line.utf8)) { takes.append(tr) } }
        }
        return takes
    }

    static func recorded(_ t: Checker) {
        t.section("wheel model on the owner's recorded orbits (sign check only; nothing tuned)")
        guard let takes = recordedTakes() else { return }
        var signs: [String] = [], centres: [String] = []
        for tr in takes where tr.label == "orbit-cw" || tr.label == "orbit-ccw" {
            var w = Wheel(count: 6), maxTurn = 0.0, centre: Double? = nil, engaged = false
            for f in tr.frames {
                let active = f.contacts.map { ActiveContact(id: Int32($0.key), xMM: $0.x, yMM: $0.y, downAt: 0) }
                _ = w.feed(PadSnapshot(touching: active.count, active: active), openedAt: 0)
                engaged = engaged || w.engaged   // the take's last reading (one finger, no lift record) ends the pair
                if active.count == 2 {
                    if centre == nil {
                        let c = OrbitAngle.centroid(ax: active[0].xMM, ay: active[0].yMM, bx: active[1].xMM, by: active[1].yMM)
                        centre = hypot(c.x - tr.padWidthMM / 2, c.y - tr.padHeightMM / 2)
                    }
                    if abs(w.degrees) > abs(maxTurn) { maxTurn = w.degrees }
                }
            }
            // Sign only: a weak take that never engages is data for the threshold, not a code fault.
            let ok = !engaged || (tr.label == "orbit-cw" ? maxTurn > 0 : maxTurn < 0)
            signs.append("\(tr.label) \(fmt(maxTurn, 0))° \(engaged ? "engaged" : "not engaged") \(ok ? "ok" : "WRONG")")
            centres.append(fmt(centre ?? -1, 1))
        }
        print("  note: \(takes.count) take(s); peak turn \(signs); start centroid from the pad centre (mm) \(centres)")
        t.check(!signs.isEmpty && signs.allSatisfy { $0.hasSuffix("ok") },
                "every recorded orbit that engages turns the way its label says (\(signs.filter { $0.contains("° engaged") }.count) of "
                + "\(signs.count) orbit takes engaged)", "\(signs)")
    }

    // MARK: Reducer: unchanged without engagement

    /// One scripted reading list (time, pad), run with wheel mode on and off.
    static func compare(_ script: [(Double, PadSnapshot)], set: MenuSet? = nil) -> (same: Bool, on: Session, off: Session) {
        var on = opened(set ?? menus(["default": ownerNodes, "web": webNodes]))
        var off = on
        off.s.wheelMode = false
        var same = true
        for (t, p) in script {
            let a = on.send(.pad(p), at: t), b = off.send(.pad(p), at: t)
            if a != b || model(on) != model(off) { same = false }
        }
        let end = (script.last?.0 ?? 10.2) + 0.05   // and the pad empties (a script may end with fingers down)
        if on.send(.pad(.empty), at: end) != off.send(.pad(.empty), at: end) || model(on) != model(off) { same = false }
        return (same && on.hud == off.hud, on, off)
    }

    /// The pair at `angles`, 10 ms apart from 10.2, then both lift.
    static func script(_ angles: [Double], r: Double = 15) -> [(Double, PadSnapshot)] {
        var s = angles.enumerated().map { (10.2 + Double($0.offset) * 0.01, both($0.element, r: r)) }
        let end = 10.2 + Double(angles.count) * 0.01, last = angles.last ?? 0
        s += [(end, firstLift(last, r: r, at: end)), (end + 0.02, lastLift(last, r: r, at: end + 0.02))]
        return s
    }

    static func unchanged(_ t: Checker) {
        t.section("wheel mode: without engagement every reading gives exactly what it gave before (ruling 2, §3.3 unchanged)")
        let c = F.config
        func at(_ x: Double, _ y: Double, id: Int32, downAt: Double = 10.1) -> ActiveContact { ActiveContact(id: id, xMM: x, yMM: y, downAt: downAt) }
        let cx = c.padWidthMM / 2, cy = c.padHeightMM / 2
        /// Two fingers 16 mm apart moving together (a scroll), their centroid at each offset from the pad centre.
        func slide(_ path: [(x: Double, y: Double)]) -> [(Double, PadSnapshot)] {
            path.enumerated().map { k, p in
                (10.2 + Double(k) * 0.008, PadSnapshot(touching: 2, active: [at(cx - 8 + p.x, cy + p.y, id: 1), at(cx + 8 + p.x, cy + p.y, id: 2)]))
            }
        }
        // A scroll: both fingers slide 20 mm up together. A pinch: they spread along their line. A rest: still for a second.
        let scroll = (0...10).map { k -> (Double, PadSnapshot) in
            (10.2 + Double(k) * 0.01, PadSnapshot(touching: 2, active: [at(cx - 8, cy - 10 + Double(k) * 2, id: 1), at(cx + 8, cy - 10 + Double(k) * 2, id: 2)]))
        }
        let pinch = (0...10).map { k -> (Double, PadSnapshot) in
            let f: Double = 1 + Double(k) / 2   // both move out along their own line
            let a = at(cx - 5 * f, cy - 3 * f, id: 1), b = at(cx + 5 * f, cy + 3 * f, id: 2)
            return (10.2 + Double(k) * 0.01, PadSnapshot(touching: 2, active: [a, b]))
        }
        let rest = (0...10).map { k in (10.2 + Double(k) * 0.1, both(30)) }
        // Thumb and finger: a thumb landed after the open and still, a finger sliding straight towards it (no turn); and a
        // thumb down since before the open while the finger sweeps a 40° arc round it (an opening-tap contact never turns it).
        let towards = (0...10).map { k -> (Double, PadSnapshot) in
            (10.2 + Double(k) * 0.01, PadSnapshot(touching: 2, active: [at(30, 15, id: 1), at(70 - Double(k) * 2, 50 - Double(k) * 1.75, id: 2)]))
        }
        let arc = (0...8).map { k -> (Double, PadSnapshot) in
            let a = Double(k) * 5 * Double.pi / 180
            return (10.2 + Double(k) * 0.01, PadSnapshot(touching: 2, active: [at(30, 15, id: 1, downAt: 9.5),
                                                                              at(30 + 35 * sin(a), 15 + 35 * cos(a), id: 2)]))
        }
        // The centroid's own quiet cases: straight up and down four times; a scroll that bends 14° over 30 mm; a straight scroll
        // whose fingers first settle 1 mm sideways as they land; a still thumb with a finger circling (15 mm) for a whole turn; a knob twist.
        let shuttle = slide((0...200).map { (0, 15 * sin(Double($0) * .pi / 25)) })
        let bend = slide((0...40).map { k in let a = Double(k) / 160; return (120 * (1 - cos(a)), 120 * sin(a) - 15) })
        let settled = slide((0...40).map { (-15 * cos(Double($0) * .pi / 40), min(1, Double($0) / 3)) })   // slow at first, as a scroll is
        let parked = (0...72).map { k -> (Double, PadSnapshot) in
            let p = F.pos(Double(k) * 5, 15)
            return (10.2 + Double(k) * 0.008, PadSnapshot(touching: 2, active: [at(20 + 0.1 * Double(k % 2), 15, id: 1), at(p.0, p.1, id: 2)]))
        }
        let knob = (0...18).map { k -> (Double, PadSnapshot) in
            let p = F.pos(Double(k) * 5, 15), q = F.pos(Double(k) * 5 + 180, 15)
            return (10.2 + Double(k) * 0.01, PadSnapshot(touching: 2, active: [at(p.0, p.1, id: 1), at(q.0, q.1, id: 2)]))
        }
        let quiet: [(String, [(Double, PadSnapshot)])] = [("a 20° turn, then both lift", script(sweep(20))), ("a scroll", scroll), ("a pinch", pinch), ("a rest", rest),
                     ("thumb still, finger towards it", towards), ("thumb down before the open, finger arcs 40°", arc),
                     ("straight up and down four times", shuttle), ("a scroll bending 14°", bend), ("a straight scroll that lands 1 mm sideways", settled),
                     ("thumb still, finger circling 360°", parked), ("a knob twist of 90° (the line turns, the pair goes nowhere)", knob)]
        let same: [String] = quiet.filter { compare($0.1).same }.map { $0.0 }
        t.check(same.count == quiet.count, "on and off give identical effects, ring models and HUD state: \(quiet.map { $0.0 }.joined(separator: "; "))",
                "only \(same)")
        let loud = compare(script(sweep(80)))
        t.check(!loud.same && loud.on.hud?.menuKey == "web" && loud.off.hud?.menuKey == "default",
                "the comparison can see a difference: an 80° turn opens the other menu with wheel mode on, nothing with it off")
        t.check(compare(script(sweep(100)), set: menus(["default": ownerNodes])).same, "a single menu: circling does nothing at all")
    }

    // MARK: Reducer: what a release opens

    static let owner = ReleaseRuleTests.ownerMenu   // dock-1, dock-4, more ▸ (Reveal, Hide, Quit), dock-2, dock-5, dock-3

    /// Turns the pair through `angles` from 10.2 (10 ms apart), keeping the ring model just before the lift, then lifts both.
    @discardableResult
    static func orbit(_ x: inout Session, _ angles: [Double], a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1, t0: Double = 10.2,
                      lift: Bool = true, r: Double = 15) -> (before: RingModel?, fx: [Effect], end: Double) {
        var t = t0
        for d in angles { x.send(.pad(both(d, r: r, a: a, b: b, downAt: downAt)), at: t); t += 0.01 }
        let before = model(x)
        guard lift, let d = angles.last else { return (before, [], t) }
        var fx = x.send(.pad(firstLift(d, r: r, a: a, b: b, downAt: downAt, at: t)), at: t)
        fx += x.send(.pad(lastLift(d, r: r, a: a, b: b, downAt: downAt, at: t + 0.02)), at: t + 0.02)
        return (before, fx, t + 0.02)
    }

    static func view(_ t: Checker) {
        t.section("ring model (docs/11 §15): the dial the HUD draws; nil until engaged; the ring's own nodes never light or move")
        var x = opened(menus(["default": ownerNodes, "web": webNodes, "dev": webNodes]))
        let before = model(x)
        var renders: [Bool] = [], t0 = 10.2, dials: [Int] = []
        for d in sweep(130) {
            renders.append(x.send(.pad(both(d)), at: t0).contains(.render)); t0 += 0.01
            if let i = model(x)?.dial?.index, i != dials.last { dials.append(i) }
        }
        let m = model(x)
        t.check(renders.prefix(5).allSatisfy { !$0 } && renders.filter { $0 }.count == 3 && dials == [0, 1, 2],
                "130° round: nothing drawn before it opens, then one render for the opening and one for each menu reached", "\(renders) \(dials)")
        t.check(m?.dial?.menus == ["default", "dev", "web"] && m?.dial?.name == "Web" && m?.caption == "Menu: Web" && m?.slots == before?.slots
                && m?.litSector == nil && m?.dotOnPad == nil, "the menus in order, the one a release opens, and the caption; the ring's slots are as they were",
                "\(String(describing: m?.dial)) \(String(describing: m?.caption))")
        var below = opened(menus(["default": ownerNodes, "web": webNodes]))
        below.s.hud?.level = Level(path: [2])
        t.check(orbit(&below, sweep(80), lift: false).before?.caption == "Menu: Web", "on a ring below the root too")
        let click = x.send(.leftMouseDown(both(130)), at: t0)
        t.check(fired(click) == nil && !reResolves(click) && click.contains(.pulseHub), "a click while the dial is open is inert")
    }

    // MARK: Any third contact cancels (owner ruling, 2026-11-26)

    static func thumb(_ t: Checker) {
        t.section("wheel (owner ruling 2026-11-26): any third contact on the pad cancels the pair, down before the open or not")
        for (name, downAt) in [("down since before the open", 9.5), ("landed after it", 10.15)] {
            var x = opened(menus(["default": ownerNodes, "web": webNodes]))
            let r = orbit(&x, sweep(80), lift: false)
            let lit = r.before?.dial?.index == 1
            let thumb = F.contact(200, 30, id: 9, downAt: downAt)
            x.send(.pad(PadSnapshot(touching: 3, active: pair(80) + [thumb])), at: r.end)
            let ended = x.s.wheelNote.event, gone = x.hud?.wheel == nil && model(x)?.dial == nil
            let p = pair(80)
            var fx = x.send(.pad(PadSnapshot(touching: 2, active: [p[1], thumb], lifted: firstLift(80, at: r.end + 0.01).lifted)), at: r.end + 0.01)
            fx += x.send(.pad(PadSnapshot(touching: 1, active: [thumb], lifted: lastLift(80, at: r.end + 0.03).lifted)), at: r.end + 0.03)
            t.check(lit && ended == "contacts" && gone && fired(fx) == nil && x.hud?.wheel?.engaged != true && x.hud?.menuKey == "default" && p[1].id == 2,
                    "80° round reaches web, then a third contact (\(name)): cancelled at once, and the pair's lifts open and fire nothing", "\(ended) \(fx)")
        }
        // The second finger gone in the same reading as a thumb from before the open turns active: two contacts, no pair.
        var w = Wheel(count: 6)
        turn(&w, sweep(90))
        let lone = w.feed(PadSnapshot(touching: 2, active: [pair(90)[0], F.contact(200, 30, id: 9, downAt: 9.5)]), openedAt: openedAt)
        t.check(lone == nil && w.phase == .idle && w.end == .contacts, "one of the pair with a contact from before the open: cancelled, no new pair")
    }

    // MARK: The switch (owner ruling, 2026-12-27)

    static let ownerNodes: [MenuNode] = [
        .leaf("dock-1", .openApp(dock: 1)), .leaf("dock-4", .openApp(dock: 4)),
        .branch("more", label: "more", [.leaf("reveal", .reveal, label: "Reveal"), .leaf("hide", .hide, label: "Hide"),
                                         .leaf("quit", .quit, label: "Quit")]),
        .leaf("dock-2", .openApp(dock: 2)), .leaf("dock-5", .openApp(dock: 5)), .leaf("dock-3", .openApp(dock: 3)),
    ]
    static let webNodes: [MenuNode] = (7...12).map { .leaf("w\($0)", .openApp(dock: $0)) }
    static let snapNodes: [MenuNode] = SnapPlace.compass.enumerated().map { .leaf("s\($0.offset)", .snapWindow(to: $0.element.rawValue)) }

    static func menus(_ m: [String: [MenuNode]]) -> MenuSet { MenuSetTests.set(MenuSetTests.file(m)) ?? .builtin }

    /// Granted, 12 pins, `set` loaded, opened at 10 on `key` (as for a front app whose row names it), resolved at 10.02.
    static func opened(_ set: MenuSet, on key: String = "default") -> Session {
        var x = Session(ShellState(config: F.config))
        x.s.menuSet = set
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.s.hud?.menuKey = key
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        return x
    }

    static func switches(_ t: Checker) {
        t.section("menu dial: any circling pair, close or wide, opens it; the release opens the menu reached, and it is used at once")
        let two = menus(["default": ownerNodes, "web": webNodes])
        for r in [8.5, 15, 25] {   // 17, 30 and 50 mm apart
            var x = opened(two)
            let lastInput = x.hud?.lastInputAt
            let o = orbit(&x, sweep(80), r: r)
            let note = x.s.wheelNote
            t.check(x.hud?.menuKey == "web" && x.hud?.level == .one && x.hud?.wheel == nil && x.hud?.preview == nil && fired(o.fx) == nil
                    && !reResolves(o.fx) && o.fx.contains(.render) && !o.fx.contains(.pulseHub) && started(o.fx, .maxOpenWithoutInput) == nil
                    && x.hud?.lastInputAt == lastInput && note.event == "switched" && note.items == 2 && note.index == 1,
                    "fingers \(fmt(2 * r, 0)) mm apart, 80° round: web's root ring opens; nothing fired or re-resolved; the 10 s cap not restarted",
                    "\(o.fx) \(String(describing: x.hud?.menuKey)) \(note.event)")
            let down = o.end + 0.1
            x.send(.pad(F.one(60, 20, id: 7, downAt: down)), at: down + 0.04)
            let lit = model(x)?.litSector
            let click = x.send(.leftMouseDown(F.one(60, 20, id: 7, downAt: down)), at: down + 0.1)
            t.check(lit == 1 && fired(click) == .openPin(bundleID: F.bundleIDs[7]), "then one finger uses it as any ring: node 1 of web (dock 8) opens", "\(String(describing: lit)) \(click)")
        }
        var x = opened(two), y = opened(two), z = opened(two)
        let round = orbit(&x, sweep(130)), back = orbit(&y, sweep(80) + sweep(40, from: 80)), only = orbit(&z, sweep(40))
        t.check([x, y, z].allSatisfy { $0.hud?.menuKey == "default" && $0.s.wheelNote.event == "kept" && $0.hud?.wheel == nil && model($0)?.dial == nil }
                && [round, back, only].allSatisfy { fired($0.fx) == nil && $0.fx.contains(.render) } && round.before?.caption == "Menu: Everywhere",
                "a whole round, turning back, or lifting as soon as it opens: the menu stays, the dial goes, the ring stays open")
        var there = opened(two)
        let first = orbit(&there, sweep(80))
        orbit(&there, sweep(-80), a: 3, b: 4, downAt: first.end + 0.05, t0: first.end + 0.1)
        t.check(there.hud?.menuKey == "default", "and the dial goes back again from the menu it opened")
        var off = opened(two)
        off.s.wheelMode = false
        let quiet = orbit(&off, sweep(80))
        t.check(quiet.before?.dial == nil && off.hud?.menuKey == "default" && off.hud?.wheel == nil, "wheel mode off: no dial")
    }

    static func edges(_ t: Checker) {
        t.section("menu dial: inert while a re-resolve waits, from any depth to the root, to and from a snap ring, reset by a level change, not coded")
        let two = menus(["default": ownerNodes, "web": webNodes])
        do {
            var x = opened(two)
            x.click(degrees: 120, at: 10.1)   // more ▸: its re-resolve waits (150 ms)
            let id = x.pendingID
            let r = orbit(&x, sweep(80), a: 3, b: 4, downAt: 10.105, t0: 10.11)
            t.check(id != nil && x.pendingID == id && r.fx.contains(.pulseHub) && x.hud?.menuKey == "default" && x.s.wheelNote.event == "pending"
                    && fired(r.fx) == nil,
                    "a release while a commit waits for its re-resolve is inert (hub pulse): the menu stays", "\(r.fx) \(x.s.wheelNote.event)")
        }
        do {
            var x = opened(two)
            x.click(degrees: 120, at: 10.1)
            x.answer(F.object(), at: 10.11)
            let below = x.hud?.level.path == [2]
            orbit(&x, sweep(80), a: 3, b: 4, downAt: 10.15, t0: 10.2)
            t.check(below && x.hud?.menuKey == "web" && x.hud?.level == .one && model(x)?.slots.count == 6,
                    "from the ring below more ▸ the switch opens web's root ring")
        }
        do {
            var x = opened(menus(["default": ownerNodes, "snap": snapNodes]))
            let to = orbit(&x, sweep(80))
            let snap = x.hud?.menuKey == "snap" && x.s.wheelRing
            orbit(&x, sweep(80), a: 3, b: 4, downAt: to.end + 0.05, t0: to.end + 0.1)
            t.check(snap && x.hud?.menuKey == "default", "to a snap menu and back: the dial works on every ring")
        }
        do {
            var x = opened(two)
            x.s.hud?.level = Level(path: [2])
            orbit(&x, sweep(80), lift: false)
            let engaged = x.hud?.wheel?.engaged == true
            x.send(.threeFingerTap(F.ctx(9)), at: 11.5)
            t.check(engaged && x.hud?.level == .one && x.hud?.wheel == nil && model(x)?.dial == nil && x.hud?.menuKey == "default",
                    "a three-finger tap steps back: the dial is gone and nothing switched")
            var y = opened(two)
            y.click(degrees: 120, at: 10.1)   // more ▸ by a click: its re-resolve waits
            orbit(&y, sweep(40), downAt: 10.105, t0: 10.11, lift: false)   // engaged by 10.19
            let turning = y.hud?.wheel?.engaged == true && y.hud?.pending != nil
            y.answer(F.object(), at: 10.2)   // inside the 150 ms re-resolve deadline
            t.check(turning && y.hud?.level.path == [2] && y.hud?.wheel == nil && model(y)?.dial == nil,
                    "a branch re-resolve that opens its ring while a pair is turning: the dial closes")
        }
        do {
            var x = opened(two)
            orbit(&x, sweep(80), lift: false)
            var bare = x.s
            bare.hud?.wheel = nil
            t.check(x.hud?.wheel?.engaged == true && Trace.canonical(x.s) == Trace.canonical(bare),
                    "an open dial is not in the coded state (nor is menuKey): the M3 encoding is unchanged by it")
        }
    }

    /// The review's finding (2026-12-27): for 500 ms after the lift a click takes the last lifted finger as its own.
    static func spent(_ t: Checker) {
        t.section("menu dial: the fingers that opened it are spent: no click, light or stroke of theirs, also after it closed")
        let two = menus(["default": ownerNodes, "web": webNodes])
        for (name, turn) in [("switched", 80.0), ("kept", 40)] {
            var x = opened(two)
            let r = orbit(&x, sweep(turn))
            let note = x.s.wheelNote.event
            let click = x.send(.leftMouseDown(lastLift(turn, at: r.end)), at: r.end + 0.05)
            t.check(note == name && fired(click) == nil && !reResolves(click) && x.hud?.pending == nil && x.hud != nil,
                    "\(name): a click 50 ms after the lift picks nothing", "\(note) \(click)")
        }
        var c = opened(two)
        let r = orbit(&c, sweep(80), lift: false)
        c.send(.pad(PadSnapshot(touching: 3, active: pair(80) + [F.contact(10, 30, id: 3, downAt: 10.5)])), at: r.end)
        var t0 = r.end + 0.01, lit = false
        for d in sweep(200, from: 80) {   // cancelled; then finger b goes on alone, over 25 mm
            c.send(.pad(PadSnapshot(touching: 1, active: [pair(d)[1]])), at: t0); t0 += 0.01
            lit = lit || model(c)?.litSector != nil || model(c)?.ink != nil || model(c)?.dotOnPad != nil
        }
        let click = c.send(.leftMouseDown(PadSnapshot(touching: 1, active: [pair(200)[1]])), at: t0)
        t.check(!lit && fired(click) == nil && !reResolves(click), "cancelled by a third finger: the pair's own finger, left alone, lights, draws and clicks nothing", "\(click)")
        c.send(.pad(.empty), at: t0 + 0.1)
        c.send(.pad(F.one(60, 20, id: 8, downAt: t0 + 0.2)), at: t0 + 0.24)
        t.check(model(c)?.litSector == 1, "a new touch works as ever")
    }

    static func order(_ t: Checker) {
        t.section("menu dial: 2 to 6 menus, each always in its own place")
        let names = ["default", "a", "b", "c", "d", "e", "f", "g"]
        func set(_ n: Int) -> MenuSet { menus(Dictionary(uniqueKeysWithValues: names.prefix(n).map { ($0, webNodes) })) }
        t.check(Wheel.menus(.builtin, current: "default") == ["default"] && Wheel.menus(set(3), current: "b") == ["default", "a", "b"]
                && Wheel.menus(set(3), current: "default") == ["default", "a", "b"], "default at the top, the rest by name, whichever is open")
        t.check(Wheel.menus(set(8), current: "a") == ["default", "a", "b", "c", "d", "e"] && Wheel.menus(set(8), current: "g") == ["default", "a", "b", "c", "d", "g"],
                "of 8 menus the first 6; the open's own is always there")
        for n in 2...6 {
            var x = opened(set(n)), seen: [String] = [], t0 = 10.2
            for _ in 0..<n {
                let r = orbit(&x, sweep(80), downAt: t0 - 0.05, t0: t0)
                seen.append(x.hud?.menuKey ?? ""); t0 = r.end + 0.2
            }
            t.check(seen == Array(names[1..<n]) + ["default"], "\(n) menus: one step at a time reaches every one and comes round", "\(seen)")
            let l = DialLayout(count: n, within: 70, gap: 4)
            let gaps = (0..<n).flatMap { a in (0..<a).map { b in hypot(l.centres[a].x - l.centres[b].x, l.centres[a].y - l.centres[b].y) - 2 * l.radius } }
            t.check(gaps.allSatisfy { $0 >= 4 - 1e-9 } && l.centres.allSatisfy { abs(hypot($0.x, $0.y) + l.radius - 70) < 1e-9 } && l.radius > 20
                    && abs(l.centres[0].x) < 1e-9 && l.centres[0].y > 0, "\(n) discs fit inside the ring without touching, the first at the top", "\(l.radius) \(gaps)")
        }
    }

    /// `dial` in the menu file (owner, 2026-12-28).
    static func list(_ t: Checker) {
        t.section("menu dial: a file that names its menus has those, in that order, and always the open one")
        let names = ["default", "a", "b", "c", "d", "e", "f", "g"], app = MenuSet.appKey
        func set(_ dial: [String]?, _ n: Int = 8) -> MenuSet {
            var f = MenuSetTests.file(Dictionary(uniqueKeysWithValues: names.prefix(n).map { ($0, webNodes) }))
            f.dial = dial
            return MenuSetTests.set(f) ?? .builtin
        }
        /// `Wheel.menus` as it was before there was a list.
        func before(_ n: Int, _ current: String, _ with: Bool) -> [String] {
            var all: [String] = ["default"]
            if with { all.append(app) }
            all.append(contentsOf: names[1..<n])
            guard all.count > 6 else { return all }
            let six: [String] = Array(all.prefix(6))
            return six.contains(current) ? six : six.dropLast() + [current]
        }
        for n in 1...8 {
            var open: [String] = Array(names.prefix(n))
            open.append(app)
            for current in open {
                for with in [false, true] {
                    let now = Wheel.menus(set(nil, n), current: current, app: with)
                    if now != before(n, current, with) { t.check(false, "no list: as before", "\(n) \(current) \(with) \(now)") }
                }
            }
        }
        t.check(set(nil).dial == nil, "no list: checked with 1 to 8 menus, each one open, with and without the app's own")
        let four = set(["b", app, "default", "a"])
        t.check(Wheel.menus(four, current: "a", app: true) == ["b", app, "default", "a"] && Wheel.menus(four, current: app, app: true) == ["b", app, "default", "a"], "the list's own order, default where it says")
        t.check(Wheel.menus(four, current: "b") == ["b", "default", "a"], "\"This app\" is left out where the app has no menus to show")
        t.check(Wheel.menus(four, current: "g", app: true) == ["b", app, "default", "a", "g"], "the open menu, not on the list, comes last")
        let six = set(["f", "e", "d", "c", "b", "a"])
        t.check(Wheel.menus(six, current: "g") == ["f", "e", "d", "c", "b", "g"] && Wheel.menus(six, current: app, app: true) == ["f", "e", "d", "c", "b", app]
                && Wheel.menus(six, current: "a", app: true) == ["f", "e", "d", "c", "b", "a"], "on a list of six it takes the last place")
        t.check(Wheel.menus(set(["default"]), current: "default") == ["default"] && Wheel.menus(set([app, "default"]), current: "default") == ["default"] && Wheel.menus(set(["a"]), current: "default") == ["a", "default"],
                "one menu left is no dial; with another one open there are two")
        var f = MenuSetTests.file(["default": ownerNodes, "a": webNodes, "bad": [.leaf("x", .hide), .leaf("x", .hide)]])
        f.dial = ["bad", "a", "default"]
        t.check(MenuSetTests.set(f).map { Wheel.menus($0, current: "default") } == ["a", "default"], "a menu Tacquin drops for a mistake in it is left out")

        // Through the reducer: circling follows the list, from the open one.
        var x = opened(set(["b", "default", "f"])), seen: [String] = [], t0 = 10.2
        for _ in 0..<3 { let r = orbit(&x, sweep(80), downAt: t0 - 0.05, t0: t0); seen.append(x.hud?.menuKey ?? ""); t0 = r.end + 0.2 }
        t.check(seen == ["f", "b", "default"], "one step at a time goes round the list", "\(seen)")
        // The open menu is not on the list: it must still find itself there, or a release would open the wrong one.
        var y = opened(set(["b", "f"]))
        for d in sweep(40) { y.send(.pad(both(d)), at: 10.2 + (d + 10) / 1000) }
        t.check(model(y)?.dial?.menus == ["b", "f", "default"] && model(y)?.dial?.index == 2, "the dial opens on the open menu, last on it", "\(String(describing: model(y)?.dial))")
        let r = orbit(&y, sweep(80), downAt: 11, t0: 11.1)
        t.check(y.hud?.menuKey == "b" && r.end > 0, "and one step on is the first of the list", y.hud?.menuKey ?? "-")
        var one = opened(set(["default"]))
        _ = orbit(&one, sweep(80))
        t.check(one.hud?.menuKey == "default" && model(one)?.dial == nil, "a list of only the open menu: circling opens no dial")
    }

    // MARK: Log notes (owner ruling B)

    static func notes(_ t: Checker) {
        t.section("wheel log notes (ruling B): engage, and every pair end with its code; codes and numbers only")
        let two = menus(["default": ownerNodes, "web": webNodes])
        var x = opened(two), events: [String] = [], t0 = 10.2, engage = 0.0
        for d in sweep(80) {
            x.send(.pad(both(d)), at: t0)
            t0 += 0.01
            events.append(x.s.wheelNote.event)
            if x.s.wheelNote.event == "engage" { engage = x.s.wheelNote.degrees }
        }
        x.send(.pad(firstLift(80, at: t0)), at: t0)
        let first = x.s.wheelNote.event
        x.send(.pad(lastLift(80, at: t0 + 0.02)), at: t0 + 0.02)
        let n = x.s.wheelNote
        t.check(abs(engage - 40) < 1e-6 && events.filter { !$0.isEmpty } == ["engage"] && first == "" && n.event == "switched" && n.index == 1
                && n.items == 2 && n.engaged && abs(n.degrees - 80) < 1e-6 && abs(n.peakDegrees - 80) < 1e-6 && abs(n.gapMM - 30) < 1e-6,
                "one engage note, at 40° (as soon as the turn is tight enough); the first lift notes nothing; the release notes switched, menu 1 of 2, 80°, gap 30 mm",
                "\(engage) \(events) \(first) \(n.event) \(String(describing: n.index))")
        var u = opened(two), c = opened(two), o = opened(two)
        orbit(&u, sweep(5), lift: false)
        u.send(.pad(firstLift(5, at: 10.5)), at: 10.5)
        orbit(&c, sweep(80), lift: false)
        c.send(.pad(PadSnapshot(touching: 3, active: pair(80) + [F.contact(10, 30, id: 3, downAt: 10.5)])), at: 10.9)
        orbit(&o, sweep(80), lift: false)
        o.send(.pad(PadSnapshot(touching: 4, active: [])), at: 10.9)
        t.check([u, c, o].map { $0.s.wheelNote.event } == ["unengaged", "contacts", "unreadable"] && !u.s.wheelNote.engaged && u.s.wheelNote.index == nil,
                "never engaged, a third contact, an overflowing frame")
        var y = opened(two)
        orbit(&y, sweep(80), lift: false)
        var noted = y.s
        noted.wheelNote = WheelNote("switched", y.hud?.wheel ?? Wheel(count: 6))
        noted.frontApp = "com.apple.Safari"
        y.send(.frontAppChanged("com.apple.Safari"), at: 10.9)
        t.check(noted == y.s && y.s.wheelNote.event == "", "a note never makes two states unequal, and the next step (any event) starts with none")
    }

    // MARK: The turn measure: how far round the pair's centroid went (owner ruling, 2026-11-26)

    /// Feeds the pair at each angle on a circle of radius `on`, fingers 24 mm apart (the owner's median), with 0.05 mm of jitter.
    static func ride(_ w: inout Wheel, _ angles: [Double], on: Double) {
        for (k, d) in angles.enumerated() {
            var p = pair(d, r: 12, on: on)
            p[0].xMM += 0.05 * Double(k % 3 - 1)
            p[1].yMM += 0.05 * Double(k % 2)
            _ = w.feed(PadSnapshot(touching: 2, active: p), openedAt: openedAt)
        }
    }

    /// 0, `s`, 2`s` ... `to`.
    static func steps(_ to: Double, by s: Double = 6) -> [Double] { Array(stride(from: 0, through: to, by: to < 0 ? -s : s)) }

    static func circle(_ t: Checker) {
        t.section("wheel turn (ruling 1): two fingers circling together turn it as far as they go round; going back unwinds it")
        do {
            // 8 mm circles at 8 ms a reading, as the owner draws them; the line between the fingers never turns.
            func named(_ to: Double) -> (Int?, Double) {
                var w = Wheel(count: 6)
                ride(&w, steps(to), on: 8)
                _ = w.feed(firstLift(to, at: 10.8), openedAt: openedAt)
                let turned = w.degrees
                return (w.feed(lastLift(to, at: 10.82), openedAt: openedAt), turned)
            }
            let cw = named(192), ccw = named(-192), twice = named(744)
            t.check(cw.0 == 3 && cw.1 > 153 && cw.1 < 200 && ccw.0 == 3 && abs(cw.1 + ccw.1) < 12 && twice.1 > 693 && twice.0 != nil,
                    "an 8 mm circle, 192° either way names the third menu on; two whole turns are not wrapped",
                    "\(cw) \(ccw) \(twice)")
        }
        do {
            // The way back along the same curve is the opposite turn; the reversal itself, a corner of about 180°, adds nothing.
            var left: [Double] = [], peaks: [Double] = [], nodes: [Int?] = [], ends: [Wheel.End?] = []
            for (on, to) in [(8.0, 240.0), (14, 120), (14, -120), (5, 240)] {
                var w = Wheel(count: 6)
                ride(&w, steps(to) + steps(to).reversed().dropFirst(), on: on)
                left.append(w.degrees)
                peaks.append(abs(w.peakDegrees))
                nodes.append(w.index)
                _ = w.feed(firstLift(0, at: 11.8), openedAt: openedAt)
                _ = w.feed(lastLift(0, at: 11.82), openedAt: openedAt)
                ends.append(w.end)
            }
            t.check(left.allSatisfy { abs($0) < 19.5 } && peaks.allSatisfy { $0 > 90 } && nodes.allSatisfy { $0 == 0 || $0 == 5 || $0 == 1 } && ends.allSatisfy { $0 == .released },
                    "120° or 240° round and back over the same curve: unwound to near the start", "\(left) \(peaks) \(nodes) \(ends)")
        }
        do {
            // Corners, one straight side then another: a change of heading over 45° in one step is no circling and adds nothing.
            func corner(_ c: Double) -> Double {
                var w = Wheel(count: 6)
                let a = c * .pi / 180
                let path: [(Double, Double)] = (0...6).map { (0, 2 * Double($0)) } + (1...6).map { (2 * Double($0) * sin(a), 12 + 2 * Double($0) * cos(a)) }
                for (x, y) in path {
                    _ = w.feed(PadSnapshot(touching: 2, active: [ActiveContact(id: 1, xMM: 40 + x, yMM: 30 + y, downAt: 10.1),
                                                                 ActiveContact(id: 2, xMM: 60 + x, yMM: 30 + y, downAt: 10.1)]), openedAt: openedAt)
                }
                return w.degrees
            }
            let got = [40.0, -40, 60, -60, 90, -90, 120, 180].map(corner)
            t.check(zip(got, [40.0, -40, 0, 0, 0, 0, 0, 0]).allSatisfy { abs($0 - $1) < 1e-6 },
                    "corners of 40° right and left count 40 and -40; 60°, 90°, 120° and straight back count nothing", "\(got)")
        }
    }

    static func engage(_ t: Checker) {
        t.section("wheel engage (ruling 2): 25° of turn, 8 mm of centroid path, 2.5° per mm of it and both fingers moving alike, all four")
        do {
            // A 4 mm circle: 25° of turn comes before 8 mm of path.
            var w = Wheel(count: 6), early = 0.0, at = 0.0
            for d in steps(300, by: 2) where !w.engaged {
                ride(&w, [d], on: 4)
                if w.engaged { at = d * .pi / 180 * 4 } else { early = abs(w.degrees) }
            }
            t.check(early >= 25 && w.engaged && at >= 8 && at < 10, "a 4 mm circle turns past 25° but engages only after 8 mm of path",
                    "\(early)° unengaged, engaged at \(at) mm")
        }
        do {
            // A still thumb and a finger circling 15 mm: the centroid draws a 7.5 mm circle, over 300° of it. Shaking 0.1 mm a reading,
            // the thumb never adds up to a path.
            func thumbed(_ share: Double) -> Wheel {
                var w = Wheel(count: 6)
                for (k, d) in steps(360).enumerated() {
                    let f = F.pos(d, 15), s = F.pos(d, 15 * share)
                    _ = w.feed(PadSnapshot(touching: 2, active: [ActiveContact(id: 1, xMM: s.0 - 30 + 0.1 * Double(k % 2), yMM: s.1, downAt: 10.1),
                                                                 ActiveContact(id: 2, xMM: f.0, yMM: f.1, downAt: 10.1)]), openedAt: openedAt)
                }
                return w
            }
            let still = thumbed(0), drags = thumbed(0.3), along = thumbed(0.7)
            t.check(!still.engaged && still.degrees > 300 && !drags.engaged && along.engaged,
                    "a still or barely dragged thumb never engages however far the finger circles; a finger going 0.7 as far does",
                    "\(still.degrees) \(still.engaged) \(drags.engaged) \(along.engaged)")
        }
        do {
            var x = opened(menus(["default": ownerNodes, "web": webNodes])), t0 = 10.2
            for d in steps(120) { x.send(.pad(both(d, r: 12, on: 8)), at: t0); t0 += 0.008 }
            x.send(.pad(firstLift(120, at: t0)), at: t0)
            let fx = x.send(.pad(lastLift(120, at: t0 + 0.02)), at: t0 + 0.02)
            t.check(x.hud?.menuKey == "web" && fired(fx) == nil, "through the reducer: an 8 mm circle of the owner's size, a third of a turn, opens the next menu",
                    "\(x.s.wheelNote.event) \(x.s.wheelNote.degrees)")
        }
    }

    /// `path` drawn at 8 ms a reading, slow at both ends, by two fingers 24 mm apart that each shake up to `shake` mm (seeded):
    /// the menu a lift would open, of 6; nil when the dial never opened.
    static func drawn(_ path: [Point], shake: Double, seed: Int) -> Int? {
        var state = UInt64(seed + 1) &* 0x9E37_79B9_7F4A_7C15
        func off() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return shake * (Double(state >> 33) / Double(1 << 30) - 1)
        }
        var sums = [0.0]
        for (p, q) in zip(path, path.dropFirst()) { sums.append(sums[sums.count - 1] + hypot(q.x - p.x, q.y - p.y)) }
        let length = sums[sums.count - 1], readings = max(12, Int(length / 0.9))
        var w = Wheel(count: 6), j = 0
        for k in 0...readings {
            let at = length * (1 - cos(.pi * Double(k) / Double(readings))) / 2
            while j < path.count - 2, sums[j + 1] < at { j += 1 }
            let f = min(1, (at - sums[j]) / (sums[j + 1] - sums[j]))
            let x = 60 + path[j].x + f * (path[j + 1].x - path[j].x), y = 37 + path[j].y + f * (path[j + 1].y - path[j].y)
            _ = w.feed(PadSnapshot(touching: 2, active: [ActiveContact(id: 1, xMM: x - 12 + off(), yMM: y + off(), downAt: 10.1),
                                                         ActiveContact(id: 2, xMM: x + 12 + off(), yMM: y + off(), downAt: 10.1)]), openedAt: openedAt)
        }
        return w.index
    }

    /// The verifier's finding (2026-12-25): shaken by 0.15 mm, ordinary scrolls engaged.
    static func shapes(_ t: Checker) {
        t.section("wheel engage on whole gestures, 100 seeded runs each, fingers shaking 0.15 mm: circles open the dial, scrolls do not")
        func curve(_ f: (Double) -> (Double, Double)) -> [Point] { (0...400).map { let p = f(Double($0) / 400); return Point(x: p.0, y: p.1) } }
        func bend(_ mm: Double, _ degrees: Double) -> [Point] {
            let a = degrees * .pi / 180, r = mm / a
            return curve { (r * (1 - cos($0 * a)), r * sin($0 * a)) }
        }
        func ellipse(_ from: Double) -> [Point] { curve { (1.5 * sin(from + 2 * .pi * $0), 12.5 * cos(from + 2 * .pi * $0)) } }
        func sides(_ p: [(Double, Double)]) -> [Point] { p.map { Point(x: $0.0, y: $0.1) } }
        let scrolls: [(String, [Point])] = [
            ("30 mm bending 35°", bend(30, 35)), ("40 mm bending 45°", bend(40, 45)),
            ("25 mm and a 3 mm hook", sides([(0, 0), (0, 25), (3, 25)])), ("a square corner, 20 mm each way", sides([(0, 0), (0, 20), (20, 20)])),
            ("25 mm out and back 3 mm over", sides([(0, 0), (0, 25), (3, 25), (3, 0)])),
            ("a 25 x 3 mm ellipse from its tip", ellipse(0)), ("the same from its side", ellipse(.pi / 2)),
        ]
        let circles: [(String, [Point])] = [5.0, 7, 9, 15].flatMap { r in
            [240.0, -240].map { turn in ("\(Int(r)) mm \(turn > 0 ? "cw" : "ccw")", curve { (r * sin($0 * turn * .pi / 180), r * cos($0 * turn * .pi / 180)) }) }
        }
        func lit(_ path: [Point]) -> Int { (0..<100).filter { drawn(path, shake: 0.15, seed: $0) != nil }.count }
        let quiet = scrolls.map { ($0.0, lit($0.1)) }, loud = circles.map { ($0.0, lit($0.1)) }
        print("  note: lit of 100: " + (quiet + loud).map { "\($0.0) \($0.1)" }.joined(separator: "; "))
        t.check(quiet.allSatisfy { $0.1 <= 2 }, "bent, hooked, cornered, out-and-back and narrow oval scrolls open it in at most 2 runs of 100", "\(quiet)")
        t.check(loud.allSatisfy { $0.1 >= 95 }, "circles of 5, 7, 9 and 15 mm, two thirds of a turn either way, open it in at least 95 of 100", "\(loud)")
        t.check(circles.allSatisfy { drawn($0.1, shake: 0, seed: 0) != nil } && scrolls.allSatisfy { drawn($0.1, shake: 0, seed: 0) == nil },
                "and with no shaking at all: every circle does, no scroll does")
    }

    static func replay(_ t: Checker) {
        t.section("wheel on the owner's recorded orbit (orbit-cw, 6 menus): it opens the dial and its release opens a menu")
        guard let takes = recordedTakes(), let tr = takes.first(where: { $0.label == "orbit-cw" }) else { return }
        // The take holds no lift records: its two-finger frames, then both fingers lift where they were.
        let frames = tr.frames.filter { $0.contacts.count == 2 }
        var x = opened(menus(Dictionary(uniqueKeysWithValues: ["default", "a", "b", "c", "d", "e"].map { ($0, webNodes) }))), pads: [PadSnapshot] = []
        for f in frames {
            pads.append(PadSnapshot(touching: 2, active: f.contacts.map { ActiveContact(id: Int32($0.key), xMM: $0.x, yMM: $0.y, downAt: 10.1) }))
            x.send(.pad(pads[pads.count - 1]), at: 10.2 + f.t)
        }
        let m = model(x)
        guard let end = frames.last.map({ 10.21 + $0.t }), let last = pads.last?.active else { return t.check(false, "the take has two-finger frames") }
        func lift(_ c: ActiveContact, _ at: Double) -> LiftedContact { LiftedContact(id: c.id, xMM: c.xMM, yMM: c.yMM, downAt: 10.1, liftedAt: at) }
        var fx = x.send(.pad(PadSnapshot(touching: 1, active: [last[1]], lifted: lift(last[0], end))), at: end)
        fx += x.send(.pad(PadSnapshot(touching: 0, active: [], lifted: lift(last[1], end + 0.02))), at: end + 0.02)
        let n = x.s.wheelNote
        print("  note: orbit-cw turned \(fmt(n.degrees, 1))° (peak \(fmt(n.peakDegrees, 1))°), gap \(fmt(n.gapMM, 1)) mm: "
              + "menu \(n.index.map(String.init) ?? "none") of \(n.items), \(n.event)")
        t.check((180..<230).contains(n.degrees) && m?.dial?.index == n.index && n.event == "switched" && [3, 4].contains(n.index) && fired(fx) == nil,
                "about 200° clockwise: three or four menus on, opened by the release", "\(n.degrees)° \(n.event) \(fx)")
    }
}

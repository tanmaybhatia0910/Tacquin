// The menu dial (docs/11 §15, owner ruling 2026-12-29: a two-finger swipe towards a menu): the pure two-finger model, its reducer
// wiring and the ring model fields the HUD reads. Its steps are not in the M3 trace (registered after MenuWiringTests and after
// StrokeWiring's zero-drawing check). SAFETY: pure; scripted pad readings only, nothing here touches the OS.
import Foundation
import InputCore
import ShellCore

enum WheelTests {
    static func run(_ t: Checker) {
        points(t)
        start(t)
        mind(t)
        shaky(t)
        ends(t)
        unchanged(t)
        view(t)
        thumb(t)
        switches(t)
        edges(t)
        spent(t)
        order(t)
        list(t)
        notes(t)
    }

    static let openedAt = 10.0

    /// Two contacts side by side, 2 x `r` mm apart, their middle `mm` towards `degrees` (clockwise from up) of the pad's centre.
    static func pair(_ degrees: Double, _ mm: Double = 12, r: Double = 15, a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1) -> [ActiveContact] {
        let (x, y) = F.pos(degrees, mm)
        return [ActiveContact(id: a, xMM: x - r, yMM: y, downAt: downAt), ActiveContact(id: b, xMM: x + r, yMM: y, downAt: downAt)]
    }

    static func both(_ degrees: Double, _ mm: Double = 12, r: Double = 15, a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1) -> PadSnapshot {
        PadSnapshot(touching: 2, active: pair(degrees, mm, r: r, a: a, b: b, downAt: downAt))
    }

    /// Contact a lifts there, b stays down.
    static func firstLift(_ degrees: Double, _ mm: Double = 12, r: Double = 15, a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1, at t: Double) -> PadSnapshot {
        let p = pair(degrees, mm, r: r, a: a, b: b, downAt: downAt)
        return PadSnapshot(touching: 1, active: [p[1]], lifted: LiftedContact(id: a, xMM: p[0].xMM, yMM: p[0].yMM, downAt: downAt, liftedAt: t))
    }

    /// Then b lifts: nothing is down.
    static func lastLift(_ degrees: Double, _ mm: Double = 12, r: Double = 15, a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1, at t: Double) -> PadSnapshot {
        let p = pair(degrees, mm, r: r, a: a, b: b, downAt: downAt)
        return PadSnapshot(touching: 0, active: [], lifted: LiftedContact(id: b, xMM: p[1].xMM, yMM: p[1].yMM, downAt: downAt, liftedAt: t))
    }

    /// The pair landing at the pad's centre, then straight to each point of `way` in turn (degrees and mm from there), read about every 1 mm.
    static func along(_ way: [(Double, Double)]) -> [(Double, Double)] {
        func xy(_ p: (Double, Double)) -> (Double, Double) { (p.1 * sin(p.0 * .pi / 180), p.1 * cos(p.0 * .pi / 180)) }
        var out = [(0.0, 0.0)], at = (0.0, 0.0)
        for p in way.map(xy) {
            let n = max(1, Int(hypot(p.0 - at.0, p.1 - at.1).rounded()))
            for k in 1...n {
                let f = Double(k) / Double(n), x = at.0 + (p.0 - at.0) * f, y = at.1 + (p.1 - at.1) * f
                out.append((atan2(x, y) * 180 / .pi, hypot(x, y)))
            }
            at = p
        }
        return out
    }

    static func go(_ w: inout Wheel, _ way: [(Double, Double)], r: Double = 15) {
        for (d, mm) in along(way) { _ = w.feed(both(d, mm, r: r), openedAt: openedAt) }
    }

    /// The menu a lift would open after `way`, of `n` with `current` open; nil: the dial never opened.
    static func at(_ n: Int, _ current: Int, _ way: [(Double, Double)]) -> Int? {
        var w = Wheel(count: n, current: current)
        go(&w, way)
        return w.index
    }

    /// Menu k of n lies this way (degrees clockwise from up).
    static func way(_ k: Int, of n: Int) -> Double { Double(k) * 360 / Double(n) }

    static func model(_ x: Session) -> RingModel? { RingModel.make(x.s, pinNames: PrototypeTests.names()) }
    static func reResolves(_ fx: [Effect]) -> Bool { ReleaseRuleTests.reResolves(fx) }

    // MARK: The pure model

    static func points(_ t: Checker) {
        t.section("menu dial (docs/11 §15): the menu that lies the way two fingers go, whichever is open, for 2 to 8 menus")
        t.check(WheelParams.menus == 2...8, "2 to 8 menus")
        var wrong: [String] = [], tried = 0
        for n in 2...8 {
            for k in 0..<n {
                for off in stride(from: -15.0, through: 15, by: 5) {
                    for mm in [9.0, 12, 20, 40] {
                        for current in 0..<n {
                            tried += 1
                            let got = at(n, current, [(way(k, of: n) + off, mm)])
                            if got != k { wrong.append("\(k) of \(n), \(fmt(off, 0))° off, \(fmt(mm, 0)) mm, \(current) open: \(String(describing: got))") }
                        }
                    }
                }
            }
        }
        t.check(wrong.isEmpty && tried == 5684, "9 to 40 mm within 15° of any of them picks that one (\(tried) swipes)", "\(wrong.prefix(5)) of \(wrong.count), \(tried)")
        t.check([8.5, 15, 25].allSatisfy { r in var w = Wheel(count: 8); go(&w, [(135, 12)], r: r); return w.index == 3 }, "fingers 17, 30 or 50 mm apart: the same")
        t.check((2...8).allSatisfy { n in (0..<n).allSatisfy { at(n, 0, [(way($0, of: n), 7.5)]) == nil } }, "7.5 mm any way: nothing opens")
        // Hysteresis: 3° past the middle between two, either way round, at the same distance from the start.
        func over(_ n: Int, _ to: Double) -> Int? { at(n, 0, [(0, 12), (to, 12)]) }
        t.check((3...8).allSatisfy { n in
            let half = 180 / Double(n)
            return over(n, half + 2) == 0 && over(n, half + 4) == 1 && over(n, -half - 2) == 0 && over(n, -half - 4) == n - 1
        }, "the one reached is left 3° past the middle between two, not before, for 3 to 8 menus")
        var none = Wheel(count: 0), one = Wheel(count: 1), over9 = Wheel(count: 9)
        go(&none, [(0, 20)]); go(&one, [(0, 20)]); go(&over9, [(0, 20)])
        t.check([none, one, over9].allSatisfy { $0.phase == .idle && !$0.engaged && $0.index == nil }, "no menu, a single one or 9: no dial")
    }

    static func start(_ t: Checker) {
        t.section("menu dial: back where the fingers landed is the open menu again, however far they went")
        var wrong: [String] = []
        for n in 2...8 {
            for d in stride(from: 0.0, to: 360, by: 15) {
                for mm in [9.0, 12, 20, 30, 40] {
                    // Back to within 3 mm of the landing point, on any side of it.
                    for (side, short) in [(0.0, 0.0), (90, 3), (180, 3), (270, 3)] where at(n, n - 1, [(d, mm), (d + side, short)]) != n - 1 {
                        wrong.append("\(n) menus, \(fmt(mm, 0)) mm at \(fmt(d, 0))°, back to \(fmt(short, 0)) mm")
                    }
                }
            }
        }
        t.check(wrong.isEmpty, "9 to 40 mm out and back, for 2 to 8 menus: the open one", "\(wrong.prefix(5)) of \(wrong.count)")
        var near: [String] = []
        for n in 2...8 {
            for d in stride(from: 0.0, to: 360, by: 15) {
                for mm in [20.0, 30, 40] {
                    for side in [0.0, 90, 180, 270] where at(n, n - 1, [(d, mm), (d + side, 6)]) != n - 1 { near.append("\(n) menus, \(fmt(mm, 0)) mm at \(fmt(d, 0))°, 6 mm to \(fmt(side, 0))°") }
                }
            }
        }
        t.check(near.isEmpty, "after 20 to 40 mm, back to within 6 mm is near enough: not the menu opposite", "\(near.prefix(5)) of \(near.count)")
        t.check((2...8).allSatisfy { n in (0..<n).allSatisfy { at(n, 0, [(20, 35), (0, 0), (way($0, of: n), 12)]) == $0 } },
                "and from there a swipe counts from the landing point again, as the first one did")
        t.check(at(8, 2, [(0, 30), (0, 0), (90, 6)]) == 2, "leaving it takes a whole swipe: 6 mm is still the open one")
    }

    static func mind(_ t: Checker) {
        t.section("menu dial: a changed mind takes a short way, also after a long swipe")
        /// How far (mm) the fingers go towards menu `j` before it is picked, after `mm` towards menu 0.
        func far(_ n: Int, _ j: Int, after mm: Double) -> Double? {
            var w = Wheel(count: n)
            go(&w, [(0, mm)])
            let d = way(j, of: n) * .pi / 180
            for s in stride(from: 0.5, through: 60, by: 0.5) {
                let x = s * sin(d), y = mm + s * cos(d)
                _ = w.feed(both(atan2(x, y) * 180 / .pi, hypot(x, y)), openedAt: openedAt)
                if w.index == j { return s }
            }
            return nil
        }
        var most = 0.0, never: [String] = []
        for n in 2...8 {
            for j in 1..<n {
                for mm in stride(from: 14.0, through: 35, by: 1) { if let s = far(n, j, after: mm) { most = max(most, s) } else { never.append("\(j) of \(n) after \(mm)") } }
            }
        }
        print("  note: at most \(most) mm to any other menu")
        t.check(never.isEmpty && most <= 36, "any other menu is at most 36 mm away, after 14 to 35 mm the wrong way", "\(most) \(never)")
        t.check([1, 7].allSatisfy { k in stride(from: 14.0, through: 35, by: 1).allSatisfy { far(8, k, after: $0).map { $0 <= 12 } == true } }, "the one beside it, of 8: 12 mm")
    }

    /// `path` drawn at 8 ms a reading, slow at both ends, by two fingers 24 mm apart that settle up to 1 mm one way as they land, roll 1 mm
    /// another way as they lift and shake up to 0.15 mm (all seeded): the menu a lift would open; nil when the dial never opened.
    static func drawn(_ path: [Point], of n: Int = 8, seed: Int, share: Double = 1) -> Int? {
        var state = UInt64(seed + 1) &* 0x9E37_79B9_7F4A_7C15
        func random() -> Double { state = state &* 6364136223846793005 &+ 1442695040888963407; return Double(state >> 33) / Double(1 << 30) - 1 }
        var sums = [0.0]
        for (p, q) in zip(path, path.dropFirst()) { sums.append(sums[sums.count - 1] + hypot(q.x - p.x, q.y - p.y)) }
        let length = sums[sums.count - 1], readings = max(12, Int(length / 0.9)), land = random() * .pi, roll = random() * .pi
        var w = Wheel(count: n), j = 0
        for k in 0...readings {
            let at = length * (1 - cos(.pi * Double(k) / Double(readings))) / 2
            while j < path.count - 2, sums[j + 1] < at { j += 1 }
            let f = min(1, (at - sums[j]) / max(sums[j + 1] - sums[j], 1e-9)), s = min(1, Double(k) / 3), l = max(0, Double(k - readings + 3) / 3)
            let dx = path[j].x + f * (path[j + 1].x - path[j].x), dy = path[j].y + f * (path[j + 1].y - path[j].y)
            let x = 60 + s * sin(land) + l * sin(roll), y = 37 + s * cos(land) + l * cos(roll)
            func off() -> Double { 0.15 * random() }
            _ = w.feed(PadSnapshot(touching: 2, active: [ActiveContact(id: 1, xMM: x + dx * share - 12 + off(), yMM: y + dy * share + off(), downAt: 10.1),
                                                         ActiveContact(id: 2, xMM: x + dx + 12 + off(), yMM: y + dy + off(), downAt: 10.1)]), openedAt: openedAt)
        }
        return w.index
    }

    static func shaky(_ t: Checker) {
        t.section("menu dial on whole gestures of 8 menus, 100 seeded runs each: landing 1 mm off, shaking 0.15 mm, rolling 1 mm at the lift")
        /// `mm` long, its ends on a line towards `degrees`, bent by `bend` degrees in all.
        func arc(_ degrees: Double, _ mm: Double, bend: Double) -> [Point] {
            var p = [Point(x: 0, y: 0)]
            for i in 0..<40 {
                let h = (degrees + bend * ((Double(i) + 0.5) / 40 - 0.5)) * .pi / 180
                p.append(Point(x: p[i].x + mm / 40 * sin(h), y: p[i].y + mm / 40 * cos(h)))
            }
            return p
        }
        func right(_ off: Double, _ mm: Double, bend: Double = 0) -> Int { (0..<100).filter { drawn(arc(way($0 % 8, of: 8) + off, mm, bend: bend), seed: $0) == $0 % 8 }.count }
        let straight = [12.0, 15, 20, 30, 40].map { mm in (mm, min(right(-15, mm), right(15, mm))) }, near = right(0, 10)
        let bent = [15.0, 25, 40].map { mm in (mm, min(right(8, mm, bend: 20), right(-8, mm, bend: -20))) }
        print("  note: right of 100: 15° off \(straight.map { "\(fmt($0.0, 0)) mm \($0.1)" }.joined(separator: ", ")); straight at it, 10 mm \(near); bending 20° \(bent.map { "\(fmt($0.0, 0)) mm \($0.1)" }.joined(separator: ", "))")
        t.check(straight.allSatisfy { $0.1 >= ($0.0 < 15 ? 90 : 98) }, "15° off: at least 90 right at 12 mm, 98 from 15 mm on", "\(straight)")
        t.check(near >= 98 && bent.allSatisfy { $0.1 >= 98 }, "10 mm straight at it, or 15 to 40 mm bending 20°: at least 98", "\(near) \(bent)")
        let up = [Point(x: 0, y: 0), Point(x: 0, y: 30)], little = [Point(x: 0, y: 0), Point(x: 0, y: 4)], none = [Point(x: 0, y: 0), Point(x: 0, y: 0)]
        let quiet = [("a parked thumb", up, 0.0), ("a dragged thumb", up, 0.3), ("a pinch", up, -1), ("a tap", none, 1), ("a drift of 4 mm", little, 1)].map { g in
            (g.0, (2...8).map { n in (0..<100).filter { drawn(g.1, of: n, seed: $0, share: g.2) != nil }.count }.reduce(0, +))
        }
        t.check(quiet.allSatisfy { $0.1 == 0 }, "a thumb that is parked or dragged 0.3 as far, a pinch, a two-finger tap and a 4 mm drift: never, for 2 to 8 menus", "\(quiet)")
        t.check((0..<100).allSatisfy { drawn(up, seed: $0, share: 0.7) == 0 }, "a finger going 0.7 as far as the other is no thumb: always")
    }

    static func ends(_ t: Checker) {
        t.section("menu dial: a release is proven by lifts; anything else ends the pair with nothing opened")
        // Drops the pad reading's result: these readings are fed for the state they leave.
        func feed(_ w: inout Wheel, _ p: PadSnapshot) { _ = w.feed(p, openedAt: openedAt) }
        func engaged() -> Wheel {
            var w = Wheel(count: 6)
            go(&w, [(60, 12)])
            return w
        }
        do {
            var w = engaged()   // 12 mm towards 60° = menu 1
            let first = w.feed(firstLift(60, at: 10.8), openedAt: openedAt), phase = w.phase
            let again = w.feed(firstLift(60, at: 10.8), openedAt: openedAt)
            let last = w.feed(lastLift(60, at: 10.82), openedAt: openedAt)
            t.check(first == nil && phase == .lifting && again == nil && last == 1 && w.phase == .idle && w.end == .released,
                    "first finger lifts: frozen, nothing yet; the other lifts: the release names menu 1",
                    "\(String(describing: first)) \(phase) \(String(describing: last)) \(w.phase)")
            // The release proof with the centroid jump: a lifted, so the readings are b's alone, 15 mm from the pair's centroid, and
            // b goes back past the start and on. Then b lifts: still menu 1.
            var j = engaged()
            feed(&j, firstLift(60, at: 10.8))
            for (d, mm) in along([(60, 12), (240, 25)]) { feed(&j, PadSnapshot(touching: 1, active: [pair(d, mm)[1]], lifted: firstLift(60, at: 10.8).lifted)) }
            let alone = (j.phase, j.degrees, j.index), named = j.feed(lastLift(240, 25, at: 10.9), openedAt: openedAt)
            t.check(alone.0 == .lifting && abs(alone.1 - 60) < 1e-6 && alone.2 == 1 && named == 1,
                    "one finger lifted, the other goes on alone the other way: a one-contact reading aims at nothing; its lift names menu 1",
                    "\(alone) \(String(describing: named))")
            var v = engaged()
            let a = pair(60)[0]
            let together = v.feed(PadSnapshot(touching: 0, active: [],
                                              lifted: LiftedContact(id: 1, xMM: a.xMM, yMM: a.yMM, downAt: 10.1, liftedAt: 10.8)), openedAt: openedAt)
            t.check(together == 1, "both lift in one reading: the release names menu 1")
        }
        do {
            var w = engaged()
            feed(&w, PadSnapshot(touching: 2, active: [pair(60)[0], F.contact(280, 15, id: 3, downAt: 10.5)]))
            t.check(w.phase == .moving && w.pair.map(\.id) == [1, 3] && !w.engaged && w.farMM == 0,
                    "a pair change (b lifts as c lands) restarts: new pair, not engaged, from where it is")
            var three = engaged(), over = engaged()
            let r3 = three.feed(PadSnapshot(touching: 3, active: pair(60) + [F.contact(10, 30, id: 3, downAt: 10.5)]), openedAt: openedAt)
            let ro = over.feed(PadSnapshot(touching: 4, active: []), openedAt: openedAt)
            let bad: [Double] = [.nan, .infinity, 1e300, -1e6]
            let broken = bad.flatMap { v -> [Bool] in
                var p = pair(60, 13), q = pair(60, 13)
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
            for (d, mm) in along([(90, 20)]) {
                feed(&tap, both(d, mm, downAt: 9.9))
                feed(&mixed, PadSnapshot(touching: 2, active: [pair(d, mm, downAt: 9.9)[0], pair(d, mm)[1]]))
            }
            var lifting = engaged()
            feed(&lifting, firstLift(60, at: 10.8))
            let landed = lifting.feed(PadSnapshot(touching: 2, active: [pair(60)[1], F.contact(0, 20, id: 3, downAt: 10.81)]), openedAt: openedAt)
            var stale = engaged()
            feed(&stale, firstLift(60, at: 10.8))
            let wrong = stale.feed(PadSnapshot(touching: 0, active: [], lifted: firstLift(60, at: 10.8).lifted), openedAt: openedAt)
            var gone = engaged()   // a finger leaves the reading with no lift record (not provably lifted)
            feed(&gone, PadSnapshot(touching: 1, active: [pair(60)[1]]))
            let goneThen = gone.feed(lastLift(60, at: 10.82), openedAt: openedAt)
            t.check(tap.phase == .idle && !tap.engaged && mixed.phase == .idle && !mixed.engaged && landed == nil && lifting.pair.map(\.id) == [2, 3] && !lifting.engaged
                    && wrong == nil && stale.phase == .idle && goneThen == nil && gone.phase == .idle,
                    "contacts down before the open, both or one of the two, never open it; a contact landing while lifting restarts; a lift record of the wrong "
                    + "finger, or a finger gone with no lift record, cancels")
        }
        do {
            var small = Wheel(count: 6)
            go(&small, [(60, 5)])
            let s1 = small.feed(firstLift(60, 5, at: 10.8), openedAt: openedAt)
            var back = engaged()
            for (d, mm) in [(60.0, 9.0), (60, 6), (60, 3), (60, 1)] { feed(&back, both(d, mm)) }
            feed(&back, firstLift(60, 1, at: 10.8))
            let own = back.feed(lastLift(60, 1, at: 10.82), openedAt: openedAt)
            t.check(s1 == nil && small.phase == .idle && small.end == .unengaged && own == 0 && back.end == .released,
                    "a pair that never engaged ends at its first lift; back where it landed, the release names the open's own menu")
        }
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

    /// The pair along `way`, 8 ms a reading from 10.2, then both lift.
    static func script(_ way: [(Double, Double)]) -> [(Double, PadSnapshot)] {
        let at = along(way), (d, mm) = at[at.count - 1], end = 10.2 + Double(at.count) * 0.008
        return at.enumerated().map { (10.2 + Double($0.offset) * 0.008, both($0.element.0, $0.element.1)) }
            + [(end, firstLift(d, mm, at: end)), (end + 0.02, lastLift(d, mm, at: end + 0.02))]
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
        // A pinch: they spread along their line. A rest: still for a second.
        let pinch = (0...10).map { k -> (Double, PadSnapshot) in
            let f: Double = 1 + Double(k) / 2   // both move out along their own line
            let a = at(cx - 5 * f, cy - 3 * f, id: 1), b = at(cx + 5 * f, cy + 3 * f, id: 2)
            return (10.2 + Double(k) * 0.01, PadSnapshot(touching: 2, active: [a, b]))
        }
        let rest = (0...10).map { k in (10.2 + Double(k) * 0.1, both(30, 18)) }
        // Thumb and finger: a thumb landed after the open and still, a finger sliding straight towards it; and a
        // thumb down since before the open while the finger sweeps a 40° arc round it (an opening-tap contact never opens it).
        let towards = (0...10).map { k -> (Double, PadSnapshot) in
            (10.2 + Double(k) * 0.01, PadSnapshot(touching: 2, active: [at(30, 15, id: 1), at(70 - Double(k) * 2, 50 - Double(k) * 1.75, id: 2)]))
        }
        let arc = (0...8).map { k -> (Double, PadSnapshot) in
            let a = Double(k) * 5 * Double.pi / 180
            return (10.2 + Double(k) * 0.01, PadSnapshot(touching: 2, active: [at(30, 15, id: 1, downAt: 9.5),
                                                                              at(30 + 35 * sin(a), 15 + 35 * cos(a), id: 2)]))
        }
        // A still thumb with a finger circling (15 mm) for a whole turn; a knob twist; a tap; a slow drift that ends under 8 mm.
        let parked = (0...72).map { k -> (Double, PadSnapshot) in
            let p = F.pos(Double(k) * 5, 15)
            return (10.2 + Double(k) * 0.008, PadSnapshot(touching: 2, active: [at(20 + 0.1 * Double(k % 2), 15, id: 1), at(p.0, p.1, id: 2)]))
        }
        let knob = (0...18).map { k -> (Double, PadSnapshot) in
            let p = F.pos(Double(k) * 5, 15), q = F.pos(Double(k) * 5 + 180, 15)
            return (10.2 + Double(k) * 0.01, PadSnapshot(touching: 2, active: [at(p.0, p.1, id: 1), at(q.0, q.1, id: 2)]))
        }
        let lone = (0...20).map { k in (10.2 + Double(k) * 0.008, PadSnapshot(touching: 1, active: [pair(180, Double(k))[0]])) }
        let drift = (0...40).map { k in (10.2 + Double(k) * 0.05, both(180, 7.5 * Double(k) / 40)) }
        let quiet: [(String, [(Double, PadSnapshot)])] = [("7 mm, then both lift", script([(180, 7)])), ("a pinch", pinch), ("a rest", rest), ("a tap", script([(0, 0)])),
                     ("a slow drift of 7.5 mm", drift), ("one finger going 20 mm", lone), ("thumb still, finger towards it", towards), ("thumb down before the open, finger arcs 40°", arc),
                     ("thumb still, finger circling 360°", parked), ("a knob twist of 90° (the line turns, the pair goes nowhere)", knob)]
        let same: [String] = quiet.filter { compare($0.1).same }.map { $0.0 }
        t.check(same.count == quiet.count, "on and off give identical effects, ring models and HUD state: \(quiet.map { $0.0 }.joined(separator: "; "))",
                "only \(same)")
        let loud = compare(script([(180, 12)]))
        t.check(!loud.same && loud.on.hud?.menuKey == "web" && loud.off.hud?.menuKey == "default",
                "the comparison can see a difference: a swipe down opens the menu that lies there with wheel mode on, nothing with it off")
        // By design (owner, 2026-12-29): a scroll with the ring open is a swipe, straight or bent.
        let scrolls = [slide((0...20).map { (0, 10 - Double($0)) }), slide((0...40).map { k in let a = Double(k) / 160; return (120 * (1 - cos(a)), 15 - 120 * sin(a)) })]
        t.check(scrolls.allSatisfy { !compare($0).same }, "a two-finger scroll of 20 mm, straight or bending 14°, opens the dial")
        t.check(compare(script([(180, 20)]), set: menus(["default": ownerNodes])).same, "a single menu: a swipe does nothing at all")
    }

    // MARK: Reducer: what a release opens

    static let owner = ReleaseRuleTests.ownerMenu   // dock-1, dock-4, more ▸ (Reveal, Hide, Quit), dock-2, dock-5, dock-3

    /// Two fingers land at the pad's centre and go `mm` towards `degrees` (clockwise from up; menu k of n lies at `way(k, of: n)`), 8 ms a
    /// reading from `t0`, keeping the ring model just before the lift; then both lift.
    @discardableResult
    static func swipe(_ x: inout Session, _ degrees: Double, _ mm: Double = 12, a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1, t0: Double = 10.2,
                      lift: Bool = true, r: Double = 15) -> (before: RingModel?, fx: [Effect], end: Double) {
        swipe(&x, along: [(degrees, mm)], a: a, b: b, downAt: downAt, t0: t0, lift: lift, r: r)
    }

    /// The same along `way`: points to go to in turn, each (degrees, mm) from where the fingers landed.
    @discardableResult
    static func swipe(_ x: inout Session, along way: [(Double, Double)], a: Int32 = 1, b: Int32 = 2, downAt: Double = 10.1, t0: Double = 10.2,
                      lift: Bool = true, r: Double = 15) -> (before: RingModel?, fx: [Effect], end: Double) {
        var t = t0
        let at = along(way), (d, mm) = at[at.count - 1]
        for (d, mm) in at { x.send(.pad(both(d, mm, r: r, a: a, b: b, downAt: downAt)), at: t); t += 0.008 }
        let before = model(x)
        guard lift else { return (before, [], t) }
        var fx = x.send(.pad(firstLift(d, mm, r: r, a: a, b: b, downAt: downAt, at: t)), at: t)
        fx += x.send(.pad(lastLift(d, mm, r: r, a: a, b: b, downAt: downAt, at: t + 0.02)), at: t + 0.02)
        return (before, fx, t + 0.02)
    }

    static func view(_ t: Checker) {
        t.section("ring model (docs/11 §15): the dial the HUD draws; nil until engaged; the ring's own nodes never light or move")
        var x = opened(menus(["default": ownerNodes, "web": webNodes, "dev": webNodes]))
        let before = model(x)
        var renders: [Bool] = [], t0 = 10.2, dials: [Int] = []
        for (d, mm) in along([(0, 12), (0, 0), (120, 12), (0, 0), (240, 12)]) {   // default (the open one), dev, web
            renders.append(x.send(.pad(both(d, mm)), at: t0).contains(.render)); t0 += 0.008
            if let i = model(x)?.dial?.index, i != dials.last { dials.append(i) }
        }
        let m = model(x)
        t.check(renders.prefix(8).allSatisfy { !$0 } && renders.filter { $0 }.count == 4 && dials == [0, 1, 0, 2],
                "nothing drawn for the first 7 mm, then one render as it opens and one for each change: a menu reached, or the open one back at the start", "\(renders) \(dials)")
        t.check(m?.dial?.menus == ["default", "dev", "web"] && m?.dial?.name == "Web" && m?.caption == "Menu: Web" && m?.slots == before?.slots
                && m?.litSector == nil && m?.dotOnPad == nil, "the menus in order, the one a release opens, and the caption; the ring's slots are as they were",
                "\(String(describing: m?.dial)) \(String(describing: m?.caption))")
        var below = opened(menus(["default": ownerNodes, "web": webNodes]))
        below.s.hud?.level = Level(path: [2])
        t.check(swipe(&below, 180, lift: false).before?.caption == "Menu: Web", "on a ring below the root too")
        let click = x.send(.leftMouseDown(both(240)), at: t0)
        t.check(fired(click) == nil && !reResolves(click) && click.contains(.pulseHub), "a click while the dial is open is inert")
    }

    // MARK: Any third contact cancels (owner ruling, 2026-11-26)

    static func thumb(_ t: Checker) {
        t.section("wheel (owner ruling 2026-11-26): any third contact on the pad cancels the pair, down before the open or not")
        for (name, downAt) in [("down since before the open", 9.5), ("landed after it", 10.15)] {
            var x = opened(menus(["default": ownerNodes, "web": webNodes]))
            let r = swipe(&x, 180, lift: false)
            let lit = r.before?.dial?.index == 1
            let thumb = F.contact(200, 30, id: 9, downAt: downAt)
            x.send(.pad(PadSnapshot(touching: 3, active: pair(180) + [thumb])), at: r.end)
            let ended = x.s.wheelNote.event, gone = x.hud?.wheel == nil && model(x)?.dial == nil
            let p = pair(180)
            var fx = x.send(.pad(PadSnapshot(touching: 2, active: [p[1], thumb], lifted: firstLift(180, at: r.end + 0.01).lifted)), at: r.end + 0.01)
            fx += x.send(.pad(PadSnapshot(touching: 1, active: [thumb], lifted: lastLift(180, at: r.end + 0.03).lifted)), at: r.end + 0.03)
            t.check(lit && ended == "contacts" && gone && fired(fx) == nil && x.hud?.wheel?.engaged != true && x.hud?.menuKey == "default" && p[1].id == 2,
                    "a swipe reaches web, then a third contact (\(name)): cancelled at once, and the pair's lifts open and fire nothing", "\(ended) \(fx)")
        }
        // The second finger gone in the same reading as a thumb from before the open turns active: two contacts, no pair.
        var w = Wheel(count: 6)
        go(&w, [(90, 12)])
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
        t.section("menu dial: any swiping pair, close or wide, opens it; the release opens the menu reached, and it is used at once")
        let two = menus(["default": ownerNodes, "web": webNodes])
        for r in [8.5, 15, 25] {   // 17, 30 and 50 mm apart
            var x = opened(two)
            let lastInput = x.hud?.lastInputAt
            let o = swipe(&x, 180, r: r)
            let note = x.s.wheelNote
            t.check(x.hud?.menuKey == "web" && x.hud?.level == .one && x.hud?.wheel == nil && x.hud?.preview == nil && fired(o.fx) == nil
                    && !reResolves(o.fx) && o.fx.contains(.render) && !o.fx.contains(.pulseHub) && started(o.fx, .maxOpenWithoutInput) == nil
                    && x.hud?.lastInputAt == lastInput && note.event == "switched" && note.items == 2 && note.index == 1,
                    "fingers \(fmt(2 * r, 0)) mm apart, 12 mm down: web's root ring opens; nothing fired or re-resolved; the 10 s cap not restarted",
                    "\(o.fx) \(String(describing: x.hud?.menuKey)) \(note.event)")
            let down = o.end + 0.1
            x.send(.pad(F.one(60, 20, id: 7, downAt: down)), at: down + 0.04)
            let lit = model(x)?.litSector
            let click = x.send(.leftMouseDown(F.one(60, 20, id: 7, downAt: down)), at: down + 0.1)
            t.check(lit == 1 && fired(click) == .openPin(bundleID: F.bundleIDs[7]), "then one finger uses it as any ring: node 1 of web (dock 8) opens", "\(String(describing: lit)) \(click)")
        }
        var x = opened(two), y = opened(two), z = opened(two)
        let up = swipe(&x, 0), back = swipe(&y, along: [(180, 30), (0, 0)]), changed = swipe(&z, along: [(180, 12), (0, 12)])
        t.check([x, y, z].allSatisfy { $0.hud?.menuKey == "default" && $0.s.wheelNote.event == "kept" && $0.hud?.wheel == nil && model($0)?.dial == nil }
                && [up, back, changed].allSatisfy { fired($0.fx) == nil && $0.fx.contains(.render) } && up.before?.caption == "Menu: Everywhere",
                "a swipe at the open menu, back where it began, or a changed mind: the menu stays, the dial goes, the ring stays open")
        var there = opened(two)
        let first = swipe(&there, 180)
        swipe(&there, 0, a: 3, b: 4, downAt: first.end + 0.05, t0: first.end + 0.1)
        t.check(there.hud?.menuKey == "default", "and the dial goes back again from the menu it opened")
        // Eight menus, every one from every other, through the reducer.
        let names = ["default", "a", "b", "c", "d", "e", "f", "g"], eight = menus(Dictionary(uniqueKeysWithValues: names.map { ($0, webNodes) }))
        let wrong = names.flatMap { from in names.indices.filter { k in var x = opened(eight, on: from); swipe(&x, way(k, of: 8)); return x.hud?.menuKey != names[k] || x.hud == nil }.map { "\(from) to \(names[$0])" } }
        t.check(wrong.isEmpty, "eight menus: from each of them a swipe opens the one that lies that way", "\(wrong)")
        var off = opened(two)
        off.s.wheelMode = false
        let quiet = swipe(&off, 180)
        t.check(quiet.before?.dial == nil && off.hud?.menuKey == "default" && off.hud?.wheel == nil, "wheel mode off: no dial")
    }

    static func edges(_ t: Checker) {
        t.section("menu dial: inert while a re-resolve waits, from any depth to the root, to and from a snap ring, reset by a level change, not coded")
        let two = menus(["default": ownerNodes, "web": webNodes])
        do {
            var x = opened(two)
            x.click(degrees: 120, at: 10.1)   // more ▸: its re-resolve waits (150 ms)
            let id = x.pendingID
            let r = swipe(&x, 180, a: 3, b: 4, downAt: 10.105, t0: 10.11)
            t.check(id != nil && x.pendingID == id && r.fx.contains(.pulseHub) && x.hud?.menuKey == "default" && x.s.wheelNote.event == "pending"
                    && fired(r.fx) == nil,
                    "a release while a commit waits for its re-resolve is inert (hub pulse): the menu stays", "\(r.fx) \(x.s.wheelNote.event)")
        }
        do {
            var x = opened(two)
            x.click(degrees: 120, at: 10.1)
            x.answer(F.object(), at: 10.11)
            let below = x.hud?.level.path == [2]
            swipe(&x, 180, a: 3, b: 4, downAt: 10.15, t0: 10.2)
            t.check(below && x.hud?.menuKey == "web" && x.hud?.level == .one && model(x)?.slots.count == 6,
                    "from the ring below more ▸ the switch opens web's root ring")
        }
        do {
            var x = opened(menus(["default": ownerNodes, "snap": snapNodes]))
            let to = swipe(&x, 180)
            let snap = x.hud?.menuKey == "snap" && x.s.wheelRing
            swipe(&x, 0, a: 3, b: 4, downAt: to.end + 0.05, t0: to.end + 0.1)
            t.check(snap && x.hud?.menuKey == "default", "to a snap menu and back: the dial works on every ring")
        }
        do {
            var x = opened(two)
            x.s.hud?.level = Level(path: [2])
            swipe(&x, 180, lift: false)
            let engaged = x.hud?.wheel?.engaged == true
            x.send(.threeFingerTap(F.ctx(9)), at: 11.5)
            t.check(engaged && x.hud?.level == .one && x.hud?.wheel == nil && model(x)?.dial == nil && x.hud?.menuKey == "default",
                    "a three-finger tap steps back: the dial is gone and nothing switched")
            var y = opened(two)
            y.click(degrees: 120, at: 10.1)   // more ▸ by a click: its re-resolve waits
            swipe(&y, 180, 9, downAt: 10.105, t0: 10.11, lift: false)   // open by 10.18
            let opened = y.hud?.wheel?.engaged == true && y.hud?.pending != nil
            y.answer(F.object(), at: 10.2)   // inside the 150 ms re-resolve deadline
            t.check(opened && y.hud?.level.path == [2] && y.hud?.wheel == nil && model(y)?.dial == nil,
                    "a branch re-resolve that opens its ring while the dial is open: the dial closes")
        }
        do {
            var x = opened(two)
            swipe(&x, 180, lift: false)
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
        for (name, d) in [("switched", 180.0), ("kept", 0)] {
            var x = opened(two)
            let r = swipe(&x, d)
            let note = x.s.wheelNote.event
            let click = x.send(.leftMouseDown(lastLift(d, at: r.end)), at: r.end + 0.05)
            t.check(note == name && fired(click) == nil && !reResolves(click) && x.hud?.pending == nil && x.hud != nil,
                    "\(name): a click 50 ms after the lift picks nothing", "\(note) \(click)")
        }
        var c = opened(two)
        let r = swipe(&c, 180, lift: false)
        c.send(.pad(PadSnapshot(touching: 3, active: pair(180) + [F.contact(10, 30, id: 3, downAt: 10.5)])), at: r.end)
        var t0 = r.end + 0.01, lit = false
        for mm in 12...37 {   // cancelled; then finger b goes on alone, 25 mm
            c.send(.pad(PadSnapshot(touching: 1, active: [pair(180, Double(mm))[1]])), at: t0); t0 += 0.01
            lit = lit || model(c)?.litSector != nil || model(c)?.ink != nil || model(c)?.dotOnPad != nil
        }
        let click = c.send(.leftMouseDown(PadSnapshot(touching: 1, active: [pair(180, 37)[1]])), at: t0)
        t.check(!lit && fired(click) == nil && !reResolves(click), "cancelled by a third finger: the pair's own finger, left alone, lights, draws and clicks nothing", "\(click)")
        c.send(.pad(.empty), at: t0 + 0.1)
        c.send(.pad(F.one(60, 20, id: 8, downAt: t0 + 0.2)), at: t0 + 0.24)
        t.check(model(c)?.litSector == 1, "a new touch works as ever")
    }

    static func order(_ t: Checker) {
        t.section("menu dial: 2 to 8 menus, each always in its own place")
        let names = ["default", "a", "b", "c", "d", "e", "f", "g", "h", "i"]
        func set(_ n: Int) -> MenuSet { menus(Dictionary(uniqueKeysWithValues: names.prefix(n).map { ($0, webNodes) })) }
        t.check(Wheel.menus(.builtin, current: "default") == ["default"] && Wheel.menus(set(3), current: "b") == ["default", "a", "b"]
                && Wheel.menus(set(3), current: "default") == ["default", "a", "b"], "default at the top, the rest by name, whichever is open")
        t.check(Wheel.menus(set(10), current: "a") == Array(names.prefix(8)) && Wheel.menus(set(10), current: "i") == Array(names.prefix(7)) + ["i"],
                "of 10 menus the first 8; the open's own is always there")
        for n in 2...8 {
            var x = opened(set(n)), seen: [String] = [], t0 = 10.2
            for k in Array(1..<n) + [0] {
                let r = swipe(&x, way(k, of: n), downAt: t0 - 0.05, t0: t0)
                seen.append(x.hud?.menuKey ?? ""); t0 = r.end + 0.2
            }
            t.check(seen == Array(names[1..<n]) + ["default"], "\(n) menus: swipe after swipe, each opens the one that lies there, though another is open each time", "\(seen)")
            let l = DialLayout(count: n, within: 70, gap: 4)
            let gaps = (0..<n).flatMap { a in (0..<a).map { b in hypot(l.centres[a].x - l.centres[b].x, l.centres[a].y - l.centres[b].y) - 2 * l.radius } }
            t.check(gaps.allSatisfy { $0 >= 4 - 1e-9 } && l.centres.allSatisfy { abs(hypot($0.x, $0.y) + l.radius - 70) < 1e-9 } && l.radius > 17
                    && abs(l.centres[0].x) < 1e-9 && l.centres[0].y > 0, "\(n) discs fit inside the ring without touching, the first at the top", "\(l.radius) \(gaps)")
        }
    }

    /// `dial` in the menu file (owner, 2026-12-28).
    static func list(_ t: Checker) {
        t.section("menu dial: a file that names its menus has those, in that order, and always the open one")
        let names = ["default", "a", "b", "c", "d", "e", "f", "g", "h", "i"], app = MenuSet.appKey
        func set(_ dial: [String]?, _ n: Int = 10) -> MenuSet {
            var f = MenuSetTests.file(Dictionary(uniqueKeysWithValues: names.prefix(n).map { ($0, webNodes) }))
            f.dial = dial
            return MenuSetTests.set(f) ?? .builtin
        }
        /// `Wheel.menus` as it was before there was a list.
        func before(_ n: Int, _ current: String, _ with: Bool) -> [String] {
            var all: [String] = ["default"]
            if with { all.append(app) }
            all.append(contentsOf: names[1..<n])
            guard all.count > 8 else { return all }
            let eight: [String] = Array(all.prefix(8))
            return eight.contains(current) ? eight : eight.dropLast() + [current]
        }
        for n in 1...10 {
            var open: [String] = Array(names.prefix(n))
            open.append(app)
            for current in open {
                for with in [false, true] {
                    let now = Wheel.menus(set(nil, n), current: current, app: with)
                    if now != before(n, current, with) { t.check(false, "no list: as before", "\(n) \(current) \(with) \(now)") }
                }
            }
        }
        t.check(set(nil).dial == nil, "no list: checked with 1 to 10 menus, each one open, with and without the app's own")
        let four = set(["b", app, "default", "a"])
        t.check(Wheel.menus(four, current: "a", app: true) == ["b", app, "default", "a"] && Wheel.menus(four, current: app, app: true) == ["b", app, "default", "a"], "the list's own order, default where it says")
        t.check(Wheel.menus(four, current: "b") == ["b", "default", "a"], "\"This app\" is left out where the app has no menus to show")
        t.check(Wheel.menus(four, current: "g", app: true) == ["b", app, "default", "a", "g"], "the open menu, not on the list, comes last")
        let most = ["h", "g", "f", "e", "d", "c", "b", "a"], eight = set(most)
        t.check(Wheel.menus(eight, current: "i") == most.dropLast() + ["i"] && Wheel.menus(eight, current: app, app: true) == most.dropLast() + [app]
                && Wheel.menus(eight, current: "a", app: true) == most, "on a list of eight it takes the last place")
        t.check(Wheel.menus(set(["default"]), current: "default") == ["default"] && Wheel.menus(set([app, "default"]), current: "default") == ["default"] && Wheel.menus(set(["a"]), current: "default") == ["a", "default"],
                "one menu left is no dial; with another one open there are two")
        var f = MenuSetTests.file(["default": ownerNodes, "a": webNodes, "bad": [.leaf("x", .hide), .leaf("x", .hide)]])
        f.dial = ["bad", "a", "default"]
        t.check(MenuSetTests.set(f).map { Wheel.menus($0, current: "default") } == ["a", "default"], "a menu Tacquin drops for a mistake in it is left out")

        // Through the reducer: a swipe follows the list.
        var x = opened(set(["b", "default", "f"])), seen: [String] = [], t0 = 10.2
        for k in [2, 0, 1] { let r = swipe(&x, way(k, of: 3), downAt: t0 - 0.05, t0: t0); seen.append(x.hud?.menuKey ?? ""); t0 = r.end + 0.2 }
        t.check(seen == ["f", "b", "default"], "a swipe opens the menu that lies there on the list", "\(seen)")
        // The open menu is not on the list: it must still find itself there, or a release would open the wrong one.
        var y = opened(set(["b", "f"]))
        let r = swipe(&y, along: [(0, 12), (0, 0)], lift: false)
        t.check(r.before?.dial?.menus == ["b", "f", "default"] && r.before?.dial?.index == 2, "the open menu comes last on it, and is what the start stands for", "\(String(describing: r.before?.dial))")
        y.send(.pad(.empty), at: 10.9)
        swipe(&y, 0, downAt: 11, t0: 11.1)
        t.check(y.hud?.menuKey == "b", "and a swipe up opens the first of the list", y.hud?.menuKey ?? "-")
        var one = opened(set(["default"]))
        swipe(&one, 180)
        t.check(one.hud?.menuKey == "default" && model(one)?.dial == nil, "a list of only the open menu: a swipe opens no dial")
    }

    // MARK: Log notes (owner ruling B)

    static func notes(_ t: Checker) {
        t.section("wheel log notes (ruling B): engage, and every pair end with its code; codes and numbers only")
        let two = menus(["default": ownerNodes, "web": webNodes])
        var x = opened(two), events: [String] = [], t0 = 10.2, engage = 0.0
        for (d, mm) in along([(170, 20), (170, 14)]) {
            x.send(.pad(both(d, mm)), at: t0)
            t0 += 0.008
            events.append(x.s.wheelNote.event)
            if x.s.wheelNote.event == "engage" { engage = x.s.wheelNote.farMM }
        }
        x.send(.pad(firstLift(170, 14, at: t0)), at: t0)
        let first = x.s.wheelNote.event
        x.send(.pad(lastLift(170, 14, at: t0 + 0.02)), at: t0 + 0.02)
        let n = x.s.wheelNote
        t.check(engage >= 8 && engage < 9.01 && events.filter { !$0.isEmpty } == ["engage"] && first == "" && n.event == "switched" && n.index == 1
                && n.items == 2 && n.engaged && abs(n.degrees - 170) < 1e-6 && abs(n.farMM - 20) < 1e-6 && abs(n.gapMM - 30) < 1e-6,
                "one engage note, at 8 mm; the first lift notes nothing; the release notes switched, menu 1 of 2, towards 170°, 20 mm from the landing at most, gap 30 mm",
                "\(engage) \(events) \(first) \(n.event) \(String(describing: n.index)) \(n.degrees) \(n.farMM)")
        var u = opened(two), c = opened(two), o = opened(two)
        swipe(&u, 180, 5, lift: false)
        u.send(.pad(firstLift(180, 5, at: 10.5)), at: 10.5)
        swipe(&c, 180, lift: false)
        c.send(.pad(PadSnapshot(touching: 3, active: pair(180) + [F.contact(10, 30, id: 3, downAt: 10.5)])), at: 10.9)
        swipe(&o, 180, lift: false)
        o.send(.pad(PadSnapshot(touching: 4, active: [])), at: 10.9)
        t.check([u, c, o].map { $0.s.wheelNote.event } == ["unengaged", "contacts", "unreadable"] && !u.s.wheelNote.engaged && u.s.wheelNote.index == nil,
                "never engaged, a third contact, an overflowing frame")
        var y = opened(two)
        swipe(&y, 180, lift: false)
        var noted = y.s
        noted.wheelNote = WheelNote("switched", y.hud?.wheel ?? Wheel(count: 6))
        noted.frontApp = "com.apple.Safari"
        y.send(.frontAppChanged("com.apple.Safari"), at: 10.9)
        t.check(noted == y.s && y.s.wheelNote.event == "", "a note never makes two states unequal, and the next step (any event) starts with none")
    }
}

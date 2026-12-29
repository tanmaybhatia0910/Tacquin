// Slot map as data, ring geometry at the pad map's angles, placement, timing constants, and TapCore's frozen preset.
import Foundation
import ShellCore
import TapCore

enum GeometryTests {
    static func run(_ t: Checker) {
        slotMap(t)
        ring(t)
        placement(t)
        timing(t)
        tapCore(t)
        inkDisc(t)
    }

    /// The ink HUD's finger dot: the drawn wedge under it is the pad map's sector; inside the hub iff in the dead zone.
    static func inkDisc(_ t: Checker) {
        t.section("ink disc dot mapping (design notes)")
        for kind in [MapKind.A, .B] {
            let c = ShellConfig(mapKind: kind), map = c.padMap, hub = InkDisc.hub
            var bad: [String] = []
            for i in 0..<97 { for j in 0..<61 {
                let f = Point(x: (Double(i) + 0.37) / 97, y: (Double(j) + 0.61) / 61)
                let x = f.x * c.padWidthMM, y = f.y * c.padHeightMM
                let p = InkDisc.place(fraction: f, RingLayout(count: 8, c), hub: hub)
                let drawn = Int((p.theta + 22.5) / 45) % 8
                if let s = map.sector(xMM: x, yMM: y) {
                    if drawn != s || p.r < hub || p.r > 1 { bad.append("(\(i),\(j)) sector \(s) drawn \(drawn) r \(p.r)") }
                } else if p.r >= hub { bad.append("(\(i),\(j)) dead zone drawn outside hub") }
            } }
            t.check(bad.isEmpty, "map \(kind): every pad point's dot lies in its own drawn wedge; hub = dead zone", bad.prefix(3).joined(separator: "; "))
        }
    }

    static func slotMap(_ t: Checker) {
        t.section("slot map (11 §4.3)")
        t.check(SlotMap.validate().isEmpty, "structural checks pass (8 per ring, irreversible only at level 2, branches own rings)",
                SlotMap.validate().joined(separator: "; "))
        let l1 = SlotMap.level1
        t.check(l1.map(\.id) == [.windows, .pin(1), .apps, .pin(2), .hide, .pin(3), .more, .pin(4)],
                "level 1: N Windows, NE pin 1, E Apps, SE pin 2, S Hide, SW pin 3, W More, NW pin 4")
        t.check(l1.map(\.kind) == [.branch, .leaf, .branch, .leaf, .leaf, .leaf, .branch, .leaf], "level 1 kinds: three branches, five leaves")
        t.check(SlotMap.level2(.apps).map(\.id) == (5...12).map { SlotID.pin($0) }, "E ▸: pins 5-12 clockwise from N")
        t.check(SlotMap.level2(.windows).map(\.id) == (1...8).map { SlotID.window($0) }, "N ▸: windows 1-8 clockwise from N")
        t.check(SlotMap.level2(.more).map(\.id) == [.reveal, .empty, .empty, .empty, .quit, .empty, .empty, .empty],
                "W ▸: N Reveal in Finder, S Quit, the rest empty")
        let scopes = l1.map(\.compareScope)
        t.check(scopes == [.app, .none, .none, .none, .app, .none, .app, .none]
                && SlotMap.level2(.windows).allSatisfy { $0.compareScope == .window }
                && SlotMap.level2(.apps).allSatisfy { $0.compareScope == .none },
                "re-resolve scope: N, S, W and W ▸ by app; windows by window; corners, E and pins none")
        t.check(Branch.windows.ownerSector == 0 && Branch.apps.ownerSector == 2 && Branch.more.ownerSector == 6,
                "ring owners: N, E, W")
    }

    static func ring(_ t: Checker) {
        t.section("ring geometry (11 §7) at the pad map's angles")
        for kind in MapKind.allCases {
            let sec = RingGeometry.sectors(kind)
            let pad = PadMap(kind: kind.padKind, widthMM: 121.94, heightMM: 74.08)
            var agree = true
            var theta = 0.0
            while theta < 360 {
                let hits = sec.filter { $0.contains(degrees: theta) }
                if hits.count != 1 || hits[0].index != pad.sector(angle: theta) { agree = false }
                theta += 0.25
            }
            let total = sec.map(\.widthDegrees).reduce(0, +)
            t.check(agree && abs(total - 360) < 1e-9, "map \(kind): every 0.25° the drawn sector equals TapCore's pad sector")
            t.check(sec.enumerated().allSatisfy { $0.element.endDegrees == pad.boundaries[$0.offset] }
                    && abs(sec[0].axisDegrees) < 1e-9 && abs(sec[2].axisDegrees - 90) < 1e-9 && abs(sec[4].axisDegrees - 180) < 1e-9
                    && abs(sec[6].axisDegrees - 270) < 1e-9 && sec.allSatisfy { $0.innerRadius == 56 && $0.outerRadius == 128 },
                    "map \(kind): boundaries are PadMap's; cardinal axes at 0/90/180/270; compass band 56-128 pt")
            let box = Rect(x: -260, y: -268, width: 520, height: 536)
            var cardsOK = true
            for s in [0, 2, 6] {
                let r = RingGeometry.cardRect(sector: s, kind: kind)
                let nx = min(max(0, r.minX), r.maxX), ny = min(max(0, r.minY), r.maxY)
                let nearest = (nx * nx + ny * ny).squareRoot()
                let cx = r.x + r.width / 2, cy = r.y + r.height / 2
                var a = atan2(cx, cy) * 180 / Double.pi
                if a < 0 { a += 360 }
                if !box.contains(r) || nearest < 140 - 1e-9 || abs(a - sec[s].axisDegrees) > 1e-6 || r.width != 112 || r.height != 128 {
                    cardsOK = false
                }
            }
            t.check(cardsOK, "map \(kind): N, E, W cards (112 x 128) centred on their axis, at >= 140 pt, inside the 520 x 536 box")
        }
        let nCard = RingGeometry.cardRect(sector: 0, kind: .A)
        t.check(abs(nCard.maxY - 268) < 1e-9, "the N card's outer edge is exactly half the bloomed box height (268 pt)")
        let arc = RingGeometry.compassMid * Double.pi / 4
        t.check(RingGeometry.compassDiameter == 256 && RingGeometry.compassMid == 92 && abs(arc - 72) < 0.5,
                "compass 256 pt across; arc width at mid-radius about 72 pt (\(fmt(arc, 2)))")
        let ic = RingGeometry.iconCentre(sector: 1, kind: .A)
        t.check(abs((ic.x * ic.x + ic.y * ic.y).squareRoot() - 92) < 1e-9 && abs(ic.x - ic.y) < 1e-9,
                "slot icons sit on the axis at mid-radius (NE on map A at 45°)")
        t.check(RingGeometry.sectors(.A)[0].outline(steps: 8).count == 18, "sector outline: outer and inner arcs")
    }

    static func placement(_ t: Checker) {
        t.section("placement (11 §8): four corners and the centre")
        let vf = F.screen
        let cases: [(String, Point, Point)] = [
            ("centre", Point(x: 756, y: 472), Point(x: 756, y: 472)),
            ("bottom-left", Point(x: 0, y: 0), Point(x: 260, y: 268)),
            ("bottom-right", Point(x: 1512, y: 0), Point(x: 1252, y: 268)),
            ("top-left", Point(x: 0, y: 944), Point(x: 260, y: 676)),
            ("top-right", Point(x: 1512, y: 944), Point(x: 1252, y: 676)),
        ]
        for (name, cursor, want) in cases {
            let p = Placement.place(cursor: cursor, visibleFrame: vf)
            var lineOK: Bool
            if want == cursor {
                lineOK = p.hairline == nil
            } else if let h = p.hairline {
                let dx = h.from.x - p.centre.x, dy = h.from.y - p.centre.y
                let ux = cursor.x - p.centre.x, uy = cursor.y - p.centre.y
                lineOK = abs((dx * dx + dy * dy).squareRoot() - 44) < 1e-9 && abs(dx * uy - dy * ux) < 1e-6 && h.to == cursor
            } else {
                lineOK = false
            }
            t.check(p.centre == want && vf.contains(p.box) && lineOK,
                    "\(name): centre (\(fmt(p.centre.x, 0)), \(fmt(p.centre.y, 0))), box inside the screen, hairline \(p.hairline == nil ? "none" : "hub edge -> cursor")",
                    "want (\(want.x), \(want.y))")
        }
        let second = Rect(x: 1512, y: 25, width: 1920, height: 1055)
        let p2 = Placement.place(cursor: Point(x: 3431, y: 1079), visibleFrame: second)
        t.check(p2.centre == Point(x: 3172, y: 812) && second.contains(p2.box), "a second screen with an offset origin clamps to its own frame")
        let small = Placement.place(cursor: Point(x: 10, y: 10), visibleFrame: Rect(x: 0, y: 0, width: 400, height: 300))
        t.check(small.centre == Point(x: 200, y: 150), "a visible frame smaller than the box: centred on it")
        let nearEdge = Placement.place(cursor: Point(x: 230, y: 472), visibleFrame: vf)
        t.check(nearEdge.centre == Point(x: 260, y: 472) && nearEdge.hairline?.from == nearEdge.cursor,
                "a 30 pt move (cursor inside the hub disc): zero-length hairline at the cursor")
    }

    static func timing(_ t: Checker) {
        t.section("timing constants (11 §2-§9, 13 §5)")
        let m = Timing.m1
        t.check(m.dwell == 0.6 && m.idleCloseCompass == 4 && m.idleCloseBloomed == 10 && m.previewOnset == 0.03
                && m.hysteresisDegrees == 3 && m.resolveDeadline == 0.15,
                "dwell 600 ms, idleClose 4 s / 10 s, preview 30 ms, hysteresis 3°, resolution 150 ms")
        t.check(m.maxOpenWithoutInput == 10 && m.maxOpenWithoutInput < Timing.gateOpenLimit && m.clickContactLiftWindow == 0.5,
                "hard cap 10 s since the last state-changing input (below the 12 s watchdog); click contact lift window 500 ms")
        t.check(Timing.ackLimit == 0.25 && Timing.gateOpenLimit == 12 && Timing.gateOpenLimit > m.idleCloseBloomed
                && Timing.tapCallbackBudgetP99 == 0.0005, "watchdog: ack 250 ms, gate 12 s (above the longest idleClose), tap p99 0.5 ms")
        let s = Motion.standard, r = Motion.reduced
        t.check(s.durations == [0.05, 0, 0.06, 0.09, 0.06, 0.12, 0.12, 0.06] && s.durations.allSatisfy { $0 <= Motion.ceiling }
                && s.bloomTravel == 6 && Motion.bloomEasing == [0.2, 0, 0, 1],
                "motion table: open 50, preview 0/60, afterimage 90, descend 60, bloom 120 (+6 pt), pulse 120, close 60; all <= 120 ms")
        t.check(r.open == 0.05 && r.durations.dropFirst().allSatisfy { $0 == 0 } && r.bloomTravel == 0,
                "Reduced Motion: every duration 0 except open (50 ms); no travel")
    }

    // MARK: TapCore, reached from app/ by path

    struct C { var id: Int32; var down: Double; var up: Double; var x: Double; var y: Double; var vx = 0.0 }

    static func frames(_ cs: [C], until end: Double, dt: Double = 0.008) -> [Frame] {
        var out: [Frame] = []
        var i = 0
        while true {
            let t = -0.016 + Double(i) * dt
            if t > end + 1e-9 { break }
            var f = Frame(timestamp: t)
            for c in cs {
                if t >= c.down && t < c.up {
                    f.append(Contact(id: c.id, down: true, xMM: Float(c.x + c.vx * (t - c.down)), yMM: Float(c.y), size: 0.6))
                } else if t >= c.up && t < c.up + dt {
                    f.append(Contact(id: c.id, down: false, xMM: Float(c.x + c.vx * (c.up - c.down)), yMM: Float(c.y), size: 0.6))
                }
            }
            out.append(f)
            i += 1
        }
        return out
    }

    static func events(_ fr: [Frame], _ p: Params) -> [TapEvent] {
        let r = TapRecognizer(params: p)
        return fr.compactMap { r.feed($0) }
    }

    // SPEC NOTE: 15 slice 1 says this selftest "replays the M0 fixtures". Those fixtures live in m0's executable target
    // (not importable without copying), and the 96/100 figure comes from real logs via `m0 replay`, which agents may
    // not run. Here: TapCore is checked through the frozen preset with synthetic frames; `m0 selftest` still replays
    // its own fixtures against the shared TapCore; the 96/100 re-check with frozen params is the owner's.
    static func tapCore(_ t: Checker) {
        t.section("TapCore from m0 by path; D11 frozen preset")
        let f = Params.frozenM1, d = Params.tap3
        t.check(f.onsetWindow == 0.050 && f.maxTravel == 4 && f.maxCentroidTravel == 3 && f.peakContacts == 3 && f.maxDuration == 0.25
                && f.liftWindow == 0.08 && f.spreadMin == 8 && f.refractory == 0.15,
                "frozenM1 = onsetWindow 50 ms, maxTravel 4 mm, maxCentroidTravel 3 mm, the rest default")
        t.check(d.onsetWindow == 0.080 && d.maxTravel == 2 && d.maxCentroidTravel == 1.5 && d == Params(),
                "tap3 (the m0 fixtures' default) is unchanged")
        let clean = frames([C(id: 1, down: 0, up: 0.110, x: 45, y: 30), C(id: 2, down: 0.010, up: 0.118, x: 60, y: 36),
                            C(id: 3, down: 0.020, up: 0.126, x: 75, y: 30)], until: 0.4)
        let ev = events(clean, f)
        t.check(ev.filter(\.isFire).count == 1, "a clean three-finger tap fires once with frozenM1")
        // Outer fingers slide about 2.5 mm in opposite directions: only maxTravel separates the two sets.
        let slide = frames([C(id: 1, down: 0, up: 0.110, x: 45, y: 30, vx: 22.7), C(id: 2, down: 0.008, up: 0.118, x: 60, y: 36, vx: -22.7),
                            C(id: 3, down: 0.016, up: 0.126, x: 75, y: 30)], until: 0.4)
        let a = events(slide, d), b = events(slide, f)
        t.check(a.filter(\.isFire).isEmpty && a.contains { $0.rejectReason == .travel } && b.filter(\.isFire).count == 1,
                "2.5 mm finger travel: tap3 rejects on travel, frozenM1 (4 mm) fires")
        // Third finger 65 ms after the first: inside tap3's 80 ms onset, outside frozenM1's 50 ms.
        let late = frames([C(id: 1, down: 0, up: 0.200, x: 45, y: 30), C(id: 2, down: 0.0325, up: 0.208, x: 60, y: 36),
                           C(id: 3, down: 0.065, up: 0.216, x: 75, y: 30)], until: 0.5)
        let c = events(late, d), e = events(late, f)
        t.check(c.filter(\.isFire).count == 1 && e.filter(\.isFire).isEmpty && e.contains { $0.rejectReason == .onsetTimeout },
                "65 ms onset: tap3 fires, frozenM1 rejects on onset")
    }
}

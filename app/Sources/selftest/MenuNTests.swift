// Slice M4 of docs/18: variable N through the core. For every N = 2...8 one `RingLayout` decides the pick, the preview,
// the release, the drawn shapes, the pad mirror and the HUD's dot; a 6-node root with a 4-node branch works end to end.
// Runs after MenuWiringTests, so the M3 trace oracle sees exactly the steps it was taken with.
import Foundation
import ShellCore
import TapCore

enum MenuNTests {
    static func run(_ t: Checker) {
        geometry(t)
        mirrorTiles(t)
        dotUnderReducer(t)
        everyN(t)
        sixAndFour(t)
        stepBackClearsPreview(t)
    }

    /// docs/18 §4 (M4 report): stepping back clears the preview, so a contactless click cannot commit the child ring's lit
    /// sector at the root. Lives here, not in HoldReleaseTests: its steps must stay out of the M3 trace.
    static func stepBackClearsPreview(_ t: Checker) {
        t.section("step back never carries a preview across levels (docs/18 §4)")
        // Default object, so Hide is live too; sector 1 is a Dock app at both levels, so a stale lit sector WOULD fire.
        var x = Session.open()
        HoldReleaseTests.holdRelease(&x, F.axis(2), downAt: 10.1, liftAt: 10.5)
        x.send(.pad(F.one(F.axis(1), id: 2, downAt: 10.6)), at: 10.9)
        let lit = x.s.hud?.preview != nil
        x.send(.threeFingerTap(F.ctx(1)), at: 11.0)
        let cleared = x.s.hud?.preview == nil && x.s.hud?.finger == nil
        let fx = x.send(.leftMouseDown(.empty), at: 11.1)
        t.check(lit && cleared, "step back clears the preview and the finger dot")
        t.check(fired(fx) == nil, "step back: a contactless click at the root fires nothing")
    }

    // MARK: Fixtures

    /// A root ring of N leaves, node i opening Dock app i + 1.
    static func flat(_ n: Int) -> CompiledMenu {
        let tree = MenuTree(menu: MenuRing((0..<n).map { MenuNode.leaf("dock-\($0 + 1)", .openApp(dock: $0 + 1)) }))
        return (try? CompiledMenu.compile(tree).get()) ?? .builtin
    }

    /// Granted, 12 pins, `menu` set before the open at 10, resolved to `object` at 10.02.
    static func opened(_ menu: CompiledMenu, _ c: ShellConfig = F.config, object: ObjectSnapshot = F.object()) -> Session {
        var x = Session(ShellState(config: c))
        x.s.menu = menu
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, object), at: 10.02)
        return x
    }

    /// Point-in-convex-polygon (either winding); a point on an edge counts as inside.
    static func inside(_ p: Point, _ poly: [Point]) -> Bool {
        var pos = false, neg = false
        for i in poly.indices {
            let a = poly[i], b = poly[(i + 1) % poly.count]
            let cross = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
            if cross > 1e-9 { pos = true } else if cross < -1e-9 { neg = true }
        }
        return !(pos && neg)
    }

    static func norm(_ d: Double) -> Double { let x = d.truncatingRemainder(dividingBy: 360); return x < 0 ? x + 360 : x }

    // MARK: Pure geometry

    /// docs/18 §4 "one source": the ring's pick (the function the reducer calls), its RingGeometry shape and its
    /// PadMirror region agree at every sample, for N = 2...8 under both maps.
    static func geometry(_ t: Checker) {
        t.section("M4: N = 2...8, maps A and B: RingLayout's pick, RingGeometry's shape and PadMirror's region agree (docs/18 §4)")
        for kind in MapKind.allCases {
            let c = ShellConfig(mapKind: kind), hw = c.padWidthMM / 2, hh = c.padHeightMM / 2
            var bad: [String] = []
            var samples = 0
            for n in 2...8 {
                let ring = RingLayout(count: n, c), shapes = RingGeometry.sectors(ring), l = PadMirror.layout(ring)
                if shapes.count != n || l.regions.count != n || l.tiles.count != n || l.boundaryEnds.count != n
                    || abs(shapes.map(\.widthDegrees).reduce(0, +) - 360) > 1e-9
                    || !shapes.enumerated().allSatisfy({ $0.element.index == $0.offset && $0.element.endDegrees == ring.boundaries[$0.offset] }) {
                    bad.append("N = \(n): counts or boundaries")
                }
                for k in 0..<1440 {
                    let theta = Double(k) / 4 + 0.013   // never exactly on a boundary of either map
                    for r in [9.0, 15, 25, 35, 45] {
                        let (x, y) = F.pos(theta, r, c)
                        guard abs(x - hw) < hw - 0.01, abs(y - hh) < hh - 0.01 else { continue }
                        samples += 1
                        let pick = ring.sector(xMM: x, yMM: y)
                        let shape = shapes.filter { $0.contains(degrees: theta) }.map(\.index)
                        let region = l.regions.indices.filter { inside(Point(x: x * l.scale, y: y * l.scale), l.regions[$0]) }
                        if pick == nil || shape != [pick!] || region != [pick!] {
                            bad.append("N = \(n) θ \(theta) r \(r): pick \(String(describing: pick)) shape \(shape) region \(region)")
                        }
                    }
                }
            }
            t.check(bad.isEmpty, "map \(kind): \(samples) samples (every 0.25°, 5 radii, N = 2...8): one shape and one region per "
                    + "point, both the picked sector", bad.prefix(3).joined(separator: "; "))
        }
    }

    /// docs/18 §5 M4 acceptance: PadMirror's "every tile inside its own sector" for N = 2...8.
    static func mirrorTiles(_ t: Checker) {
        t.section("M4: PadMirror, N = 2...8, maps A and B: every tile inside its own sector (docs/18 §5 M4)")
        for kind in MapKind.allCases {
            let c = ShellConfig(mapKind: kind), hw = c.padWidthMM / 2, hh = c.padHeightMM / 2
            var bad: [String] = []
            var margin = 360.0
            for n in 2...8 {
                let ring = RingLayout(count: n, c), l = PadMirror.layout(ring)
                for (i, r) in l.tilesMM.enumerated() {
                    if !(r.width > 8 && r.height > 8) { bad.append("N = \(n) tile \(i) is \(fmt(r.width, 1)) x \(fmt(r.height, 1)) mm") }
                    let (start, width) = ring.span(i)
                    for (x, y) in [(r.x, r.y), (r.x + r.width, r.y), (r.x, r.y + r.height), (r.x + r.width, r.y + r.height)] {
                        let px = x + hw, py = y + hh, th = ring.map.angle(xMM: px, yMM: py)
                        margin = min(margin, norm(th - start), width - norm(th - start))
                        if ring.sector(xMM: px, yMM: py) != i { bad.append("N = \(n) tile \(i) corner in another sector") }
                        if ring.map.radius(xMM: px, yMM: py) < c.deadZoneMM + 4 { bad.append("N = \(n) tile \(i) near the hub") }
                        if abs(x) > hw - PadMirror.edgeInsetMM + 1e-9 || abs(y) > hh - PadMirror.edgeInsetMM + 1e-9 {
                            bad.append("N = \(n) tile \(i) outside the card")
                        }
                    }
                }
            }
            t.check(bad.isEmpty && margin >= c.timing.hysteresisDegrees,
                    "map \(kind): every tile (over 8 x 8 mm) has its corners in its own sector, at least \(fmt(margin, 1))° "
                    + "from its edges (>= the 3° hysteresis), 4 mm clear of the hub, inside the card", bad.prefix(3).joined(separator: "; "))
        }
    }

    // MARK: The HUD's dot, through the reducer

    /// InkDisc: for every N under both maps, over a pad grid, the drawn wedge under the dot (InkRing's wedge k =
    /// [k·w − w/2, k·w + w/2)) is the sector the reducer previews and RingModel lights; the dot is in the hub iff the
    /// finger is in the dead zone.
    static func dotUnderReducer(_ t: Checker) {
        t.section("M4: the drawn wedge under the HUD's dot is the reducer's pick, N = 2...8, maps A and B (InkDisc)")
        for kind in MapKind.allCases {
            let c = ShellConfig(mapKind: kind)
            var bad: [String] = []
            var samples = 0
            for n in 2...8 {
                let base = opened(flat(n), c).s
                for i in 0..<61 { for j in 0..<37 {
                    let x = (Double(i) + 0.37) / 61 * c.padWidthMM, y = (Double(j) + 0.61) / 37 * c.padHeightMM
                    let pad = PadSnapshot(touching: 1, active: [ActiveContact(id: 1, xMM: x, yMM: y, downAt: 10.1)])
                    let s = ShellReducer.reduce(base, .pad(pad), now: 10.2).0
                    guard let m = RingModel.make(s, pinNames: Trace.names), let f = m.dotOnPad, m.slots.count == n else {
                        bad.append("N = \(n): no model or dot")
                        continue
                    }
                    samples += 1
                    let d = InkDisc.place(fraction: f, RingLayout(count: m.slots.count, c), hub: InkDisc.hub)
                    let w = 360 / Double(n), drawn = Int(((d.theta + w / 2) / w).rounded(.down)) % n
                    if let pick = s.hud?.preview?.sector {
                        if drawn != pick || m.litSector != pick || d.r < InkDisc.hub || d.r > 1 {
                            bad.append("N = \(n) (\(i),\(j)): pick \(pick) drawn \(drawn) lit \(String(describing: m.litSector)) r \(fmt(d.r))")
                        }
                    } else if d.r >= InkDisc.hub || m.litSector != nil || c.padMap.radius(xMM: x, yMM: y) >= c.deadZoneMM {
                        bad.append("N = \(n) (\(i),\(j)): no pick but not a dead-zone dot")
                    }
                } }
            }
            t.check(bad.isEmpty, "map \(kind): \(samples) pad points: the dot's drawn wedge is the previewed and lit sector; "
                    + "the dot is in the hub iff in the dead zone", bad.prefix(3).joined(separator: "; "))
        }
    }

    // MARK: Reducer fixtures

    /// A click, a preview and a held release at each node's centre pick that node, for every N; the dead zone is inert.
    static func everyN(_ t: Checker) {
        t.section("M4: every N = 2...8: click, preview and held release at each node's centre pick that node")
        var bad: [String] = []
        for n in 2...8 {
            let menu = flat(n), ring = RingLayout(count: n, F.config)
            guard menu.ring([]).count == n else { bad.append("N = \(n) does not compile"); continue }
            for i in 0..<n {
                let want = Action.openPin(bundleID: F.bundleIDs[i])
                var a = opened(menu)
                let click = a.click(degrees: ring.centre(i), at: 10.3)
                if fired(click) != want || afterimage(click) != i { bad.append("N = \(n) click \(i)") }
                var b = opened(menu)
                b.send(.pad(F.one(ring.centre(i), 25, downAt: 10.1)), at: 10.15)
                let m = RingModel.make(b.s, pinNames: Trace.names)
                if m?.slots.map(\.sector) != Array(0..<n) || m?.litSector != i || m?.caption != "App\(i + 1)"
                    || m?.slots.contains(where: { $0.armed }) != false {
                    bad.append("N = \(n) preview \(i)")
                }
                var r = opened(menu)
                let lift = HoldReleaseTests.holdRelease(&r, ring.centre(i), downAt: 10.1, liftAt: 10.1 + HoldReleaseTests.hold + 0.05)
                if fired(lift) != want { bad.append("N = \(n) release \(i)") }
            }
            var d = opened(menu)
            let dead = d.click(degrees: ring.centre(0) + 10, at: 10.3, r: 5)
            if fired(dead) != nil || !dead.contains(.pulseHub) || d.phase != .l1Compass { bad.append("N = \(n) dead zone") }
        }
        t.check(bad.isEmpty, "N = 2...8: each node's centre fires that node by click and by held release, lights it (and only "
                + "it) on preview, names it in the hub; a click in the dead zone is inert", bad.prefix(4).joined(separator: "; "))
    }

    /// docs/18 M4 test menu. Root (6 nodes, 60° each): N dock 1, 60° ▸ Tools, 120° Hide, S dock 2, 240° a node the
    /// validator disables (dock 99), 300° empty. Tools (4 nodes, 90° each): N dock 3, E window 1, S Quit, W window 2.
    static let sixFour = MenuTree(menu: MenuRing([
        .leaf("dock-1", .openApp(dock: 1)),
        .branch("tools", label: "Tools", [
            .leaf("t-dock-3", .openApp(dock: 3)), .leaf("t-win-1", .raiseWindow(index: 1)),
            .leaf("t-quit", .quit, label: "Quit"), .leaf("t-win-2", .raiseWindow(index: 2)),
        ]),
        .leaf("hide", .hide, label: "Hide"), .leaf("dock-2", .openApp(dock: 2)), .leaf("bad", .openApp(dock: 99)), .empty("e5"),
    ]))

    /// Opened on the test menu, then 60° ▸ Tools, re-resolved to `object`.
    static func inTools(_ m: CompiledMenu, object: ObjectSnapshot = F.object()) -> Session {
        var x = opened(m, object: object)
        x.click(degrees: 60, at: 10.3)
        x.answer(object, at: 10.31)
        return x
    }

    static func sixAndFour(_ t: Checker) {
        t.section("M4: a 6-node root with a 4-node branch (docs/18 §5 M4): pick, dead zone, hysteresis, release, step back")
        guard case .success(let m) = CompiledMenu.compile(sixFour) else {
            t.check(false, "the 6 + 4 test menu compiles")
            return
        }
        let root = m.ring([]), tools = m.ring([1])
        t.check(root.count == 6 && tools.count == 4 && root[4].disabled != nil
                && (root + tools).enumerated().allSatisfy { $0.offset == 4 || $0.element.disabled == nil },
                "the test menu compiles: 6 at the root, 4 under Tools; only the dock-99 node is disabled")

        let x = opened(m)
        let r0 = RingModel.make(x.s, pinNames: Trace.names)
        t.check(r0?.slots.map(\.title) == ["App1", "Tools ▸", "Hide", "App2", "", ""]
                && r0?.slots.map(\.liveness) == [.live, .live, .live, .live, .dimmed, .dimmed]
                && r0?.caption == "TextEdit" && r0?.level == .one && r0?.litSector == nil,
                "root: six slot views, the disabled and the empty node dimmed, the hub names the app")

        var a = opened(m)
        let n0 = a.click(degrees: 350, at: 10.3)
        var b = opened(m)
        let s0 = b.click(degrees: 180, at: 10.3)
        t.check(fired(n0) == .openPin(bundleID: F.bundleIDs[0]) && afterimage(n0) == 0
                && fired(s0) == .openPin(bundleID: F.bundleIDs[1]) && afterimage(s0) == 3,
                "pick: 350° fires the root's N node (dock 1), 180° its S node (dock 2)")

        var dz = opened(m)
        let dead = dz.click(degrees: 45, at: 10.3, r: 5)
        var dis = opened(m)
        let disabled = dis.click(degrees: 240, at: 10.3)
        dis.send(.pad(F.one(240, 25, downAt: 10.4)), at: 10.45)
        let lit240 = RingModel.make(dis.s, pinNames: Trace.names)
        let held = HoldReleaseTests.holdRelease(&dis, 240, downAt: 10.6, liftAt: 10.6 + HoldReleaseTests.hold + 0.05)
        var em = opened(m)
        let empty = em.click(degrees: 300, at: 10.3)
        t.check(fired(dead) == nil && dead.contains(.pulseHub) && dz.phase == .l1Compass
                && fired(disabled) == nil && disabled.contains(.pulseHub) && fired(held) == nil
                && lit240?.litSector == nil && lit240?.slots[4].liveness == .dimmed
                && fired(empty) == nil && empty.contains(.pulseHub) && dis.phase == .l1Compass && em.phase == .l1Compass,
                "dead zone, the disabled node (click, preview, held release) and the empty node are inert; nothing lights")

        // 3° hysteresis at the root's 30° boundary, one finger moving.
        var h = opened(m)
        let path6 = [25.0, 32, 34, 28, 26].enumerated().map { k, theta -> Int? in
            h.send(.pad(F.one(theta, 25, downAt: 10.1)), at: 10.15 + 0.01 * Double(k))
            return h.hud?.preview?.sector
        }
        t.check(path6 == [0, 0, 1, 1, 0], "N = 6 hysteresis: 25° lights N; 32° holds it (2° past); 34° moves to 60°; 28° holds; 26° back",
                "\(path6)")

        var rel = opened(m)
        let released = HoldReleaseTests.holdRelease(&rel, 180, downAt: 10.1, liftAt: 10.1 + HoldReleaseTests.hold + 0.05)
        t.check(fired(released) == .openPin(bundleID: F.bundleIDs[1]) && rel.phase == .closed,
                "hold and release on S of the 6-node root fires dock 2")

        // A branch of a different N: the same finger positions pick the 4-node ring's sectors.
        let w = inTools(m)
        let r1 = RingModel.make(w.s, pinNames: Trace.names)
        t.check(w.hud?.level == Level(path: [1]) && w.phase == .l2Ring(Branch(1)) && w.hud?.preview == nil
                && r1?.slots.map(\.title) == ["App3", "One", "Quit", "Two"] && r1?.slots.allSatisfy({ $0.liveness == .live }) == true
                && r1?.litSector == nil && r1?.caption == "2 of 3",
                "60° ▸ Tools opens the 4-node ring: four slot views, no preview carried in; the hub reads 2 of 3 windows")
        let two = inTools(m, object: F.object(windows: Array(F.windows.prefix(2))))
        t.check(RingModel.make(two.s, pinNames: Trace.names)?.caption == "Tools",
                "with no more windows than the ring shows, the hub names the branch")

        var p = w
        p.send(.pad(F.one(100, 25, downAt: 10.4)), at: 10.45)
        let lit100 = RingModel.make(p.s, pinNames: Trace.names)
        let path4 = [40.0, 47, 49].enumerated().map { k, theta -> Int? in
            p.send(.pad(F.one(theta, 25, id: 2, downAt: 10.5)), at: 10.55 + 0.01 * Double(k))
            return p.hud?.preview?.sector
        }
        t.check(lit100?.litSector == 1 && lit100?.caption == "One" && path4 == [0, 0, 1],
                "in the 4-node ring 100° lights E (window 1; at the root it is Hide); hysteresis at 45°: 40° N, 47° holds, 49° E",
                "lit \(String(describing: lit100?.litSector)), \(path4)")

        var c1 = w
        let dock3 = c1.click(degrees: 40, at: 10.5)
        var c2 = w
        c2.click(degrees: 100, at: 10.5)
        let raise = c2.answer(F.object(), at: 10.51)
        var c3 = w
        c3.click(degrees: 180, at: 10.5)
        let quit = c3.answer(F.object(), at: 10.51)
        var c4 = w
        let quitHeld = HoldReleaseTests.holdRelease(&c4, 180, downAt: 10.4, liftAt: 10.4 + HoldReleaseTests.hold + 0.05)
        let quitAnswer = c4.answer(F.object(), at: 10.71)
        t.check(fired(dock3) == .openPin(bundleID: F.bundleIDs[2])
                && fired(raise) == .raiseWindow(app: F.app().identity, window: F.windows[0])
                && fired(quit) == .quit(F.app().identity) && afterimage(quit) == 2
                && fired(quitHeld) == nil && fired(quitAnswer) == .quit(F.app().identity),
                "in the 4-node ring: 40° fires dock 3 (at the root it is Tools), 100° raises window 1, S quits by click and by held release")

        // Step back: lift, then a three-finger tap; the root's 6-node layout is back.
        var back = w
        back.send(.pad(F.one(100, 25, downAt: 10.4)), at: 10.45)
        back.send(.pad(.empty), at: 10.5)
        let tap = back.send(.threeFingerTap(F.ctx(9)), at: 10.7)
        let rb = RingModel.make(back.s, pinNames: Trace.names)
        back.send(.pad(F.one(100, 25, id: 3, downAt: 10.8)), at: 10.85)
        let again = RingModel.make(back.s, pinNames: Trace.names)
        t.check(back.hud?.level == .one && back.phase == .l1Compass && hidden(tap) == nil && rb?.slots.count == 6
                && rb?.litSector == nil && again?.litSector == 2 && again?.caption == "Hide",
                "a three-finger tap steps back to the 6-node root; nothing is lit; 100° now lights Hide (root sector 2)")
    }
}

extension Session {
    /// A click at `degrees` (clockwise from north), `r` mm out, whose contact landed 10 ms earlier.
    @discardableResult
    mutating func click(degrees: Double, at t: Double, r: Double = 20) -> [Effect] {
        send(.leftMouseDown(F.one(degrees, r, downAt: t - 0.010, s.config)), at: t)
    }
}

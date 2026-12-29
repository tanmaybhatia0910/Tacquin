// Slices M1 and M2 of docs/18: RingLayout (input geometry for N = 2...8, N = 8 is PadMap's) and the menu format
// (MenuTree, the validator, CompiledMenu, MenuTree.builtin). Nothing reads the menu yet; these prove it before M3.
import Foundation
import ShellCore
import TapCore

enum MenuTests {
    static func run(_ t: Checker) {
        ringLayout8(t)
        ringLayoutN(t)
        builtin(t)
        validator(t)
        roundTrip(t)
    }

    // MARK: M1

    static func ringLayout8(_ t: Checker) {
        t.section("ring layout, N = 8 (docs/18 §4): PadMap unchanged")
        for kind in MapKind.allCases {
            let c = ShellConfig(mapKind: kind), map = c.padMap, ring = RingLayout(count: 8, c)
            let shapes = RingGeometry.sectors(kind)
            var bad: [String] = []
            for k in 0..<3600 {
                let theta = Double(k) / 10
                let s = ring.sector(angle: theta)
                if s != map.sector(angle: theta) { bad.append("\(theta): \(s) vs PadMap \(map.sector(angle: theta))") }
                if !shapes[s].contains(degrees: theta) { bad.append("\(theta): not in RingGeometry sector \(s)") }
                // On a boundary the counter-clockwise sector is 0° outside too (distance to the closed sector, as before).
                if ring.boundaries.contains(theta) { continue }
                for i in 0..<8 where (ring.degreesOutside(theta, sector: i) == 0) != (i == s) { bad.append("\(theta): outside(\(i))") }
            }
            t.check(bad.isEmpty && ring.boundaries == map.boundaries && ring.count == 8,
                    "map \(kind): every 0.1° RingLayout's sector is PadMap's and RingGeometry's; inside iff picked",
                    bad.prefix(3).joined(separator: "; "))
            var gridBad = 0
            for i in 0...120 { for j in 0...74 {
                let x = Double(i) * c.padWidthMM / 120, y = Double(j) * c.padHeightMM / 74
                if ring.sector(xMM: x, yMM: y) != map.sector(xMM: x, yMM: y) { gridBad += 1 }
            } }
            t.check(gridBad == 0, "map \(kind): over a 121 x 75 pad grid, RingLayout's pick (dead zone included) is PadMap's",
                    "\(gridBad) differ")
            t.check((0..<8).allSatisfy { abs(ring.centre($0) - shapes[$0].axisDegrees) < 1e-9 }
                    && (kind == .B || (0..<8).allSatisfy { ring.centre($0) == Double($0) * 45 }),
                    "map \(kind): centres are RingGeometry's axes (map A: i x 45°)")
        }
    }

    static func ringLayoutN(_ t: Checker) {
        t.section("ring layout, N = 2...7 (docs/18 §4): equal sectors, node 0 up, clockwise")
        let c = F.config
        for n in 2...7 {
            let ring = RingLayout(count: n, c), w = 360 / Double(n)
            var bad: [String] = []
            if ring.count != n { bad.append("count \(ring.count)") }
            for i in 0..<n where abs(ring.boundaries[i] - (Double(i) + 0.5) * w) > 1e-9 { bad.append("boundary \(i)") }
            // Tie rule: a point exactly on a boundary belongs to the sector clockwise of it.
            for i in 0..<n where ring.sector(angle: ring.boundaries[i]) != (i + 1) % n { bad.append("tie at boundary \(i)") }
            for i in 0..<n where abs(ring.centre(i) - Double(i) * w) > 1e-9 || ring.sector(angle: ring.centre(i)) != i {
                bad.append("centre \(i)")
            }
            for k in 0..<3600 {
                let theta = Double(k) / 10
                let s = ring.sector(angle: theta)
                // Independent formula: the nearest centre, half-open clockwise.
                let expect = Int(((theta + w / 2) / w).rounded(.down)) % n
                if s != expect && !ring.boundaries.contains(theta) { bad.append("\(theta): \(s) vs \(expect)") }
                let inside = (0..<n).filter { ring.degreesOutside(theta, sector: $0) == 0 }
                if inside != [s] && !ring.boundaries.contains(theta) { bad.append("\(theta): inside \(inside), picked \(s)") }
            }
            // Degrees outside: the distance to the nearer edge, either side.
            for i in 0..<n {
                let (start, width) = ring.span(i)
                for d in [0.5, 2.9, 3.0, 10.0] where d < (360 - width) / 2 {
                    let cw = (start + width + d).truncatingRemainder(dividingBy: 360)
                    let ccw = (start - d + 360).truncatingRemainder(dividingBy: 360)
                    if abs(ring.degreesOutside(cw, sector: i) - d) > 1e-9 || abs(ring.degreesOutside(ccw, sector: i) - d) > 1e-9 {
                        bad.append("outside(\(i)) by \(d)")
                    }
                }
            }
            t.check(bad.isEmpty, "N = \(n): boundaries at (i + 0.5) x \(fmt(w, 1))°, tie clockwise, centres i x \(fmt(w, 1))°, "
                    + "one sector per angle, degrees outside = distance to the nearer edge", bad.prefix(3).joined(separator: "; "))
        }
        var deadBad: [String] = []
        for n in 2...8 {
            let ring = RingLayout(count: n, c)
            if ring.deadZoneMM != c.deadZoneMM || ring.hysteresisDegrees != 3 { deadBad.append("N = \(n) constants") }
            for r in [0.0, 4, 7.99, 8.01, 20, 30] { for theta in stride(from: 0.0, to: 360, by: 7.5) {
                let (x, y) = F.pos(theta, r)
                if (ring.sector(xMM: x, yMM: y) == nil) != (r < c.deadZoneMM) { deadBad.append("N = \(n) r \(r) θ \(theta)") }
            } }
        }
        t.check(deadBad.isEmpty, "N = 2...8: one dead zone (8 mm) and one 3° hysteresis for every N", deadBad.prefix(3).joined(separator: "; "))
        let low = RingLayout(count: 1, c), high = RingLayout(count: 9, c)
        t.check(low.count == 2 && high.count == 8 && RingLayout(count: 4, c).degreesOutside(10, sector: 4) == .infinity
                && RingLayout(count: 4, c).centre(5) == 90 && RingLayout(count: 8, c).centre(9) == 45,
                "total: a count outside 2...8 is clamped; a sector not in the ring is infinitely outside; no index traps")
    }

    // MARK: M2 — builtin equals SlotMap

    /// Today's slot id for a builtin node (the bridge M3 makes real).
    static func slotID(_ n: CompiledNode) -> SlotID? {
        switch n.action {
        case .openApp(let k)?: return .pin(k)
        case .raiseWindow(let k)?: return .window(k)
        case .hide?: return .hide
        case .reveal?: return .reveal
        case .quit?: return .quit
        case .unsupported?, .openFixedApp?, .openURL?, .openFile?, .openRunning?, .copyClip?, .openRecent?, .snapWindow?, .openSet?, .screenshotArea?, .back?, .appCommand?, .shelf?: return nil   // M5, D1-D3, snap, set, screenshot, back, shelf: not in the built-in menu
        case nil:
            if n.kind == .empty { return .empty }
            switch Branch.allCases.first(where: { $0.ownerSector == n.sector }) {
            case .apps?: return .apps
            case .windows?: return .windows
            case .more?: return .more
            default: return nil
            }
        }
    }

    static let objects: [(String, Resolution)] = [
        ("resolving", .resolving),
        ("unreadable", .unreadable(.timeout)),
        ("TextEdit, 3 windows", .resolved(F.object())),
        ("Finder", .resolved(F.finderObject)),
        ("Finder, no bundle URL", .resolved(F.object(F.app(bundle: "com.apple.finder", name: "Finder", url: nil)))),
        ("no windows", .resolved(F.object(windows: []))),
        ("app noun, no windows", .resolved(ObjectSnapshot(noun: .app, app: F.app()))),
        ("no bundle URL", .resolved(F.object(F.app(url: nil)))),
        ("10 windows", .resolved(F.object(windows: (0..<10).map { F.win(UInt32(20 + $0), "W\($0)") }))),
        ("own process", .resolved(F.object(F.app(own: true)))),
        ("not regular", .resolved(F.object(F.app(regular: false)))),
        ("desktop", .resolved(.empty)),
    ]

    static let pinPatterns: [Pins] = [.unreadable, .list([])] + (0..<4096).map { m in
        .list((0..<12).map { k -> PinEntry? in
            if m >> k & 1 == 1 { return PinEntry(bundleID: "p\(k)", installed: true, running: k % 3 == 0) }
            return k % 2 == 0 ? nil : PinEntry(bundleID: "p\(k)", installed: false, running: false)
        })
    }

    static func builtin(_ t: Checker) {
        t.section("MenuTree.builtin compiles to today's SlotMap (docs/18 §1, M2)")
        guard case .success(let m) = CompiledMenu.compile(.builtin) else {
            t.check(false, "builtin compiles")
            return
        }
        let all = m.rings.values.flatMap { $0 }
        t.check(m.rings.keys.sorted { $0.lexicographicallyPrecedes($1) } == [[], [0], [2], [6]] && all.count == 32
                && all.allSatisfy { $0.disabled == nil },
                "builtin compiles: root + rings at N, E, W; 32 nodes; none disabled")
        let rings: [(String, [Int], Level, [Slot])] = [("level 1", [], .one, SlotMap.level1)]
            + Branch.allCases.map { ("\($0) ▸", [$0.ownerSector], .two($0), SlotMap.level2($0)) }
        for (name, path, level, slots) in rings {
            let nodes = m.ring(path)
            var bad: [String] = []
            if nodes.count != slots.count { bad.append("count \(nodes.count) vs \(slots.count)") }
            for (n, s) in zip(nodes, slots) {
                let same = slotID(n) == s.id && n.kind == s.kind && s.level == level && n.sector == s.sector
                    && n.compareScope == s.compareScope && n.reversibility == s.reversibility
                    && (n.kind == .branch || n.live == [s.liveWhen])
                if !same { bad.append("\(s.id)") }
            }
            t.check(bad.isEmpty, "\(name): id, kind, level, sector, compare scope, reversibility and (leaves) live rule equal SlotMap's",
                    bad.joined(separator: ", "))
            var differ: [String] = []
            for (oname, r) in objects { for pins in pinPatterns { for (n, s) in zip(nodes, slots) {
                let a = CompiledMenu.liveness(n, pins: pins, resolution: r), b = SlotMap.liveness(s, pins: pins, resolution: r)
                if a != b && differ.count < 3 { differ.append("\(s.id) on \(oname): \(a) vs \(b)") }
            } } }
            t.check(differ.isEmpty, "\(name): liveness equals SlotMap's for \(pinPatterns.count) pin patterns x \(objects.count) objects "
                    + "(branch gates included)", differ.joined(separator: "; "))
        }
    }

    // MARK: M2 — validator

    static func tree(_ nodes: [MenuNode], schema: Int = 1) -> MenuTree { MenuTree(schema: schema, menu: MenuRing(nodes)) }

    static func reasons(_ tr: MenuTree) -> [String]? {
        if case .failure(let r) = CompiledMenu.compile(tr) { return r.reasons }
        return nil
    }

    static func compiled(_ tr: MenuTree) -> CompiledMenu? { try? CompiledMenu.compile(tr).get() }

    /// A chain `depth` rings deep: each ring [branch, leaf], the innermost [leaf, leaf].
    static func chain(_ depth: Int) -> MenuTree {
        func ring(_ d: Int) -> [MenuNode] {
            d == depth ? [.leaf("l\(d)-a", .hide), .leaf("l\(d)-b", .hide)] : [.branch("b\(d)", ring(d + 1)), .leaf("l\(d)", .hide)]
        }
        return tree(ring(1))
    }

    /// 8 + 7 x (8 + 64) = 512 nodes; `extra` makes the last root node a 2-leaf branch (514).
    static func big(extra: Bool) -> MenuTree {
        var root: [MenuNode] = (0..<7).map { a in
            .branch("a\(a)", (0..<8).map { b in .branch("a\(a)-b\(b)", (0..<8).map { .leaf("a\(a)-b\(b)-c\($0)", .hide) }) })
        }
        root.append(extra ? .branch("x", [.leaf("x-0", .hide), .leaf("x-1", .hide)]) : .leaf("x", .hide))
        return tree(root)
    }

    static func withMore(_ more: [MenuNode]) -> MenuTree {
        var nodes = MenuTree.builtin.menu.nodes
        nodes[6] = .branch("more", label: "More", more)
        return tree(nodes)
    }

    static func validator(_ t: Checker) {
        t.section("menu validator (docs/18 §2-§3, O1): file rejected vs node disabled")
        let two = [MenuNode.leaf("a", .hide), .leaf("b", .hide)]
        t.check(reasons(.builtin) == nil, "builtin accepted")

        // File rejected: one fixture per rule.
        let rejects: [(String, MenuTree)] = [
            ("schema 2", tree(two, schema: 2)),
            ("schema 0", tree(two, schema: 0)),
            ("root ring of 1 node", tree([.leaf("a", .hide)])),
            ("ring of 9 nodes", tree([.branch("br", (0..<9).map { .leaf("n\($0)", .hide) }), .leaf("z", .hide)])),
            ("duplicate id across rings", tree([.branch("br", [.leaf("a", .hide), .leaf("b", .hide)]), .leaf("a", .hide)])),
            ("id of 65 characters", tree([.leaf(String(repeating: "a", count: 65), .hide), .leaf("b", .hide)])),
            ("empty id", tree([.leaf("", .hide), .leaf("b", .hide)])),
            ("id with a capital", tree([.leaf("Hide", .hide), .leaf("b", .hide)])),
            ("id with a newline", tree([.leaf("a\nb", .hide), .leaf("b", .hide)])),
            ("label of 41 characters", tree([.leaf("a", .hide, label: String(repeating: "x", count: 41)), .leaf("b", .hide)])),
            ("label of 41 scalars in 1 character", tree([.leaf("a", .hide, label: "e" + String(repeating: "\u{301}", count: 40)), .leaf("b", .hide)])),
            ("depth 9", chain(9)),
            ("514 nodes", big(extra: true)),
        ]
        for (name, tr) in rejects {
            let r = reasons(tr)
            t.check(r != nil && !r!.isEmpty, "rejected: \(name)", r.map { $0.joined(separator: "; ") } ?? "accepted")
        }
        t.check(reasons(tree([.leaf("a", .hide, label: String(repeating: "x", count: 40)), .leaf(String(repeating: "z", count: 64), .hide)])) == nil
                && reasons(big(extra: false)) == nil && reasons(chain(8)) == nil,
                "accepted at the limits: label 40, id 64, 512 nodes, depth 8")
        if let m = compiled(chain(3)) {
            t.check(m.rings.keys.sorted { $0.lexicographicallyPrecedes($1) } == [[], [0], [0, 0]] && m.ring([0, 0]).count == 2
                    && m.ring([5]).isEmpty, "3-deep tree accepted: rings at [], [0], [0, 0]; an unknown path has no nodes")
        } else {
            t.check(false, "3-deep tree accepted")
        }

        // Node disabled: in place, siblings load, positions never shift.
        // CHANGED in M5: b was an https URL and c a fixed-app openApp, both disabled until M5 built them (the check's
        // "(M5/M7)"). M5 enables both, so b is now a non-web scheme (M7's confirmed class) and c names both a Dock
        // index and a bundle id; each stays disabled. M5's enabled cases are checked in VerbTests.
        let json = """
        {"schema":1,"menu":{"nodes":[
          {"id":"a","kind":"leaf","action":{"type":"runShell","command":"true"}},
          {"id":"b","kind":"leaf","action":{"type":"openURL","url":"ftp://example.com"}},
          {"id":"c","kind":"leaf","action":{"type":"openApp","app":{"bundleID":"com.apple.Safari","dock":1}}},
          {"id":"d","kind":"leaf","action":{"type":"raiseWindow"}},
          {"id":"e","kind":"leaf","label":"Thirteen","action":{"type":"openApp","app":{"dock":13}}},
          {"id":"f","kind":"leaf","action":"hide"},
          {"id":"g","kind":"leaf"},
          {"id":"h","kind":"leaf","label":"Hide","action":{"type":"hide"},"confirmed":"tag","future":1}
        ]}}
        """
        if let tr = try? JSONDecoder().decode(MenuTree.self, from: Data(json.utf8)), let m = compiled(tr) {
            let r = m.ring([])
            t.check(r.map(\.id) == ["a", "b", "c", "d", "e", "f", "g", "h"] && r.map(\.sector) == Array(0..<8)
                    && r.prefix(7).allSatisfy { $0.disabled != nil && $0.live == [.never] && $0.action == nil }
                    && r[4].label == "Thirteen" && r[7].disabled == nil && r[7].action == .hide,
                    "disabled in place: unknown type, openURL, fixed-app openApp (M5/M7), missing index, dock 13, bad action, "
                    + "no action; unknown keys ignored; the good sibling loads", r.map { "\($0.id): \($0.disabled ?? "ok")" }.joined(separator: "; "))
        } else {
            t.check(false, "a file with bad actions decodes and compiles")
        }
        let more: (Int) -> [MenuNode] = { q in
            (0..<8).map { $0 == 0 ? .leaf("reveal", .reveal) : $0 == q ? .leaf("quit", .quit, label: "Quit") : .empty("more-\($0)") }
        }
        func quitNode(_ m: CompiledMenu?, _ path: [Int]) -> CompiledNode? { m?.ring(path).first { $0.id == "quit" } }
        let disables: [(String, CompiledNode?, Bool)] = [
            ("dock 0", compiled(tree([.leaf("x", .openApp(dock: 0)), .leaf("b", .hide)]))?.ring([]).first, true),
            ("window index 9", compiled(tree([.leaf("x", .raiseWindow(index: 9)), .leaf("b", .hide)]))?.ring([]).first, true),
            ("branch without a ring", compiled(tree([MenuNode(id: "x", kind: .branch), .leaf("b", .hide)]))?.ring([]).first, true),
            ("quit on the root ring (§2 rule 1)", quitNode(compiled(tree([.leaf("quit", .quit), .leaf("b", .hide)])), []), true),
            ("quit at W under More at W (§2 rule 2)", quitNode(compiled(withMore(more(6))), [6]), true),
            ("quit at SW under W: within the 3° widening", quitNode(compiled(withMore(more(5))), [6]), true),
            ("quit at S under W (today's map)", quitNode(compiled(withMore(more(4))), [6]), false),
        ]
        for (name, n, expectDisabled) in disables {
            t.check(n != nil && (n!.disabled != nil) == expectDisabled,
                    "\(expectDisabled ? "disabled" : "enabled"): \(name)", n?.disabled ?? "no node")
        }
        // §2 rule 2 at depth 3: N ▸ (8) -> E branch of a 4-ring [45°, 135°) -> quit in a 3-ring.
        func depth3(_ q: Int) -> MenuTree {
            let inner: [MenuNode] = (0..<3).map { $0 == q ? .leaf("quit", .quit) : .leaf("h\($0)", .hide) }
            let mid: [MenuNode] = [.leaf("m0", .hide), .branch("deep", inner), .leaf("m2", .hide), .leaf("m3", .hide)]
            return tree([.branch("top", mid)] + (1..<8).map { .leaf("r\($0)", .hide) })
        }
        let q0 = quitNode(compiled(depth3(0)), [0, 1]), q1 = quitNode(compiled(depth3(1)), [0, 1]), q2 = quitNode(compiled(depth3(2)), [0, 1])
        t.check(q0?.disabled != nil && q1?.disabled != nil && q2?.disabled == nil && q2?.reversibility == .irreversible,
                "depth 3: quit overlapping its opener's sector (either edge) is disabled; clear of it, it loads irreversible")
        // A branch whose only action is disabled has a dead gate: dimmed for every object.
        let deadBranch = compiled(tree([.branch("m", [.leaf("quit", .quit), .empty("e")]), .leaf("b", .hide)]))?.ring([]).first
        let disabledQuit = quitNode(compiled(tree([.leaf("quit", .quit), .leaf("b", .hide)])), [])
        t.check(deadBranch != nil && disabledQuit != nil && objects.allSatisfy { _, r in
            CompiledMenu.liveness(deadBranch!, pins: F.pins(), resolution: r) == .dimmed
                && CompiledMenu.liveness(disabledQuit!, pins: F.pins(), resolution: r) == .dimmed
        }, "a disabled node, and a branch with only a disabled action, are dimmed on every object")
    }

    // MARK: M2 — JSON

    static let golden = """
    { "schema": 1, "revision": 0, "writer": "builtin",
      "menu": { "nodes": [
        { "id": "windows", "kind": "branch", "label": "Windows", "ring": { "nodes": [
            { "id": "win-1", "kind": "leaf", "action": { "type": "raiseWindow", "index": 1 } },
            { "id": "win-2", "kind": "leaf", "action": { "type": "raiseWindow", "index": 2 } },
            { "id": "win-3", "kind": "leaf", "action": { "type": "raiseWindow", "index": 3 } },
            { "id": "win-4", "kind": "leaf", "action": { "type": "raiseWindow", "index": 4 } },
            { "id": "win-5", "kind": "leaf", "action": { "type": "raiseWindow", "index": 5 } },
            { "id": "win-6", "kind": "leaf", "action": { "type": "raiseWindow", "index": 6 } },
            { "id": "win-7", "kind": "leaf", "action": { "type": "raiseWindow", "index": 7 } },
            { "id": "win-8", "kind": "leaf", "action": { "type": "raiseWindow", "index": 8 } } ] } },
        { "id": "dock-1", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 1 } } },
        { "id": "apps", "kind": "branch", "label": "Apps", "ring": { "nodes": [
            { "id": "dock-5", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 5 } } },
            { "id": "dock-6", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 6 } } },
            { "id": "dock-7", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 7 } } },
            { "id": "dock-8", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 8 } } },
            { "id": "dock-9", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 9 } } },
            { "id": "dock-10", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 10 } } },
            { "id": "dock-11", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 11 } } },
            { "id": "dock-12", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 12 } } } ] } },
        { "id": "dock-2", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 2 } } },
        { "id": "hide",   "kind": "leaf", "label": "Hide", "action": { "type": "hide" } },
        { "id": "dock-3", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 3 } } },
        { "id": "more", "kind": "branch", "label": "More", "ring": { "nodes": [
            { "id": "reveal", "kind": "leaf", "label": "Reveal", "action": { "type": "reveal" } },
            { "kind": "empty", "id": "more-1" }, { "kind": "empty", "id": "more-2" }, { "kind": "empty", "id": "more-3" },
            { "id": "quit", "kind": "leaf", "label": "Quit", "action": { "type": "quit" } },
            { "kind": "empty", "id": "more-5" }, { "kind": "empty", "id": "more-6" }, { "kind": "empty", "id": "more-7" } ] } },
        { "id": "dock-4", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 4 } } } ] } }
    """

    static func roundTrip(_ t: Checker) {
        t.section("menu JSON (docs/18 §1, §3): golden round trip")
        let dec = JSONDecoder(), enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let fromGolden = try? dec.decode(MenuTree.self, from: Data(golden.utf8))
        t.check(fromGolden == MenuTree.builtin, "the golden JSON decodes to MenuTree.builtin")
        let bytes = try? enc.encode(MenuTree.builtin)
        let back = bytes.flatMap { try? dec.decode(MenuTree.self, from: $0) }
        t.check(back == MenuTree.builtin && fromGolden.flatMap { try? enc.encode($0) } == bytes,
                "builtin encodes and decodes back to itself; golden and builtin encode to the same bytes")
        let truncated = Data(golden.utf8.prefix(golden.utf8.count / 2))
        let nullNode = Data(#"{"schema":1,"menu":{"nodes":[null,{"id":"b","kind":"leaf"}]}}"#.utf8)
        let badKind = Data(#"{"schema":1,"menu":{"nodes":[{"id":"a","kind":"list"},{"id":"b","kind":"empty"}]}}"#.utf8)
        let noSchema = Data(#"{"menu":{"nodes":[{"id":"a","kind":"empty"},{"id":"b","kind":"empty"}]}}"#.utf8)
        t.check([truncated, nullNode, badKind, noSchema].allSatisfy { (try? dec.decode(MenuTree.self, from: $0)) == nil },
                "a truncated file, a null node, an unknown kind and a missing schema fail the decode (file rejected)")
    }
}

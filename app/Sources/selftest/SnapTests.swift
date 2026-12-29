// docs/19 §9 (owner request 2026-11-21): the window snapping ring. The leaf `{"type":"snapWindow","to":"<place>"}` and its
// closed list, the `snap` shorthand (8 compass places, each in the slot that points that way, checked against
// RingLayout under both pad maps), the geometry (halves and quarters tile the visible frame, whole points, tiny screens,
// the AppKit/AX flip with displays above and left of the primary, the screen of the centre, the display order, carry,
// move-only), restore's memory, the reducer's fire (the window under the cursor at open), the dry rule, the log record's
// codes, the config app's choice, and the shared example file.
// Registered after the M3 trace: its `Session.send` steps are not in it.
// SAFETY: pure values, the reducer and ConfigCore only. No Accessibility call, no NSScreen read, no window touched:
// ActionExecutor.perform is called with dry only (it returns before anything).
import ConfigCore
import Foundation
import InputCore
import ObjectModel
import Platform
import ShellCore

enum SnapTests {
    @MainActor
    static func run(_ t: Checker) {
        leaf(t)
        shorthand(t)
        compass(t)
        regions(t)
        screens(t)
        displays(t)
        restore(t)
        moveOnly(t)
        reducer(t)
        execution(t)
        config(t)
        example(t)
    }

    // MARK: Fixtures

    static let home = "/Users/someone"
    static func set(_ menus: [String: MenuRing]) -> Result<MenuSet, CompiledMenu.Rejected> {
        MenuSet.compile(MenuFile(menus: menus), home: home)
    }
    static func snapRing(count: Int = 8, start: Int = 1) -> MenuNode {
        MenuNode(id: "snap", kind: .branch, ring: MenuRing(source: MenuSource("snap", count: count, start: start)))
    }
    static func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Rect { Rect(x: x, y: y, width: w, height: h) }
    static func area(_ r: Rect) -> Double { max(r.width, 0) * max(r.height, 0) }
    static func overlap(_ a: Rect, _ b: Rect) -> Double {
        max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX)) * max(0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
    }
    static func whole(_ r: Rect) -> Bool { [r.x, r.y, r.width, r.height].allSatisfy { $0 == $0.rounded() } }
    static func frame(_ p: SnapGeometry.Plan) -> Rect? {
        if case .frame(let r) = p { return r }
        return nil
    }
    /// The direction each compass place names, degrees clockwise from north, written out independently of `compass`.
    static let direction: [SnapPlace: Double] = [.top: 0, .topRight: 45, .right: 90, .bottomRight: 135, .bottom: 180,
                                                 .bottomLeft: 225, .left: 270, .topLeft: 315]
    /// A primary display 1440 x 900 in AX space with a 25 pt menu bar and a 70 pt Dock.
    static let primary = SnapGeometry.Screen(frame: rect(0, 0, 1440, 900), visible: rect(0, 25, 1440, 805))
    static let window = rect(100, 100, 600, 400)

    // MARK: The leaf

    static func leaf(_ t: Checker) {
        t.section("docs/19 §9: snapWindow {\"to\": place}: the closed list or disabled in place; scope app, reversible, live when a window is under the cursor")
        let dec = { (s: String) in try? JSONDecoder().decode(MenuAction.self, from: Data(s.utf8)) }
        t.check(dec(#"{"type":"snapWindow","to":"left"}"#) == .snapWindow(to: "left"), "{\"type\":\"snapWindow\",\"to\":\"left\"} decodes")
        let bad = [("to as a number", #"{"type":"snapWindow","to":3}"#), ("no to", #"{"type":"snapWindow"}"#),
                   ("place instead of to", #"{"type":"snapWindow","place":"left"}"#)]
        for (name, json) in bad {
            t.check(dec(json) == .unsupported(type: "snapWindow"), "\(name): unsupported (disabled in place)", "\(String(describing: dec(json)))")
        }
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        let coded = (try? enc.encode(MenuAction.snapWindow(to: "topLeft"))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(coded == #"{"to":"topLeft","type":"snapWindow"}"# && dec(coded) == .snapWindow(to: "topLeft"), "encodes and back", coded)
        t.check(SnapPlace.allCases.map(\.rawValue) == ["left", "right", "top", "bottom", "topLeft", "topRight", "bottomLeft", "bottomRight",
                                                      "maximize", "center", "restore", "nextDisplay", "previousDisplay"],
                "the thirteen places, as the file spells them")
        t.check(SnapPlace.allCases.allSatisfy { $0.title.count <= RingGeometry.hubCaptionLimit }, "every title fits the hub caption (12)")

        // Every place on the root ring (reversible: no placement rule), plus a bad word.
        let nodes = SnapPlace.allCases.prefix(7).map { MenuNode.leaf("p-\($0.rawValue.lowercased())", .snapWindow(to: $0.rawValue)) }
            + [MenuNode.leaf("bad", .snapWindow(to: "sideways"))]
        guard case .success(let m) = set(["default": MenuRing(nodes)]) else { t.check(false, "the ring compiles"); return }
        let r = m.default.ring([])
        t.check(r.prefix(7).allSatisfy { $0.disabled == nil && $0.live == [.objectWindow] && $0.compareScope == .app && $0.reversibility == .reversible },
                "a valid place loads on the root ring: live rule objectWindow, scope app, reversible", "\(r.map(\.disabled))")
        t.check(r[7].disabled?.contains("snap place \"sideways\" is not one of left, right, top, bottom, topLeft") == true && r[7].action == nil,
                "an unknown place is disabled in place, the validator naming the list", r[7].disabled ?? "enabled")
        t.check(SnapPlace.allCases.allSatisfy { p in
                    guard case .success(let one) = set(["default": MenuRing([.leaf("x", .snapWindow(to: p.rawValue)), .empty("e")])]) else { return false }
                    return one.default.disabledCount == 0 },
                "each of the thirteen loads enabled at the root")
    }

    // MARK: The shorthand

    static func shorthand(_ t: Checker) {
        t.section("docs/19 §9: {\"source\": \"snap\", \"count\": 8, \"start\": 1} expands to the compass; any other count or start is menu grade")
        guard case .success(let m) = set(["default": MenuRing([snapRing(), .empty("e")])]) else { t.check(false, "the snap ring compiles"); return }
        let ring = m.default.ring([0])
        t.check(ring.map(\.action) == SnapPlace.compass.map { .snapWindow(to: $0.rawValue) } && ring.map(\.id) == (1...8).map { "snap-\($0)" }
                && m.default.disabledCount == 0,
                "8 leaves, compass order (top, topRight, right, ... topLeft), ids snap-1 ... snap-8", "\(ring.map(\.action))")
        t.check(m.default.ring([])[0].live == Array(repeating: .objectWindow, count: 8) && m.default.ring([])[0].compareScope == .app,
                "its branch is gated on a window under the cursor (scope app)")
        for (count, start) in [(4, 1), (2, 1), (8, 2), (8, 0)] {
            let why: [String]
            if case .failure(let f) = set(["default": MenuRing([snapRing(count: count, start: start), .empty("e")])]) { why = f.reasons } else { why = [] }
            t.check(why.contains { $0.contains("a snap ring is count 8, start 1") }, "count \(count), start \(start): the default menu rejects the file",
                    "\(why)")
        }
        if case .success(let other) = set(["default": MenuRing([.empty("a"), .empty("b")]), "x": MenuRing([snapRing(count: 4), .empty("e")])]) {
            t.check(other.dropped["x"]?.first?.contains("count 8, start 1") == true, "in another menu it drops that menu only (menu grade)")
        } else {
            t.check(false, "in another menu it drops that menu only (menu grade)")
        }
        let unknown: [String]
        if case .failure(let f) = set(["default": MenuRing([MenuNode(id: "q", kind: .branch, ring: MenuRing(source: MenuSource("snaps", count: 8, start: 1))),
                                                           .empty("e")])]) { unknown = f.reasons } else { unknown = [] }
        t.check(unknown.contains { $0.contains("is not one of dock, windows, running, recent, clipboard, snap") }, "an unknown source names snap in the list",
                "\(unknown)")
    }

    // MARK: The compass against RingLayout

    static func compass(_ t: Checker) {
        t.section("docs/19 §9: each compass place sits in the slot that physically points that way (RingLayout, N = 8, maps A and B)")
        t.check(Set(SnapPlace.compass).count == 8 && Set(SnapPlace.compass) == Set(direction.keys), "the compass is the 8 region places, each once")
        guard case .success(let m) = set(["default": MenuRing([snapRing(), .empty("e")])]) else { t.check(false, "compiles"); return }
        let ring = m.default.ring([0])
        for kind in MapKind.allCases {
            let l = RingLayout(count: 8, ShellConfig(mapKind: kind))
            let picked = SnapPlace.compass.allSatisfy { p in l.sector(angle: direction[p] ?? -1) == SnapPlace.compass.firstIndex(of: p) }
            let centred = (0..<8).allSatisfy { i in
                let c = l.centre(i)
                return SnapPlace.compass.contains { p in
                    let d = abs(c - (direction[p] ?? -1)).truncatingRemainder(dividingBy: 360)
                    return min(d, 360 - d) <= 22.5 && ring[i].action == .snapWindow(to: p.rawValue)
                }
            }
            t.check(picked && centred, "map \(kind): a finger pointing a place's way picks its slot, and slot i's centre points at the place it snaps to")
        }
        // The 4-ring of the example (N, E, S, W): RingLayout's order for N = 4.
        let four = RingLayout(count: 4, ShellConfig())
        t.check([0, 90, 180, 270].map { four.sector(angle: $0) } == [0, 1, 2, 3], "a 4-ring is N, E, S, W (slots 0 to 3)")
    }

    // MARK: Regions

    static func regions(_ t: Checker) {
        t.section("docs/19 §9: halves and quarters tile the visible frame in whole points: no gap, no overlap; maximize, center, tiny screens")
        let halves: [(SnapPlace, SnapPlace)] = [(.left, .right), (.top, .bottom)]
        let quarters: [SnapPlace] = [.topLeft, .topRight, .bottomLeft, .bottomRight]
        for vf in [rect(0, 25, 1440, 805), rect(10.5, 24.5, 1001.3, 700.7), rect(-1921, -1080, 1921, 1055), rect(0, 0, 3, 3)] {
            func f(_ p: SnapPlace) -> Rect { SnapGeometry.frame(for: p, window: window, in: vf) ?? rect(0, 0, 0, 0) }
            let box = f(.maximize)
            let cuts = halves.flatMap { [f($0.0), f($0.1)] } + quarters.map(f) + [box]
            let tiled = halves.allSatisfy { a, b in
                overlap(f(a), f(b)) == 0 && area(f(a)) + area(f(b)) == area(box) && box.contains(f(a)) && box.contains(f(b))
            }
            let quartered = quarters.map(f).reduce(0) { $0 + area($1) } == area(box)
                && quarters.indices.allSatisfy { i in quarters.indices.allSatisfy { j in i == j || overlap(f(quarters[i]), f(quarters[j])) == 0 } }
            let rounded = cuts.allSatisfy(whole) && vf.contains(box) && vf.width - box.width < 2 && vf.height - box.height < 2
            let shared = f(.left).maxX == f(.right).minX && f(.top).maxY == f(.bottom).minY && f(.topLeft).maxX == f(.topRight).minX
            t.check(tiled && quartered && rounded && shared,
                    "visible frame \(vf.x),\(vf.y) \(vf.width)x\(vf.height): halves and quarters sum to it, share edges, whole points, inside",
                    "\(cuts)")
        }
        let vf = primary.visible
        t.check(SnapGeometry.frame(for: .left, window: window, in: vf) == rect(0, 25, 720, 805)
                && SnapGeometry.frame(for: .bottom, window: window, in: vf) == rect(0, 427, 1440, 403)
                && SnapGeometry.frame(for: .topRight, window: window, in: vf) == rect(720, 25, 720, 402)
                && SnapGeometry.frame(for: .maximize, window: window, in: vf) == vf,
                "on 1440 x 805 from y 25: left 720 wide, bottom from y 427 (the odd point goes below), maximize is the visible frame")
        t.check(SnapGeometry.frame(for: .center, window: window, in: vf) == rect(420, 227, 600, 400)
                && SnapGeometry.frame(for: .center, window: rect(0, 0, 2000, 1000), in: vf) == vf,
                "center keeps the window's size, centred (rounded down); a window larger than the screen is shrunk to it")
        t.check([SnapPlace.restore, .nextDisplay, .previousDisplay].allSatisfy { SnapGeometry.frame(for: $0, window: window, in: vf) == nil },
                "restore and the display moves are not a region")
        let tiny = [SnapGeometry.Screen(frame: rect(0, 0, 1, 1), visible: rect(0, 0, 1, 1))]
        let speck = [SnapGeometry.Screen(frame: rect(0, 0, 1, 1), visible: rect(0.2, 0.2, 0.6, 0.6))]
        let w1 = rect(0, 0, 1, 1)
        t.check(SnapGeometry.plan(.left, window: w1, screens: tiny, remembered: nil, resizable: true) == .refused("too_small")
                && SnapGeometry.plan(.maximize, window: w1, screens: tiny, remembered: nil, resizable: true) == .frame(rect(0, 0, 1, 1))
                && SnapGeometry.plan(.maximize, window: w1, screens: speck, remembered: nil, resizable: true) == .refused("too_small")
                && SnapGeometry.plan(.center, window: w1, screens: speck, remembered: nil, resizable: true) == .refused("too_small"),
                "a screen too small for a whole point refuses (too_small); 1 x 1 still maximizes")
    }

    // MARK: Screens and the flip

    static func screens(_ t: Checker) {
        t.section("docs/19 §9: AppKit to AX (y flipped on the primary's height), displays above and left of the primary, the screen of the centre")
        let h = 900.0
        let ak: [(frame: Rect, visible: Rect)] = [(rect(0, 0, 1440, 900), rect(0, 70, 1440, 805)),          // primary: Dock 70 below, menu bar 25
                                                  (rect(0, 900, 1920, 1080), rect(0, 900, 1920, 1055)),      // above, its own menu bar
                                                  (rect(-1920, 0, 1920, 1080), rect(-1920, 0, 1920, 1080))]  // left, taller, bottoms aligned
        let ax = ak.map { SnapGeometry.Screen(frame: SnapGeometry.flip($0.frame, primaryHeight: h), visible: SnapGeometry.flip($0.visible, primaryHeight: h)) }
        t.check(ax[0] == primary, "the primary: frame from the top-left, its visible frame starts below the 25 pt menu bar", "\(ax[0])")
        t.check(ax[1].frame == rect(0, -1080, 1920, 1080) && ax[1].visible == rect(0, -1055, 1920, 1055)
                && ax[2].frame == rect(-1920, -180, 1920, 1080),
                "a display above has negative y; one to the left, taller, negative x and y", "\(ax[1]) \(ax[2])")
        t.check(ak.allSatisfy { SnapGeometry.flip(SnapGeometry.flip($0.frame, primaryHeight: h), primaryHeight: h) == $0.frame },
                "the flip is its own inverse")
        func on(_ cx: Double, _ cy: Double) -> Int? { SnapGeometry.screen(of: rect(cx - 50, cy - 50, 100, 100), in: ax) }
        t.check(on(700, 400) == 0 && on(100, -500) == 1 && on(-1000, 0) == 2 && on(0, 400) == 0 && on(-0.5, 400) == 2 && on(5000, 5000) == nil,
                "the screen whose frame holds the centre; a centre on a shared edge has one (the right one); off every screen, none")
        t.check(SnapGeometry.plan(.left, window: rect(4950, 4950, 100, 100), screens: ax, remembered: nil, resizable: true) == .refused("no_screen")
                && SnapGeometry.plan(.left, window: window, screens: [], remembered: nil, resizable: true) == .refused("no_screen"),
                "no screen holds it (or none is known): refused, nothing set")
        t.check(frame(SnapGeometry.plan(.right, window: rect(-1000, 200, 400, 300), screens: ax, remembered: nil, resizable: true)) == rect(-960, -180, 960, 1080),
                "a window on the left display snaps within that display's visible frame")
    }

    // MARK: Next and previous display

    static func displays(_ t: Checker) {
        t.section("docs/19 §9: next and previous display: left to right then top to bottom, wrapping; same relative place, proportions kept")
        let above = SnapGeometry.Screen(frame: rect(0, -1080, 1920, 1080), visible: rect(0, -1055, 1920, 1055))
        let left = SnapGeometry.Screen(frame: rect(-1920, -180, 1920, 1080), visible: rect(-1920, -180, 1920, 1080))
        let all = [primary, above, left]
        t.check(SnapGeometry.order(all) == [2, 1, 0], "order: left (x -1920), then above (x 0, y -1080), then the primary (x 0, y 0)")
        let half = rect(0, 25, 720, 805)
        t.check(frame(SnapGeometry.plan(.nextDisplay, window: half, screens: all, remembered: nil, resizable: true)) == rect(-1920, -180, 960, 1080),
                "next from the primary wraps to the left display: its left half stays its left half")
        t.check(frame(SnapGeometry.plan(.previousDisplay, window: rect(-1920, -180, 960, 1080), screens: all, remembered: nil, resizable: true)) == half,
                "previous from the left display wraps back to the primary: the same left half")
        t.check(frame(SnapGeometry.plan(.nextDisplay, window: rect(-1920, -180, 960, 1080), screens: all, remembered: nil, resizable: true))
                    == rect(0, -1055, 960, 1055),
                "next from the left display is the one above")
        let c = SnapGeometry.carry(rect(360, 226, 720, 402), from: primary.visible, to: rect(0, 0, 2880, 1610))
        t.check(c == rect(720, 402, 1440, 804) && whole(c), "carry keeps the relative place and proportions, in whole points", "\(c)")
        t.check(SnapGeometry.carry(rect(1300, 25, 600, 400), from: primary.visible, to: rect(0, 0, 720, 402)).maxX <= 720,
                "a window hanging off the edge lands inside the new visible frame")
        t.check(SnapGeometry.plan(.nextDisplay, window: window, screens: [primary], remembered: nil, resizable: true) == .refused("one_display")
                && SnapGeometry.plan(.previousDisplay, window: window, screens: [primary], remembered: nil, resizable: true) == .refused("one_display"),
                "one display: refused")
    }

    // MARK: Restore

    static func restore(_ t: Checker) {
        t.section("docs/19 §9: restore: the frame from before Tacquin's snaps, per window, newest 32, memory only")
        let k = SnapMemory.Key(pid: 501, window: 11), a = window, l = rect(0, 25, 720, 805), top = rect(0, 25, 1440, 402)
        var m = SnapMemory()
        t.check(m.restore(k) == nil && SnapGeometry.plan(.restore, window: a, screens: [primary], remembered: nil, resizable: true) == .refused("nothing_to_restore"),
                "nothing snapped yet: nothing to restore (refused)")
        t.check(SnapGeometry.plan(.restore, window: a, screens: [primary], remembered: rect(5000, 25, 720, 805), resizable: true) == .refused("no_screen"),
                "a remembered frame on a display that is gone: refused, never strands the window")
        m.snapped(k, from: a, to: l)
        t.check(m.restore(k) == a, "after a snap, restore returns its frame from before")
        m.snapped(k, from: rect(1, 25, 720, 804), to: top)
        t.check(m.restore(k) == a, "snapped again while still where Tacquin put it (within 2 pt): restore still returns the first frame")
        let moved = rect(300, 300, 500, 300)
        m.snapped(k, from: moved, to: l)
        t.check(m.restore(k) == moved, "moved by hand since, then snapped: restore returns where the owner had put it")
        t.check(frame(SnapGeometry.plan(.restore, window: l, screens: [primary], remembered: moved, resizable: true)) == moved
                && frame(SnapGeometry.plan(.restore, window: l, screens: [primary], remembered: moved, resizable: false)) == rect(300, 300, 720, 805),
                "restore sets the remembered frame (a window that cannot be sized: its origin only)")
        m.forget(k)
        t.check(m.restore(k) == nil && m.count == 0, "after a restore it is forgotten")
        for w in 1...33 { m.snapped(SnapMemory.Key(pid: 9, window: UInt32(w)), from: a, to: l) }
        t.check(m.count == SnapMemory.capacity && SnapMemory.capacity == 32 && m.restore(SnapMemory.Key(pid: 9, window: 1)) == nil
                && m.restore(SnapMemory.Key(pid: 9, window: 33)) == a && m.restore(SnapMemory.Key(pid: 8, window: 33)) == nil,
                "33 windows: the oldest is dropped, 32 kept; a key is pid and window id")
    }

    // MARK: Move only

    static func moveOnly(_ t: Checker) {
        t.section("docs/19 §9: a window whose size cannot be set only moves: its size kept, its origin at the target's, inside the visible frame")
        func move(_ p: SnapPlace, _ w: Rect) -> Rect? { frame(SnapGeometry.plan(p, window: w, screens: [primary], remembered: nil, resizable: false)) }
        t.check(move(.right, window) == rect(720, 25, 600, 400) && move(.bottomRight, rect(0, 0, 900, 400)) == rect(540, 427, 900, 400)
                && move(.left, rect(-200, -50, 2000, 1000)) == rect(0, 25, 2000, 1000) && move(.center, window) == rect(420, 227, 600, 400),
                "right half: at its origin; too wide to fit there: moved left to fit; wider than the screen: at the left and top edge; center")
        let right = rect(720, 25, 720, 805), bottom = rect(0, 427, 1440, 403), offEdge = rect(-50, 0, 600, 400)
        t.check(SnapGeometry.settle(right, actual: rect(720, 25, 900, 805), screens: [primary]) == rect(540, 25, 900, 805)
                && SnapGeometry.settle(bottom, actual: rect(0, 427, 1440, 500), screens: [primary]) == rect(0, 330, 1440, 500)
                && SnapGeometry.settle(right, actual: rect(719.5, 25, 720.5, 805), screens: [primary]) == right
                && SnapGeometry.settle(offEdge, actual: offEdge, screens: [primary]) == offEdge,
                "an app whose minimum size beats the target is moved back inside (the one retry); one that took the size, or a restore, stays")
    }

    // MARK: The reducer

    static func reducer(_ t: Checker) {
        t.section("docs/19 §9: a click re-resolves (scope app) and fires snapWindow with the window under the cursor at open (D8)")
        let leaves = SnapPlace.compass.map { MenuNode.leaf("s-\($0.rawValue.lowercased())", .snapWindow(to: $0.rawValue)) }
        guard let menu = try? CompiledMenu.compile(MenuTree(menu: MenuRing(leaves))).get() else { t.check(false, "compiles"); return }
        var x = MenuNTests.opened(menu)
        let clickFx = x.click(sector: 6, at: 10.5)
        let asked = clickFx.contains { if case .reResolve = $0 { return true } else { return false } }
        let fx = x.answer(F.object(), at: 10.51)
        t.check(asked && fired(clickFx) == nil && fired(fx) == .snapWindow(app: F.app().identity, window: F.windows[0], to: .left)
                && hidden(fx) == .fired && afterimage(fx) == 6,
                "W (slot 6) re-resolves first, then fires snapWindow left on the open-time window, and closes", "\(fx)")
        let model = RingModel.make(MenuNTests.opened(menu).s, pinNames: Trace.names)
        t.check(model?.slots.map(\.title) == SnapPlace.compass.map(\.title) && model?.slots.allSatisfy { $0.slot == .windows && $0.liveness == .live } == true,
                "the HUD names each slot by its place and shows the windows symbol; live over a window",
                "\(String(describing: model?.slots.map(\.title)))")

        let app = ObjectSnapshot(noun: .app, app: F.app(), windows: F.windows, source: .menuBar)
        for (name, o) in [("an app noun (menu bar, Dock tile)", app), ("the desktop", ObjectSnapshot(noun: .empty, source: .desktop)),
                          ("an unreadable object", ObjectSnapshot.unreadable(.timeout))] {
            var y = MenuNTests.opened(menu, object: o)
            let f = y.click(sector: 6, at: 10.5)
            t.check(fired(f) == nil && y.s.hud?.pending == nil && f.contains(.pulseHub), "\(name): dimmed, the click is inert")
        }
        var z = MenuNTests.opened(menu)
        z.click(sector: 2, at: 10.5)
        let late = z.answer(app, at: 10.51)
        var other = MenuNTests.opened(menu)
        other.click(sector: 2, at: 10.5)
        let relaunched = other.answer(F.object(F.app(launch: 2000)), at: 10.51)
        t.check(fired(late) == nil && fired(relaunched) == nil, "no window at the frozen point any more, or another app: inert")

        guard case .success(let gated) = set(["default": MenuRing([snapRing(), .empty("e")])]) else { t.check(false, "compiles"); return }
        var b = MenuNTests.opened(gated.default, object: app)
        let shut = b.click(sector: 0, at: 10.5)
        var c = MenuNTests.opened(gated.default)
        c.click(sector: 0, at: 10.5)
        c.answer(F.object(), at: 10.51)
        t.check(fired(shut) == nil && b.s.hud?.level == .one && c.s.hud?.level == Level(path: [0]),
                "a branch over a snap ring opens only with a window under the cursor")
    }

    // MARK: Execution rules

    @MainActor
    static func execution(_ t: Checker) {
        t.section("docs/19 §9: snapWindow is an object verb: blocked when dry, the guard's rules, and a log record of codes only")
        let id = AppIdentity(pid: 501, bundleID: "com.apple.TextEdit", launchDate: 1000)
        let a = Action.snapWindow(app: id, window: F.win(11, "Secret title"), to: .bottomLeft)
        var outcome: ActionExecutor.Outcome? = nil
        ActionExecutor.perform(a, dry: true, axQueue: .main) { outcome = $0 }
        t.check(!EffectPolicy.executes(a, dry: true) && EffectPolicy.executes(a, dry: false) && EffectPolicy.drops(.fire(a), flags: DebugFlags(), dry: true)
                && outcome == .notExecuted,
                "dry: not executed, and the executor returns before any guard, screen read or Accessibility call")
        t.check(ObjectVerb(a) == .snapWindow && Pick.verbName(a) == "snapWindow", "an object verb named snapWindow in the pick record")
        let te = AppFacts(pid: 501, bundleID: "com.apple.TextEdit", name: "TextEdit", bundlePath: nil, regular: true, launchDate: 1000)
        let own = AppFacts(pid: 77, bundleID: "dev.tacquin.Tacquin", name: "Tacquin", bundlePath: nil, regular: true, launchDate: 5)
        let env = GuardEnvironment(ownPID: 77)
        t.check(VerbRules.refusal(.snapWindow, identity: te.identity, target: te, instances: 1, env: env) == nil
                && VerbRules.refusal(.snapWindow, identity: own.identity, target: own, instances: 1, env: env) != nil,
                "allowed on another app's window; Tacquin's own windows are refused")
        let done = ActionExecutor.snapRecord(.left, .requested)
        let refused = ActionExecutor.snapRecord(.maximize, .refused("full_screen"))
        let guarded = ActionExecutor.snapRecord(.top, .refused("the app at that pid is not the one the commit compared (relaunched?) TextEdit"))
        let failed = ActionExecutor.snapRecord(.restore, .windowGone)
        let denied = ActionExecutor.snapRecord(.center, .axError(-25211))
        t.check(done == ["type": "snap", "to": "left", "result": "done"] && refused == ["type": "snap", "to": "maximize", "result": "refused", "why": "full_screen"]
                && guarded == ["type": "snap", "to": "top", "result": "refused", "why": "guard"]
                && failed["result"] == "failed" && ActionExecutor.snapRecord(.left, .axError(-25204))["result"] == "failed"
                && denied["result"] == "not_done",
                "the snap record: place and result codes; a refusal's why only from the fixed list, else \"guard\"; Accessibility off is not_done",
                "\(done) \(refused) \(guarded) \(failed) \(denied)")
        let allCodes = Set(SnapPlace.allCases.map(\.rawValue)).union(["snap", "done", "refused", "failed", "not_done", "guard"]).union(SnapGeometry.refusals)
        t.check([done, refused, guarded, failed, denied].allSatisfy { $0.values.allSatisfy(allCodes.contains) }, "every value logged is a fixed code")
    }

    // MARK: The config app

    static func config(_ t: Checker) {
        t.section("docs/19 §9: Tacquin Config: a place to snap to; the validator's words refuse any other; a snap ring is not opened")
        let at = Place("default")
        var e = Editor(MenuDoc.builtin(home: home))
        t.check(e.perform([.action(at, 3, .snapWindow(to: "left"))]) == nil && e.ring?.slots[3].action == .snapWindow(to: "left") && e.ring?.slots[3].title == "Left half" && e.doc.simpleItems(at: at, [:])[3].choice == .place,
                "a place applies on the root ring and shows as that choice")
        let before = e.doc, why = e.perform([.action(at, 3, .snapWindow(to: "sideways"))])
        t.check(why?.text.contains("snap place \"sideways\" is not one of left, right") == true && e.doc == before, "an unknown place is refused in the validator's words", why?.text ?? "accepted")
        t.check(SimpleChoice.place.options.map(\.action) == SnapPlace.allCases.map { .snapWindow(to: $0.rawValue) }, "it offers the thirteen places")
        let json = #"{"schema":2,"menus":{"default":{"nodes":[{"id":"snap","kind":"branch","ring":{"source":"snap","count":8,"start":1}},{"id":"e","kind":"empty"}]}}}"#
        let doc = try? MenuDoc.open(Data(json.utf8), home: home).get()
        t.check(doc.map { $0.verdict.savable && !$0.canEnter(at, 0) && $0.simpleItems(at: at, [:])[0].note == "Tacquin fills this folder by itself." } == true,
                "a source snap ring says that Tacquin fills it, and does not open")
    }

    // MARK: The shared example

    static func example(_ t: Checker) {
        t.section("docs/19 §9: examples/menu-snap.json loads in Tacquin's own loader: Windows ▸ is the compass, More ▸ a 4-ring")
        let data = MenuSetTests.repoFile("examples/menu-snap.json") ?? Data()
        guard case .success(let v) = MenuStore.decode(data, home: home) else { t.check(false, "examples/menu-snap.json loads", "\(data.count) bytes"); return }
        let m = v.compiled
        t.check(m.disabledCount == 0 && m.ring([]).count == 8 && m.ring([0]).map(\.action) == SnapPlace.compass.map { .snapWindow(to: $0.rawValue) }
                && m.ring([6]).map(\.action) == [.snapWindow(to: "maximize"), .snapWindow(to: "nextDisplay"), .snapWindow(to: "center"), .snapWindow(to: "restore")],
                "it loads with no disabled node; N opens the compass; W opens maximize (N), next display (E), center (S), restore (W)")
        t.check(m.ring([])[0].label == "Windows" && m.ring([])[6].label == "More" && m.ring([])[0].id == "snap",
                "its branches are labelled Windows and More (ids not the built-in windows/more, which the HUD treats specially)")
    }
}

// docs/19 §5 row D2: `clipboard` as a menu source. The leaf form `copyClip {"index": k}` (k 1...15, else disabled in
// place), the shorthand over `clipboard` (its expansion equals the hand-written form), `.clipIndex(k)`, and the row's
// acceptance: a menu ring over `clipboard` equals the built-in clipboard ring slot for slot (slot views, liveness, the
// fire by click, tap-click and held lift, the pick) on the same items: never reported, on and empty, short, seven,
// full, off. The list is frozen at open on a menu ring too; an item's label never reaches a pick, an effect or a record.
// Registered last: its `Session.send` steps are not in the M3 trace (and it draws Cs, after C2's zero-drawing check).
// SAFETY: pure values and the reducer only. Nothing here touches the system clipboard; every label is made up.
import ClipCore
import Foundation
import InputCore
import Platform
import ShellCore

enum MenuClipTests {
    static func run(_ t: Checker) {
        leafForm(t)
        expansion(t)
        liveness(t)
        sameAsBuiltIn(t)
        branch(t)
        frozenAtOpen(t)
        privacy(t)
    }

    // MARK: Fixtures

    static let home = "/Users/someone"
    static func list(_ n: Int, from: UInt64 = 1) -> ClipList { ClipRingTests.list(n, from: from) }
    static func clip(_ k: Int, label: String? = nil) -> MenuNode { .leaf("c\(k)", .copyClip(index: k), label: label) }

    /// The built-in ring's cases: never reported, on and empty, short, seven, full, and off (with rows it must ignore).
    /// Ids from 101, so an index fired in place of an id shows.
    static func cases() -> [(String, ClipList?)] {
        [("never reported", nil), ("on, empty", ClipList(on: true)), ("short (3)", list(3, from: 101)), ("seven", list(7, from: 101)),
         ("full (15)", list(15, from: 101)), ("off", ClipList(on: false)), ("off, with rows", ClipList(on: false, rows: list(3, from: 101).rows))]
    }

    /// What each of the eight slots must fire, read off the list alone (docs/19 §2: items 1-7 on slots 0-6, by id).
    static func expected(_ c: ClipList?) -> [Action?] {
        (0..<8).map { i in
            guard let c, c.on, i < min(c.rows.count, ClipList.shown) else { return nil }
            return .copyClip(id: c.rows[i].id)
        }
    }
    /// A click on each of the eight slots of `x`, each from the same state.
    static func fires(_ x: Session, at t: Double) -> [Action?] {
        (0..<8).map { i in
            var y = x
            return fired(y.click(sector: i, at: t, id: 2))
        }
    }

    static func validated(_ root: MenuRing) -> ValidatedMenu? {
        try? ValidatedMenu.compile(MenuFile(menus: ["default": root]), home: home).get()
    }
    /// A root ring of eight hand-written clipboard leaves, items 1-8 (the tap opens it, so every case is reachable).
    static let rootRing = MenuRing((1...8).map { clip($0) })
    /// N: a branch labelled "Clipboard" over the shorthand, clipboard 1-8; NE: dock 1; the rest empty.
    static let branchRing = MenuRing([MenuNode(id: "clips", kind: .branch, label: "Clipboard",
                                               ring: MenuRing(source: MenuSource("clipboard", count: 8, start: 1))),
                                      .leaf("dock-1", .openApp(dock: 1))] + (2...7).map { .empty("e\($0)") })

    /// Granted, 12 pins, `m` applied, `c` reported (nil: never), opened at 10, resolved at 10.02.
    static func opened(_ m: ValidatedMenu, _ c: ClipList?) -> Session {
        var x = Session(ShellState(config: F.config))
        x.send(.menuChanged(m), at: 7)
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        if let c { x.send(.clipsChanged(c), at: 9.5) }
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        return x
    }

    /// The same, then a C drawn from 10.2: the built-in clipboard ring (lifted at about 10.61).
    static func builtIn(_ m: ValidatedMenu, _ c: ClipList?) -> Session {
        var x = opened(m, c)
        StrokeWiringTests.stroke(&x, StrokeWiringTests.c, downAt: 10.2)
        return x
    }

    static func model(_ x: Session) -> RingModel? { RingModel.make(x.s, pinNames: Trace.names) }
    static func verb(_ p: Pick?) -> String? { p?.fields["verb"] as? String }

    /// One pick on `sector` of each session: the same verb with the same id (or nothing), the same close, slot and verb.
    static func samePick(_ a: Session, _ b: Session, sector: Int, at t: Double) -> Bool {
        var x = a, y = b
        let fx = x.click(sector: sector, at: t, id: 2), fy = y.click(sector: sector, at: t, id: 2)
        let px = Pick.from(before: a.s, effects: fx, eventTime: t), py = Pick.from(before: b.s, effects: fy, eventTime: t)
        return fired(fx) == fired(fy) && hidden(fx) == hidden(fy) && afterimage(fx) == afterimage(fy)
            && fx.contains(.pulseHub) == fy.contains(.pulseHub) && (x.hud == nil) == (y.hud == nil)
            && px?.slot == py?.slot && verb(px) == verb(py) && (px == nil) == (py == nil)
    }

    // MARK: The leaf form

    static func leafForm(_ t: Checker) {
        t.section("D2: copyClip {\"index\": k} (docs/19 §4): k 1...15 or disabled in place; live rule clipIndex(k); scope none")
        t.check(DynamicTests.action(#"{"type":"copyClip","index":3}"#) == .copyClip(index: 3), "{\"type\":\"copyClip\",\"index\":3} decodes as item 3")
        let odd: [(String, String)] = [
            ("index as a string", #"{"type":"copyClip","index":"3"}"#), ("index as a fraction", #"{"type":"copyClip","index":3.5}"#),
            ("no index", #"{"type":"copyClip"}"#), ("an id instead", #"{"type":"copyClip","id":3}"#),
        ]
        for (name, json) in odd {
            let a = DynamicTests.action(json)
            t.check(a == .unsupported(type: "copyClip"), "\(name): unsupported (disabled in place)", "\(String(describing: a))")
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let coded = (try? enc.encode(MenuAction.copyClip(index: 7))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(coded == #"{"index":7,"type":"copyClip"}"# && DynamicTests.action(coded) == .copyClip(index: 7),
                "copyClip encodes as {\"type\":\"copyClip\",\"index\":7} and back", coded)

        guard let m = DynamicTests.set(["default": MenuRing([.branch("b", [0, 1, 15, 16, -1].map { .leaf("k\($0 < 0 ? "m" : "")\(abs($0))", .copyClip(index: $0)) }),
                                                            .empty("e")])])?.default else {
            t.check(false, "the k fixture compiles")
            return
        }
        let r = m.ring([0])
        t.check(r.map { $0.disabled == nil } == [false, true, true, false, false]
                && r[0].disabled == "clipboard 0 outside 1...15" && r[3].disabled == "clipboard 16 outside 1...15"
                && r[1].live == [.clipIndex(1)] && r[2].live == [.clipIndex(15)] && r[1].action == .copyClip(index: 1)
                && r[1].compareScope == .none && r[1].reversibility == .reversible,
                "k 1 and 15 load (live rule clipIndex(k), no object, reversible); 0, 16 and -1 load disabled in place")
        t.check(CompiledMenu.maxClips == ClipPolicy().maxItems, "k's top (15) is ClipCore's own history cap")
        t.check(SlotMap.slot(sector: 1, level: Level(path: [0]), menu: m).id == .clip(1),
                "a clipboard node is named .clip(k) to the HUD and the log, as the built-in ring's slot for item k")
        t.check(validated(rootRing)?.compiled.disabledCount == 0, "reversible: clipboard leaves may sit on the root ring")
    }

    // MARK: The shorthand

    static func expansion(_ t: Checker) {
        t.section("D2: the shorthand over clipboard expands to copyClip leaves k = start...start+count-1, equal to the hand-written form")
        let dynamic = DynamicTests.set(["default": MenuRing([DynamicTests.dyn("b", DynamicTests.src("clipboard")), .empty("e")])])
        let hand = DynamicTests.set(["default": MenuRing([.branch("b", (1...8).map { .leaf("b-\($0)", .copyClip(index: $0)) }), .empty("e")])])
        t.check(dynamic != nil && dynamic == hand && dynamic?.default.disabledCount == 0,
                "clipboard, count 8 from 1: the compiled menu equals eight hand-written leaves b-1 ... b-8, none disabled")
        let from10 = DynamicTests.set(["default": MenuRing([DynamicTests.dyn("b", DynamicTests.src("clipboard", 8, start: 10)), .empty("e")])])?.default.ring([0])
        t.check(from10?.map(\.id) == (10...17).map { "b-\($0)" } && from10?.map { $0.disabled == nil } == [true, true, true, true, true, true, false, false],
                "clipboard from 10: 10-15 load, 16 and 17 disabled in place (positions kept)")
        let json = DynamicTests.file(#"{"source":"clipboard","count":8,"start":1}"#)
        let loaded = try? DynamicTests.load(json).get()
        let fromStruct = DynamicTests.set(["default": MenuRing([DynamicTests.dyn("run", DynamicTests.src("clipboard")), .empty("e")])])
        let coded = loaded.flatMap { try? JSONEncoder().encode($0) }
        let back = coded.flatMap { try? JSONDecoder().decode(ValidatedMenu.self, from: $0) }
        t.check(loaded?.set == fromStruct && back?.set == loaded?.set && loaded?.compiled.ring([0]).map(\.action) == (1...8).map { .copyClip(index: $0) },
                "the JSON shorthand loads to the same set as the struct form; a recorded menuChanged decodes to it again")
        let report = loaded.map { MenuStore.report($0, bytes: json.utf8.count) } ?? []
        t.check(report.contains { $0.hasPrefix("menu default:") && $0.hasSuffix(", 0 disabled") } && !report.contains { $0.contains("disabled in place") },
                "check menu's report: the clipboard ring loads with no node disabled", report.joined(separator: " | "))
    }

    // MARK: Liveness

    static func liveness(_ t: Checker) {
        t.section("D2: .clipIndex(k) is live when item k can show; the count is 0 while off or unreported and at most 7 (the built-in page)")
        func live(_ k: Int, _ n: Int) -> Liveness { SlotMap.liveness(.clipIndex(k), pins: .unreadable, resolution: .resolving, clips: n) }
        t.check([1, 2, 3].allSatisfy { live($0, 3) == .live } && [0, 4, 15, -1, Int.max, Int.min].allSatisfy { live($0, 3) == .dimmed }
                && (1...15).allSatisfy { live($0, 0) == .dimmed }
                && SlotMap.liveness(.clipIndex(1), pins: .unreadable, resolution: .resolving) == .dimmed,
                "3 items: 1-3 live, the rest dimmed, never resolving; none: all dimmed; a caller that passes no count sees dimmed")
        var s = ShellState()
        var counts: [Int] = []
        for c in [nil, ClipList(on: true), list(3), list(15), ClipList(on: false, rows: list(3).rows)] {
            s.clips = c
            counts.append(s.clipCount)
        }
        t.check(counts == [0, 0, 3, ClipList.shown, 0], "clipCount: unreported 0, empty 0, 3 items 3, 15 items 7, off with rows 0", "\(counts)")
        s.clips = list(15)
        t.check(s.clipItem(1)?.id == 1 && s.clipItem(7)?.id == 7 && s.clipItem(8) == nil && s.clipItem(15) == nil
                && s.clipItem(0) == nil && s.clipItem(Int.max) == nil && s.clipItem(Int.min) == nil
                && s.clipRow(0)?.id == 1 && s.clipRow(Int.max) == nil && s.clipRow(-1) == nil,
                "item k of 15: 1-7 as the built-in ring's slots 0-6; 8-15 empty in v1 (SPEC NOTE); out of range nil, no trap")

        guard let m = DynamicTests.set(["default": MenuRing([DynamicTests.dyn("clips", DynamicTests.src("clipboard")),
                                                            DynamicTests.dyn("older", DynamicTests.src("clipboard", 8, start: 8))])])?.default else {
            t.check(false, "the gate fixture compiles")
            return
        }
        let gate = m.ring([])[0], older = m.ring([])[1]
        t.check(CompiledMenu.liveness(gate, pins: .unreadable, resolution: .resolving, clips: 0) == .dimmed
                && CompiledMenu.liveness(gate, pins: .unreadable, resolution: .resolving, clips: 1) == .live && gate.compareScope == .none
                && CompiledMenu.liveness(older, pins: .unreadable, resolution: .resolving, clips: ClipList.shown) == .dimmed,
                "the branch over clipboard 1-8: dimmed with no item, live with one; over 8-15: dimmed in v1 (SPEC NOTE)")
    }

    // MARK: The acceptance: equal to the built-in ring, slot for slot

    static func sameAsBuiltIn(_ t: Checker) {
        t.section("D2 acceptance: a ring of copyClip 1-8 equals the built-in clipboard ring slot for slot, on the same items")
        guard let m = validated(rootRing) else { t.check(false, "the root fixture compiles"); return }
        for (name, c) in cases() {
            let mine = opened(m, c), theirs = builtIn(m, c)
            let a = model(mine), b = model(theirs)
            t.check(mine.hud?.level == .one && theirs.hud?.level == .clipboard && a != nil && a?.slots == b?.slots
                    && a?.litSector == nil && mine.s.slotLiveness == theirs.s.slotLiveness && mine.s.slotLiveness.count == 8,
                    "\(name): the eight slot views (slot, title, liveness, lit, pin, running) and the liveness are the built-in's",
                    "\(a?.slots.map { "\($0.slot)/\($0.title)/\($0.liveness)" } ?? []) vs \(b?.slots.map { "\($0.slot)/\($0.title)/\($0.liveness)" } ?? [])")
            t.check((0..<8).allSatisfy { samePick(mine, theirs, sector: $0, at: 10.7) } && fires(mine, at: 10.7) == expected(c),
                    "\(name): a click on each slot fires the same (copyClip with the item's id, or nothing), closes and picks the same",
                    "\(fires(mine, at: 10.7))")
        }

        let c = list(3, from: 101)
        var mine = opened(m, c), theirs = builtIn(m, c)
        mine.send(.pad(F.one(F.axis(2), id: 4, downAt: 10.8)), at: 10.84)
        theirs.send(.pad(F.one(F.axis(2), id: 4, downAt: 10.8)), at: 10.84)
        t.check(model(mine)?.litSector == 2 && model(mine)?.slots == model(theirs)?.slots && model(mine)?.caption == model(theirs)?.caption
                && model(mine)?.caption == "txt-item-103", "a finger on item 3: the same lit slot, and the hub reads the same label", model(mine)?.caption ?? "")
        var tapA = opened(m, c), tapB = builtIn(m, c)
        let lifted = LiftedContact(id: 2, xMM: F.pos(F.axis(1), 20).0, yMM: F.pos(F.axis(1), 20).1, downAt: 10.7, liftedAt: 10.78)
        let ta = tapA.send(.leftMouseDown(PadSnapshot(touching: 0, active: [], lifted: lifted)), at: 10.8)
        let tb = tapB.send(.leftMouseDown(PadSnapshot(touching: 0, active: [], lifted: lifted)), at: 10.8)
        t.check(fired(ta) == .copyClip(id: 102) && fired(ta) == fired(tb) && hidden(ta) == hidden(tb),
                "a tap-click on slot 1 fires copyClip(102) on both", "\(String(describing: fired(ta)))")
        var heldA = opened(m, c), heldB = builtIn(m, c)
        let ha = HoldReleaseTests.holdRelease(&heldA, F.axis(0), id: 3, downAt: 10.7, liftAt: 11.1)
        let hb = HoldReleaseTests.holdRelease(&heldB, F.axis(0), id: 3, downAt: 10.7, liftAt: 11.1)
        t.check(fired(ha) == .copyClip(id: 101) && fired(ha) == fired(hb) && heldA.hud == nil && heldB.hud == nil,
                "a held lift on slot 0 fires copyClip(101) on both (hold and release)", "\(String(describing: fired(ha)))")
        var heldEmpty = opened(m, c)
        let he = HoldReleaseTests.holdRelease(&heldEmpty, F.axis(5), id: 3, downAt: 10.7, liftAt: 11.1)
        t.check(fired(he) == nil && heldEmpty.hud?.level == .one, "a held lift on an empty slot fires nothing; the ring stays")
    }

    // MARK: The shorthand under a branch, entered by a click

    static func branch(_ t: Checker) {
        t.section("D2: the shorthand under a branch: entered when an item shows, then equal to the built-in ring; dimmed and inert when none can")
        guard let m = validated(branchRing) else { t.check(false, "the branch fixture compiles"); return }
        for (name, c) in cases() {
            var mine = opened(m, c)
            let theirs = builtIn(m, c)
            let shows = (c?.on == true) && c?.rows.isEmpty == false
            let enter = mine.click(sector: 0, at: 10.2)
            if shows {
                let a = model(mine), b = model(theirs)
                t.check(mine.hud?.level == Level(path: [0]) && a?.slots == b?.slots && mine.s.slotLiveness == theirs.s.slotLiveness
                        && a?.caption == "Clipboard" && a?.caption == b?.caption,
                        "\(name): the branch opens; its ring's slot views, liveness and caption are the built-in's (count 8: slot 7 empty too)",
                        "\(a?.slots.map(\.title) ?? []) vs \(b?.slots.map(\.title) ?? [])")
                t.check((0..<8).allSatisfy { samePick(mine, theirs, sector: $0, at: 10.7) } && fires(mine, at: 10.7) == expected(c),
                        "\(name): a click on each slot fires, closes and picks the same as on the built-in ring", "\(fires(mine, at: 10.7))")
                var held = opened(m, c)
                let root = model(held)?.slots[0]
                HoldReleaseTests.holdRelease(&held, F.axis(0), id: 3, downAt: 10.2, liftAt: 10.6)
                t.check(opened(m, c).s.slotLiveness[0] == .live && root?.liveness == .live && root?.title == "Clipboard ▸"
                        && held.hud?.level == Level(path: [0]),
                        "\(name): the branch shows live (\"Clipboard ▸\"), and a held lift on it opens its ring too")
            } else {
                t.check(opened(m, c).s.slotLiveness[0] == .dimmed && fired(enter) == nil && enter.contains(.pulseHub) && mine.hud?.level == .one,
                        "\(name): the branch is dimmed and inert (the §4 gate: no item can show); the ring stays")
            }
        }
    }

    // MARK: Frozen at open

    static func frozenAtOpen(_ t: Checker) {
        t.section("D2: a menu ring's list is frozen at open: a change while open waits for the close; what fires is what was shown")
        guard let m = validated(branchRing) else { t.check(false, "the frozen fixture compiles"); return }
        let a = list(2, from: 41), b = list(3, from: 10)
        var x = opened(m, a)
        x.send(.clipsChanged(b), at: 10.1)
        x.click(sector: 0, at: 10.2)
        let titles = model(x)?.slots.map(\.title) ?? []
        t.check(x.hud?.level == Level(path: [0]) && titles.prefix(3) == ["txt-item-41", "txt-item-42", ""] && x.s.pendingClips == b,
                "a list that arrives while open: the ring shows the one the HUD opened with", "\(titles)")
        x.send(.clipsChanged(ClipList(on: false)), at: 10.3)
        t.check(model(x)?.slots.map(\.title) == titles && x.s.slotLiveness.prefix(2) == [.live, .live],
                "history switched off while open: the ring does not move (applied at the close)")
        let fx = x.click(sector: 1, at: 10.5, id: 2)
        t.check(fired(fx) == .copyClip(id: 42) && x.hud == nil && x.s.clips == ClipList(on: false) && x.s.pendingClips == nil,
                "a pick copies item 2 of the frozen list by its id; the close then applies the newest list", "\(String(describing: fired(fx)))")
        x.send(.threeFingerTap(F.ctx(2)), at: 11)
        t.check(x.s.slotLiveness[0] == .dimmed && fired(x.click(sector: 0, at: 11.2)) == nil,
                "the next open: history off, so the branch is dimmed and inert")
    }

    // MARK: Privacy

    static func privacy(_ t: Checker) {
        t.section("D2: an item's label shows only as the built-in ring shows it; never in a pick, an effect, a record or the node's label")
        let root = MenuRing([clip(1, label: "txt-node-one"), clip(2, label: "txt-node-two")] + (3...8).map { clip($0) })
        guard let m = validated(root) else { t.check(false, "the privacy fixture compiles"); return }
        var x = opened(m, ClipList(on: true, rows: [ClipRingTests.row(7, "txt-secret-label-one")]))
        let v = model(x)
        t.check(v?.slots[0].title == "txt-secret-label-one" && v?.slots[0].slot == .clip(1) && v?.slots[1].title == "" && v?.slots[1].slot == .empty
                && v?.slots[1].liveness == .dimmed,
                "item 1's slot reads the item's label, not the node's; with no item 2 the labelled node is an empty, untitled, dimmed slot")
        let before = x.s
        let fx = x.click(sector: 0, at: 10.7, id: 2)
        let pick = Pick.from(before: before, effects: fx, eventTime: 10.7)
        let fields = pick.map { $0.fields.values.map { "\($0)" } } ?? ["?"]
        let records = x.records.map { ClipRingTests.json($0) }
        t.check(fired(fx) == .copyClip(id: 7) && pick?.slot == .clip(1) && verb(pick) == "copyClip"
                && !fields.contains { $0.contains("secret") } && !ClipRingTests.json(fx).contains("secret") && !"\(fx)".contains("secret")
                && !records.contains { $0.contains("secret") } && !"\(x.s)".contains("secret"),
                "the fire carries the id only; the pick, the effects, the replay records and the state print no label",
                ClipRingTests.json(fx))
    }
}

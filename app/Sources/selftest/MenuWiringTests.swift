// Slice M3 of docs/18: the reducer reads every ring from `ShellState.menu`, a level is a path, depth is N (owner ruling
// O1). These prove the built-in menu behaves exactly as before, step for step, and that a deeper menu opens, steps
// back, fires at depth 3 and never lets Quit fire from the root ring.
import Foundation
import InputCore
@_spi(Testing) import ShellCore

enum MenuWiringTests {
    static func run(_ t: Checker) {
        oracle(t)  // first: the trace holds exactly the groups that ran before this one
        golden(t)
        threeDeep(t)
        quitAtRoot(t)
        total(t)
    }

    /// Taken from the pre-M3 reducer (2026-11-14, debug and release alike): every `Session.send` of the groups before
    /// this one, folded by `Trace`.
    static let goldenSteps = 1846
    static let goldenHash: UInt64 = 0xf86556e412069a3a

    static func oracle(_ t: Checker) {
        t.section("M3: the built-in menu, step for step as before the menu was wired (docs/18 §5)")
        t.check(Trace.steps == goldenSteps && Trace.hash == goldenHash,
                "all \(goldenSteps) scripted steps of the suite give the pre-M3 reducer's states, effects, ring models and picks",
                "\(Trace.steps) steps, hash \(String(Trace.hash, radix: 16))")
        // Not in the trace (its type changed): the HUD's ring level, the shim InkRing's caption prefix reads.
        var x = Session.open()
        let shown = [Level.one, .two(.windows), .two(.apps), .two(.more)].map { l -> RingLevel? in
            x.s.hud?.level = l
            return RingModel.make(x.s, pinNames: [])?.level
        }
        t.check(shown == [.one, .two(.windows), .two(.apps), .two(.more)],
                "the HUD still reads the built-in rings as .one and .two(.windows / .apps / .more)")
    }

    /// docs/18 M3 acceptance: the replay fixture on the menu decoded from the golden JSON equals the run on builtin.
    static func golden(_ t: Checker) {
        let tree = try? JSONDecoder().decode(MenuTree.self, from: Data(MenuTests.golden.utf8))
        guard let tree, case .success(let m) = CompiledMenu.compile(tree) else {
            t.check(false, "the golden JSON compiles")
            return
        }
        t.check(m == CompiledMenu.builtin && ShellState().menu == .builtin && !CompiledMenu.builtin.rings.isEmpty,
                "the golden-JSON menu equals the compiled built-in one, and a new state starts on it")
        var fromFile = ShellState()
        fromFile.menu = m
        let records = ReplayTests.session().records
        let a = ShellReducer.run(ShellState(), records), b = ShellReducer.run(fromFile, records)
        t.check(a.count == b.count && zip(a, b).allSatisfy { $0.state == $1.state && $0.effects == $1.effects },
                "the replay fixture on the golden-JSON menu gives the same states and effects as on builtin (\(records.count) events)")
        var coded = ShellState()
        coded.menu = (try? CompiledMenu.compile(deepTree).get()) ?? .builtin
        let back = (try? JSONEncoder().encode(coded)).flatMap { try? JSONDecoder().decode(ShellState.self, from: $0) }
        t.check(coded.menu != .builtin && back?.menu == .builtin,
                "a decoded state never carries a menu (menus enter only through compile): it has the built-in one")
    }

    // MARK: 3 deep

    /// Root: N ▸ Tools, NE dock 1, S Hide, the rest empty. Tools: E ▸ Deep, the rest empty. Deep: N Hide, S dock 3,
    /// W Quit (two sectors clear of its opener at E, docs/18 §2 rule 2), the rest empty.
    static let deepTree = MenuTree(menu: MenuRing([
        .branch("tools", label: "Tools", [
            .empty("t0"), .empty("t1"),
            .branch("deep", label: "Deep", [
                .leaf("d-hide", .hide), .empty("d1"), .empty("d2"), .empty("d3"),
                .leaf("d-dock-3", .openApp(dock: 3)), .empty("d5"), .leaf("d-quit", .quit, label: "Quit"), .empty("d7"),
            ]),
            .empty("t3"), .empty("t4"), .empty("t5"), .empty("t6"), .empty("t7"),
        ]),
        .leaf("dock-1", .openApp(dock: 1)), .empty("r2"), .empty("r3"), .leaf("hide", .hide, label: "Hide"),
        .empty("r5"), .empty("r6"), .empty("r7"),
    ]))

    /// Granted, 12 pins, `menu` set before the open, opened at 10 and resolved to TextEdit.
    static func opened(_ menu: CompiledMenu) -> Session {
        var x = Session(ShellState())
        x.s.menu = menu
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        return x
    }

    /// Opened, then N ▸ Tools and E ▸ Deep, each re-resolved (both gates need an object).
    static func atDepth3(_ menu: CompiledMenu) -> Session {
        var x = opened(menu)
        x.click(sector: 0, at: 10.3)
        x.answer(F.object(), at: 10.31)
        x.click(sector: 2, at: 10.6)
        x.answer(F.object(), at: 10.61)
        return x
    }

    static func threeDeep(_ t: Checker) {
        t.section("M3: a menu 3 rings deep (docs/18 O1): open, open below, step back twice, close; fire at depth 3")
        guard case .success(let m) = CompiledMenu.compile(deepTree) else {
            t.check(false, "the 3-deep menu compiles")
            return
        }
        t.check(m.rings.keys.sorted { $0.lexicographicallyPrecedes($1) } == [[], [0], [0, 2]]
                && m.rings.values.joined().allSatisfy { $0.disabled == nil },
                "the 3-deep menu compiles: rings at [], [0], [0, 2]; nothing disabled")

        var x = opened(m)
        let tools = x.click(sector: 0, at: 10.3)
        let pendingTools = x.hud?.pending != nil && tools.contains(.reResolve(generation: 1, commit: x.pendingID ?? -1))
        x.answer(F.object(), at: 10.31)
        let r1 = RingModel.make(x.s, pinNames: Trace.names)
        t.check(pendingTools && x.hud?.level == Level(path: [0]) && x.phase == .l2Ring(Branch(0)) && x.hud?.dwellDeadline == nil
                && r1?.caption == "Tools" && r1?.slots.map(\.title) == ["", "", "Deep ▸", "", "", "", "", ""]
                && r1?.slots[2].liveness == .live && r1?.level == .one,
                "N ▸ Tools re-resolves, then opens ring [0]: caption Tools, E reads Deep ▸ and is live, dwell stopped")

        x.click(sector: 2, at: 10.6)
        x.answer(F.object(), at: 10.61)
        let r2 = RingModel.make(x.s, pinNames: Trace.names)
        t.check(x.hud?.level == Level(path: [0, 2]) && x.hud?.level.number == 3 && x.phase == .l2Ring(Branch(0))
                && r2?.caption == "Deep" && r2?.slots.map(\.title) == ["Hide", "", "", "", "App3", "", "Quit", ""]
                && r2?.slots.map(\.liveness) == [.live, .dimmed, .dimmed, .dimmed, .live, .dimmed, .live, .dimmed],
                "E ▸ Deep opens ring [0, 2] (level 3): Hide, dock 3 and Quit live, the empty nodes dimmed")

        let back1 = x.send(.threeFingerTap(F.ctx(9)), at: 11.0)
        t.check(x.hud?.level == Level(path: [0]) && started(back1, .dwell) == nil && x.hud?.dwellDeadline == nil
                && back1.contains(.render) && hidden(back1) == nil,
                "a three-finger tap at level 3 steps back one level, to [0]; no bloom timer below the root")
        let back2 = x.send(.threeFingerTap(F.ctx(9)), at: 11.2)
        t.check(x.hud?.level == .one && x.phase == .l1Compass && near(started(back2, .dwell), 11.2 + F.config.timing.dwell)
                && near(x.hud?.dwellDeadline, 11.2 + F.config.timing.dwell),
                "a second tap steps back to the root: L1 COMPASS, dwell restarts")
        let shut = x.send(.threeFingerTap(F.ctx(9)), at: 11.4)
        t.check(hidden(shut) == .threeFingerTap && x.phase == .closed && shut.contains(.closeGate) && shut.contains(.releasePointer),
                "a third tap, at the root, closes the HUD")

        var y = atDepth3(m)
        let dock = y.click(sector: 4, at: 11.0)
        t.check(fired(dock) == .openPin(bundleID: F.bundleIDs[2]) && afterimage(dock) == 4 && y.phase == .closed
                && index(dock, { $0 == .closeGate }) < index(dock, { if case .fire = $0 { return true } else { return false } }),
                "at depth 3, S (dock 3) fires openPin for pin 3 at once (no object needed), after the gate closes")

        var z = atDepth3(m)
        z.click(sector: 6, at: 11.0)
        let before = z.s
        let quit = z.answer(F.object(), at: 11.01)
        let pick = Pick.from(before: before, effects: quit, eventTime: 11.01)
        t.check(fired(quit) == .quit(F.app().identity) && afterimage(quit) == 6 && z.phase == .closed
                && pick?.level.number == 3 && pick?.fields["level"] as? Int == 3 && pick?.slot == .quit,
                "at depth 3, W (Quit) re-resolves and fires quit for the app under the cursor; the pick logs level 3")
        var f = atDepth3(m)
        f.click(sector: 6, at: 11.0)
        let finder = f.answer(F.finderObject, at: 11.01)
        t.check(fired(finder) == nil && finder.contains(.pulseHub) && f.hud?.level == Level(path: [0, 2]),
                "at depth 3, Quit on a re-resolve that finds another app is inert; the ring stays")
    }

    // MARK: Quit never from the root

    static func quitAtRoot(_ t: Checker) {
        t.section("M3: Quit never fires from the root ring (11 §4.2, docs/18 O1): validator, then the reducer itself")
        let tree = MenuTree(menu: MenuRing([.leaf("quit", .quit, label: "Quit"), .leaf("hide", .hide)]
                                           + (2..<8).map { MenuNode.empty("e\($0)") }))
        guard case .success(let m) = CompiledMenu.compile(tree) else {
            t.check(false, "a root Quit loads (disabled in place)")
            return
        }
        let node = m.ring([])[0]
        var x = opened(m)
        let fx = x.click(sector: 0, at: 10.3)
        t.check(node.disabled != nil && node.action == nil && node.live == [.never]
                && fired(fx) == nil && fx.contains(.pulseHub) && x.pendingID == nil && x.phase == .l1Compass,
                "the validator disables a Quit on the root ring; clicking it is inert")

        // A menu `compile` can never make: the built-in W ▸ S Quit node placed at the root's S, in Hide's place.
        let quitNode = CompiledMenu.builtin.ring([6])[4]
        let forged = CompiledMenu.builtin.placing(quitNode, at: [], sector: 4)
        let slot = SlotMap.slot(sector: 4, level: .one, menu: forged)
        var y = opened(forged)
        let click = y.click(sector: 4, at: 10.3)
        let sent = click.contains(.reResolve(generation: 1, commit: y.pendingID ?? -1))
        let answer = y.answer(F.object(), at: 10.31)
        t.check(slot.action == .quit && slot.reversibility == .irreversible
                && SlotMap.liveness(slot, pins: F.pins(), resolution: .resolved(F.object())) == .live
                && sent && fired(answer) == nil && answer.contains(.pulseHub) && y.phase == .l1Compass,
                "a live, enabled Quit forced onto the root ring is still inert: the reducer refuses it at the root")
    }

    // MARK: Totality

    static func total(_ t: Checker) {
        t.section("M3: ring and slot lookups are total; a level is a path")
        let odd = [SlotMap.slot(sector: 8, level: .one), SlotMap.slot(sector: -1, level: .two(.apps)),
                   SlotMap.slot(sector: 0, level: Level(path: [5, 5]))]
        t.check(odd.allSatisfy { $0.kind == .empty && $0.liveWhen == .never && $0.action == nil }
                && SlotMap.ring(Level(path: [1])).isEmpty && SlotMap.ring(Level(path: [0, 0])).isEmpty,
                "a sector off the ring, a path the menu does not have, or a leaf's index as a path: an empty, never-live slot")
        t.check(Level.one.number == 1 && Level.one.isRoot && Level.two(.apps) == Level(path: [2]) && Level.two(.more).number == 2
                && Level.two(.windows).branch == .windows && Level(path: [0, 2]).branch == .windows && Level.one.branch == nil,
                "Level: the root is [], .two(b) is [b's root sector], number is depth + 1")
    }
}

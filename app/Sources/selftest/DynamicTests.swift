// docs/19 §5 row D1: dynamic targets and the ring shorthand; the `running` source. The leaf form `openApp {"running": k}`,
// the `{"source", "count", "start"}` shorthand (its expansion equals the hand-written form, for dock, windows and
// running), the §4 static checks and their grades, `.runningIndex(k)`, the launch order, a short source giving empty
// inert slots that never close up, the snapshot held while the ring is open (by click and by held release), and the
// open step timed with every source full.
// Registered after every other group: its `Session.send` steps are not in the M3 trace.
// SAFETY: pure values and the reducer only. NSWorkspace is never asked (RunningApps.read is not called); no file is read
// or written; no bundle id below is a real app's.
import Foundation
import Platform
import ShellCore

enum DynamicTests {
    static func run(_ t: Checker) {
        leafForm(t)
        shorthandDecode(t)
        expansion(t)
        grades(t)
        loader(t)
        liveness(t)
        order(t)
        snapshot(t)
        shortSource(t)
        openTiming(t)
    }

    // MARK: Fixtures

    static let home = "/Users/someone"
    static let a = "com.example.alpha", b = "com.example.beta", c = "com.example.gamma", n = "com.example.newer"

    static func src(_ name: String, _ count: Int = 8, start: Int = 1) -> MenuRing {
        MenuRing(source: MenuSource(name, count: count, start: start))
    }
    static func dyn(_ id: String, _ ring: MenuRing) -> MenuNode { MenuNode(id: id, kind: .branch, ring: ring) }
    static func compile(_ menus: [String: MenuRing], rings: [String: MenuRing] = [:]) -> Result<MenuSet, CompiledMenu.Rejected> {
        MenuSet.compile(MenuFile(menus: menus, rings: rings), home: home)
    }
    static func set(_ menus: [String: MenuRing], rings: [String: MenuRing] = [:]) -> MenuSet? { try? compile(menus, rings: rings).get() }
    static func reasons(_ menus: [String: MenuRing]) -> [String] {
        if case .failure(let r) = compile(menus) { return r.reasons }
        return []
    }
    static func action(_ json: String) -> MenuAction? { try? JSONDecoder().decode(MenuAction.self, from: Data(json.utf8)) }
    static func load(_ s: String) -> Result<ValidatedMenu, MenuProblem> { MenuStore.decode(Data(s.utf8), home: home) }
    static func code(_ r: Result<ValidatedMenu, MenuProblem>) -> String {
        if case .failure(let p) = r { return p.code }
        return "accepted"
    }
    static let ring2 = #"{"nodes":[{"id":"a","kind":"empty"},{"id":"b","kind":"empty"}]}"#
    /// A schema 2 file whose default root is a branch over `ring` (raw JSON) and an empty node.
    static func file(_ ring: String) -> String {
        #"{"schema":2,"menus":{"default":{"nodes":[{"id":"run","kind":"branch","ring":"# + ring + #"},{"id":"e","kind":"empty"}]}}}"#
    }

    // MARK: The leaf form

    static func leafForm(_ t: Checker) {
        t.section("D1: openApp {\"running\": k} (docs/19 §4): exactly one app key; k 1...16 or disabled in place; scope none")
        t.check(action(#"{"type":"openApp","app":{"running":3}}"#) == .openRunning(3), "{\"running\": 3} decodes as the 3rd running app")
        let odd: [(String, String)] = [
            ("dock and running", #"{"type":"openApp","app":{"dock":1,"running":2}}"#),
            ("bundleID and running", #"{"type":"openApp","app":{"bundleID":"com.example.a","running":2}}"#),
            ("running as a string", #"{"type":"openApp","app":{"running":"3"}}"#),
            ("running as a fraction", #"{"type":"openApp","app":{"running":3.5}}"#),
        ]
        for (name, json) in odd {
            t.check(action(json) == .unsupported(type: "openApp"), "\(name): unsupported (disabled in place)", "\(String(describing: action(json)))")
        }
        let coded = (try? JSONEncoder().encode(MenuAction.openRunning(7))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(coded.contains(#""running":7"#) && action(coded) == .openRunning(7), "openRunning encodes as openApp {\"running\": 7} and back", coded)

        guard let m = set(["default": MenuRing([.branch("b", [0, 1, 16, 17, -1].map { .leaf("r\($0 < 0 ? "m" : "")\(abs($0))", .openRunning($0)) }),
                                                .empty("e")])])?.default else {
            t.check(false, "the k fixture compiles")
            return
        }
        let r = m.ring([0])
        t.check(r.map { $0.disabled == nil } == [false, true, true, false, false]
                && r[0].disabled == "running 0 outside 1...16" && r[3].disabled == "running 17 outside 1...16"
                && r[1].live == [.runningIndex(1)] && r[2].live == [.runningIndex(16)]
                && r[1].compareScope == .none && r[1].reversibility == .reversible && r[1].action == .openRunning(1),
                "k 1 and 16 load (live rule runningIndex(k), no object needed); 0, 17 and -1 load disabled in place")
        t.check(SlotMap.slot(sector: 1, level: Level(path: [0]), menu: m).id == .app,
                "a running slot is named .app to the HUD and the log (the fixed-app symbol; no bundle id in the log)")
    }

    // MARK: The shorthand, decoded

    static func shorthandDecode(_ t: Checker) {
        t.section("D1: the ring shorthand {\"source\",\"count\",\"start\"} decodes; nodes or source, never both; plain rings as before")
        let ring = try? JSONDecoder().decode(MenuRing.self, from: Data(#"{"source":"running","count":8,"start":1}"#.utf8))
        t.check(ring == src("running") && ring?.nodes.isEmpty == true, "{\"source\":\"running\",\"count\":8,\"start\":1} decodes as a source ring")
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let dynJSON = (try? enc.encode(src("running", 4, start: 3))).map { String(decoding: $0, as: UTF8.self) }
        let plainJSON = (try? enc.encode(MenuRing([.empty("a"), .empty("b")]))).map { String(decoding: $0, as: UTF8.self) }
        t.check(dynJSON == #"{"count":4,"source":"running","start":3}"#
                && plainJSON == #"{"nodes":[{"id":"a","kind":"empty"},{"id":"b","kind":"empty"}]}"#,
                "a source ring encodes without nodes; a plain ring encodes exactly as before D1", "\(dynJSON ?? "-") \(plainJSON ?? "-")")

        let bad: [(String, String)] = [
            ("nodes beside source", #"{"nodes":[{"id":"x","kind":"empty"},{"id":"y","kind":"empty"}],"source":"running","count":2,"start":1}"#),
            ("source without start", #"{"source":"running","count":8}"#),
            ("source without count", #"{"source":"running","start":1}"#),
            ("source as a number", #"{"source":5,"count":8,"start":1}"#),
            ("count as a string", #"{"source":"running","count":"8","start":1}"#),
            ("start as null", #"{"source":"running","count":8,"start":null}"#),
        ]
        for (name, json) in bad { t.check(code(load(file(json))) == "not_json", "\(name): the decode fails, so the file", code(load(file(json)))) }
        t.check(code(load(file(ring2))) == "accepted", "control: the same file with a plain ring loads")
    }

    // MARK: Expansion equals the hand-written form

    static func expansion(_ t: Checker) {
        t.section("D1: a source ring expands at compile to count leaves, k = start...start+count-1, ids <branch id>-<k>, equal to the hand-written form")
        let sources: [(String, (Int) -> MenuAction)] = [("dock", { .openApp(dock: $0) }), ("windows", { .raiseWindow(index: $0) }),
                                                        ("running", { .openRunning($0) })]
        for (name, act) in sources {
            let dynamic = set(["default": MenuRing([dyn("b", src(name)), .empty("e")])])
            let hand = set(["default": MenuRing([.branch("b", (1...8).map { .leaf("b-\($0)", act($0)) }), .empty("e")])])
            t.check(dynamic != nil && dynamic == hand && dynamic?.default.ring([0]).count == 8 && dynamic?.default.disabledCount == 0,
                    "\(name), count 8 from 1: the compiled menu equals eight hand-written leaves b-1 ... b-8")
        }
        let dock5 = set(["default": MenuRing([dyn("apps", src("dock", 8, start: 5)), .empty("e")])])
        let dock5Hand = set(["default": MenuRing([.branch("apps", (5...12).map { .leaf("apps-\($0)", .openApp(dock: $0)) }), .empty("e")])])
        t.check(dock5 != nil && dock5 == dock5Hand && dock5?.default.disabledCount == 0, "dock, count 8 from 5: apps-5 ... apps-12, as hand-written")

        let used = set(["default": MenuRing([MenuNode(id: "x", kind: .branch, use: "r"), .empty("e")])], rings: ["r": src("running", 4)])
        let usedHand = set(["default": MenuRing([.branch("x", (1...4).map { .leaf("x-\($0)", .openRunning($0)) }), .empty("e")])])
        t.check(used != nil && used == usedHand, "a shared source ring placed by \"use\" is named by the using branch: x-1 ... x-4")

        let mixed = set(["default": MenuRing([dyn("run", src("running", 3)), .leaf("r9", .openRunning(9)), .leaf("dock-2", .openApp(dock: 2))])])
        t.check(mixed?.default.ring([]).map(\.disabled) == [nil, nil, nil] && mixed?.default.ring([0]).map(\.id) == ["run-1", "run-2", "run-3"],
                "hand-written rings mix fixed and dynamic leaves freely")

        let json = file(#"{"source":"running","count":6,"start":2}"#)
        let fromJSON = try? load(json).get()
        let fromStruct = set(["default": MenuRing([dyn("run", src("running", 6, start: 2)), .empty("e")])])
        t.check(fromJSON?.set == fromStruct && fromJSON?.compiled.ring([0]).map(\.id) == (2...7).map { "run-\($0)" },
                "the JSON shorthand loads to the same set as the struct form (run-2 ... run-7)")
    }

    // MARK: Grades (§4 static checks)

    static func grades(_ t: Checker) {
        t.section("D1: §4 static checks: source of the five, count 2-8, k in range (else disabled in place), ids unique, maxNodes after expansion")
        let k15 = set(["default": MenuRing([dyn("b", src("running", 4, start: 15)), .empty("e")])])?.default.ring([0])
        t.check(k15?.map(\.id) == ["b-15", "b-16", "b-17", "b-18"] && k15?.map { $0.disabled == nil } == [true, true, false, false]
                && k15?[2].disabled == "running 17 outside 1...16", "running from 15: 15 and 16 load, 17 and 18 disabled in place (positions kept)")
        let d11 = set(["default": MenuRing([dyn("b", src("dock", 3, start: 11)), .empty("e")])])?.default.ring([0])
        t.check(d11?.map { $0.disabled == nil } == [true, true, false], "dock from 11: 11 and 12 load, 13 is disabled in place")
        let w0 = set(["default": MenuRing([dyn("b", src("windows", 2, start: 0)), .empty("e")])])?.default.ring([0])
        t.check(w0?.map(\.id) == ["b-0", "b-1"] && w0?.map { $0.disabled == nil } == [false, true], "windows from 0: window 0 disabled, window 1 loads")
        for start in [Int.max, Int.max - 3, Int.min, -3] {
            let r = set(["default": MenuRing([dyn("b", src("running", start == -3 ? 2 : 8, start: start)), .empty("e")])])?.default.ring([0])
            t.check(r != nil && r?.allSatisfy { $0.disabled != nil } == true && Set(r?.map(\.id) ?? []).count == r?.count,
                    "start \(start): no trap; every leaf loads disabled in place, ids distinct")
        }
        for count in [0, -1, 1, 9, 1_000_000_000, Int.max, Int.min] {
            let why = reasons(["default": MenuRing([dyn("b", src("running", count)), .empty("e")])])
            let other = set(["default": MenuRing([.empty("a"), .empty("b")]), "x": MenuRing([dyn("b", src("running", count)), .empty("e")])])
            t.check(why.contains { $0.contains("source ring count \(count), not 2 to 8") } && other?.dropped["x"] != nil && other?.menus["x"] == nil,
                    "count \(count): the default menu's rejects the file; another menu is dropped (menu grade); nothing allocated", "\(why)")
        }
        for name in ["Running", "files", ""] {
            let why = reasons(["default": MenuRing([dyn("b", src(name)), .empty("e")])])
            let other = set(["default": MenuRing([.empty("a"), .empty("b")]), "x": MenuRing([dyn("b", src(name)), .empty("e")])])
            t.check(why.contains { $0.contains("is not one of dock, windows, running, recent, clipboard") } && other?.dropped["x"] != nil,
                    "source \"\(name)\": not one of the five: the default's rejects the file, another menu is dropped", "\(why)")
        }
        let root = reasons(["default": src("running")])
        let rootOther = set(["default": MenuRing([.empty("a"), .empty("b")]), "x": src("running")])
        t.check(root.contains { $0.contains("root ring is a source ring") } && rootOther?.dropped["x"] != nil,
                "a menu's root ring as a source ring (no branch id): the default's rejects the file, another menu is dropped", "\(root)")
        for name in ["recent"] {   // D2 built `clipboard` (MenuClipTests)
            let r = set(["default": MenuRing([dyn("b", src(name, 4)), .empty("e")])])?.default.ring([0])
            t.check(r?.count == 4 && r?.allSatisfy { $0.disabled?.contains("not supported") == true } == true,
                    "source \(name) (slices D3, D2): four leaves, each disabled in place; the ring keeps its shape")
        }
        let clash = reasons(["default": MenuRing([dyn("b", src("running", 2)), .leaf("b-1", .hide)])])
        let clashOther = set(["default": MenuRing([.empty("a"), .empty("b")]), "x": MenuRing([dyn("b", src("running", 2)), .leaf("b-2", .hide)])])
        t.check(clash.contains { $0.contains("duplicate id \"b-1\"") } && clashOther?.dropped["x"] != nil,
                "an expanded id that repeats a hand-written one: duplicate id (menu grade)", "\(clash)")
        // 8 + 64 hand-written nodes; 512 more once expanded.
        let big = MenuRing((0..<8).map { i in .branch("a\(i)", (0..<8).map { j in dyn("a\(i)b\(j)", src("running")) }) })
        let bigWhy = reasons(["default": big])
        t.check(bigWhy.contains { $0.contains("over \(CompiledMenu.maxNodes)") }, "expanded nodes count toward maxNodes (72 written, 584 expanded): rejected", "\(bigWhy.prefix(2))")
    }

    // MARK: Loader

    static func loader(_ t: Checker) {
        t.section("D1: the loader reads the shorthand in schema 1 too (like use); the schema 1 compile never expands; a replay round-trips")
        let one = #"{"schema":1,"menu":{"nodes":[{"id":"run","kind":"branch","ring":{"source":"running","count":8,"start":1}},{"id":"e","kind":"empty"}]}}"#
        let loaded = try? load(one).get()
        t.check(loaded?.compiled.ring([0]).map(\.action) == (1...8).map { .openRunning($0) } && loaded?.compiled.disabledCount == 0,
                "schema 1 through MenuStore.decode (migrated): eight running leaves")
        let tree = try? JSONDecoder().decode(MenuTree.self, from: Data(one.utf8))
        let direct = tree.map { CompiledMenu.compile($0) }
        var directWhy: [String] = []
        if case .failure(let r)? = direct { directWhy = r.reasons }
        t.check(directWhy.contains { $0.contains("0 nodes, not 2 to 8") }, "the schema 1 compile alone never expands: a source ring there is 0 nodes, rejected", "\(directWhy)")
        let live = try? load(file(#"{"source":"running","count":8,"start":1}"#)).get()
        let coded = live.flatMap { try? JSONEncoder().encode($0) }
        let back = coded.flatMap { try? JSONDecoder().decode(ValidatedMenu.self, from: $0) }
        let text = coded.map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(live != nil && back?.set == live?.set && text.contains(#""source":"running""#) && !text.contains(#""nodes":[]"#),
                "a recorded menuChanged with a source ring decodes to the same menu set")
        let bytes = Array(file(#"{"source":"running","count":8,"start":1}"#).utf8)
        var accepted = 0
        for i in 0...bytes.count where (try? MenuStore.decode(Data(bytes[0..<i]), home: home).get()) != nil { accepted += 1 }
        t.check(accepted == 1, "the shorthand file truncated at every byte (\(bytes.count + 1) cuts): no crash; only the whole file loads")
    }

    // MARK: Liveness

    static func liveness(_ t: Checker) {
        t.section("D1: .runningIndex(k) is live when item k exists; a branch over a dynamic ring is live when any child is")
        let three = [a, b, c]
        func live(_ k: Int, _ r: [String]) -> Liveness {
            SlotMap.liveness(.runningIndex(k), pins: .unreadable, resolution: .resolving, running: r)
        }
        t.check([1, 2, 3].allSatisfy { live($0, three) == .live } && [0, 4, 16, -1, Int.max, Int.min].allSatisfy { live($0, three) == .dimmed }
                && (1...16).allSatisfy { live($0, []) == .dimmed },
                "with 3 running apps: 1-3 live, 0, 4, 16, -1 and the extremes dimmed; with none every k dimmed; never resolving")
        t.check(live(1, three) == .live && SlotMap.liveness(.runningIndex(1), pins: .unreadable, resolution: .resolving) == .dimmed,
                "a caller that passes no snapshot sees every running slot dimmed (fail closed)")
        guard let m = set(["default": MenuRing([dyn("run", src("running")), .empty("e")])])?.default else {
            t.check(false, "the gate fixture compiles")
            return
        }
        let gate = m.ring([])[0]
        t.check(CompiledMenu.liveness(gate, pins: .unreadable, resolution: .resolving, running: []) == .dimmed
                && CompiledMenu.liveness(gate, pins: .unreadable, resolution: .resolving, running: [a]) == .live
                && gate.compareScope == .none,
                "the branch over running 1-8: dimmed with no running app, live with one; scope none")
    }

    // MARK: Launch order

    static func order(_ t: Checker) {
        t.section("D1: RunningApps.order: launch order, oldest first; undated first, then by pid; one slot per bundle id; at most 16")
        t.check(RunningApps.order([(b, 20, 5), (a, 10, 9), (c, 30, 1)]) == [a, b, c], "by launch time, oldest first (not by pid, not by input order)")
        t.check(RunningApps.order([(a, 5, 1), (c, nil, 7), (b, nil, 3)]) == [b, c, a], "no launch date sorts first, those by pid")
        t.check(RunningApps.order([(b, 10, 8), (a, 10, 2)]) == [a, b], "equal launch times by pid")
        t.check(RunningApps.order([(nil, 1, 1), (a, 2, 2)]) == [a], "an app with no bundle id is never listed (nothing could open it)")
        t.check(RunningApps.order([(b, 1, 1), (a, 2, 2), (b, 3, 3), ("COM.EXAMPLE.ALPHA", 4, 4)]) == [b, a],
                "a second instance (same bundle id, any case) gets no slot of its own; the oldest keeps its place")
        let many = (0..<20).map { (bundleID: Optional("com.example.app\($0)"), launched: Optional(Double($0)), pid: Int32(100 - $0)) }
        let got = RunningApps.order(Array(many.reversed()))
        t.check(got.count == CompiledMenu.maxRunning && got.first == "com.example.app0" && got.last == "com.example.app15",
                "20 running apps: the 16 oldest are kept, in order")
        t.check(RunningApps.order([]) == [], "none running: an empty list (every running slot empty)")
    }

    // MARK: Snapshot held while open

    /// Root: N branch over running 1-8, NE running 1, E running 2, SE dock 1, S hide, SW and W empty, NW running 16.
    static func menu() -> ValidatedMenu? {
        let root = MenuRing([dyn("run", src("running")), .leaf("r1", .openRunning(1)), .leaf("r2", .openRunning(2)),
                             .leaf("dock-1", .openApp(dock: 1)), .leaf("hide", .hide), .empty("e5"), .empty("e6"), .leaf("r16", .openRunning(16))])
        return try? ValidatedMenu.compile(MenuFile(menus: ["default": root]), home: home).get()
    }

    /// Granted, 12 pins, the menu applied, `running` reported (nil: never), opened at 10, resolved at 10.02.
    static func opened(_ m: ValidatedMenu, running: [String]?) -> Session {
        var x = Session(ShellState(config: F.config))
        x.send(.menuChanged(m), at: 7)
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        if let r = running { x.send(.runningChanged(r), at: 9.5) }
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        return x
    }

    static func titles(_ x: Session) -> [String] { RingModel.make(x.s, pinNames: Trace.names)?.slots.map(\.title) ?? [] }

    static func snapshot(_ t: Checker) {
        t.section("D1: runningChanged is one event, applied while closed; one that arrives while open waits for the close; what fires is what was shown")
        guard let m = menu() else { t.check(false, "the snapshot fixture compiles"); return }
        var closed = Session(ShellState(config: F.config))
        let fx = closed.send(.runningChanged([a, b, c]), at: 1)
        t.check(fx.isEmpty && closed.s.running == [a, b, c] && closed.s.pendingRunning == nil && closed.s.hud == nil
                && ShellEvent.runningChanged([]).routingWhileOpen == .notAnInput,
                "while closed it applies at once: no effect, nothing opens, not an input")
        closed.send(.runningChanged((0..<20).map { "com.example.app\($0)" }), at: 2)
        t.check(closed.s.running.count == CompiledMenu.maxRunning && closed.s.running.last == "com.example.app15",
                "a list of 20 keeps its first 16 (no slot reads past k 16)")
        let rec = ShellRecord(t: 1, event: .runningChanged([a, b]))
        let back = (try? JSONEncoder().encode(rec)).flatMap { try? JSONDecoder().decode(ShellRecord.self, from: $0) }
        let state = (try? JSONEncoder().encode(closed.s)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(back == rec && !state.contains("com.example"), "a recorded runningChanged round-trips; the coded state carries no bundle id")

        var x = opened(m, running: [a, b, c])
        let shown = titles(x)
        let view = RingModel.make(x.s, pinNames: Trace.names)
        t.check(shown[1] == "alpha" && shown[2] == "beta" && shown[7] == "" && x.s.slotLiveness[7] == .dimmed && x.s.slotLiveness[0] == .live
                && view?.slots[1].slot == .app && view?.slots[1].running == true && view?.slots[7].running == false,
                "open: NE and E show running 1 and 2; NW (running 16) is empty and dimmed; the branch is live", "\(shown)")
        x.send(.runningChanged([n, a, b, c]), at: 10.1)
        t.check(x.s.running == [a, b, c] && x.s.pendingRunning == [n, a, b, c] && titles(x) == shown
                && RingModel.make(x.s, pinNames: Trace.names) == view,
                "a shifted list mid-open waits: the ring shows what it opened with (nothing moves under the finger)")
        let fire = x.click(sector: 1, at: 10.2)
        t.check(fired(fire) == .openPin(bundleID: a) && x.s.hud == nil && x.s.running == [n, a, b, c] && x.s.pendingRunning == nil,
                "a click on running 1 fires the open's item (alpha, not the newer list's first); the list applies at the close",
                "\(String(describing: fired(fire)))")
        x.send(.threeFingerTap(F.ctx(2)), at: 11)
        let next = titles(x)
        let fire2 = x.click(sector: 1, at: 11.2)
        t.check(next[1] == "newer" && next[2] == "alpha" && fired(fire2) == .openPin(bundleID: n),
                "the next open shows the new list and fires from it", "\(next)")

        var held = opened(m, running: [a, b, c])
        held.send(.runningChanged([n, a, b, c]), at: 10.05)
        let lift = HoldReleaseTests.holdRelease(&held, F.axis(2), downAt: 10.1, liftAt: 10.5)
        t.check(fired(lift) == .openPin(bundleID: b) && held.s.running == [n, a, b, c],
                "a held release on running 2 fires the open's item too (beta, not alpha)", "\(String(describing: fired(lift)))")
    }

    static func shortSource(_ t: Checker) {
        t.section("D1: a short or empty source gives empty, dimmed, inert slots; slots never close up; fail open")
        guard let m = menu() else { t.check(false, "the short-source fixture compiles"); return }
        var x = opened(m, running: [a, b, c])
        x.click(sector: 0, at: 10.2)
        let ring = x.s.ring(x.s.hud?.level ?? .one)
        t.check(x.s.hud?.level == Level(path: [0]) && ring.count == 8 && x.s.slotLiveness == [.live, .live, .live] + Array(repeating: .dimmed, count: 5)
                && titles(x) == ["alpha", "beta", "gamma", "", "", "", "", ""],
                "the branch over running 1-8 with 3 running: eight slots, three live and titled, five empty and dimmed", "\(titles(x))")
        let inert = x.click(sector: 5, at: 10.4, id: 2)
        t.check(fired(inert) == nil && x.s.hud?.level == Level(path: [0]) && inert.contains(.pulseHub), "a click on an empty slot is inert (hub pulse)")
        let third = x.click(sector: 2, at: 10.6, id: 3)
        t.check(fired(third) == .openPin(bundleID: c), "a click on running 3 fires gamma")

        var none = opened(m, running: nil)
        let noFire = none.click(sector: 1, at: 10.2)
        t.check(fired(noFire) == nil && none.s.hud != nil && none.s.slotLiveness[0] == .dimmed && none.s.slotLiveness[1] == .dimmed
                && none.s.slotLiveness[3] == .live && titles(none)[1] == "",
                "never reported (source unreadable): running slots and their branch empty and inert; the rest of the ring works")
        var empty = opened(m, running: [])
        t.check(fired(empty.click(sector: 2, at: 10.2)) == nil && empty.s.ring(.one).count == 8, "reported empty: the same, and the ring keeps 8 slots")
    }

    // MARK: Open-step timing (§4 budget)

    static func openTiming(_ t: Checker) {
        t.section("D1: the open step with every source full stays within 0.2 ms of today's (docs/19 §4 budget)")
        // Today: the built-in menu, 12 pins, no running list, no clipboard rows.
        let today = ShellState(config: F.config, accessibility: true, pins: F.pins())
        // Full: a per-app menu with source rings over dock, windows and running and running leaves on its root, chosen by
        // the front app; 12 pins, 16 running apps, 15 clipboard rows, the fixed apps.
        var full = today
        let root = MenuRing([dyn("run", src("running")), .leaf("r1", .openRunning(1)), .leaf("r2", .openRunning(2)), dyn("apps", src("dock", 8, start: 5)),
                             dyn("win", src("windows")), .leaf("r3", .openRunning(3)), .leaf("app", .openFixedApp(bundleID: a)), .leaf("r16", .openRunning(16))])
        let f = MenuFile(menus: ["default": MenuRing([.empty("a"), .empty("b")]), "dev": root], apps: [MenuAppRow(bundleID: a, menu: "dev")])
        guard let set = try? MenuSet.compile(f, home: home).get() else { t.check(false, "the timing fixture compiles"); return }
        full.menuSet = set
        full.frontApp = a
        full.running = (0..<CompiledMenu.maxRunning).map { "com.example.app\($0)" }
        full.clips = ClipList(on: true, rows: (1...15).compactMap { ClipRow(id: UInt64($0), label: "clip \($0)") })
        full.apps = [a: PinEntry(bundleID: a, installed: true, running: true)]
        let (o, _) = ShellReducer.reduce(full, .threeFingerTap(F.ctx(1)), now: 10)
        t.check(o.hud?.menuKey == "dev" && o.slotLiveness.filter { $0 == .live }.count == 7,
                "fixture: the open picks the dev menu; seven of its eight root slots are live")

        // Interleaved in one process, so load and frequency changes hit both alike; medians of 401 runs each.
        var stepToday: [UInt64] = [], stepFull: [UInt64] = [], drawToday: [UInt64] = [], drawFull: [UInt64] = []
        var sink = 0
        func measure(_ s: ShellState, _ step: inout [UInt64], _ draw: inout [UInt64]) {
            let t0 = DispatchTime.now().uptimeNanoseconds
            let (o, fx) = ShellReducer.reduce(s, .threeFingerTap(F.ctx(1)), now: 10)
            let t1 = DispatchTime.now().uptimeNanoseconds
            let model = RingModel.make(o, pinNames: Trace.names)
            let t2 = DispatchTime.now().uptimeNanoseconds
            sink &+= fx.count &+ (model?.slots.count ?? 0)
            step.append(t1 - t0)
            draw.append(t2 - t0)
        }
        for _ in 0..<20 { measure(today, &stepToday, &drawToday); measure(full, &stepFull, &drawFull) }   // warm-up
        stepToday = []; stepFull = []; drawToday = []; drawFull = []
        for _ in 0..<401 { measure(today, &stepToday, &drawToday); measure(full, &stepFull, &drawFull) }
        func median(_ v: [UInt64]) -> Double { Double(v.sorted()[v.count / 2]) / 1000 }   // µs
        let (st, sf, dt, df) = (median(stepToday), median(stepFull), median(drawToday), median(drawFull))
        t.check(sink > 0 && sf - st < 200, "the reducer's threeFingerTap step: \(fmt(sf, 1)) µs full vs \(fmt(st, 1)) µs today (within 200 µs)")
        t.check(df - dt < 200, "the step plus the first ring model (every slot's liveness and title): \(fmt(df, 1)) µs vs \(fmt(dt, 1)) µs (within 200 µs)")
    }
}

// docs/19 §5 row P2: per-app menus, wired. The loader reads schema 1 or 2 (schema 1 migrated in memory; the 256 KB cap,
// the nesting pre-scan and the docs/18 §3 chain unchanged); a bad app menu falls back to `default`; `frontAppChanged`
// and `OpenHUD.menuKey` (chosen at the open, the same until the close under `frontAppChanged` and `menuChanged`); fail
// open (no, unknown or garbled front app: `default`); `check menu`'s lines; the clipboard tuning only tightens.
// Registered after every other group: its `Session.send` steps are not in the M3 trace.
// SAFETY: temp folders and fake pasteboards only. Nothing reads or writes ~/Library; no app is asked anything.
import ClipCapture
import ClipCore
import Foundation
import Platform
import ShellCore

enum MenuPerAppTests {
    static func run(_ t: Checker) {
        loader(t)
        chain(t)
        schema1Use(t)
        frontApp(t)
        fixedForTheOpen(t)
        state(t)
        report(t)
        clipboard(t)
    }

    // MARK: Fixtures

    static let home = "/Users/someone"
    static func json(_ s: String) -> Data { Data(s.utf8) }
    static func load(_ s: String) -> Result<ValidatedMenu, MenuProblem> { MenuStore.decode(json(s), home: home) }
    static func valid(_ s: String) -> ValidatedMenu? { try? load(s).get() }
    static func code(_ r: Result<ValidatedMenu, MenuProblem>) -> String {
        switch r {
        case .failure(let p): return p.code
        case .success: return "accepted"
        }
    }
    static let ring2 = #"{"nodes":[{"id":"a","kind":"empty"},{"id":"b","kind":"empty"}]}"#

    /// Root: 7 URL leaves (`https://<tag>.example/k`) and at NW a branch to 8 more (`.../sub/k`). Plain, so a click
    /// fires at once, and the URL names the menu it came from.
    static func ring(_ tag: String) -> MenuRing {
        MenuRing((0..<7).map { MenuNode.leaf("\(tag)-\($0)", .openURL("https://\(tag).example/\($0)")) }
                 + [.branch("\(tag)-sub", (0..<8).map { .leaf("\(tag)-s\($0)", .openURL("https://\(tag).example/sub/\($0)")) })])
    }

    /// default, dev (Xcode, and the com.jetbrains. prefix), web (Safari), and bad (a ring of 1, so dropped: its app gets
    /// default). `suffix` gives a second file with other URLs.
    static func perApp(_ suffix: String = "") -> ValidatedMenu? {
        let f = MenuFile(menus: ["default": ring("default" + suffix), "dev": ring("dev" + suffix), "web": ring("web" + suffix),
                                 "bad": MenuRing([.leaf("only", .hide)])],
                         apps: [MenuAppRow(bundleID: "com.apple.dt.Xcode", menu: "dev"), MenuAppRow(prefix: "com.jetbrains.", menu: "dev"),
                                MenuAppRow(bundleID: "com.apple.Safari", menu: "web"), MenuAppRow(bundleID: "com.example.bad", menu: "bad")])
        return try? ValidatedMenu.compile(f, home: home).get()
    }

    static func url(_ tag: String, _ k: Int, sub: Bool = false) -> Action {
        .openURL("https://\(tag).example/\(sub ? "sub/" : "")\(k)")
    }

    /// Granted, 12 pins, `m` applied, `front` in front; opened at 10, resolved at 10.02.
    static func opened(_ m: ValidatedMenu, front: String?) -> Session {
        var x = Session(ShellState(config: F.config))
        x.send(.menuChanged(m), at: 7)
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        x.send(.frontAppChanged(front), at: 9.5)
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        return x
    }

    // MARK: Loader

    static func loader(_ t: Checker) {
        t.section("P2: the loader reads schema 1 or 2 (docs/19 §3); the cap, the pre-scan and the schema checks as before")
        let sample = valid(MenuSetTests.sampleJSON)
        t.check(sample?.set.menus.keys.sorted() == ["default", "dev", "web"] && sample?.set.dropped == [:]
                && sample?.compiled == sample?.set.default && sample?.file.apps.count == 6
                && sample?.set.menu(for: "com.apple.dt.Xcode").key == "dev" && sample?.set.menu(for: "org.mozilla.firefox").key == "web",
                "the docs/19 §3 sample loads through MenuStore.decode: three menus and its app rows, nothing dropped")
        let golden = try? MenuStore.decode(json(MenuTests.golden)).get()
        t.check(golden?.set == MenuSet.builtin && golden?.file == MenuFile.migrate1to2(.builtin),
                "schema 1 is migrated in memory: the golden file loads to exactly the built-in set")
        let a = try? MenuStore.decode(MenuStoreTests.menuA).get()
        let aOld = (try? JSONDecoder().decode(MenuTree.self, from: MenuStoreTests.menuA)).flatMap { try? CompiledMenu.compile($0).get() }
        t.check(a?.file.schema == 2 && a?.set.menus.keys.sorted() == ["default"] && aOld != nil && a?.compiled == aOld,
                "schema 1 menu A: its one menu is the default, equal to the schema 1 compile's")

        let cases: [(String, String, String)] = [
            ("schema 2 with schema 1's \"menu\" and no \"menus\" (the old newer-schema fixture)", #"{"schema":2,"menu":"# + ring2 + "}", "not_json"),
            ("schema 3", #"{"schema":3,"menus":{"default":"# + ring2 + "}}", "newer_schema"),
            ("schema 0", #"{"schema":0,"menus":{"default":"# + ring2 + "}}", "invalid"),
            ("schema 2 whose default has 1 node (file grade)", #"{"schema":2,"menus":{"default":{"nodes":[{"id":"a","kind":"empty"}]}}}"#, "invalid"),
            ("schema 2 with an app row naming no menu", #"{"schema":2,"menus":{"default":"# + ring2 + #"},"apps":[{"bundleID":"com.example.a","menu":"nope"}]}"#, "invalid"),
            ("schema 2 over 256 KB", #"{"schema":2,"menus":{"default":"# + ring2 + "}}" + String(repeating: " ", count: MenuStore.maxBytes), "too_large"),
            ("schema 2 nested over the pre-scan", #"{"schema":2,"menus":"# + String(repeating: "[", count: 200), "too_deep"),
        ]
        for (name, s, want) in cases { t.check(code(load(s)) == want, "\(name): \(want)", code(load(s))) }

        let badApp = valid(#"{"schema":2,"menus":{"default":"# + ring2 + #","x":{"nodes":[{"id":"a","kind":"empty"}]}},"apps":[{"bundleID":"com.example.x","menu":"x"}]}"#)
        t.check(badApp?.set.dropped["x"]?.isEmpty == false && badApp?.set.menus["x"] == nil
                && badApp?.set.menu(for: "com.example.x").key == "default",
                "a bad app menu (a ring of 1) is dropped, the file still loads, and its app gets default")

        var deep = #"{"nodes":[{"id":"leaf","kind":"leaf","action":{"type":"openApp","app":{"dock":1}}},{"id":"e0","kind":"empty"}]}"#
        for k in 1..<CompiledMenu.maxDepth { deep = #"{"nodes":[{"id":"b\#(k)","kind":"branch","ring":"# + deep + #"},{"id":"e\#(k)","kind":"empty"}]}"# }
        let deepFile = #"{"schema":2,"menus":{"default":"# + deep + "}}"
        let deepMenu = valid(deepFile)
        t.check(!MenuStore.nestingExceeds(json(deepFile), limit: MenuStore.maxNesting)
                && deepMenu?.compiled.rings.count == CompiledMenu.maxDepth && deepMenu?.compiled.disabledCount == 0,
                "a schema 2 menu \(CompiledMenu.maxDepth) rings deep ending in an openApp passes the nesting pre-scan and loads")

        let tilde = #"{"schema":2,"menus":{"default":{"nodes":[{"id":"f","kind":"leaf","action":{"type":"openFile","path":"~/Documents"}},{"id":"e","kind":"empty"}]}}}"#
        let live = valid(tilde)
        let replayed = live.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONDecoder().decode(ValidatedMenu.self, from: $0) }
        t.check(live?.compiled.ring([]).first?.action == .openFile(path: home + "/Documents") && live?.compiled.disabledCount == 0
                && replayed?.file == live?.file && replayed?.compiled.ring([]).first?.disabled != nil,
                "~/ expands to the loader's home; a replayed menu has none, so that node loads disabled (fail closed)")
    }

    static func chain(_ t: Checker) {
        t.section("P2: the docs/18 §3 chain holds for schema 2: keep the menu in memory; at launch the last good copy")
        let d = MenuStoreTests.TempDir()
        let sample = json(MenuSetTests.sampleJSON)
        d.write("menu.json", sample)
        let s1 = MenuStore(directory: d.url)
        let l1 = s1.reloadNow()
        t.check(l1.source == .custom && l1.changed && l1.wroteLastGood && l1.menu.set.menus.count == 3
                && d.bytes("menu.lastgood.json") == sample,
                "a valid schema 2 file loads (three menus) and becomes the last good copy")
        d.write("menu.json", json(#"{"schema":2,"menus":{"default":{"nodes":[{"id":"a","kind":"empty"}]},"dev":"# + ring2 + "}}"))
        let l2 = s1.reloadNow()
        t.check(!l2.changed && l2.menu == l1.menu && l2.problem?.code == "invalid" && !l2.wroteLastGood,
                "a schema 2 file whose default is bad is rejected whole: the menu in memory stays")
        let l3 = MenuStore(directory: d.url).reloadNow()
        t.check(l3.source == .lastGood && l3.changed && l3.menu == l1.menu && d.bytes("menu.json") != sample,
                "at launch it falls back to the last good copy (schema 2); menu.json is left as it was")
    }

    /// The P1 verifier's note, recorded here and not reverted. Before P1, `use` was no key of schema 1, so any value was
    /// ignored. Since P1 a node decodes `use` as a string in every schema, so in a schema 1 file a non-string `use` fails
    /// the decode, and so the file (the stricter reading the MenuValidate SPEC NOTE gives a node's own fields). Since P2
    /// a schema 1 file is compiled through `migrate1to2` and `MenuSet` (docs/19 §3: "nothing else"), so a string `use`
    /// next to a `ring` disables that branch, where the schema 1 compile loaded it. A schema 1 file without `use` loads
    /// exactly as before (the golden and menu A above).
    static func schema1Use(_ t: Checker) {
        t.section("P2: schema 1 and \"use\" (recorded change): a non-string use rejects the file; a use beside a ring disables")
        let two = #"{"nodes":[{"id":"x","kind":"leaf","action":{"type":"hide"}},{"id":"y","kind":"empty"}]}"#
        let number = #"{"schema":1,"menu":{"nodes":[{"id":"b","kind":"branch","use":5,"ring":"# + two + #"},{"id":"e","kind":"empty"}]}}"#
        t.check(code(load(number)) == "not_json", "schema 1, \"use\": 5 on a branch with a ring: the decode fails (before P1 it loaded)")
        let beside = #"{"schema":1,"menu":{"nodes":[{"id":"b","kind":"branch","use":"x","ring":"# + two + #"},{"id":"e","kind":"empty"}]}}"#
        let old = (try? JSONDecoder().decode(MenuTree.self, from: json(beside))).flatMap { try? CompiledMenu.compile($0).get() }
        let now = valid(beside)
        t.check(old?.ring([0]).count == 2 && old?.ring([]).first?.disabled == nil
                && now?.compiled.ring([0]).isEmpty == true && now?.compiled.ring([]).first?.disabled != nil,
                "schema 1, \"use\": \"x\" beside a ring: the schema 1 compile loads the branch; the loader now disables it")
    }

    // MARK: Reducer

    static func frontApp(_ t: Checker) {
        t.section("P2: the open picks its menu by the front app (docs/19 §3): exact, longest prefix, else default; fail open")
        guard let m = perApp() else { t.check(false, "the per-app fixture compiles"); return }
        t.check(m.set.menus.keys.sorted() == ["default", "dev", "web"] && m.set.dropped["bad"] != nil,
                "fixture: default, dev and web; bad dropped")
        var closed = Session(ShellState(config: F.config))
        let fx = closed.send(.frontAppChanged("com.apple.Safari"), at: 1)
        t.check(fx.isEmpty && closed.s.frontApp == "com.apple.Safari" && closed.s.hud == nil
                && ShellEvent.frontAppChanged(nil).routingWhileOpen == .notAnInput,
                "frontAppChanged is held: no effect, nothing opens, not an input")
        let rec = ShellRecord(t: 1, event: .frontAppChanged("com.apple.Safari"))
        let back = (try? JSONEncoder().encode(rec)).flatMap { try? JSONDecoder().decode(ShellRecord.self, from: $0) }
        t.check(back == rec, "a recorded frontAppChanged round-trips")

        let cases: [(String, String?, String)] = [
            ("no front app", nil, "default"), ("Safari (exact)", "com.apple.Safari", "web"),
            ("SAFARI in capitals", "COM.APPLE.SAFARI", "web"), ("Xcode (exact)", "com.apple.dt.Xcode", "dev"),
            ("a JetBrains app (prefix)", "com.jetbrains.intellij", "dev"),
            ("a 10 000-character id under the prefix", "com.jetbrains." + String(repeating: "x", count: 10_000), "dev"),
            ("the prefix without its dot", "com.jetbrains", "default"), ("an unmapped app", "com.apple.TextEdit", "default"),
            ("the app of a dropped menu", "com.example.bad", "default"), ("an empty id", "", "default"),
            ("a garbled id", "\u{0}\u{202E}💥../com.apple.Safari", "default"),
        ]
        for (name, front, key) in cases {
            var x = opened(m, front: front)
            let chosen = x.hud?.menuKey
            let fired2 = fired(x.click(sector: 2, at: 10.3))
            t.check(chosen == key && fired2 == url(key, 2), "\(name): \(key)", "\(chosen ?? "closed"), \(String(describing: fired2))")
        }
        guard let a = try? MenuStore.decode(MenuStoreTests.menuA).get() else { t.check(false, "menu A decodes"); return }
        var x = opened(a, front: "com.apple.Safari")
        t.check(x.hud?.menuKey == "default" && fired(x.click(sector: 0, at: 10.3)) == .openPin(bundleID: F.bundleIDs[0]),
                "a schema 1 file: any front app gets its one menu")
    }

    static func fixedForTheOpen(_ t: Checker) {
        t.section("P2: the menu is the same from open to close (docs/19 §3), under frontAppChanged and menuChanged")
        guard let m = perApp(), let m2 = perApp("2"), let golden = try? MenuStore.decode(json(MenuTests.golden)).get() else {
            t.check(false, "the fixtures compile")
            return
        }
        var x = opened(m, front: "com.apple.Safari")
        x.send(.frontAppChanged("com.apple.dt.Xcode"), at: 10.1)
        t.check(x.hud?.menuKey == "web" && x.s.menu == m.set.menus["web"] && x.s.frontApp == "com.apple.dt.Xcode",
                "another app comes to the front while open: it is held, and the open keeps web")
        x.click(sector: 7, at: 10.3)
        x.send(.frontAppChanged(nil), at: 10.4)
        let sub = x.click(sector: 0, at: 10.6)
        t.check(x.hud == nil && fired(sub) == url("web", 0, sub: true), "one ring down, after another change, the pick fires from web's ring")
        x.send(.frontAppChanged("com.apple.dt.Xcode"), at: 11)
        x.send(.threeFingerTap(F.ctx(2)), at: 12)
        x.send(.objectResolved(generation: 2, F.object()), at: 12.02)
        let key2 = x.hud?.menuKey
        let next = x.click(sector: 1, at: 12.3)
        t.check(key2 == "dev" && fired(next) == url("dev", 1), "the next open picks by the app now in front: dev")

        var y = opened(m, front: "com.apple.Safari")
        y.send(.menuChanged(m2), at: 10.1)
        t.check(y.s.menuSet == m.set && y.s.pendingMenuSet == m2.set && y.s.menu == m.set.menus["web"],
                "a new file while open waits; the open keeps web of the file it opened with")
        y.click(sector: 7, at: 10.3)
        y.send(.menuChanged(m2), at: 10.4)
        let old = y.click(sector: 3, at: 10.6)
        t.check(fired(old) == url("web", 3, sub: true) && y.s.menuSet == m2.set && y.s.pendingMenuSet == nil,
                "one ring down the pick still fires from the old web menu; the new file applies at that close")
        y.send(.threeFingerTap(F.ctx(2)), at: 11)
        y.send(.objectResolved(generation: 2, F.object()), at: 11.02)
        let fresh = y.click(sector: 3, at: 11.3)
        t.check(fired(fresh) == url("web2", 3), "the next open reads the new file's web menu")

        // docs/19 P2 "replays on a schema 1 file unchanged": the replay fixture on the golden file as loaded, with an app
        // in front, gives the built-in run's effects and coded states, step for step.
        let records = ReplayTests.session().records
        var fromFile = ShellState()
        fromFile.menuSet = golden.set
        fromFile.frontApp = "com.apple.Safari"
        let r1 = ShellReducer.run(ShellState(), records), r2 = ShellReducer.run(fromFile, records)
        t.check(r1.count == r2.count && zip(r1, r2).allSatisfy {
            $0.effects == $1.effects && Trace.canonical($0.state) == Trace.canonical($1.state) && $0.state.menu == $1.state.menu
        }, "the replay fixture on the golden file loaded as schema 1, an app in front, equals the built-in run (\(records.count) events)")
    }

    static func state(_ t: Checker) {
        t.section("P2: the new state is not coded (the M3 trace keeps its encoding); menu reads the open's menu, sets the default")
        guard let m = perApp() else { t.check(false, "the per-app fixture compiles"); return }
        let x = opened(m, front: "com.apple.Safari")
        let canon = Trace.canonical(x.s)
        let back = (try? JSONEncoder().encode(x.s)).flatMap { try? JSONDecoder().decode(ShellState.self, from: $0) }
        t.check(!canon.contains("menuKey") && !canon.contains("frontApp") && back?.hud != nil && back?.hud?.menuKey == "default"
                && back?.frontApp == nil && back?.menuSet == .builtin,
                "neither the open's menu key, the front app nor the set is coded: a decoded state is on the built-in default")
        var s = ShellState()
        s.menuSet = m.set
        s.menu = .builtin
        t.check(s.menuSet.default == .builtin && s.menuSet.menus["web"] == m.set.menus["web"] && s.menu == .builtin,
                "setting menu sets the default only; the app menus stay")
        let small = try? ValidatedMenu.compile(MenuFile(menus: [
            "default": MenuRing([.leaf("a", .openFixedApp(bundleID: "com.example.in-default")), .empty("b")]),
            "x": MenuRing([.leaf("a", .openFixedApp(bundleID: "com.example.only-in-x")), .empty("b"), .empty("c")]),
        ]), home: home).get()
        t.check(small?.set.ringCounts == [2, 3] && small?.set.fixedAppIDs == ["com.example.in-default", "com.example.only-in-x"]
                && small?.compiled.fixedAppIDs == ["com.example.in-default"],
                "the HUD warms every menu's ring counts, and appsChanged reads every menu's fixed apps, not only the default's")
    }

    // MARK: check menu

    static func report(_ t: Checker) {
        t.section("P2: tacquin check menu's lines (MenuStore.report, read-only): per menu, per dropped menu, per app row")
        guard let sample = valid(MenuSetTests.sampleJSON), let m = perApp(),
              let golden = try? MenuStore.decode(json(MenuTests.golden)).get() else {
            t.check(false, "the fixtures compile")
            return
        }
        let r = MenuStore.report(sample, bytes: 123)
        t.check(r.first == "VALID: 3 menus (0 dropped), 6 app rows, 123 bytes" && r.contains { $0.hasPrefix("menu dev: ") }
                && r.contains("apps[0] bundleID com.apple.dt.Xcode -> dev") && r.contains("apps[2] prefix com.jetbrains. -> dev")
                && r.filter { $0.hasPrefix("apps[") }.count == 6,
                "the sample: each menu, and the menu each of its 6 app rows gets", r.joined(separator: " | "))
        let rb = MenuStore.report(m, bytes: 1)
        t.check(rb.contains("DROPPED menu bad: its apps get default") && rb.contains("  - bad: 1 nodes, not 2 to 8")
                && rb.contains("apps[3] bundleID com.example.bad -> default (menu bad dropped)"),
                "a dropped menu is named with its reasons, and its app row reads default", rb.joined(separator: " | "))
        let rg = MenuStore.report(golden, bytes: 9)
        t.check(rg.first == "VALID: 1 menus (0 dropped), 0 app rows, 9 bytes" && rg.contains { $0.hasPrefix("  ring [] (8): windows ▸, dock-1, apps ▸") },
                "a schema 1 file: its one menu, ring by ring", rg.joined(separator: " | "))
        let noDefault = try? ValidatedMenu.compile(MenuFile(menus: ["x": MenuRing([.empty("a"), .empty("b")])],
                                                            clipboard: MenuClipboard(maxItems: 100)), home: home).get()
        let rn = noDefault.map { MenuStore.report($0, bytes: 1) } ?? []
        t.check(rn.contains { $0.hasPrefix("menu default: ") && $0.hasSuffix("(the built-in menu: the file has no default)") }
                && rn.contains { $0.hasPrefix("clipboard (only ever lowers Tacquin's own limits): maxItems 100,") },
                "no default in the file: the built-in one, said so; the clipboard tuning is shown as given", rn.joined(separator: " | "))
    }

    // MARK: Clipboard tuning

    static func clipboard(_ t: Checker) {
        t.section("P2: the file's clipboard tuning only tightens ClipPolicy (docs/19 §3): the lower limit; apps are added")
        let compiled = ClipPolicy()
        let loose = compiled.tightened(maxItems: 100, maxAgeHours: 1000, excludeApps: nil)
        t.check(loose.maxItems == 15 && loose.maxAge == 24 * 3600 && loose == compiled,
                "maxItems 100 and maxAgeHours 1000 do not loosen the compiled limits (15 items, 24 h)")
        let tight = compiled.tightened(maxItems: 5, maxAgeHours: 2, excludeApps: ["com.example.Vault"])
        t.check(tight.maxItems == 5 && tight.maxAge == 7200
                && tight.excludedApps == ClipPolicy.builtInExcludedApps.union(["com.example.vault"]),
                "maxItems 5 and maxAgeHours 2 lower them; excludeApps adds to the built-in list, lowercased")
        t.check(compiled.tightened(maxItems: nil, maxAgeHours: nil, excludeApps: nil) == compiled
                && compiled.tightened(maxItems: 0, maxAgeHours: -1, excludeApps: []) == compiled,
                "no tuning, or values the validator would reject, change nothing")
        let file = valid(#"{"schema":2,"menus":{"default":"# + ring2 + #"},"clipboard":{"maxItems":100}}"#)
        let c = file?.set.clipboard
        t.check(c?.maxItems == 100 && ClipPolicy().tightened(maxItems: c?.maxItems, maxAgeHours: c?.maxAgeHours, excludeApps: c?.excludeApps).maxItems == 15,
                "a file saying maxItems 100 loads, and the policy App builds from it still caps at 15")

        var s = ClipStore()
        for k in 0..<20 { _ = ClipTests.offer(&s, ClipTests.Board("txt-\(k)"), change: k + 1, now: Double(k)) }
        let full = s.count
        s.policy = ClipPolicy().tightened(maxItems: 3, maxAgeHours: nil, excludeApps: nil)
        let three = ClipTests.texts(s, now: 20)
        s.policy = ClipPolicy().tightened(maxItems: 100, maxAgeHours: nil, excludeApps: nil)
        for k in 20..<40 { _ = ClipTests.offer(&s, ClipTests.Board("txt-\(k)"), change: k + 1, now: Double(k)) }
        t.check(full == 15 && three == ["txt-19", "txt-18", "txt-17"] && s.count == 15,
                "the store: 20 copies keep 15; a cap of 3 keeps the 3 newest at once; with maxItems 100 it keeps 15 again")

        let q = DispatchQueue(label: "selftest.clipboard.tune")
        let board = ClipTests.FakeBoard(), env = ClipTests.Env()
        let cap = ClipCapture(board: board, secureInput: { env.secure }, frontApp: { env.app }, queue: q, now: { env.now })
        func copied(_ text: String) {
            q.sync { board.copy(text) }
            cap.poll()
            q.sync {}
        }
        cap.setOn(true)
        q.sync {}
        for k in 0..<6 { copied("txt-tune-\(k)") }
        let six = cap.count
        cap.tune(maxItems: 2, maxAgeHours: nil, excludeApps: nil)
        q.sync {}
        let two = cap.count
        cap.tune(maxItems: nil, maxAgeHours: nil, excludeApps: ["com.example.editor"])
        let reads = q.sync { board.reads }
        copied("txt-tune-excluded")
        t.check(six == 6 && two == 2 && cap.count == 2 && q.sync { board.reads } == reads,
                "ClipCapture.tune: a cap of 2 trims the history at once; an app added to excludeApps is never read")
        cap.setOn(false)
        q.sync {}
    }
}

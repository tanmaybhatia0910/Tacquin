// docs/19 §9 (owner request 2026-11-21): workspaces, `{"type":"openSet","items":[...]}`. The leaf's decode (bounded: a
// 10 000-item array builds 9), the count and each item by its single action's rule (bundle id, URL, path; `~/`), the
// grades (lengths reject the file as openURL's and openFile's do; anything else disables the node, naming the item by
// place), hostile sizes, schema 1 and 2 loader paths, nesting at maxDepth, the reducer's fire, a replay round trip, privacy
// (no item value in a print, pick, record or title), the executor's schedule (order, stagger, skip, stop, 5 s budget) with
// a fake clock and fake opens, the real path with refusal-only items, the config app's edit, and the example file.
// Registered after the M3 trace: its `Session.send` steps are not in it.
// SAFETY: nothing opens. The schedule runs on fakes; the one real-path run holds only items every check refuses before
// any open (an ftp URL, a launcher path, an invalid item), and NSWorkspace is never asked for an app.
import ConfigCore
import Foundation
import InputCore
import ObjectModel
import Platform
import ShellCore

enum OpenSetTests {
    @MainActor
    static func run(_ t: Checker) {
        leaf(t)
        count(t)
        items(t)
        sizes(t)
        loaders(t)
        reducer(t)
        replay(t)
        privacy(t)
        schedule(t)
        executor(t)
        configEditor(t)
        example(t)
    }

    // MARK: Fixtures

    static let home = "/Users/someone"
    static let good: [SetItem] = [.app("com.apple.dt.Xcode"), .url("https://developer.apple.com/"), .path("/Users/Shared")]
    static func dec(_ s: String) -> MenuAction? { try? JSONDecoder().decode(MenuAction.self, from: Data(s.utf8)) }
    static func set(_ nodes: [MenuNode], home: String = home) -> Result<MenuSet, CompiledMenu.Rejected> {
        MenuSet.compile(MenuFile(menus: ["default": MenuRing(nodes)]), home: home)
    }
    /// The root ring's first node, compiled with `items` (plus an empty node to make a ring).
    static func node(_ items: [SetItem], home: String = home) -> CompiledNode? {
        guard case .success(let m) = set([.leaf("s", .openSet(items)), .empty("e")], home: home) else { return nil }
        return m.default.ring([]).first
    }
    static func file(_ itemsJSON: String) -> Data {
        Data(#"{"schema":2,"menus":{"default":{"nodes":[{"id":"s","kind":"leaf","action":{"type":"openSet","items":\#(itemsJSON)}},{"id":"e","kind":"empty"}]}}}"#.utf8)
    }

    // MARK: The leaf

    static func leaf(_ t: Checker) {
        t.section("docs/19 §9: openSet decodes app, url and path items in order; a bad item is .invalid; no items array is unsupported")
        t.check(dec(#"{"type":"openSet","items":[{"app":"com.apple.dt.Xcode"},{"url":"https://developer.apple.com/"},{"path":"/Users/Shared"}]}"#) == .openSet(good),
                "three items decode in order, each its kind")
        let bad = [("two keys", #"{"app":"a.b","url":"https://x.org"}"#), ("no key", #"{}"#), ("app as a number", #"{"app":12}"#),
                   ("app as a bool", #"{"app":true}"#), ("app null", #"{"app":null}"#), ("app as an array", #"{"app":["a.b"]}"#),
                   ("a key of another case", #"{"App":"a.b"}"#), ("a number", "3"), ("null", "null"), ("an array", #"[{"app":"a.b"}]"#),
                   ("a string", #""a.b""#)]
        for (name, item) in bad {
            let got = dec(#"{"type":"openSet","items":[{"app":"a.b"},\#(item)]}"#)
            t.check(got == .openSet([.app("a.b"), .invalid]), "an item that is \(name): .invalid, the set still decodes", "\(String(describing: got))")
        }
        for (name, json) in [("no items", #"{"type":"openSet"}"#), ("items a string", #"{"type":"openSet","items":"app:a.b"}"#),
                             ("items an object", #"{"type":"openSet","items":{"app":"a.b"}}"#), ("items a number", #"{"type":"openSet","items":99999999999999999999}"#),
                             ("items under another key", #"{"type":"openSet","item":[{"app":"a.b"},{"app":"c.d"}]}"#)] {
            t.check(dec(json) == .unsupported(type: "openSet"), "\(name): unsupported (disabled in place)", "\(String(describing: dec(json)))")
        }
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        let coded = (try? enc.encode(MenuAction.openSet(good + [.invalid]))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(coded == #"{"items":[{"app":"com.apple.dt.Xcode"},{"url":"https:\/\/developer.apple.com\/"},{"path":"\/Users\/Shared"},{}],"type":"openSet"}"#
                && dec(coded) == .openSet(good + [.invalid]),
                "encodes as {\"type\":\"openSet\",\"items\":[...]} (an invalid item as {}) and back", coded)
    }

    // MARK: The count

    static func count(_ t: Checker) {
        t.section("docs/19 §9: a set holds 2 to 8 items; 0, 1 and 9 disable it in place; a 10 000-item array builds 9 and reads \"over 8\"")
        let one: [SetItem] = [.app("a.b")]
        for (n, want) in [(0, "a set holds 2 to 8 items, not 0"), (1, "a set holds 2 to 8 items, not 1"), (9, "a set holds 2 to 8 items, not over 8")] {
            let items = Array(repeating: one[0], count: n)
            let c = node(items)
            t.check(c?.disabled == want && c?.action == nil && c?.live == [.never], "\(n) items: disabled in place, \"\(want)\"", c?.disabled ?? "enabled")
        }
        for n in [2, 8] {
            let c = node(Array(repeating: one[0], count: n))
            t.check(c?.disabled == nil && c?.action == .openSet(Array(repeating: one[0], count: n)), "\(n) items: enabled", c?.disabled ?? "")
        }
        let big = "[" + Array(repeating: #"{"app":"a.b"}"#, count: 10_000).joined(separator: ",") + "]"
        let decoded = dec(#"{"type":"openSet","items":\#(big)}"#)
        var built = -1
        if case .openSet(let items)? = decoded { built = items.count }
        t.check(built == CompiledMenu.maxSetItems + 1, "the decode stops after 9 of 10 000 items (the list is never built in full)", "\(built)")
        let data = file(big)
        guard case .success(let v) = MenuStore.decode(data, home: home) else { t.check(false, "the 10 000-item file (\(data.count) bytes) loads"); return }
        t.check(data.count <= MenuStore.maxBytes && v.compiled.ring([])[0].disabled == "a set holds 2 to 8 items, not over 8",
                "through Tacquin's loader the file loads and the set is disabled in place, \"over 8\"", v.compiled.ring([])[0].disabled ?? "enabled")
    }

    // MARK: Each item, by its single action's rule

    static func items(_ t: Checker) {
        t.section("docs/19 §9: each item meets its single action's rule; a bad one disables the whole node, naming it by place, not by value")
        let base: [SetItem] = [.app("com.apple.Safari"), .url("https://x.org/")]
        let cases: [(String, SetItem, String)] = [
            ("an empty bundle id", .app(""), "item 3: bundle id is not 1-255 of [A-Za-z0-9.-_]"),
            ("a bundle id with a space", .app("has space"), "item 3: bundle id is not 1-255 of [A-Za-z0-9.-_]"),
            ("a 256-byte bundle id", .app(String(repeating: "a", count: 256)), "item 3: bundle id is not 1-255 of [A-Za-z0-9.-_]"),
            ("an ftp URL", .url("ftp://x.org/"), "item 3: URL scheme \"ftp\" needs approval (confirmed class, not in this build)"),
            ("a mailto URL", .url("mailto:a@b.c"), "item 3: URL scheme \"mailto\" needs approval (confirmed class, not in this build)"),
            ("a file URL", .url("file:///etc/hosts"), "item 3: file: URLs are refused (use openFile)"),
            ("a URL with no host", .url("https://"), "item 3: the URL has no host"),
            ("a URL with a space", .url("https://a b.c"), "item 3: the URL has a space or control character"),
            ("a relative path", .path("Documents/x"), "item 3: the path is not absolute"),
            ("a path with ..", .path("/Users/someone/../x"), "item 3: the path has \"..\""),
            ("a path with a control character", .path("/Users/a\u{7}b"), "item 3: the path has a control character"),
            ("an .app", .path("/Applications/Safari.app"), "item 3: a .app is a launcher type, never opened"),
            ("a .command", .path("/Users/someone/go.command"), "item 3: a .command is a launcher type, never opened"),
            ("an invalid item", .invalid, "item 3: needs exactly one of app, url and path, as text"),
        ]
        for (name, item, want) in cases {
            let c = node(base + [item])
            t.check(c?.disabled == want && c?.action == nil, "\(name): the node is disabled, \"\(want)\"", c?.disabled ?? "enabled")
        }
        // Each rule is the single action's own: the same words for the same value.
        let same = [(MenuAction.openFixedApp(bundleID: "has space"), SetItem.app("has space")), (.openURL("ftp://x.org/"), .url("ftp://x.org/")),
                    (.openFile(path: "/Users/someone/go.command"), .path("/Users/someone/go.command"))]
        t.check(same.allSatisfy { single, item in
                    guard case .success(let m) = set([.leaf("one", single), .empty("e")]), let w = m.default.ring([])[0].disabled else { return false }
                    return node([.app("a.b"), item])?.disabled == "item 2: \(w)" },
                "an item's words are its single action's words, prefixed with its place")
        let first = node([.app("x y"), .url("ftp://q.org/"), .path("rel")])
        t.check(first?.disabled?.hasPrefix("item 1: ") == true, "several bad items: the first is named", first?.disabled ?? "")
        let named = node([.app("com.apple.Safari"), .app("com.secret-vendor has-space")])
        t.check(named?.disabled?.contains("secret") == false, "the words never quote a bundle id")
        t.check(node([.app("com.apple.Safari"), .url("https://x.org/"), .path("/Users/Shared"), .path("/Users/someone/report.pdf")])?.disabled == nil,
                "valid app, url and paths load enabled")
        let c = node(good)
        t.check(c?.compareScope == CompareScope.none && c?.reversibility == .reversible && c?.live == [.always] && c?.sector == 0,
                "on the root ring: reversible (no placement rule), scope none, always live (each item is checked as it fires)")
    }

    // MARK: Hostile sizes: lengths reject the file, as openURL's and openFile's do

    static func sizes(_ t: Checker) {
        t.section("docs/19 §9: a URL item over 2048 bytes or a path item over 1024 rejects the file (as openURL and openFile); at the limit it loads")
        let url2048 = "https://x.org/" + String(repeating: "a", count: 2048 - 14)
        let path1024 = "/" + String(repeating: "a", count: 1023)
        t.check(url2048.utf8.count == 2048 && path1024.utf8.count == 1024 && node([.url(url2048), .path(path1024)])?.disabled == nil,
                "a 2048-byte URL and a 1024-byte path load")
        for (name, items, want) in [("a 2049-byte URL", [SetItem.app("a.b"), .url(url2048 + "a")], "default: URL of item 2 of s over 2048 bytes"),
                                    ("a 1025-byte path", [.path(path1024 + "a"), .app("a.b")], "default: path of item 1 of s over 1024 bytes"),
                                    ("a 200 KB URL", [.app("a.b"), .url("https://x.org/" + String(repeating: "b", count: 200_000))], "default: URL of item 2 of s over 2048 bytes")] {
            guard case .failure(let r) = MenuSet.compile(MenuFile(menus: ["default": MenuRing([.leaf("s", .openSet(items)), .empty("e")])]), home: home) else {
                t.check(false, "\(name): the file is rejected"); continue
            }
            t.check(r.reasons.contains(want), "\(name): the file is rejected, \"\(want)\"", r.reasons.joined(separator: " | "))
        }
        guard case .failure(let r) = CompiledMenu.compile(MenuTree(menu: MenuRing([.leaf("s", .openSet([.app("a.b"), .path(path1024 + "a")])), .empty("e")]))) else {
            t.check(false, "the schema 1 compile rejects a long path too"); return
        }
        t.check(r.reasons == ["menu: path of item 2 of s over 1024 bytes"], "the schema 1 compile rejects it in the same words", r.reasons.joined(separator: " | "))
        let tilde = "~/" + String(repeating: "a", count: 1024 - home.utf8.count)   // expanded: home + "/" + rest = 1025 bytes
        guard case .failure(let r2) = MenuSet.compile(MenuFile(menus: ["default": MenuRing([.leaf("s", .openSet([.app("a.b"), .path(tilde)])), .empty("e")])]), home: home) else {
            t.check(false, "a ~/ path over 1024 bytes once expanded rejects the file"); return
        }
        t.check(tilde.utf8.count < 1024 && r2.reasons == ["default: path of item 2 of s over 1024 bytes"],
                "the limit is on the expanded path (home + rest), as openFile's", r2.reasons.joined(separator: " | "))
    }

    // MARK: Loader paths and nesting

    static func loaders(_ t: Checker) {
        t.section("docs/19 §9: ~/ items expand with the home in Tacquin's loader (schema 1 and 2 files); the schema 1 compile and no home leave them disabled")
        let items: [SetItem] = [.app("com.apple.dt.Xcode"), .path("~/Dev/project"), .path("/Users/Shared")]
        let expanded: [SetItem] = [.app("com.apple.dt.Xcode"), .path("/Users/someone/Dev/project"), .path("/Users/Shared")]
        t.check(node(items)?.action == .openSet(expanded), "MenuSet.compile with a home: ~/Dev/project becomes /Users/someone/Dev/project")
        t.check(node(items, home: "")?.disabled == "item 2: the path is not absolute", "no home (a replay): disabled, not absolute", node(items, home: "")?.disabled ?? "")
        t.check(node([.app("a.b"), .path("~")])?.disabled == "item 2: the path is not absolute"
                && node([.app("a.b"), .path("~other/x")])?.disabled == "item 2: the path is not absolute",
                "only ~/ expands (not ~ alone or ~user)")
        let one = try? CompiledMenu.compile(MenuTree(menu: MenuRing([.leaf("s", .openSet(items)), .empty("e")]))).get()
        t.check(one?.ring([])[0].disabled == "item 2: the path is not absolute", "the schema 1 compile never expands ~/: disabled", one?.ring([])[0].disabled ?? "")
        let one1 = try? CompiledMenu.compile(MenuTree(menu: MenuRing([.leaf("s", .openSet(good)), .empty("e")]))).get()
        t.check(one1?.ring([])[0].disabled == nil && one1?.ring([])[0].action == .openSet(good), "the schema 1 compile loads absolute items")
        let v1 = Data(#"{"schema":1,"menu":{"nodes":[{"id":"s","kind":"leaf","action":{"type":"openSet","items":[{"app":"com.apple.dt.Xcode"},{"path":"~/Dev/project"},{"path":"/Users/Shared"}]}},{"id":"e","kind":"empty"}]}}"#.utf8)
        let v2 = file(#"[{"app":"com.apple.dt.Xcode"},{"path":"~/Dev/project"},{"path":"/Users/Shared"}]"#)
        for (name, d) in [("a schema 1 file", v1), ("a schema 2 file", v2)] {
            guard case .success(let v) = MenuStore.decode(d, home: home) else { t.check(false, "\(name) loads"); continue }
            t.check(v.compiled.ring([])[0].action == .openSet(expanded) && v.compiled.disabledCount == 0, "\(name) through Tacquin's loader: loads, ~/ expanded")
        }

        // Nesting: an openSet adds two brackets (items [, item {); at maxDepth in a schema 2 file it still passes the pre-scan.
        func ring(_ d: Int) -> MenuRing {
            d == CompiledMenu.maxDepth ? MenuRing([.leaf("s\(d)", .openSet(good)), .empty("e\(d)")])
                : MenuRing([MenuNode(id: "b\(d)", kind: .branch, ring: ring(d + 1)), .empty("e\(d)")])
        }
        let deep = (try? JSONEncoder().encode(MenuFile(menus: ["default": ring(1)]))) ?? Data()
        let path = Array(repeating: 0, count: CompiledMenu.maxDepth - 1)
        guard case .success(let v) = MenuStore.decode(deep, home: home) else { t.check(false, "a set at depth 8 loads"); return }
        t.check(!MenuStore.nestingExceeds(deep, limit: 29) && MenuStore.nestingExceeds(deep, limit: 28) && MenuStore.maxNesting >= 29
                && v.compiled.ring(path)[0].action == .openSet(good),
                "a set at depth 8 of a schema 2 file passes the nesting pre-scan (29 of \(MenuStore.maxNesting)) and loads")
    }

    // MARK: The reducer

    static func reducer(_ t: Checker) {
        t.section("docs/19 §9: a click fires openSet with its items at once (scope none, no re-resolve) and closes; the HUD shows .apps, \"Set\" or the label")
        let ring = MenuRing([.leaf("set", .openSet(good)), .leaf("work", .openSet(good), label: "Work"), .leaf("dock-1", .openApp(dock: 1)), .empty("e")])
        guard let menu = try? CompiledMenu.compile(MenuTree(menu: ring)).get() else { t.check(false, "compiles"); return }
        var x = MenuNTests.opened(menu)
        let model = RingModel.make(x.s, pinNames: Trace.names)
        t.check(model?.slots.prefix(2).map(\.title) == ["Set", "Work"] && model?.slots.prefix(2).allSatisfy { $0.slot == .apps && $0.liveness == .live } == true,
                "an unlabelled set is titled \"Set\", a labelled one by its label; both show the apps symbol, live",
                "\(String(describing: model?.slots.map(\.title)))")
        let before = x.s
        let fx = x.click(sector: 0, at: 10.5)
        let asked = fx.contains { if case .reResolve = $0 { return true } else { return false } }
        let pick = Pick.from(before: before, effects: fx, eventTime: 10.5)
        t.check(fired(fx) == .openSet(items: good) && !asked && hidden(fx) == .fired && x.s.hud == nil,
                "N fires openSet with the three items in order, without a re-resolve, and closes", "\(fx)")
        t.check(pick?.slot == .apps && pick?.fields["verb"] as? String == "openSet" && pick?.fields["slot"] as? String == "apps",
                "the pick record names the verb openSet and the slot apps")
        var objectless = MenuNTests.opened(menu, object: ObjectSnapshot.unreadable(.timeout))
        t.check(fired(objectless.click(sector: 0, at: 10.5)) == .openSet(items: good), "it needs no object: fires over an unreadable one too")
    }

    // MARK: Replay

    static func replay(_ t: Checker) {
        t.section("docs/19 §9: a session with a menu holding a set replays from its records (menuChanged and all) to the same fire")
        let f = MenuFile(menus: ["default": MenuRing([.leaf("set", .openSet(good)), .leaf("dock-1", .openApp(dock: 1))])])
        guard case .success(let m) = ValidatedMenu.compile(f, home: home) else { t.check(false, "compiles"); return }
        var x = Session(ShellState(config: F.config))
        x.send(.accessibilityChanged(granted: true), at: 1)
        x.send(.pinsChanged(F.pins()), at: 2)
        x.send(.menuChanged(m), at: 3)
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        let live = x.click(sector: 0, at: 10.5)
        let data = (try? JSONEncoder().encode(x.records)) ?? Data()
        let back = (try? JSONDecoder().decode([ShellRecord].self, from: data)) ?? []
        let steps = ShellReducer.run(ShellState(config: F.config), back)
        t.check(back == x.records && steps.last?.effects == live && fired(live) == .openSet(items: good),
                "the records decode equal (the menu compiled again), and the replay fires the same set", "\(back.count) of \(x.records.count)")
        // A replay compiles with no home (ValidatedMenu's shortcut), so a ~/ item loads disabled there, as openFile's does.
        let tf = MenuFile(menus: ["default": MenuRing([.leaf("set", .openSet([.app("a.b"), .path("~/x")])), .leaf("dock-1", .openApp(dock: 1))])])
        let tm = try? ValidatedMenu.compile(tf, home: home).get()
        let tback = tm.flatMap { try? JSONDecoder().decode(ValidatedMenu.self, from: (try? JSONEncoder().encode($0)) ?? Data()) }
        t.check(tm?.compiled.ring([])[0].disabled == nil && tback?.compiled.ring([])[0].disabled == "item 2: the path is not absolute",
                "a ~/ item: enabled live, disabled in a replay (no home there)")
    }

    // MARK: Privacy

    @MainActor
    static func privacy(_ t: Checker) {
        t.section("docs/19 §9 privacy: no item value in a printed state, an effect's print, a pick, a record, a title or the open_set record")
        let secret: [SetItem] = [.app("com.secretvendor.secretapp"), .url("https://secret.example/secret-path"), .path("/Users/someone/secret-plans.txt")]
        guard let menu = try? CompiledMenu.compile(MenuTree(menu: MenuRing([.leaf("s", .openSet(secret)), .empty("e")]))).get() else {
            t.check(false, "the privacy fixture compiles"); return
        }
        var x = MenuNTests.opened(menu)
        let titles = RingModel.make(x.s, pinNames: Trace.names)?.slots.map(\.title) ?? ["?"]
        let before = x.s
        let fx = x.click(sector: 0, at: 10.5)
        let a = fired(fx)
        let pick = Pick.from(before: before, effects: fx, eventTime: 10.5)
        var dumped = ""
        dump(before, to: &dumped)
        if let a { dump(a, to: &dumped) }
        let record = ActionExecutor.setRecord(items: 3, opened: 2)
        let texts = (pick.map { $0.fields.values.map { "\($0)" } } ?? ["?"]) + titles
            + ["\(fx)", "\(before)", "\(x.s)", String(reflecting: before), String(reflecting: a as Any), "\(String(describing: a))", dumped,
               "\(secret)", String(reflecting: secret), "\(record)", Pick.verbName(a ?? .openPin(bundleID: "")), ClipRingTests.json(x.records)]
        t.check(a == .openSet(items: secret) && !texts.contains { $0.contains("secret") },
                "the fire carries the items; prints, reflections, dumps, pick fields, titles, records and the open_set record carry none",
                texts.filter { $0.contains("secret") }.map { String($0.prefix(120)) }.joined(separator: " | "))
        t.check("\(secret)" == "[<app item>, <url item>, <path item>]" && NSDictionary(dictionary: record) == NSDictionary(dictionary: ["type": "open_set", "items": 3, "opened": 2]),
                "an item prints as its kind; the record is {\"type\":\"open_set\",\"items\":3,\"opened\":2}", "\(secret) \(record)")
        // Stated, not hidden: like openURL's and openFile's, the effect's JSON keeps the values (no code writes effects at run time).
        t.check(ClipRingTests.json(fx).contains("secret-plans"), "the fire effect's JSON keeps the values, as openURL's and openFile's do")
    }

    // MARK: The schedule, on a fake clock

    final class Fake: @unchecked Sendable {
        var t = 0.0
        var starts: [(Int, Double)] = []
        var done: Int?
        var doneCalls = 0
    }

    static func fake(_ n: Int, cost: Double = 0, result: @escaping @Sendable (Int) -> Bool? = { _ in true }) -> Fake {
        let f = Fake()
        SetRun.start(n, stagger: 0.15, budget: 5, now: { f.t }, after: { d, go in f.t += d; go() },
                     open: { i in f.starts.append((i, f.t)); f.t += cost; return result(i) },
                     done: { f.done = $0; f.doneCalls += 1 })
        return f
    }

    static func near(_ a: [Double], _ b: [Double]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) < 1e-9 } }

    @MainActor
    static func schedule(_ t: Checker) {
        t.section("docs/19 §9: items open in order, 150 ms apart; a failed one is skipped and the rest go on; stop ends it; nothing starts after 5 s")
        let all = fake(4)
        t.check(all.starts.map { $0.0 } == [0, 1, 2, 3] && near(all.starts.map { $0.1 }, [0, 0.15, 0.3, 0.45]) && all.done == 4 && all.doneCalls == 1,
                "4 items: in order at 0, 150, 300, 450 ms; done once with 4 opened", "\(all.starts) \(String(describing: all.done))")
        let skip = fake(4) { $0 != 1 }
        t.check(skip.starts.map { $0.0 } == [0, 1, 2, 3] && skip.done == 3, "item 2 fails: skipped, items 3 and 4 still open; 3 opened", "\(String(describing: skip.done))")
        let none = fake(3) { _ in false }
        t.check(none.starts.count == 3 && none.done == 0, "every item fails: each is tried, 0 opened, no alert")
        let stop = fake(5) { $0 == 2 ? nil : true }
        t.check(stop.starts.map { $0.0 } == [0, 1, 2] && stop.done == 2 && stop.doneCalls == 1, "a finished run (nil) stops: no item after it starts", "\(stop.starts)")
        // Each open takes 2 s: items start at 0, 2.15, 4.3; the fourth would start at 6.45, past the 5 s budget.
        let slow = fake(8, cost: 2)
        t.check(slow.starts.map { $0.0 } == [0, 1, 2] && near(slow.starts.map { $0.1 }, [0, 2.15, 4.3]) && slow.done == 3,
                "slow opens: nothing starts once 5 s have passed since the pick (3 of 8 started)", "\(slow.starts)")
        let empty = fake(0)
        t.check(empty.starts.isEmpty && empty.done == 0 && empty.doneCalls == 1, "no items: done at once with 0")
        t.check(ActionExecutor.setStagger == 0.15 && ActionExecutor.setBudget == 5, "the app's stagger is 150 ms and its budget 5 s")
    }

    // MARK: The executor (nothing opens here)

    final class Box { var asked: [Double] = []; var done: Int?; var errors = 0 }

    @MainActor
    static func executor(_ t: Checker) {
        t.section("docs/19 §9: the executor: dry schedules nothing; the real path, on its own queue, skips refused items and reports on Main")
        let items: [SetItem] = [.url("ftp://x.invalid/"), .path("/nonexistent/tacquin-selftest/run.command"), .invalid]
        let a = Action.openSet(items: items)
        let dry = Box()
        let o = ActionExecutor.openSet(a, dry: true, live: { dry.asked.append(0); return true }, onError: { dry.errors += 1 }) { dry.done = $0 }
        spin(until: { dry.done != nil }, seconds: 0.4)
        t.check(o == .notExecuted && dry.asked.isEmpty && dry.done == nil && !EffectPolicy.executes(a, dry: true) && EffectPolicy.drops(.fire(a), flags: DebugFlags(), dry: true)
                && ObjectVerb(a) == nil && Pick.verbName(a) == "openSet",
                "dry: not executed, nothing scheduled, nothing asked; not an object verb; verb openSet")
        t.check(ActionExecutor.openSet(.openURL("https://x.org/"), dry: false, live: { true }, onError: {}) { _ in } == .notExecuted,
                "any other action: not executed")
        // The real path: every item is refused by its own check before any open (VerbGuard), so nothing opens.
        let real = Box()
        let t0 = MachClock.now()
        let r = ActionExecutor.openSet(a, dry: false, live: { real.asked.append(MachClock.now() - t0); return true }, onError: { real.errors += 1 }) { real.done = $0 }
        spin(until: { real.done != nil }, seconds: 3)
        let gaps = zip(real.asked.dropFirst(), real.asked).map { $0 - $1 }
        t.check(r == .requested && real.done == 0 && real.asked.count == 3 && gaps.allSatisfy { $0 >= 0.14 } && real.errors == 0,
                "3 refused items: each tried in turn about 150 ms apart (on the set's queue), 0 opened, done on Main", "\(real.asked) \(String(describing: real.done))")
        let gone = Box()
        _ = ActionExecutor.openSet(a, dry: false, live: { gone.asked.append(0); return false }, onError: {}) { gone.done = $0 }
        spin(until: { gone.done != nil }, seconds: 2)
        t.check(gone.asked.count == 1 && gone.done == 0, "a finished run: asked once, nothing more starts")
    }

    /// Runs Main's run loop (the set's queue hands each open to Main) until `done` or the time is up.
    @MainActor
    static func spin(until done: () -> Bool, seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }

    // MARK: The config app's editor

    static func configEditor(_ t: Checker) {
        t.section("docs/19 §9: Tacquin Config: several things at once go on the root ring; the validator's words refuse a bad item")
        let at = Place("default"), start = MenuDoc.builtin(home: home)
        var e = Editor(start)
        let items: [SetItem] = [.app("com.apple.Safari"), .url("https://example.com/"), .path("~/Documents")]
        t.check(e.perform([.action(at, 3, .openSet(items))]) == nil && e.ring?.slots[3].title == "Set" && e.doc.simpleItems(at: at, [:])[3].choice == .several
                && e.doc.simpleItems(at: at, [:])[3].action == .openSet(items), "a set applies on the root ring, titled Set, and shows as that choice with the same items")
        for (bad, words) in [([.app("has space"), .url("https://example.com/")], "item 1: bundle id is not 1-255 of [A-Za-z0-9.-_]"),
                             ([.app("com.apple.Safari"), .path("/Applications/Safari.app")], "item 2: a .app is a launcher type"),
                             ([.app("com.apple.Safari")], "a set holds 2 to 8 items, not 1")] as [([SetItem], String)] {
            let before = e.doc, why = e.perform([.action(at, 3, .openSet(bad))])
            t.check(why?.text.contains(words) == true && e.doc == before, "refused, nothing changed: \(words)", why?.text ?? "accepted")
        }
    }

    // MARK: The shared example

    static func example(_ t: Checker) {
        t.section("docs/19 §9: examples/menu-workspace.json loads in Tacquin's own loader with no disabled node: Work ▸ holds two sets and a single open")
        let data = MenuSetTests.repoFile("examples/menu-workspace.json") ?? Data()
        guard case .success(let v) = MenuStore.decode(data, home: home) else { t.check(false, "examples/menu-workspace.json loads", "\(data.count) bytes"); return }
        let m = v.compiled
        let work = m.ring([0])
        let sets = work.compactMap { n -> [SetItem]? in if case .openSet(let s)? = n.action { return s } else { return nil } }
        let singles = work.filter { if case .openSet? = $0.action { return false } else { return $0.action != nil } }
        t.check(m.disabledCount == 0 && m.ring([])[0].label == "Work" && m.ring([])[0].id == "work" && sets.count == 2 && singles.count == 1
                && sets.allSatisfy { (2...8).contains($0.count) },
                "it loads with no disabled node; Work ▸ (N) holds two sets and one single open", "\(m.disabledCount) disabled, \(work.map(\.id))")
        t.check(sets.joined().contains(.path("/Users/someone/Documents")), "its ~/ paths expand with the home")
    }
}

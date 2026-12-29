// docs/19 §5 row P1: schema 2, pure. MenuFile (decodes 1 and 2), migrate1to2, MenuSet and the §3 validator rules, one
// fixture per rule; the schema 1 golden and examples through the migration; the sample per-app file; truncation at
// every byte. No reducer steps (nothing is wired), so the M3 trace cannot move; registered after it anyway.
// SAFETY: pure values only. The repo's examples/ files are read, never written; no file under ~/Library is touched.
import Foundation
import ShellCore

enum MenuSetTests {
    static func run(_ t: Checker) {
        migration(t)
        sample(t)
        envelope(t)
        appRows(t)
        dial(t)
        sharedRings(t)
        grades(t)
        limits(t)
        homeFolder(t)
        truncation(t)
    }

    // MARK: Fixtures

    static let home = "/Users/someone"
    static let two: [MenuNode] = [.leaf("a", .hide), .leaf("b", .hide)]

    static func decode(_ s: String) -> MenuFile? { try? JSONDecoder().decode(MenuFile.self, from: Data(s.utf8)) }
    static func set(_ f: MenuFile?, home: String = home) -> MenuSet? { f.flatMap { try? MenuSet.compile($0, home: home).get() } }
    /// The file-grade reasons, or nil when the file compiles.
    static func rejected(_ f: MenuFile?) -> [String]? {
        guard let f, case .failure(let r) = MenuSet.compile(f, home: home) else { return nil }
        return r.reasons
    }
    static func file(_ menus: [String: [MenuNode]], apps: [MenuAppRow] = [], rings: [String: [MenuNode]] = [:],
                     clipboard: MenuClipboard? = nil) -> MenuFile {
        MenuFile(menus: menus.mapValues(MenuRing.init), apps: apps, rings: rings.mapValues(MenuRing.init), clipboard: clipboard)
    }
    static func uses(_ id: String, _ ring: String, label: String? = nil) -> MenuNode {
        MenuNode(id: id, kind: .branch, label: label, use: ring)
    }
    static func repoFile(_ name: String) -> Data? {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return FileManager.default.contents(atPath: repo.appendingPathComponent(name).path)
    }

    /// docs/19 §3, the sample per-app file, verbatim (shipped as examples/menu-per-app.json in P3, not here).
    static let sampleJSON = """
    { "schema": 2, "revision": 1, "writer": "hand (examples/menu-per-app.json)",
      "apps": [
        { "bundleID": "com.apple.dt.Xcode", "menu": "dev" },
        { "bundleID": "com.microsoft.VSCode", "menu": "dev" },
        { "prefix": "com.jetbrains.", "menu": "dev" },
        { "bundleID": "com.apple.Safari", "menu": "web" },
        { "bundleID": "com.google.Chrome", "menu": "web" },
        { "bundleID": "org.mozilla.firefox", "menu": "web" } ],
      "rings": {
        "windows": { "nodes": [
          { "id": "win-1", "kind": "leaf", "action": { "type": "raiseWindow", "index": 1 } },
          { "id": "win-2", "kind": "leaf", "action": { "type": "raiseWindow", "index": 2 } },
          { "id": "win-3", "kind": "leaf", "action": { "type": "raiseWindow", "index": 3 } },
          { "id": "win-4", "kind": "leaf", "action": { "type": "raiseWindow", "index": 4 } },
          { "id": "win-5", "kind": "leaf", "action": { "type": "raiseWindow", "index": 5 } },
          { "id": "win-6", "kind": "leaf", "action": { "type": "raiseWindow", "index": 6 } } ] },
        "more": { "nodes": [
          { "id": "reveal", "kind": "leaf", "label": "Reveal", "action": { "type": "reveal" } },
          { "id": "more-1", "kind": "empty" },
          { "id": "quit", "kind": "leaf", "label": "Quit", "action": { "type": "quit" } },
          { "id": "more-3", "kind": "empty" } ] } },
      "menus": {
        "default": { "nodes": [
          { "id": "windows", "kind": "branch", "label": "Windows", "use": "windows" },
          { "id": "dock-1", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 1 } } },
          { "id": "dock-2", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 2 } } },
          { "id": "hide", "kind": "leaf", "label": "Hide", "action": { "type": "hide" } },
          { "id": "dock-3", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 3 } } },
          { "id": "more", "kind": "branch", "label": "More", "use": "more" } ] },
        "dev": { "nodes": [
          { "id": "windows", "kind": "branch", "label": "Windows", "use": "windows" },
          { "id": "simulator", "kind": "leaf", "action": { "type": "openApp", "app": { "bundleID": "com.apple.iphonesimulator" } } },
          { "id": "terminal", "kind": "leaf", "action": { "type": "openApp", "app": { "bundleID": "com.apple.Terminal" } } },
          { "id": "docs", "kind": "branch", "label": "Docs", "ring": { "nodes": [
            { "id": "swift-docs", "kind": "leaf", "label": "Swift", "action": { "type": "openURL", "url": "https://www.swift.org/documentation/" } },
            { "id": "apple-docs", "kind": "leaf", "label": "Apple Docs", "action": { "type": "openURL", "url": "https://developer.apple.com/documentation/" } },
            { "id": "forums", "kind": "leaf", "label": "Swift Forums", "action": { "type": "openURL", "url": "https://forums.swift.org/" } },
            { "id": "hig", "kind": "leaf", "label": "HIG", "action": { "type": "openURL", "url": "https://developer.apple.com/design/human-interface-guidelines/" } } ] } },
          { "id": "tools", "kind": "branch", "label": "Tools", "ring": { "nodes": [
            { "id": "instruments", "kind": "leaf", "action": { "type": "openApp", "app": { "bundleID": "com.apple.dt.Instruments" } } },
            { "id": "console", "kind": "leaf", "action": { "type": "openApp", "app": { "bundleID": "com.apple.Console" } } },
            { "id": "activity", "kind": "leaf", "action": { "type": "openApp", "app": { "bundleID": "com.apple.ActivityMonitor" } } },
            { "id": "filemerge", "kind": "leaf", "action": { "type": "openApp", "app": { "bundleID": "com.apple.FileMerge" } } } ] } },
          { "id": "more", "kind": "branch", "label": "More", "use": "more" } ] },
        "web": { "nodes": [
          { "id": "windows", "kind": "branch", "label": "Windows", "use": "windows" },
          { "id": "search", "kind": "branch", "label": "Look up", "ring": { "nodes": [
            { "id": "ddg", "kind": "leaf", "label": "Search", "action": { "type": "openURL", "url": "https://duckduckgo.com/" } },
            { "id": "wikipedia", "kind": "leaf", "label": "Wikipedia", "action": { "type": "openURL", "url": "https://www.wikipedia.org/" } },
            { "id": "maps", "kind": "leaf", "label": "Maps", "action": { "type": "openURL", "url": "https://maps.apple.com/" } },
            { "id": "archive", "kind": "leaf", "label": "Archive", "action": { "type": "openURL", "url": "https://web.archive.org/" } } ] } },
          { "id": "notes", "kind": "leaf", "action": { "type": "openApp", "app": { "bundleID": "com.apple.Notes" } } },
          { "id": "hide", "kind": "leaf", "label": "Hide", "action": { "type": "hide" } },
          { "id": "mail", "kind": "leaf", "action": { "type": "openApp", "app": { "bundleID": "com.apple.mail" } } },
          { "id": "more", "kind": "branch", "label": "More", "use": "more" } ] } } }
    """

    // MARK: Schema 1

    static func migration(_ t: Checker) {
        t.section("P1: schema 1 through migrate1to2 (docs/19 §3): menus.default = menu, nothing else; same CompiledMenu")
        let g = decode(MenuTests.golden)
        t.check(g == MenuFile.migrate1to2(.builtin)
                && g == MenuFile(schema: 2, revision: 0, writer: "builtin", menus: ["default": MenuTree.builtin.menu]),
                "the golden file decodes as MenuFile to migrate1to2(builtin): schema 2, revision and writer kept, no apps, rings or clipboard")
        let s = set(g)
        t.check(s?.default == CompiledMenu.builtin && s?.menus.keys.sorted() == ["default"] && s?.dropped == [:]
                && s?.menu(for: "com.apple.Safari").key == "default" && s?.menu(for: nil).menu == CompiledMenu.builtin,
                "the golden file compiles to a MenuSet whose default equals CompiledMenu.builtin; every app gets it")

        // Differential: every schema 1 fixture gives the old compile's verdict and menu through the migration.
        var trees: [(String, MenuTree?)] = [("builtin", .builtin)]
        for name in ["examples/menu-6-4.json", "examples/menu-apps.json"] {
            trees.append((name, repoFile(name).flatMap { try? JSONDecoder().decode(MenuTree.self, from: $0) }))
        }
        let more: (Int) -> [MenuNode] = { q in
            (0..<8).map { $0 == 0 ? .leaf("reveal", .reveal) : $0 == q ? .leaf("quit", .quit) : .empty("more-\($0)") }
        }
        trees += [("chain 3", MenuTests.chain(3)), ("chain 8", MenuTests.chain(8)), ("chain 9", MenuTests.chain(9)),
                  ("512 nodes", MenuTests.big(extra: false)), ("514 nodes", MenuTests.big(extra: true)),
                  ("quit at W under W", MenuTests.withMore(more(6))), ("quit at S under W", MenuTests.withMore(more(4))),
                  ("root of 1", MenuTests.tree([.leaf("a", .hide)])),
                  ("duplicate id", MenuTests.tree([.branch("br", two), .leaf("a", .hide)])),
                  ("id 65", MenuTests.tree([.leaf(String(repeating: "a", count: 65), .hide), .leaf("b", .hide)])),
                  ("label 41", MenuTests.tree([.leaf("a", .hide, label: String(repeating: "x", count: 41)), .leaf("b", .hide)])),
                  ("dock 13, branch without a ring", MenuTests.tree([.leaf("a", .openApp(dock: 13)), MenuNode(id: "b", kind: .branch)]))]
        for (name, tr) in trees {
            guard let tr else { t.check(false, "schema 1 fixture \(name) decodes"); continue }
            let old = try? CompiledMenu.compile(tr).get()
            let new = set(MenuFile.migrate1to2(tr))?.default
            t.check(old == new && (name.hasPrefix("examples") ? old != nil : true),
                    "schema 1 \(name): \(old == nil ? "rejected" : "accepted") the same, and the same CompiledMenu, through the migration")
        }
        for name in ["examples/menu-6-4.json", "examples/menu-apps.json"] {
            let d = repoFile(name) ?? Data()
            let viaFile = try? JSONDecoder().decode(MenuFile.self, from: d)
            let viaTree = (try? JSONDecoder().decode(MenuTree.self, from: d)).map(MenuFile.migrate1to2)
            t.check(viaFile != nil && viaFile == viaTree, "\(name) decodes as MenuFile to the migration of its MenuTree")
        }
        let enc = JSONEncoder()
        let back = set(decode(sampleJSON)) != nil ? (try? enc.encode(decode(sampleJSON)!)).flatMap { try? JSONDecoder().decode(MenuFile.self, from: $0) } : nil
        t.check(back != nil && back == decode(sampleJSON), "a schema 2 file encodes and decodes back to itself")
    }

    // MARK: The sample

    static func sample(_ t: Checker) {
        t.section("P1: the sample per-app file of docs/19 §3 loads with no disabled node")
        guard let s = set(decode(sampleJSON)) else {
            t.check(false, "the sample file compiles", rejected(decode(sampleJSON))?.joined(separator: "; ") ?? "does not decode")
            return
        }
        t.check(s.menus.keys.sorted() == ["default", "dev", "web"] && s.dropped.isEmpty
                && s.menus.values.allSatisfy { $0.disabledCount == 0 },
                "three menus, none dropped, no disabled node in any",
                s.menus.map { "\($0.key): \($0.value.rings.values.joined().filter { $0.disabled != nil }.map { "\($0.id) \($0.disabled!)" })" }.joined(separator: "; "))
        let picks = [("com.apple.dt.Xcode", "dev"), ("com.jetbrains.intellij", "dev"), ("com.apple.Safari", "web"),
                     ("org.mozilla.firefox", "web"), ("com.apple.finder", "default"), ("com.jetbrains", "default")]
        t.check(picks.allSatisfy { s.menu(for: $0.0).key == $0.1 } && s.menu(for: nil).key == "default",
                "Xcode and a JetBrains app get dev, Safari and Firefox web, Finder, an unmapped id and no app default")
        let quits = ["default", "dev", "web"].compactMap { s.menus[$0]?.ring([5]).first { $0.id == "quit" } }
        t.check(quits.count == 3 && quits.allSatisfy { $0.disabled == nil && $0.reversibility == .irreversible && $0.sector == 2 }
                && s.menus.values.allSatisfy { $0.ring([]).count == 6 && $0.ring([0]).count == 6 && $0.ring([5]).count == 4 },
                "the shared More (4) under slot 5 of 6 in each menu: Quit at slot 2 loads, irreversible; Windows (6) at slot 0")
    }

    // MARK: Envelope

    static func envelope(_ t: Checker) {
        t.section("P1: envelope (docs/19 §3): schema, menus, optional apps, rings and clipboard; names are ids")
        let three = decode(#"{"schema":3,"menus":"whatever","future":[1]}"#)
        t.check(three?.schema == 3 && rejected(three)?.first?.contains("schema 3") == true
                && rejected(decode(#"{"schema":0,"menus":{}}"#)) != nil && decode(#"{"menus":{}}"#) == nil,
                "schema 3 decodes by its number only and is rejected; schema 0 rejected; no schema fails the decode")
        let minimal = decode(#"{"schema":2,"menus":{"default":{"nodes":[{"id":"a","kind":"leaf","action":{"type":"hide"}},{"id":"b","kind":"empty"}]}},"unknown":{"x":1}}"#)
        t.check(set(minimal)?.default.ring([]).map(\.id) == ["a", "b"] && minimal?.apps == [] && minimal?.rings == [:] && minimal?.clipboard == nil,
                "menus alone is a whole schema 2 file; unknown keys are ignored")
        let noMenus = decode(#"{"schema":2,"apps":[]}"#)
        let badApps = decode(#"{"schema":2,"menus":{},"apps":{"bundleID":"x"}}"#)
        let schema1Shape = decode(#"{"schema":2,"menu":{"nodes":[{"id":"a","kind":"empty"},{"id":"b","kind":"empty"}]}}"#)
        let twiceNamed = decode(#"{"schema":2,"menus":{"default":{"nodes":[{"id":"a","kind":"empty"},{"id":"b","kind":"empty"}]},"default":{"nodes":[{"id":"c","kind":"empty"},{"id":"d","kind":"empty"}]}}}"#)
        t.check((twiceNamed?.menus.count ?? 1) == 1,
                "a menu named twice in the JSON never gives two menus (Foundation here: \(twiceNamed == nil ? "the decode fails" : "keeps one"))")
        let strayRing = set(file(["default": two, "x": [MenuNode(id: "l", kind: .leaf, action: .hide, ring: MenuRing([uses("u", "pair"), .leaf("v", .hide)])),
                                                       uses("w", "pair")]], rings: ["pair": [.leaf("p1", .hide), .leaf("p2", .hide)]]))
        t.check(strayRing?.menus["x"]?.ring([1]).count == 2 && strayRing?.dropped.isEmpty == true,
                "a leaf's stray ring is never read, so a use inside it does not count against the menu's one use of a ring")
        t.check(noMenus == nil && badApps == nil && schema1Shape == nil,
                "schema 2 without menus, a schema 1 body labelled 2, and apps of the wrong JSON type fail the decode")
        let names: [(String, MenuFile)] = [
            ("menu name with a capital", file(["default": two, "Dev": two])),
            ("menu name with a slash", file(["default": two, "a/b": two])),
            ("menu name of 65 characters", file([String(repeating: "m", count: 65): two])),
            ("empty menu name", file(["": two])),
            ("shared ring name with a space", file(["default": two], rings: ["my ring": two])),
        ]
        for (name, f) in names { t.check(rejected(f) != nil, "rejected: \(name)") }
        t.check(rejected(file([String(repeating: "m", count: 64): two, "default": two], rings: ["r-1": two])) == nil,
                "accepted: a menu name of 64 and a ring name of [a-z0-9-]")

        let tuning = MenuClipboard(excludeApps: ["com.example.Vault", "org.example.keys"], maxItems: 5, maxAgeHours: 1.5)
        t.check(set(file(["default": two], clipboard: tuning))?.clipboard == tuning,
                "clipboard tuning is carried as given when its shape is good (ClipPolicy keeps the lower limits; not wired)")
        let clips: [(String, MenuClipboard)] = [
            ("maxItems 0", MenuClipboard(maxItems: 0)), ("maxItems -3", MenuClipboard(maxItems: -3)),
            ("maxAgeHours 0", MenuClipboard(maxAgeHours: 0)), ("maxAgeHours -1", MenuClipboard(maxAgeHours: -1)),
            ("excludeApps with a space", MenuClipboard(excludeApps: ["com.example.ok", "com.bad id"])),
            ("excludeApps with an empty id", MenuClipboard(excludeApps: [""])),
        ]
        for (name, c) in clips { t.check(rejected(file(["default": two], clipboard: c)) != nil, "rejected: clipboard \(name)") }
        t.check(decode(#"{"schema":2,"menus":{},"clipboard":{"maxItems":"5"}}"#) == nil, "a clipboard value of the wrong JSON type fails the decode")
    }

    // MARK: App rows and resolution

    static func appRows(_ t: Checker) {
        t.section("P1: app rows and resolution (docs/19 §3): exact, then the longest prefix, then default")
        let menus: [String: [MenuNode]] = ["default": two, "a": two, "b": two, "c": two, "web": two]
        let rows = [MenuAppRow(prefix: "com.example.", menu: "a"), MenuAppRow(bundleID: "com.example.tools.saw", menu: "c"),
                    MenuAppRow(prefix: "com.example.tools.", menu: "b"), MenuAppRow(bundleID: "com.apple.Safari", menu: "web")]
        guard let s = set(file(menus, apps: rows)) else { t.check(false, "the row fixture compiles", rejected(file(menus, apps: rows))?.joined(separator: "; ") ?? ""); return }
        let cases: [(String?, String)] = [
            ("com.example.tools.saw", "c"), ("com.example.tools.hammer", "b"), ("com.example.other", "a"),
            ("com.example.tools", "a"), ("com.example", "default"), ("COM.APPLE.SAFARI", "web"), ("com.apple.safari", "web"),
            ("org.example.app", "default"), ("", "default"), (nil, "default"),
        ]
        t.check(cases.allSatisfy { s.menu(for: $0.0).key == $0.1 && s.menu(for: $0.0).menu == s.menus[$0.1] },
                "exact beats any prefix; the longest prefix wins; no case in bundle ids; unmapped, empty and nil get default",
                cases.map { "\($0.0 ?? "nil") -> \(s.menu(for: $0.0).key)" }.joined(separator: ", "))
        let reversed = set(file(menus, apps: rows.reversed()))
        t.check(reversed == s, "the order of the rows does not matter")
        t.check(set(file(["x": two], apps: [MenuAppRow(bundleID: "com.example.a", menu: "default")]))?.menu(for: "com.example.a").menu == CompiledMenu.builtin,
                "a row naming default in a file with no default menu gets the built-in menu")

        let bad: [(String, MenuAppRow, MenuAppRow?)] = [
            ("both bundleID and prefix", MenuAppRow(bundleID: "com.example.a", prefix: "com.example.", menu: "a"), nil),
            ("neither bundleID nor prefix", MenuAppRow(menu: "a"), nil),
            ("a bundle id with a space", MenuAppRow(bundleID: "com.example a", menu: "a"), nil),
            ("an empty bundle id", MenuAppRow(bundleID: "", menu: "a"), nil),
            ("a prefix without the final dot", MenuAppRow(prefix: "com.example", menu: "a"), nil),
            ("a prefix of one label", MenuAppRow(prefix: "com.", menu: "a"), nil),
            ("a prefix with an empty label", MenuAppRow(prefix: "com..example.", menu: "a"), nil),
            ("a prefix starting with a dot", MenuAppRow(prefix: ".com.example.", menu: "a"), nil),
            ("a prefix with a slash", MenuAppRow(prefix: "com/example.", menu: "a"), nil),
            ("a prefix with a star", MenuAppRow(prefix: "com.*.", menu: "a"), nil),
            ("a row naming a menu the file does not define", MenuAppRow(bundleID: "com.example.a", menu: "nope"), nil),
            ("a bundle id listed twice", MenuAppRow(bundleID: "com.example.a", menu: "a"), MenuAppRow(bundleID: "com.example.a", menu: "b")),
            ("a bundle id listed twice in two cases", MenuAppRow(bundleID: "com.example.A", menu: "a"), MenuAppRow(bundleID: "com.example.a", menu: "a")),
            ("two equal prefixes", MenuAppRow(prefix: "com.example.", menu: "a"), MenuAppRow(prefix: "com.Example.", menu: "b")),
        ]
        for (name, row, second) in bad {
            t.check(rejected(file(menus, apps: [row] + (second.map { [$0] } ?? []))) != nil, "file rejected: \(name)")
        }
        t.check(set(file(menus, apps: [MenuAppRow(bundleID: "com.example.", menu: "a"), MenuAppRow(prefix: "com.example.", menu: "b"),
                                       MenuAppRow(prefix: "com.my_vendor-1.", menu: "c")])) != nil,
                "accepted: the same text as a bundle id and as a prefix, and a prefix with _ and -")
    }

    // MARK: Shared rings

    static func sharedRings(_ t: Checker) {
        t.section("P1: shared rings (docs/19 §3): use instead of ring, one level, once per menu, placement at each use")
        let win: [MenuNode] = (1...6).map { .leaf("win-\($0)", .raiseWindow(index: $0)) }
        let root: (MenuNode) -> [MenuNode] = { [$0, .leaf("dock-1", .openApp(dock: 1)), .leaf("hide", .hide, label: "Hide")] }
        let viaUse = set(file(["default": root(uses("windows", "windows", label: "Windows")), "dev": root(uses("windows", "windows", label: "Windows"))],
                              rings: ["windows": win]))
        let byHand = set(file(["default": root(.branch("windows", label: "Windows", win))]))
        t.check(viaUse != nil && viaUse?.default == byHand?.default && viaUse?.menus["dev"] == byHand?.default,
                "a branch's use compiles equal to the same ring written in place, in each menu that uses it")

        let more: [MenuNode] = [.leaf("reveal", .reveal), .empty("more-1"), .leaf("quit", .quit), .empty("more-3")]
        func six(_ at: Int) -> [MenuNode] { (0..<6).map { $0 == at ? uses("more", "more") : .leaf("n\($0)", .hide) } }
        let placed = set(file(["default": six(5), "south": six(3)], rings: ["more": more]))
        let ok = placed?.default.ring([5]).first { $0.id == "quit" }, south = placed?.menus["south"]?.ring([3]).first { $0.id == "quit" }
        t.check(ok?.disabled == nil && ok?.reversibility == .irreversible && south?.disabled != nil && south?.sector == 2,
                "placement (18 §2) is checked at each place of use: Quit loads under slot 5 of 6, is disabled under slot 3 (same spot)",
                "\(ok?.disabled ?? "ok") / \(south?.disabled ?? "ok")")

        let nested = file(["default": [uses("x", "outer"), .leaf("h", .hide)]], rings: ["outer": [uses("y", "inner"), .leaf("o", .hide)], "inner": two])
        let deepNested = file(["default": two], rings: ["r": [.branch("b", [.leaf("c", .hide), uses("d", "r")]), .leaf("e", .hide)]])
        t.check(rejected(nested)?.contains { $0.contains("holds a \"use\"") } == true
                && rejected(deepNested)?.contains { $0.contains("holds a \"use\"") } == true,
                "file rejected: a shared ring holding a use, at its root or deeper (one level, so no cycles)")

        let twice = file(["default": two, "dup": [uses("x", "pair"), uses("y", "pair"), .leaf("h", .hide)]], apps: [MenuAppRow(bundleID: "com.example.a", menu: "dup")],
                         rings: ["pair": [.leaf("p1", .hide), .leaf("p2", .hide)]])
        let twiceSet = set(twice)
        t.check(twiceSet?.menus["dup"] == nil && twiceSet?.dropped["dup"]?.contains { $0.contains("used twice") } == true
                && twiceSet?.menu(for: "com.example.a").key == "default",
                "a ring used twice in one menu drops that menu (menu grade); its app gets default", twiceSet?.dropped.description ?? "rejected")
        let twiceDefault = file(["default": [uses("x", "pair"), uses("y", "pair")]], rings: ["pair": two])
        t.check(rejected(twiceDefault)?.contains { $0.contains("used twice") } == true, "file rejected: a ring used twice in the default menu")

        let unknown = set(file(["default": [uses("x", "missing"), .leaf("h", .hide)]], rings: ["pair": two]))?.default.ring([])
        let both = set(file(["default": [MenuNode(id: "x", kind: .branch, ring: MenuRing(two), use: "pair"), .leaf("h", .hide)]], rings: ["pair": [.leaf("p1", .hide), .leaf("p2", .hide)]]))
        t.check(unknown?.first?.disabled?.contains("use") == true && unknown?.first?.kind == .branch && unknown?.last?.disabled == nil
                && both?.default.ring([]).first?.disabled != nil && both?.default.ring([0]).isEmpty == true && both?.default.ring([]).last?.disabled == nil,
                "node disabled in place: a use naming no shared ring, and a branch with both ring and use; siblings load")
        let oldBoth = try? CompiledMenu.compile(MenuTests.tree([MenuNode(id: "x", kind: .branch, ring: MenuRing(two), use: "pair"), .leaf("h", .hide)])).get()
        let oldUse = try? CompiledMenu.compile(MenuTests.tree([uses("x", "pair"), .leaf("h", .hide)])).get()
        t.check(oldBoth?.ring([]).first?.disabled == nil && oldBoth?.ring([0]).count == 2 && oldUse?.ring([]).first?.disabled != nil,
                "the schema 1 compile (still the live loader's) is unchanged: ring beside use loads, use alone is a branch without a ring")
    }

    // MARK: Grades and ids

    static func grades(_ t: Checker) {
        t.section("P1: a bad menu (docs/19 §3): file grade, menu grade (dropped, apps get default), node grade; ids per menu")
        let apps = [MenuAppRow(bundleID: "com.example.bad", menu: "bad"), MenuAppRow(bundleID: "com.example.good", menu: "good")]
        let menuGrade: [(String, [MenuNode])] = [
            ("a ring of 9", [.branch("br", (0..<9).map { .leaf("n\($0)", .hide) }), .leaf("z", .hide)]),
            ("a root ring of 1", [.leaf("a", .hide)]),
            ("too deep (9 rings)", MenuTests.chain(9).menu.nodes),
            ("duplicate ids", [.branch("br", two), .leaf("a", .hide)]),
        ]
        for (name, nodes) in menuGrade {
            let s = set(file(["default": two, "good": [.leaf("g", .hide), .leaf("h", .hide)], "bad": nodes], apps: apps))
            t.check(s != nil && s?.menus["bad"] == nil && s?.dropped["bad"]?.isEmpty == false && s?.dropped["bad"]?.allSatisfy { $0.hasPrefix("bad") } == true
                    && s?.menu(for: "com.example.bad").key == "default" && s?.menu(for: "com.example.good").key == "good",
                    "dropped, not the file: a non-default menu with \(name); the reason names it; its app gets default, others keep theirs",
                    s?.dropped.description ?? (rejected(file(["default": two, "bad": nodes]))?.joined(separator: "; ") ?? ""))
            t.check(rejected(file(["default": nodes])) != nil, "file rejected: the default menu with \(name)")
        }
        let fileGrade: [(String, [MenuNode])] = [
            ("a label of 41", [.leaf("a", .hide, label: String(repeating: "x", count: 41)), .leaf("b", .hide)]),
            ("an id with a capital", [.leaf("Hide", .hide), .leaf("b", .hide)]),
            ("an id of 65", [.leaf(String(repeating: "a", count: 65), .hide), .leaf("b", .hide)]),
            ("a URL over 2048 bytes", [.leaf("a", .openURL("https://example.com/" + String(repeating: "x", count: 2030))), .leaf("b", .hide)]),
        ]
        for (name, nodes) in fileGrade {
            t.check(rejected(file(["default": two, "bad": nodes])) != nil, "file rejected: a non-default menu over a limit, \(name)")
        }
        let noDefault = set(file(["x": two], apps: [MenuAppRow(bundleID: "com.example.x", menu: "x")]))
        t.check(noDefault?.default == CompiledMenu.builtin && noDefault?.menu(for: "com.example.y").menu == CompiledMenu.builtin
                && noDefault?.menu(for: "com.example.x").key == "x" && set(file([:]))?.default == CompiledMenu.builtin,
                "no default in the file (or no menus at all): the built-in menu is the default")
        let node = set(file(["default": two, "n": [.leaf("a", .openApp(dock: 13)), .leaf("b", .hide)]]))?.menus["n"]?.ring([])
        t.check(node?.first?.disabled != nil && node?.last?.disabled == nil, "node grade unchanged: dock 13 in a non-default menu is disabled in place")
        let hideTwice = set(file(["default": [.leaf("hide", .hide), .leaf("b", .hide)], "web": [.leaf("hide", .hide), .leaf("b", .hide)]]))
        t.check(hideTwice?.menus.count == 2 && hideTwice?.dropped.isEmpty == true, "ids are per menu: two menus may both have hide")
        let clash = set(file(["default": two, "x": [uses("w", "pair"), .leaf("p1", .hide)]], rings: ["pair": [.leaf("p1", .hide), .leaf("p2", .hide)]]))
        t.check(clash?.menus["x"] == nil && clash?.dropped["x"]?.contains { $0.contains("duplicate id") } == true,
                "ids are unique within a menu after expansion: a node clashing with a placed ring's node drops the menu")
    }

    // MARK: The dial's list

    static func dial(_ t: Checker) {
        t.section("the menu dial's list (docs/menu-format.md): optional, checked like the app rows, and no trace of it in a file without one")
        func with(_ dial: [String], _ menus: [String: [MenuNode]] = ["default": two, "a": two, "b": two]) -> MenuFile { var f = file(menus); f.dial = dial; return f }
        t.check(set(with(["b", MenuSet.appKey, "default"]))?.dial == ["b", MenuSet.appKey, "default"] && set(with(["default", "a"], ["a": two]))?.dial == ["default", "a"],
                "menus of the file, default (written or not) and \"This app\", in the order given")
        let nine = Dictionary(uniqueKeysWithValues: (1...9).map { ("m\($0)", two) })
        t.check((1...8).allSatisfy { n in set(with((1...n).map { "m\($0)" }, nine)) != nil } && set(with(["a"])) != nil, "one to eight are accepted")
        let long = String(repeating: "x", count: 500)
        for (name, f) in [("none", with([])), ("nine", with((1...9).map { "m\($0)" }, nine)), ("a menu that is not there", with(["a", "nope"])), ("one twice", with(["a", "b", "a"])),
                          ("\"This app\" twice", with([MenuSet.appKey, MenuSet.appKey])), ("a name in other letters", with(["a", "this app"])), ("a very long name", with(["a", long]))] {
            let why = rejected(f)
            t.check(why?.count == 1 && why?.first.map { $0.hasPrefix("dial") && $0.count < 120 } == true, "file rejected: \(name)", "\(String(describing: why))")
        }
        t.check(rejected(with((0..<9000).map { "m\($0)" }))?.joined().count ?? .max < 120, "a list of thousands is one short reason")
        t.check(decode(#"{"schema":2,"menus":{},"dial":"default"}"#) == nil && decode(#"{"schema":2,"menus":{},"dial":[1]}"#) == nil && decode(#"{"schema":2,"menus":{},"dial":null}"#)?.dial == nil,
                "not a list of names: the file does not decode, as with any other wrong type; null is none")
        t.check(decode(#"{"schema":1,"menu":{"nodes":[]},"dial":["default"]}"#).map { $0.dial == nil } == true, "a schema 1 file has none")
        let bare = file(["default": two]), text = (try? JSONEncoder().encode(bare)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let round = (try? JSONEncoder().encode(with(["a", "default"]))).flatMap { try? JSONDecoder().decode(MenuFile.self, from: $0) }
        t.check(!text.contains("dial") && round == with(["a", "default"]), "a file without one is written without the key; one with it comes back whole", text)
    }

    // MARK: Limits

    static func limits(_ t: Checker) {
        t.section("P1: limits (docs/19 §3): 32 menus, 64 app rows, 32 shared rings; 512 nodes and depth 8 per expanded menu")
        func menus(_ n: Int) -> [String: [MenuNode]] { Dictionary(uniqueKeysWithValues: (0..<n).map { ("m\($0)", two) }) }
        func rows(_ n: Int) -> [MenuAppRow] { (0..<n).map { MenuAppRow(bundleID: "com.example.app\($0)", menu: "default") } }
        t.check(set(file(menus(32))) != nil && rejected(file(menus(33))) != nil, "32 menus accepted, 33 rejected")
        t.check(set(file(["default": two], apps: rows(64))) != nil && rejected(file(["default": two], apps: rows(65))) != nil,
                "64 app rows accepted, 65 rejected")
        t.check(set(file(["default": two], rings: menus(32))) != nil && rejected(file(["default": two], rings: menus(33))) != nil,
                "32 shared rings accepted, 33 rejected")
        var big = MenuTests.big(extra: false).menu.nodes
        t.check(set(file(["default": two, "big": big])) != nil, "an expanded menu of 512 nodes accepted")
        big[7] = uses("x", "pair")
        let over = file(["default": two, "big": big], rings: ["pair": [.leaf("p1", .hide), .leaf("p2", .hide)]])
        t.check(rejected(over)?.contains { $0.contains("514 nodes") } == true,
                "file rejected: 512 written plus a placed ring of 2 is 514 nodes (counted after expansion; any limit is file grade)")
        func chain(_ d: Int, _ inner: [MenuNode]) -> [MenuNode] { d == 1 ? inner : [.branch("c\(d)", chain(d - 1, inner)), .leaf("l\(d)", .hide)] }
        let pair = ["pair": [MenuNode.leaf("p1", .hide), .leaf("p2", .hide)]]
        let eight = set(file(["default": two, "deep": chain(7, [uses("u", "pair"), .leaf("z", .hide)])], rings: pair))
        let nine = set(file(["default": two, "deep": chain(8, [uses("u", "pair"), .leaf("z", .hide)])], rings: pair))
        t.check(eight?.menus["deep"]?.ring([0, 0, 0, 0, 0, 0, 0]).count == 2 && nine?.menus["deep"] == nil
                && nine?.dropped["deep"]?.contains { $0.contains("depth over 8") } == true,
                "a placed ring counts toward depth: 8 rings deep loads, 9 drops the menu")
    }

    // MARK: Home folder

    static func homeFolder(_ t: Checker) {
        t.section("P1: openFile paths may start with ~/ (docs/19 §3), expanded at load; .. and launchers still refused")
        func first(_ path: String, home h: String = home, shared: Bool = false) -> CompiledNode? {
            let leaf = MenuNode.leaf("f", .openFile(path: path))
            let f = shared ? file(["default": [uses("r", "files"), .leaf("h", .hide)]], rings: ["files": [leaf, .leaf("g", .hide)]])
                : file(["default": [leaf, .leaf("h", .hide)]])
            return set(f, home: h)?.default.ring(shared ? [0] : []).first
        }
        let docs = first("~/Documents/Notes"), inShared = first("~/Desktop", shared: true)
        t.check(docs?.disabled == nil && docs?.action == .openFile(path: "/Users/someone/Documents/Notes") && docs?.live == [.always]
                && inShared?.action == .openFile(path: "/Users/someone/Desktop"),
                "~/ becomes the home folder, in a menu and in a placed shared ring")
        let refused: [(String, String, String)] = [
            ("~ alone", "~", home), ("~user/", "~someone/Documents", home), ("~/..", "~/../other/Documents", home),
            ("a launcher under ~/", "~/Desktop/Tool.app", home), ("a script under ~/", "~/bin/run.command", home),
            ("an empty home", "~/Documents", ""), ("a relative home", "~/Documents", "Users/someone"),
        ]
        for (name, p, h) in refused {
            let n = first(p, home: h)
            t.check(n != nil && n?.disabled != nil && n?.action == nil, "disabled in place: \(name)", n?.disabled ?? "enabled")
        }
        let long = "~/" + String(repeating: "x", count: 1015)
        t.check(rejected(file(["default": [.leaf("f", .openFile(path: long)), .leaf("h", .hide)]])) != nil,
                "file rejected: a path of 1017 bytes as written, 1030 once ~/ is expanded (the limit is on the expanded path)")
        let old = try? CompiledMenu.compile(MenuTests.tree([.leaf("f", .openFile(path: "~/Documents")), .leaf("h", .hide)])).get()
        t.check(old?.ring([]).first?.disabled != nil, "the schema 1 compile (the live loader until P2) still disables ~/")
    }

    // MARK: Truncation

    static func truncation(_ t: Checker) {
        t.section("P1: the sample and golden files truncated at every byte never crash and never load")
        for (name, text) in [("sample", sampleJSON), ("golden", MenuTests.golden)] {
            let d = Data(text.utf8)
            var loaded = 0
            for k in 0..<d.count {
                if let f = try? JSONDecoder().decode(MenuFile.self, from: d.prefix(k)), set(f) != nil { loaded += 1 }
            }
            let whole = (try? JSONDecoder().decode(MenuFile.self, from: d)).flatMap { set($0) }
            t.check(whole != nil && loaded == 0, "\(name): the whole file loads; all \(d.count) truncations are rejected", "loaded \(loaded)")
        }
    }
}

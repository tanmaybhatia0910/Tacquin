// docs/18 §6, D16, slice M8: the config app's logic (ConfigCore). The verdict tied to Tacquin's own loader (MenuStore) file
// by file; the committed examples round-tripped; every edit leaves a file Tacquin reads with nothing new to complain about,
// or is refused with the validator's words; what the editor cannot edit survives untouched; unknown schemas are not opened
// for writing; the atomic save (temp, 0600, fsync, rename, rolling backup) fails at every step without touching
// menu.json; a file changed on disk is never overwritten blindly.
// No reducer steps (registered after the M3 trace anyway). SAFETY: temp folders only; nothing under ~/Library is read or
// written; no GUI is started.
import Foundation
import Platform
import ConfigCore
import ShellCore

enum ConfigTests {
    static func run(_ t: Checker) {
        json(t)
        tie(t)
        examples(t)
        schema(t)
        preserve(t)
        edits(t)
        refusals(t)
        editor(t)
        disk(t)
    }

    // MARK: Fixtures

    static let home = "/Users/someone"
    static let root = Place("default")

    static func repoFile(_ name: String) -> Data {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return FileManager.default.contents(atPath: repo.appendingPathComponent(name).path) ?? Data()
    }

    /// What Tacquin's own loader makes of the bytes. `recent`: as the verdict reads them, the Recent files switch on.
    static func tacquin(_ d: Data, recent: Bool = false) -> MenuSet? { try? MenuStore.decode(d, home: home, recent: recent).get().set }
    static func open(_ s: String) -> MenuDoc? { try? MenuDoc.open(Data(s.utf8), home: home).get() }
    static func refusal<T>(_ r: Result<T, Refusal>) -> String? {
        if case .failure(let f) = r { return f.text }
        return nil
    }

    /// An edit that must succeed: Tacquin still loads the file and has nothing new to say about it.
    static func ok(_ t: Checker, _ d: MenuDoc?, _ e: Edit, _ name: String) -> MenuDoc? {
        guard let d else { t.check(false, name, "no document"); return nil }
        switch d.applying(e) {
        case .success(let n):
            t.check(n.verdict.loads && n.verdict.problems.isSubset(of: d.verdict.problems)
                    && tacquin(n.bytes, recent: true) == n.verdict.set, name, "\(n.verdict.problems)")
            return n
        case .failure(let r):
            t.check(false, name, r.text)
            return nil
        }
    }

    /// An edit that must be refused, with `words` in the reasons.
    static func no(_ t: Checker, _ d: MenuDoc?, _ e: Edit, _ words: String, _ name: String) {
        guard let d else { t.check(false, name, "no document"); return }
        let r = refusal(d.applying(e))
        t.check(r?.contains(words) == true, name, r ?? "applied")
    }

    /// docs/19 §3-§4 constructs and things this build cannot read, which must survive any other edit untouched.
    static let mixed = """
    { "schema": 2, "revision": 7, "writer": "hand", "future": { "x": [1, 2.5, true, null] },
      "clipboard": { "maxAgeHours": 24.5, "maxItems": 10 },
      "apps": [ { "bundleID": "com.apple.Safari", "menu": "web", "note": "kept" } ],
      "rings": { "more": { "nodes": [
        { "id": "reveal", "kind": "leaf", "action": { "type": "reveal" } },
        { "id": "m1", "kind": "empty" },
        { "id": "quit", "kind": "leaf", "label": "Quit", "action": { "type": "quit" } },
        { "id": "m3", "kind": "empty" } ] } },
      "menus": {
        "default": { "nodes": [
          { "id": "run", "kind": "branch", "label": "Running", "ring": { "source": "running", "count": 6, "start": 1 } },
          { "id": "dock-1", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 1 } }, "confirmed": "tag-from-a-later-build" },
          { "id": "sc", "kind": "leaf", "label": "Shortcut", "action": { "type": "runShortcut", "name": "Make Coffee", "extra": [1, 2] } },
          { "id": "hide", "kind": "leaf", "label": "Hide", "action": { "type": "hide" } },
          { "id": "mail", "kind": "leaf", "action": { "type": "openURL", "url": "mailto:me@example.com" } },
          { "id": "more", "kind": "branch", "label": "More", "use": "more" } ] },
        "web": { "nodes": [
          { "id": "more", "kind": "branch", "use": "more" },
          { "id": "clips", "kind": "branch", "label": "Clips", "ring": { "source": "clipboard", "count": 8, "start": 1 } },
          { "id": "hide", "kind": "leaf", "action": { "type": "hide" } },
          { "id": "wiki", "kind": "leaf", "action": { "type": "openURL", "url": "https://www.wikipedia.org/" } } ] } } }
    """

    // MARK: Groups

    static func json(_ t: Checker) {
        t.section("M8 ConfigCore: the JSON store keeps every value and its type (docs/18 §6)")
        let s = #"{"a":1,"b":true,"c":1.5,"d":null,"e":"x/y é \"q\"","f":[1,{"g":false}],"h":9223372036854775807,"i":-0.25}"#
        let j = try? JSONDecoder().decode(JSON.self, from: Data(s.utf8))
        t.check(j?.at([.key("a")]) == .int(1) && j?.at([.key("b")]) == .bool(true) && j?.at([.key("c")]) == .double(1.5)
                && j?.at([.key("d")]) == .null && j?.at([.key("h")]) == .int(Int.max) && j?.at([.key("i")]) == .double(-0.25),
                "ints stay ints, bools stay bools, fractions stay doubles, null and Int.max survive")
        t.check(j?.at([.key("f"), .index(1), .key("g")]) == .bool(false) && j?.at([.key("f"), .index(2)]) == nil,
                "a path reads nested values; a missing step reads nil")
        let again = j.flatMap { try? JSONDecoder().decode(JSON.self, from: JSONEncoder().encode($0)) }
        t.check(again == j, "encode then decode gives the same value")
        var k = j ?? .null
        t.check(k.set([.key("f"), .index(1), .key("g")], .string("x")) && k.at([.key("f"), .index(1), .key("g")]) == .string("x"),
                "a nested value is replaced in place")
        t.check(!k.set([.key("nope"), .key("x")], .int(1)) && k.at([.key("nope")]) == nil, "a path through a missing key is refused")
        t.check(k.set([.key("a")], nil) && k.at([.key("a")]) == nil, "nil removes a key")
    }

    static func tie(_ t: Checker) {
        t.section("M8: ConfigCore's verdict is Tacquin's loader verdict (MenuStore.decode), input by input")
        t.check(Verdict.maxBytes == MenuStore.maxBytes && Verdict.maxNesting == MenuStore.maxNesting,
                "the byte cap and bracket limit equal MenuStore's")
        let sample = repoFile("examples/menu-6-4.json")
        var inputs = ["examples/menu-per-app.json", "examples/menu-6-4.json", "examples/menu-apps.json"].map(repoFile)
        inputs.append(MenuDoc.builtin(home: home).bytes)
        inputs.append(Data(mixed.utf8))
        inputs += (0..<sample.count).map { sample.prefix($0) }
        inputs.append(Data(#"{"schema": 3, "menus": {}}"#.utf8))
        inputs.append(Data((#"{"schema": 2, "menus": {}, "pad": ""# + String(repeating: " ", count: 300_000) + #""}"#).utf8))
        inputs.append(Data((String(repeating: "[", count: 40) + String(repeating: "]", count: 40)).utf8))
        var mismatches = 0
        for d in inputs {
            let v = Verdict.of(d, home: home), g = tacquin(d)
            if v.loads != (g != nil) || v.set != g { mismatches += 1 }
            _ = MenuDoc.open(d, home: home)  // never traps on any of them
        }
        t.check(mismatches == 0 && inputs.count > 1000, "\(inputs.count) inputs (every truncation of menu-6-4.json included): same accept or reject, same menus",
                "\(mismatches) differ")
    }

    static func examples(_ t: Checker) {
        t.section("M8: the committed examples, load -> no-op edit -> save bytes compile to the same MenuSet")
        for name in ["examples/menu-per-app.json", "examples/menu-6-4.json", "examples/menu-apps.json"] {
            let d = repoFile(name), before = tacquin(d)
            guard let doc = try? MenuDoc.open(d, home: home).get(), before != nil else {
                t.check(false, "\(name) opens", "not opened")
                continue
            }
            t.check(doc.verdict.set == before && doc.verdict.savable, "\(name): the editor's verdict equals Tacquin's, and it may be saved")
            let same = ok(t, doc, .move(root, from: 0, to: 0), "\(name): a no-op edit is accepted")
            let relabel = doc.ring(at: root)?.slots[0].label
            let same2 = same.flatMap { ok(t, $0, .label(root, 0, relabel), "\(name): setting a label to itself is accepted") }
            let saved = same2?.stamped()
            t.check(saved.map { tacquin($0.bytes) } == before, "\(name): the bytes Save writes compile to the same MenuSet")
            let a = try? JSONDecoder().decode(MenuFile.self, from: d)
            let b = saved.flatMap { try? JSONDecoder().decode(MenuFile.self, from: $0.bytes) }
            t.check(a != nil && b?.menus == a?.menus && b?.apps == a?.apps && b?.rings == a?.rings && b?.clipboard == a?.clipboard
                    && b?.revision == (a?.revision ?? 0) + 1 && b?.writer == MenuDoc.writer,
                    "\(name): every field decodes equal; revision raised by one and writer set")
        }
        let b = MenuDoc.builtin(home: home)
        t.check(b.verdict.set?.default == CompiledMenu.builtin && tacquin(b.bytes)?.default == CompiledMenu.builtin && b.verdict.savable,
                "no menu.json: the start is the built-in menu, compiled equal to CompiledMenu.builtin")
    }

    static func schema(_ t: Checker) {
        t.section("M8: a schema this build does not know is never opened for writing; schema 1 is migrated, then saved as 2")
        let refused: [(String, String, String)] = [
            (#"{"schema": 3, "menus": {}}"#, "schema 3", "a newer schema (3)"),
            (#"{"schema": 0, "menu": {"nodes": []}}"#, "schema 0", "schema 0"),
            (#"{"schema": "2", "menus": {}}"#, "no integer", "a schema that is a string"),
            (#"{"menus": {}}"#, "no integer", "no schema"),
            (#"[1, 2]"#, "not a JSON object", "a JSON array"),
            (#"{"schema": 2, "menus": "#, "not valid JSON", "truncated JSON"),
            (#"{"schema": 1, "menu": {"nodes": []}, "apps": []}"#, "schema 2 keys", "schema 1 with a schema 2 key Tacquin ignores today"),
            (#"{"schema": 1}"#, "without", "schema 1 without a menu"),
        ]
        for (s, words, name) in refused {
            let r = refusal(MenuDoc.open(Data(s.utf8), home: home))
            t.check(r?.contains(words) == true, "refused: \(name)", r ?? "opened")
        }
        let big = Data((#"{"schema": 2, "menus": {}, "pad": ""# + String(repeating: " ", count: 300_000) + #""}"#).utf8)
        t.check(refusal(MenuDoc.open(big, home: home))?.contains("256 KB") == true, "refused: over Tacquin's 256 KB")
        let deep = Data((#"{"schema": 2, "x": "# + String(repeating: "[", count: 40) + String(repeating: "]", count: 40) + "}").utf8)
        t.check(refusal(MenuDoc.open(deep, home: home))?.contains("nested deeper") == true, "refused: over Tacquin's bracket limit")
        let d = repoFile("examples/menu-6-4.json")
        let doc = try? MenuDoc.open(d, home: home).get()
        t.check(doc?.json.at([.key("schema")]) == .int(2) && doc?.json.at([.key("menu")]) == nil
                && doc?.json.at([.key("menus"), .key("default"), .key("nodes"), .index(1), .key("id")]) == .string("web")
                && doc?.json.at([.key("writer")]) != nil,
                "menu-6-4.json (schema 1): menu becomes menus.default, schema 2, other keys kept")
        t.check(doc.map { tacquin($0.bytes) } == tacquin(d) && tacquin(d) != nil, "the migrated bytes give Tacquin the same menus as the schema 1 file")
    }

    static func preserve(_ t: Checker) {
        t.section("M8: what the editor cannot edit (dynamic rings, use, unknown keys and actions) survives edits elsewhere")
        guard let doc = open(mixed) else { t.check(false, "the mixed fixture opens"); return }
        t.check(doc.verdict.loads && doc.verdict.savable && Set(doc.verdict.disabled.map(\.id)) == ["sc", "mail"],
                "fixture: Tacquin loads it, with runShortcut and mailto disabled in place (they never block a save)")
        guard let edited = ok(t, doc, .label(root, 3, "Hide it"), "a label edit next to them is accepted") else { return }
        let kept: [[JSONKey]] = [
            [.key("future")], [.key("clipboard")], [.key("apps")], [.key("rings")], [.key("revision")], [.key("menus"), .key("web")],
            [.key("menus"), .key("default"), .key("nodes"), .index(0)], [.key("menus"), .key("default"), .key("nodes"), .index(1)],
            [.key("menus"), .key("default"), .key("nodes"), .index(2)], [.key("menus"), .key("default"), .key("nodes"), .index(4)],
            [.key("menus"), .key("default"), .key("nodes"), .index(5)],
        ]
        let reread = try? JSONDecoder().decode(JSON.self, from: edited.bytes)
        let original = try? JSONDecoder().decode(JSON.self, from: Data(mixed.utf8))
        t.check(kept.allSatisfy { reread?.at($0) == original?.at($0) && original?.at($0) != nil },
                "after save bytes: the source rings, the use branches, the shared ring, apps (unknown key too), clipboard, the unknown top key, the confirmed tag and runShortcut's fields are equal")
        t.check(reread?.at([.key("clipboard"), .key("maxAgeHours")]) == .double(24.5)
                && reread?.at([.key("future"), .key("x")]) == .array([.int(1), .double(2.5), .bool(true), .null])
                && reread?.at([.key("menus"), .key("default"), .key("nodes"), .index(3), .key("label")]) == .string("Hide it"),
                "numbers keep their type; the edited label is there")
        let a = try? JSONDecoder().decode(MenuFile.self, from: Data(mixed.utf8))
        let b = try? JSONDecoder().decode(MenuFile.self, from: doc.bytes)
        t.check(a != nil && a == b, "unedited, the re-serialised bytes decode to an equal MenuFile")
        let copy = ok(t, doc, .addMenu("copy"), "a copy of a menu holding the file's own disabled nodes is not refused for them")
        t.check(copy?.verdict.disabled.filter { $0.menu == "copy" }.count == 2, "the copy's runShortcut and mailto are listed (disabled) too")
        no(t, doc, .insert(Place("default", [0]), at: 0), "dynamic ring is read-only", "a dynamic ring is not edited")
        no(t, doc, .action(root, 3, .openURL("ftp://example.com/")), "needs approval",
           "a new problem is refused while the file's old ones (runShortcut, mailto) are not held against the edit")
        t.check(!doc.canEnter(root, 0) && doc.ring(at: root.entering(0)) == nil, "the running ring is not opened: Tacquin fills it")
        t.check(doc.ring(at: root)?.slots[2].disabled != nil && doc.ring(at: root)?.slots[2].action == .unsupported(type: "runShortcut"),
                "runShortcut is kept as it is and shows as disabled, with Tacquin's reason")
    }

    static func edits(_ t: Checker) {
        t.section("M8: every edit leaves a file Tacquin loads, with nothing new to complain about")
        let b = MenuDoc.builtin(home: home)
        let labelled = ok(t, b, .label(root, 1, "Finder"), "label set")
        t.check(labelled?.ring(at: root)?.slots[1].title == "Finder", "the label is the slot's title")
        let unlabelled = ok(t, labelled, .label(root, 1, ""), "label cleared")
        t.check(unlabelled?.json == b.json, "an empty label removes the key: back to the built-in bytes")
        let safari = ok(t, b, .action(root, 1, .openFixedApp(bundleID: "com.apple.Safari")), "action: open app by bundle id")
        t.check(safari?.ring(at: root)?.slots[1].action == .openFixedApp(bundleID: "com.apple.Safari"), "the action is the one set")
        for (a, name) in [(MenuAction.openApp(dock: 5), "Dock k"), (.openRunning(2), "running k"), (.openURL("https://example.com/"), "URL"),
                          (.openFile(path: "~/Documents"), "file (~/)"), (.copyClip(index: 1), "clipboard k"),
                          (.raiseWindow(index: 2), "window k"), (.hide, "hide"), (.reveal, "reveal")] {
            _ = ok(t, b, .action(root, 3, a), "action: \(name)")
        }
        let quit = ok(t, b, .action(Place("default", [6]), 1, .quit), "action: quit two commits deep, clear of its opener")
        t.check(quit?.verdict.savable == true, "and it may be saved")
        let emptied = ok(t, b, .empty(root, 3), "empty")
        t.check(emptied?.ring(at: root)?.slots[3].kind == .empty, "the slot is empty")
        let branched = ok(t, b, .branch(root, 3, count: 4), "branch with its own ring of 4")
        let kids = branched?.ring(at: root.entering(3))
        t.check(branched?.canEnter(root, 3) == true && kids?.count == 4 && Set(kids?.slots.map(\.id) ?? []).count == 4,
                "the new ring has 4 empty nodes with distinct fresh ids")
        let inserted = ok(t, branched, .insert(root.entering(3), at: 0), "insert")
        t.check(inserted?.ring(at: root.entering(3))?.count == 5, "the ring has 5 nodes")
        let moved = ok(t, inserted, .move(root.entering(3), from: 0, to: 4), "move")
        t.check(moved?.ring(at: root.entering(3))?.slots[4].id == inserted?.ring(at: root.entering(3))?.slots[0].id, "the node moved")
        let removed = ok(t, moved, .remove(root.entering(3), 4), "remove")
        t.check(removed?.ring(at: root.entering(3))?.count == 4, "the ring has 4 nodes again")
        let m = open(mixed), shared = ok(t, m, .label(root.entering(5), 0, "In more"), "an edit inside a shared ring (through the menu)")
        t.check(m?.canEnter(root, 5) == true && m?.ring(at: root.entering(5))?.shared == "more"
                && shared?.json.at([.key("rings"), .key("more"), .key("nodes"), .index(0), .key("label")]) == .string("In more")
                && shared?.json.at([.key("menus")]) == m?.json.at([.key("menus")]), "the edit lands in the shared ring itself")
        let dev = ok(t, b, .addMenu("dev"), "add menu (a copy of default)")
        t.check(dev?.menuNames == ["default", "dev"] && dev?.json.at([.key("menus"), .key("dev")]) == dev?.json.at([.key("menus"), .key("default")]),
                "the new menu is a copy of the default")
        let row = ok(t, dev, .addApp(MenuAppRow(bundleID: "com.apple.Safari", menu: "dev")), "add app row (bundle id)")
        t.check(row?.menuKey(for: "com.apple.safari") == "dev" && row?.menuKey(for: "com.apple.Notes") == "default",
                "what will this app get: Tacquin's own resolution")
        let prefix = ok(t, row, .addApp(MenuAppRow(prefix: "com.apple.", menu: "dev")), "add app row (prefix)")
        t.check(prefix?.menuKey(for: "com.apple.Notes") == "dev", "the prefix row applies")
        let back = ok(t, prefix, .appMenu(0, "default"), "an app row names another menu")
        t.check(back?.menuKey(for: "com.apple.safari") == "default" && back?.appRows.count == 2, "its app gets that one")
        let noRow = ok(t, ok(t, prefix, .removeApp(1), "remove app row"), .removeApp(0), "and the other")
        _ = ok(t, noRow, .removeMenu("dev"), "remove an unassigned menu")
        let noDefault = open(#"{"schema": 2, "menus": {"x": {"nodes": [{"id": "a", "kind": "empty"}, {"id": "b", "kind": "empty"}]}}}"#)
        let restored = ok(t, noDefault, .addMenu("default"), "no default in the file: add menu default")
        t.check(restored?.verdict.set?.default == CompiledMenu.builtin, "it is a copy of the built-in menu")
    }

    static func refusals(_ t: Checker) {
        t.section("M8: an edit Tacquin would complain about is refused with the validator's words; the document is unchanged")
        let b = MenuDoc.builtin(home: home), more = Place("default", [6])
        no(t, b, .action(root, 1, .quit), "irreversible on the root ring", "quit on the root ring (docs/18 §2 rule 1)")
        no(t, b, .action(more, 6, .quit), "irreversible overlaps", "quit on its opener's sector (§2 rule 2)")
        no(t, b, .insert(root, at: 0), "at most 8", "a ninth node")
        let two = ok(t, b, .branch(root, 3, count: 2), "a ring of 2")
        no(t, two, .remove(root.entering(3), 0), "at least 2", "a ring of 1")
        no(t, b, .branch(root, 3, count: 9), "2 to 8", "a branch of 9")
        no(t, b, .action(root, 3, .openURL("ftp://example.com/")), "needs approval", "a URL scheme outside http and https")
        no(t, b, .action(root, 3, .openURL("file:///etc")), "file: URLs are refused", "a file: URL")
        no(t, b, .action(root, 3, .openFixedApp(bundleID: "bad id!")), "bundle id is not", "a bundle id outside its alphabet")
        no(t, b, .action(root, 3, .openApp(dock: 13)), "dock 13 outside", "Dock 13")
        no(t, b, .action(root, 3, .raiseWindow(index: 9)), "outside 1...8", "window 9")
        no(t, b, .action(root, 3, .copyClip(index: 16)), "outside 1...15", "clipboard 16")
        no(t, b, .action(root, 3, .openRunning(17)), "outside 1...16", "running 17")
        no(t, b, .action(root, 3, .openFile(path: "Documents/x.txt")), "not absolute", "a relative path")
        no(t, b, .action(root, 3, .openFile(path: "/Applications/Foo.app")), "launcher type", "an app as a file")
        no(t, b, .label(root, 3, String(repeating: "x", count: 41)), "over 40", "a label over 40 characters")
        no(t, b, .label(root, 9, "x"), "no slot 10", "a slot that is not there")
        no(t, b, .addMenu("Bad Name"), "is not 1-64", "a menu name outside the id alphabet")
        no(t, b, .addMenu("default"), "exists", "a menu name taken")
        let dev = ok(t, b, .addMenu("dev"), "fixture: menu dev")
        let row = ok(t, dev, .addApp(MenuAppRow(bundleID: "com.apple.Safari", menu: "dev")), "fixture: a row to dev")
        no(t, row, .removeMenu("dev"), "no menu named", "removing a menu an app row names")
        no(t, row, .addApp(MenuAppRow(bundleID: "com.apple.safari", menu: "dev")), "listed twice", "the same bundle id twice")
        no(t, b, .addApp(MenuAppRow(prefix: "com.", menu: "default")), "prefix is not", "a prefix with one label")
        no(t, b, .addApp(MenuAppRow(menu: "default")), "exactly one", "a row with neither bundle id nor prefix")
        var depth = 1, p = root, last = ""
        var doc: MenuDoc? = b
        while let d = doc, depth < 12 {
            switch d.applying(.branch(p, 0, count: 2)) {
            case .success(let n): doc = n; p = p.entering(0); depth += 1
            case .failure(let r): last = r.text; doc = nil
            }
        }
        t.check(depth == CompiledMenu.maxDepth && last.contains("depth over"), "branches nest to 8 rings and no deeper", "\(depth): \(last)")
        var e = Editor(b)
        let before = e.doc
        t.check(e.perform([.action(root, 1, .quit)]) != nil && e.doc == before, "the editor keeps the document and says why")
        t.check(refusal(b.applying(.action(root, 3, .openRecent(2)))) == nil, "a recent file is accepted (Tacquin loads it disabled while its switch is off)")
        no(t, b, .action(root, 3, .openRecent(17)), "outside 1...16", "recent 17")
    }

    static func editor(_ t: Checker) {
        t.section("M8: the editor's place, and what counts as unsaved")
        var e = Editor(MenuDoc.builtin(home: home))
        t.check(e.place == root && e.ring?.count == 8 && !e.unsaved, "starts at the default root")
        t.check(e.enter(0) && e.place.steps == [0] && e.ring?.count == 8, "entering Windows")
        e.back()
        t.check(e.place == root && e.selected == 0, "back: the branch that was entered is selected")
        t.check(!e.enter(1) && e.place == root, "a leaf is not entered")
        t.check(e.perform([.label(root, 1, "Finder")]) == nil && e.unsaved, "an edit marks the document unsaved")
        e.reset(e.doc)
        t.check(!e.unsaved, "a save (reset) clears it")

        guard let m = open(mixed) else { return }
        var f = Editor(m)
        t.check(!f.enter(0) && f.place == root, "a ring Tacquin fills is not entered")
        t.check(f.enter(5) && f.ring?.shared == "more", "entering a use branch shows the shared ring")
        f.go(Place("web"))
        t.check(f.perform([.removeApp(0), .removeMenu("web")]) == nil && f.place == root, "removing the shown menu moves to default")
        f.go(root.entering(0))
        t.check(f.place == root, "sent to a ring Tacquin fills (another version of the file, say): the nearest ring above it")
        let x = open(#"{"schema": 2, "menus": {"x": {"nodes": [{"id": "a", "kind": "empty"}, {"id": "b", "kind": "empty"}]}}}"#)
        t.check(x.map { Editor($0).place } == Place("x"), "a file with no default menu opens at its first menu")
    }

    static func disk(_ t: Checker) {
        t.section("M8: the save is atomic (temp, 0600, fsync, rename), keeps a backup, and never overwrites a changed file")
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("tacquin-config-test-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        func mode(_ p: String) -> Int { ((try? fm.attributesOfItem(atPath: p))?[.posixPermissions] as? NSNumber)?.intValue ?? -1 }
        func bytes(_ p: String) -> Data? { fm.contents(atPath: p) }
        func temps(_ d: String) -> [String] { ((try? fm.contentsOfDirectory(atPath: d)) ?? []).filter { $0.hasSuffix(".tmp") } }

        let folder = dir.appendingPathComponent("Tacquin").path, path = folder + "/menu.json", bak = MenuDisk.backupPath(path)
        let b = MenuDoc.builtin(home: home)
        t.check(MenuDisk.read(path) == .success(nil), "no file: read gives nil (the built-in menu)")
        let first = MenuDisk.save(b, to: path, expecting: nil)
        t.check(first == .success(b.bytes) && bytes(path) == b.bytes && mode(path) == 0o600 && mode(folder) == 0o700 && bytes(bak) == nil,
                "first save: the folder is made 0700, menu.json 0600, every byte; nothing to back up")
        t.check((try? MenuStore.load(path).get().menu.set) == b.verdict.set, "Tacquin's own loader accepts the written file, same menus")

        guard let edited = try? b.applying(.label(root, 1, "Finder")).get().stamped() else { t.check(false, "edit"); return }
        t.check(MenuDisk.save(edited, to: path, expecting: b.bytes) == .success(edited.bytes) && bytes(bak) == b.bytes && mode(bak) == 0o600,
                "second save: menu.json.bak holds the previous file (0600)")
        t.check((try? MenuStore.load(path).get().menu.set) == edited.verdict.set && temps(folder).isEmpty,
                "Tacquin's loader accepts it; no temp file is left")

        let hand = Data(#"{"schema": 2, "menus": {}}"#.utf8)
        try? hand.write(to: URL(fileURLWithPath: path))
        t.check(MenuDisk.save(b, to: path, expecting: edited.bytes) == .failure(.changedOnDisk) && bytes(path) == hand && bytes(bak) == b.bytes,
                "menu.json changed on disk since load: refused, nothing written")
        let other = dir.appendingPathComponent("other.json").path
        try? hand.write(to: URL(fileURLWithPath: other))
        t.check(MenuDisk.save(b, to: other, expecting: nil) == .failure(.changedOnDisk) && bytes(other) == hand,
                "no file at load but one appeared since: refused")
        t.check(MenuDisk.save(b, to: path, expecting: edited.bytes, force: true) == .success(b.bytes) && bytes(bak) == hand,
                "overwrite chosen: saved, and the changed file went to the backup first")

        let marker = Data("previous backup".utf8)
        for step in MenuDisk.Step.allCases {
            try? marker.write(to: URL(fileURLWithPath: bak))
            let r = MenuDisk.save(edited, to: path, expecting: b.bytes, failAt: step)
            var failed = false
            if case .failure(.failed) = r { failed = true }
            t.check(failed && bytes(path) == b.bytes && mode(path) == 0o600 && temps(folder).isEmpty
                    && bytes(bak) == (step == .backup ? marker : b.bytes),
                    "a save failing at \(step): menu.json is the old file, whole; no temp file left; the backup is \(step == .backup ? "the old backup" : "the old file")")
        }

        let breach = open(#"{"schema": 2, "menus": {"default": {"nodes": [{"id": "q", "kind": "leaf", "action": {"type": "quit"}}, {"id": "e", "kind": "empty"}]}}}"#)
        t.check(breach?.verdict.loads == true && breach?.verdict.savable == false, "fixture: Tacquin loads quit-on-root but disables it")
        if let breach, case .failure(.invalid(let r)) = MenuDisk.save(breach, to: path, expecting: b.bytes) {
            t.check(r.contains { $0.contains("irreversible on the root ring") } && bytes(path) == b.bytes,
                    "a placement breach is refused (docs/18 §2 rule 4); nothing written")
        } else {
            t.check(false, "a placement breach is refused (docs/18 §2 rule 4); nothing written")
        }
        let dup = open(#"{"schema": 2, "menus": {"default": {"nodes": [{"id": "a", "kind": "empty"}, {"id": "a", "kind": "empty"}]}}}"#)
        var invalid = false
        if let dup, case .failure(.invalid) = MenuDisk.save(dup, to: path, expecting: b.bytes) { invalid = true }
        t.check(invalid && bytes(path) == b.bytes, "a file Tacquin rejects is refused; nothing written")

        let target = dir.appendingPathComponent("target.json").path, link = dir.appendingPathComponent("link.json").path
        try? hand.write(to: URL(fileURLWithPath: target))
        try? fm.createSymbolicLink(atPath: link, withDestinationPath: target)
        var linkRefused = false
        if case .failure(.failed) = MenuDisk.save(b, to: link, expecting: hand) { linkRefused = true }
        t.check(refusal(MenuDisk.read(link))?.contains("symbolic link") == true && linkRefused && bytes(target) == hand,
                "a symbolic link is refused for reading and saving; its target is untouched")
        var relative = false
        if case .failure(.failed(let w)) = MenuDisk.save(b, to: "menu.json", expecting: nil) { relative = w.contains("not absolute") }
        t.check(relative && !fm.fileExists(atPath: fm.currentDirectoryPath + "/menu.json"), "a relative path is refused; nothing written")
        chmod(path, 0o666)
        t.check((try? MenuDisk.read(path).get()) == .some(b.bytes), "a group-writable file (Tacquin refuses it) is still read")
        t.check(MenuDisk.save(edited, to: path, expecting: b.bytes) == .success(edited.bytes) && mode(path) == 0o600,
                "and saved back 0600")
    }
}

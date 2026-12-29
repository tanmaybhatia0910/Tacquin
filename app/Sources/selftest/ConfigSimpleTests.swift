// 2026-12-27: the simple page's decisions (ConfigCore/Simple.swift): plain names, the edits a pick makes, refusals in plain words, menus
// for apps, undo. Pure: no file, no app list, no GUI (TacquinConfig/SimpleSelfTest.swift drives the page). No reducer steps.
import ConfigCore
import Foundation
import ShellCore

enum ConfigSimpleTests {
    static let root = ConfigTests.root
    static let names: AppNames = ["com.apple.safari": "Safari", "com.google.chrome": "Google Chrome", "com.jetbrains.goland": "GoLand", "com.jetbrains.clion": "CLion"]

    static func run(_ t: Checker) {
        t.section("simple page: names, edits, refusals, menus and undo (ConfigCore, pure)")
        choices(t)
        items(t)
        shared(t)
        mistakes(t)
        typed(t)
        refusals(t)
        menus(t)
        apps(t)
        wheel(t)
        dial(t)
        rename(t)
        dialWhere(t)
        history(t)
    }

    /// `edits` on slot 1 of `d`, as Tacquin's own loader then reads it.
    static func after(_ d: MenuDoc, _ edits: [Edit]) -> (doc: MenuDoc?, node: MenuNode?) {
        var e = Editor(d)
        guard e.perform(edits) == nil else { return (nil, nil) }
        return (e.doc, e.doc.file?.menus["default"]?.nodes[1])
    }

    static func choices(_ t: Checker) {
        let shown = SimpleChoice.groups.flatMap(\.choices)
        t.check(shown.count == SimpleChoice.allCases.count && Set(shown) == Set(SimpleChoice.allCases), "every choice is in one group of the list")
        let two = ConfigTests.open(#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "leaf", "label": "Old", "icon": { "symbol": "star" }, "action": { "type": "backToApp" }, "note": 1 } ] } } }"#)
        guard let two else { t.check(false, "the fixture opens"); return }
        let table: [(MenuAction, String?)] = [
            (.openFixedApp(bundleID: "com.google.Chrome"), "Google Chrome"), (.openFixedApp(bundleID: "com.apple.Safari"), nil), (.openURL("https://www.example.com/a"), "example.com"),
            (.openFile(path: "/Users/someone/Budget.xlsx"), "Budget.xlsx"), (.openSet([.app("com.apple.Safari"), .url("https://example.com/")]), "Several things"),
            (.reveal, "Show in Finder"), (.hide, nil), (.snapWindow(to: "left"), nil), (.copyClip(index: 2), nil), (.screenshotArea(to: "file"), nil), (.back(.reopenLastQuit), nil)]
        for (a, label) in table {
            let (doc, n) = after(two, two.simpleSet(root, 1, a, names))
            t.check(n?.action == a && n?.label == label && n?.icon == nil && doc?.json.at([.key("menus"), .key("default"), .key("nodes"), .index(1), .key("note")]) == .int(1)
                    && doc?.simpleItems(at: root, names)[1].name == "", "\(a): the old name and icon go; the real menu says \(label ?? "its own word")", "\(String(describing: n))")
        }
        t.check(two.simpleSet(root, 1, .back(.backToApp), names).isEmpty, "what it does already is no edit")
        // Every offered answer is one Tacquin takes, and reads back as itself. Quit has a place of its own (`refusals`).
        for k in SimpleChoice.allCases where !k.options.isEmpty && k != .quit {
            let wrong = k.options.filter { o in
                let (doc, n) = after(two, two.simpleSet(root, 1, o.action, names)), said = doc?.simpleItems(at: root, names)[1]
                return o.action != .back(.backToApp) && (n?.action != o.action || doc?.verdict.problems.isEmpty != true || said?.choice != k || said?.action != o.action)
            }
            t.check(wrong.isEmpty && Set(k.options.map(\.title)).count == k.options.count, "\(k.title): each of its \(k.options.count) is accepted, and shown again as that", "\(wrong)")
        }
        t.check(SimpleChoice.dock.options.map(\.action) == (1...12).map { .openApp(dock: $0) } && SimpleChoice.running.options.map(\.action) == (1...16).map { .openRunning($0) }
                && SimpleChoice.recent.options.map(\.action) == (1...CompiledMenu.maxRecentItems).map { .openRecent($0) }
                && SimpleChoice.window.options.map(\.action) == (1...8).map { .raiseWindow(index: $0) },
                "Dock places, running apps and windows as far as Tacquin goes; recent files only as far as it shows them")
        t.check(SimpleChoice.groups.last?.choices == [.dock, .running, .recent, .window], "the rare ones are one group, at the end")
        let long = after(two, two.simpleSet(root, 1, .openFile(path: "/tmp/" + String(repeating: "é", count: 60)), names)).node?.label
        t.check(long?.unicodeScalars.count == 40, "a long automatic name is cut to the limit, not refused", "\(String(describing: long))")
    }

    static func items(_ t: Checker) {
        guard let d = ConfigTests.open(ConfigTests.mixed) else { t.check(false, "the fixture opens"); return }
        let i = d.simpleItems(at: root, names)
        t.check(i.map(\.title) == ["Running", "First Dock app", "Shortcut", "Hide", "Website", "More"], "each has a plain title", "\(i.map(\.title))")
        t.check(i.map(\.choice) == [nil, .dock, nil, .hide, .website, .folder] && i.allSatisfy { $0.choice != nil || $0.note != nil },
                "a folder Tacquin fills and an unknown action have no answer here, each with a note", "\(i.map(\.choice))")
        t.check(i[4].note != nil && i[4].off && i[3].note == nil && !i[3].off, "an address Tacquin cannot use says so")
        t.check(!d.canEnter(root, 0) && d.simpleItems(at: root.entering(0), names).isEmpty && d.canEnter(root, 5) && d.simpleItems(at: root.entering(5), names).count == 4,
                "a shared folder opens; one that Tacquin fills does not")
        let start = MenuDoc.starter(home: ConfigTests.home), f = start.simpleItems(at: root, names)
        t.check(f.map(\.choice) == [.folder, .folder, .folder, .folder, .back, .folder] && start.simpleMenus(names).map(\.title) == ["Everywhere else", "Dock", "Windows"],
                "the menus a new Tacquin opens with can be edited here", "\(f.map(\.choice))")
        // The starter's Quit is first in its App folder, clear of the spot that opens it, so nobody is ever refused there.
        func stuck(_ d: MenuDoc) -> (adds: Int, removes: [String]) {
            var adds = 0, removes: [String] = []
            for p in [root] + (0..<6).map(root.entering) {
                let n = d.ring(at: p)?.count ?? 0
                for i in 0..<n {
                    if n < 8, case .failure = d.applying(.insert(p, at: d.simpleInsert(p, after: i))) { adds += 1 }
                    if n > 2, case .failure(let r) = d.applying(.remove(p, i)) { removes.append(Simple.plain(r.text)) }
                }
            }
            return (adds, removes)
        }
        let asShipped = stuck(start), app = root.entering(3)
        // In a folder of four, as it was: with six there is no place next to that spot that Tacquin takes.
        let moved = after2(start, [.remove(app, 3), .remove(app, 2), .move(app, from: 0, to: 3)]).map(stuck)
        t.check(asShipped.adds == 0 && asShipped.removes.isEmpty, "in the starter menus an item can be added after any other and any one removed", "\(asShipped)")
        t.check(moved.map { $0.adds == 0 && !$0.removes.isEmpty && $0.removes.allSatisfy { $0.contains("move Quit") } } == true,
                "with Quit moved next to that spot, a removal Tacquin refuses says to move Quit", "\(String(describing: moved))")
        // Outside what is offered: each says so in a sentence, and nothing about it changes with an edit beside it.
        let odd = [MenuNode.leaf("a", .copyClip(index: 8)), .leaf("b", .openSet([.app("a.b"), .invalid])), .leaf("c", .openRecent(9)), .leaf("d", .openApp(dock: 13)),
                   .leaf("e", .openRunning(17)), .leaf("f", .raiseWindow(index: 9)), .empty("g")]
        let own = try? MenuDoc.open(JSONEncoder().encode(MenuFile(menus: ["default": MenuRing(odd)])), home: ConfigTests.home).get(), o = own?.simpleItems(at: root, names)
        t.check(o?.dropLast().allSatisfy { $0.choice == nil && $0.note?.hasSuffix(".") == true } == true, "a place Tacquin does not show or have, and a list with a bad thing in it: kept as they are",
                "\(o?.map(\.choice) ?? [])")
        let beside = own.flatMap { try? $0.applying(.action(root, 6, .hide)).get() }
        t.check((0..<6).allSatisfy { k in
            let at: [JSONKey] = [.key("menus"), .key("default"), .key("nodes"), .index(k)]
            return beside?.json.at(at) != nil && beside?.json.at(at) == own?.json.at(at)
        }, "and an edit beside them leaves them alone")
    }

    /// `use`: one folder in two menus.
    static func shared(_ t: Checker) {
        guard let d = ConfigTests.open(#"""
        { "schema": 2, "rings": { "app": { "note": 1, "nodes": [ { "id": "s1", "kind": "empty" }, { "id": "s2", "kind": "empty" },
            { "id": "in", "kind": "branch", "label": "In", "ring": { "nodes": [ { "id": "i1", "kind": "empty" }, { "id": "i2", "kind": "empty" } ] } },
            { "id": "quit", "kind": "leaf", "action": { "type": "quit" } } ] },
            "spare": { "nodes": [ { "id": "p1", "kind": "empty" }, { "id": "p2", "kind": "empty" } ] } },
          "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" }, { "id": "c", "kind": "empty" },
              { "id": "d", "kind": "branch", "label": "App", "use": "app" }, { "id": "e", "kind": "empty" }, { "id": "f", "kind": "empty" } ] },
            "other": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "branch", "label": "App", "use": "app" }, { "id": "c", "kind": "branch", "use": "gone" },
              { "id": "d", "kind": "empty" }, { "id": "e", "kind": "empty" }, { "id": "f", "kind": "empty" } ] } } }
        """#) else { t.check(false, "the fixture opens"); return }
        let inside = root.entering(3), rings: [JSONKey] = [.key("rings"), .key("app")]
        let item = d.simpleItems(at: root, names)[3], gone = d.simpleItems(at: Place("other"), names)[2]
        t.check(item.choice == .folder && item.opens && !item.off && item.note == Simple.shared, "a shared folder is a folder, and says that it is shared", "\(item)")
        t.check(gone.choice == nil && !gone.opens && gone.note?.contains("missing") == true, "one that is not in the file says that it is missing", "\(gone)")
        var e = Editor(d)
        e.enter(3)
        t.check(e.place == inside && e.ring?.shared == "app" && d.ring(at: inside.entering(2))?.shared == "app" && d.ring(at: root)?.shared == nil, "it opens; it and the folders in it know that they are shared")
        let before = e, why = e.perform(e.doc.simpleSet(inside, 1, .hide, names))
        t.check(why == nil && e.doc.json.at(rings + [.key("nodes"), .index(1), .key("action"), .key("type")]) == .string("hide") && e.doc.json.at(rings + [.key("note")]) == .int(1)
                && e.doc.json.at([.key("menus")]) == d.json.at([.key("menus")]) && e.doc.simpleItems(at: Place("other", [1]), names)[1].choice == .hide,
                "a change in it lands in the shared folder itself: the other menu has it too, and no menu gets a copy")
        t.check(e.going(to: before).doc.json == d.json, "and undo gives back the file")
        // The folder opens from the bottom in `default` and from the upper right in `other`; Quit goes to the top.
        let turned = d.applying(.move(inside, from: 3, to: 0))
        t.check(ConfigTests.refusal(turned).map { Simple.plain($0).contains("move Quit") } == true && after2(d, [.removeMenu("other"), .move(inside, from: 3, to: 0)]) != nil,
                "a move that is fine in this menu but puts Quit behind the spot that opens the folder in the other one is refused", "\(ConfigTests.refusal(turned) ?? "accepted")")
        let emptied = after2(d, d.simpleNothing(root, 3) + [.removeMenu("other")])
        t.check(emptied?.json.at([.key("rings")]) == d.json.at([.key("rings")]), "shared folders no menu uses any more stay in the file")
    }

    static func after2(_ d: MenuDoc, _ edits: [Edit]) -> MenuDoc? { var e = Editor(d); return e.perform(edits) == nil ? e.doc : nil }

    /// A file Tacquin rejects, or partly leaves out.
    static func mistakes(_ t: Checker) {
        t.check(MenuDoc.starter(home: ConfigTests.home).simpleTrouble == nil, "nothing wrong: nothing said")
        let part = ConfigTests.open(ConfigTests.mixed)?.simpleTrouble
        // An id twice, and an address Tacquin only complains about once it reads the file at all.
        func twice(_ more: String) -> MenuDoc? {
            ConfigTests.open(#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "a", "kind": "empty" }, { "id": "m", "kind": "leaf", "action": { "type": "openURL", "url": "mailto:me@example.com" } }, "#
                + more + #"{ "id": "z", "kind": "empty" } ] } } }"#)
        }
        let whole = twice("")
        t.check(part?.contains("mistake") == true && whole?.simpleTrouble?.contains("mistake") == true && part != whole?.simpleTrouble, "a mistake is one sentence, by whether Tacquin reads the file at all",
                "\(part ?? "-") | \(whole?.simpleTrouble ?? "-")")
        let mended = whole.flatMap { after2($0, [.remove(root, 0)]) }
        t.check(whole?.verdict.loads == false && mended?.verdict.savable == true && mended?.verdict.disabled.count == 1,
                "the edit that mends it is accepted, though Tacquin then has something to say about an older item")
        let quit = twice(#"{ "id": "q", "kind": "leaf", "action": { "type": "quit" } }, "#)
        let bare = quit.flatMap { after2($0, [.remove(root, 0)]) }
        t.check(bare?.verdict.loads == true && bare?.verdict.savable == false && bare.flatMap { after2($0, [.remove(root, 2)]) }?.verdict.savable == true,
                "nor is it refused for a Quit that only shows now: that one still bars the save, and can be mended next")
        let dropped = ConfigTests.open(#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] }, "bad": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "a", "kind": "empty" }, { "id": "m", "kind": "leaf", "action": { "type": "openURL", "url": "mailto:me@example.com" } } ] } } }"#)
        t.check(dropped?.verdict.dropped.isEmpty == false && dropped.flatMap { after2($0, [.remove(Place("bad"), 0)]) }?.verdict.dropped.isEmpty == true, "the same for one menu Tacquin leaves out")
        t.check(dropped?.simpleWhere("bad").contains("mistake") == true, "and that menu says that it is left out", dropped?.simpleWhere("bad") ?? "-")
    }

    static func typed(_ t: Checker) {
        func address(_ s: String) -> String? { try? Simple.webAddress(s).get() }
        t.check([" wikipedia.org ", "localhost:3000/x", "http://intranet/", "HTTPS://Example.com", "example.com:8080"].map(address)
                == ["https://wikipedia.org", "https://localhost:3000/x", "http://intranet/", "HTTPS://Example.com", "https://example.com:8080"], "https:// is added when it is missing",
                "\([" wikipedia.org ", "localhost:3000/x", "http://intranet/", "HTTPS://Example.com", "example.com:8080"].map(address))")
        t.check(["", "wiki", "two words.com", "mailto:me@example.com", "ftp://example.com", "file:///etc", "javascript:alert(1)", "https://"].allSatisfy { address($0) == nil },
                "anything else is no web address")
        t.check(Simple.fileProblem("/Users/Shared") == nil && Simple.fileProblem("/Applications/A.app")?.contains("Open an app") == true && Simple.fileProblem("/tmp/a.command") != nil,
                "an app or a script is not a file to open")
        // At the top, right is clockwise; at the bottom it is not.
        t.check(Simple.neighbour(of: 0, count: 6, right: true) == 1 && Simple.neighbour(of: 0, count: 6, right: false) == 5
                && Simple.neighbour(of: 3, count: 6, right: true) == 2 && Simple.neighbour(of: 3, count: 6, right: false) == 4 && Simple.neighbour(of: 0, count: 0, right: true) == 0,
                "left and right are left and right on screen")
        let reach = (2...8).allSatisfy { n in
            var seen: Set<Int> = [0]
            for _ in 0..<n { for i in seen { for r in [true, false] { seen.insert(Simple.neighbour(of: i, count: n, right: r)) } } }
            return seen.count == n
        }
        t.check(reach, "and every place can be reached with them")
    }

    static func refusals(_ t: Checker) {
        let banned = "\\b(rings?|nodes?|schema|leaf|branch|bundle|ids?|json|prefix|urls?|slots?|[0-9]+)\\b"
        t.check(Simple.refusals.allSatisfy { $0.range(of: banned, options: [.regularExpression, .caseInsensitive]) == nil && $0.hasSuffix(".") }, "refusals are plain sentences")
        t.check(Simple.plain("default/x: some new words of the validator") == Simple.refusals.last, "words it does not know are never passed on")
        // Quit in a folder opposite its place; taking items away turns the folder until Quit is behind it.
        let quit = ConfigTests.open(#"""
        { "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" }, { "id": "c", "kind": "empty" },
          { "id": "app", "kind": "branch", "label": "App", "ring": { "nodes": [ { "id": "h", "kind": "leaf", "action": { "type": "hide" } }, { "id": "r", "kind": "empty" },
            { "id": "u", "kind": "empty" }, { "id": "quit", "kind": "leaf", "action": { "type": "quit" } } ] } },
          { "id": "e", "kind": "empty" }, { "id": "f", "kind": "empty" } ] } } }
        """#)
        guard let quit else { t.check(false, "the fixture opens"); return }
        var e = Editor(quit)
        let why = e.perform([.remove(root, 5)])
        t.check(why.map { Simple.plain($0.text).contains("move Quit") } == true && e.doc == quit, "an item whose removal would put Quit behind its folder: refused, and says what to do", "\(String(describing: why))")
        var tooMany: MenuDoc? = quit
        for k in 0..<40 { if case .success(let n)? = tooMany?.applying(.addMenu("m\(k)")) { tooMany = n } }
        let full = tooMany.flatMap { d -> String? in if case .failure(let r) = d.applying(.addMenu("one-more")) { return Simple.plain(r.text) } else { return nil } }
        t.check(full == "Your menus are full. Remove something first.", "too many menus", full ?? "accepted")
    }

    static func menus(_ t: Checker) {
        let made = ["Visual Studio Code", "Café Möbius", "微信", "1Password 8", "???", "Default", String(repeating: "Long ", count: 40)].map { Simple.menuKey(for: $0, taken: ["app"]) }
        t.check(made[0] == "visual-studio-code" && made[1] == "cafe-mobius" && made[3] == "1password-8" && made[4] == "app-2" && made[5] == "default-2"
                && made.allSatisfy { !$0.isEmpty && $0.utf8.count <= 64 && $0.allSatisfy { "abcdefghijklmnopqrstuvwxyz0123456789-".contains($0) } }, "a menu key from any app's name: allowed letters, unused", "\(made)")
        guard let d = try? MenuDoc.open(ConfigTests.repoFile("examples/menu-per-app.json"), home: ConfigTests.home).get() else { t.check(false, "the example opens"); return }
        t.check(d.simpleMenus(names).map(\.title) == ["Everywhere else", "Safari, Google Chrome, Firefox", "Xcode, VSCode, CLion, GoLand"], "menus go by their apps' names, a vendor's by the ones installed",
                "\(d.simpleMenus(names).map(\.title))")
        let (key, edits) = d.simpleAdd(app: "com.example.New", named: "New App")
        var e = Editor(d)
        let why = e.perform(edits)
        t.check(why == nil && key == "new-app" && e.doc.menuKey(for: "com.example.new") == "new-app" && e.doc.file?.menus["new-app"] == d.file?.menus["default"], "a menu for an app: a copy of the default, and Tacquin gives it to the app")
        let maker = try? d.applying(.addApp(MenuAppRow(prefix: "com.maker.", menu: "web"))).get()
        t.check(maker.map { $0.simpleAdd(app: "com.maker.Draw", named: "Draw") == ("web", []) } == true, "an app its maker's menu covers: that one")
        t.check(d.simpleAdd(app: "COM.apple.safari", named: "Safari") == ("web", []), "an app that has a menu: that one, no edits")
        let gone = e.perform(e.doc.simpleDelete("dev"))
        t.check(gone == nil && e.doc.menuNames == ["default", "new-app", "web"] && !e.doc.appRows.contains { $0.menu == "dev" } && e.doc.appRows.count == 4, "deleting a menu takes its app rows with it")
        let same = e.doc
        t.check(e.perform([.addMenu("fine"), .addApp(MenuAppRow(bundleID: "bad id", menu: "fine"))]) != nil && e.doc == same, "a change of several edits is all or nothing")
        let bare = ConfigTests.open(#"{ "schema": 2, "menus": { "my-work": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] } } }"#)
        t.check(bare?.simpleMenus(names).map(\.title) == ["My work"], "a menu no app names reads as its own name; a file without a default menu works")
    }

    /// Which apps get a menu.
    static func apps(_ t: Checker) {
        guard let d = ConfigTests.open(#"""
        { "schema": 2, "apps": [ { "bundleID": "com.apple.Safari", "menu": "web", "note": "kept" }, { "prefix": "com.jetbrains.", "menu": "dev" }, { "prefix": "com.apple.dt.", "menu": "dev" },
            { "prefix": "com.apple.", "menu": "web" }, { "bundleID": "com.jetbrains.CLion", "menu": "default" } ],
          "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] }, "dev": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] },
            "web": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] } } }
        """#) else { t.check(false, "the fixture opens"); return }
        t.check(d.simpleApps("dev", names).map(\.title) == ["All apps by Jetbrains", "Some apps by Apple"] && d.simpleApps("dev", names).map(\.row) == [1, 2]
                && d.simpleApps("web", names).map(\.title) == ["Safari", "All apps by Apple"] && d.simpleApps("web", names)[0].app == "com.apple.Safari",
                "a menu's apps by name, a maker's in words", "\(d.simpleApps("dev", names)) \(d.simpleApps("web", names))")
        t.check(d.simpleApps("default", names).map(\.title) == ["CLion"], "an app the file gives the default menu by name is listed there")
        func gives(_ id: String, _ key: String) -> (doc: MenuDoc?, from: String?) { let g = d.simpleGive(app: id, to: key); return (after2(d, g.edits), g.from) }
        let new = gives("com.example.New", "dev")
        t.check(new.from == nil && new.doc?.menuKey(for: "com.example.new") == "dev" && new.doc?.appRows.count == 6, "an app without a menu gets this one")
        let moved = gives("com.apple.SAFARI", "dev")
        t.check(moved.from == "web" && moved.doc?.menuKey(for: "com.apple.safari") == "dev" && moved.doc?.appRows.count == 5 && moved.doc?.json.at([.key("apps"), .index(0), .key("note")]) == .string("kept"),
                "one that has another menu: says which, and its row moves over (listed twice, Tacquin would reject the file)")
        let maker = gives("com.apple.dt.Xcode", "web")
        t.check(maker.from == "dev" && maker.doc?.menuKey(for: "com.apple.dt.Xcode") == "web" && maker.doc?.menuKey(for: "com.apple.dt.Instruments") == "dev",
                "one its maker's row gives another menu, the longest row as in Tacquin: a row of its own; the maker's others stay")
        t.check(d.simpleGive(app: "com.jetbrains.goland", to: "dev").edits.isEmpty && d.simpleGive(app: "com.apple.safari", to: "web").edits.isEmpty, "one that gets it already: nothing to change")
        let (key, edits) = d.simpleAdd(app: "com.jetbrains.clion", named: "CLion"), own = after2(d, edits)
        t.check(key == "clion" && own?.menuKey(for: "com.jetbrains.CLion") == "clion" && own?.appRows.count == 5, "a menu for an app that was given the default one: its own, in the same row")
        t.check(d.simpleAdd(app: "com.apple.dt.Xcode", named: "Xcode").key == "dev", "the menu an app has is the one Tacquin would give it")
        let alone = after2(d, [.removeApp(2), .removeApp(1)])
        t.check(alone?.simpleApps("dev", names).isEmpty == true && alone?.menuNames.contains("dev") == true && alone?.verdict.problems.isEmpty == true, "without its last app the menu stays")
        t.check(ConfigTests.refusal(d.applying(.appMenu(9, "dev"))) != nil && ConfigTests.refusal(d.applying(.appMenu(0, "gone"))) != nil, "no such row, no such menu: refused")
    }

    /// Menus no app gets: the two-finger dial's.
    static func wheel(_ t: Checker) {
        let d = MenuDoc.starter(home: ConfigTests.home), (key, edits) = d.simpleAddMenu(named: "Müsic & Films"), made = after2(d, edits)
        t.check(key == "music-films" && made?.file?.menus[key] == d.file?.menus["default"] && made?.appRows.isEmpty == true && made?.simpleMenus(names).contains { $0.title == "Music films" } == true,
                "a menu with a name and no app: a copy of the default one", key)
        t.check(["", "  ", "🎬"].allSatisfy { d.simpleAddMenu(named: $0).key == "menu" } && made?.simpleAddMenu(named: "music films").key == "music-films-2", "no usable name, a name taken: still a valid new one")
        let holds = " holds"
        t.check(d.simpleWhere("dock").contains("two fingers") && !d.simpleWhere("dock").contains(holds) && d.simpleWhere("default").contains("without a menu of its own") && d.simpleWhere("default") != d.simpleWhere("dock"),
                "it says how it is reached; the default one says where it opens", d.simpleWhere("dock"))
        // The dial has room for eight: what it says of each menu is what `Wheel.menus` does, from any menu open and with the app's own beside.
        var many = d
        for n in 0..<8 {
            guard let set = many.verdict.set else { t.check(false, "the menus load"); return }
            let keys = many.menuNames
            let wrong = keys.filter { k in k != "default" && many.simpleWhere(k).contains(holds) != !(keys.allSatisfy { Wheel.menus(set, current: $0, app: true).contains(k) }) }
            t.check(wrong.isEmpty, "with \(keys.count) menus, one that may be missing on the dial says so, and no other", "\(wrong)")
            many = after2(many, [.addMenu("m\(n)")]) ?? many
        }
        t.check(many.simpleWhere("windows").contains(holds) && !many.simpleWhere("dock").contains(holds), "the last by name may be missing, an early one never", many.simpleWhere("windows"))
        t.check(ConfigTests.open(#"{ "schema": 2, "apps": [ { "bundleID": "a.b", "menu": "x" } ], "menus": { "x": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] } } }"#)?.simpleWhere("x") == "", "a menu of an app needs no such words")
    }

    static let app = MenuSet.appKey

    /// Menus m0, m1 ... beside the default one, `web` given to Safari, unknown keys here and there; `dial` as the file's text for that key.
    static func many(_ n: Int, dial: String? = nil) -> MenuDoc? {
        let ring = #"{ "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ], "note": 1 }"#
        let extra: [String] = (0..<n).map { "\"m\($0)\": " + ring }
        let menus: String = (["\"default\": " + ring, "\"web\": " + ring] + extra).joined(separator: ", ")
        let list: String = dial.map { ", \"dial\": " + $0 } ?? ""
        return ConfigTests.open(#"{ "schema": 2, "future": [1], "apps": [ { "prefix": "com.apple.", "menu": "web", "note": "kept" }, { "bundleID": "com.apple.Safari", "menu": "web" }, { "bundleID": "a.b", "menu": "default" } ], "menus": { "# + menus + " }" + list + " }")
    }

    /// The dial's page: what it shows, and its edits.
    static func dial(_ t: Checker) {
        let d = MenuDoc.starter(home: ConfigTests.home), shown = ["default", app, "dock", "windows"]
        t.check(d.dial == shown && d.file?.dial == nil && d.simpleItems(at: .dial, names).map(\.title) == ["Everywhere", "This app", "Dock", "Windows"], "no list in the file: the menus Tacquin picks, called what its dial calls them")
        t.check(d.simpleItems(at: .dial, names).map(\.menu) == ["default", nil, "dock", "windows"] && d.simpleItems(at: .dial, names).allSatisfy { !$0.empty && !$0.off }, "each can be opened but the open app's own")
        let e = ConfigTests.ok(t, d, .dial(shown), "written as it is shown")
        t.check(e?.file?.dial == shown && e?.verdict.set?.dial == shown && e?.dial == shown, "Tacquin reads the list back")
        t.check(d.simpleDial { $0.reverse(); $0.reverse() }.isEmpty && d.simpleDialSet(0, "default").isEmpty, "what changes nothing is no edit: the file gets no list")
        t.check(d.simpleDialSet(0, "windows") == [.dial(["windows", app, "dock", "default"])], "a menu that is on it already swaps the two places")
        t.check(after2(d, d.simpleDialSet(1, "gone")) == nil, "a menu that is not there is refused")
        let less = after2(d, d.simpleDial { $0.remove(at: 0) })
        t.check(less?.dial == [app, "dock", "windows"] && less?.menuNames == d.menuNames, "taking one off leaves the menu itself")
        t.check(less?.simpleDialSet(1, "default") == [.dial([app, "default", "windows"])], "one that is not on it takes the place")
        t.check(less?.simpleDialAdd(after: 0, names) == [.dial([app, "default", "dock", "windows"])], "Add puts the first one that is missing after the chosen place")
        t.check(d.simpleDialAdd(after: 0, names).isEmpty, "all of them on it: nothing to add")
        let own = after2(d, [.dial(["dock", "windows"])])
        t.check(own?.simpleDialAdd(after: 1, names) == [.dial(["dock", "windows", "default"])] && own.flatMap { after2($0, [.dial(["dock", "windows", "default"])]) }?.simpleDialAdd(after: 5, names) == [.dial(["dock", "windows", "default", app])],
                "the app's own commands come last")
        func says(_ e: Edit) -> String { ConfigTests.refusal(d.applying(e)).map(Simple.plain) ?? "accepted" }
        t.check(says(.dial(["dock"])).contains("at least two menus") && says(.dial([])).contains("at least two menus"), "fewer than two is refused in plain words", says(.dial(["dock"])))
        let ten = many(8), all = (0..<8).map { "m\($0)" } + ["default"]
        t.check(ten.map { ConfigTests.refusal($0.applying(.dial(all))).map(Simple.plain)?.contains("up to eight") == true } == true && ten.flatMap { after2($0, [.dial(Array(all.prefix(8)))]) }?.dial.count == 8, "more than eight too; eight are taken")
        t.check(ten?.dial == ["default", app, "m0", "m1", "m2", "m3", "m4", "m5"] && ten?.simpleDial { $0.swapAt(0, 1) } == [.dial([app, "default", "m0", "m1", "m2", "m3", "m4", "m5"])], "of many menus the eight Tacquin shows are the list the first edit writes")
        t.check(d.simpleDialChoices(names).map(\.key) == ["default", "dock", "windows", app] && d.simpleDialChoices(names).map(\.title) == ["Everywhere else", "Dock", "Windows", Simple.openApp], "the choices are the menus by the names of the list, and the open app's own")
        let bare = ConfigTests.open(#"{ "schema": 2, "menus": { "my-work": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] } } }"#)
        t.check(bare?.dial == ["default", app, "my-work"] && bare?.simpleDialChoices(names).map(\.key) == ["default", "my-work", app] && bare?.simpleItems(at: .dial, names)[0].menu == nil && bare?.simpleItems(at: .dial, names)[0].off == false,
                "a file without a default menu: Tacquin's built-in one is on the dial, and there is nothing to open")

        // Icons and names are Tacquin's, whatever the list of menus calls it.
        let w = many(0), at = w?.simpleItems(at: .dial, names) ?? []
        t.check(at.map(\.title) == ["Everywhere", "This app", "Web"] && at.map(\.app) == ["a.b", nil, "com.apple.safari"] && w?.simpleMenus(names).last?.title.contains("Safari") == true,
                "a menu named after its apps in the list is called by its own name here, as on the real dial", "\(at.map(\.app))")

        // Deleting, and adding a menu made for it.
        let three = many(2, dial: #"["m0", "web", "m1"]"#), two = many(1, dial: #"["web", "m0"]"#)
        let gone = three.flatMap { after2($0, $0.simpleDelete("web")) }
        t.check(gone?.file?.dial == ["m0", "m1"] && gone?.menuNames == ["default", "m0", "m1"] && gone?.appRows.count == 1 && gone?.verdict.problems.isEmpty == true, "deleting a menu takes it off the dial, with its app rows")
        let back = two.flatMap { after2($0, $0.simpleDelete("m0")) }
        t.check(back != nil && back?.json.at([.key("dial")]) == nil && back?.dial == ["default", app, "web"], "with one left there the list goes, and Tacquin picks again")
        let missing = many(1, dial: #"["web", "default", "nope"]"#)
        t.check(missing?.verdict.loads == false && missing.flatMap { after2($0, $0.simpleDelete("web")) }?.file?.dial == ["default", "nope"], "a missing menu that only moves up a place is not a new mistake")
        t.check(two?.simpleDelete("default").contains(.dial(nil)) == false && many(1)?.simpleDelete("m0") == [.removeMenu("m0")], "a menu that is not on a list leaves it alone")
        let made = two.map { $0.simpleAddMenu(named: "Films") }, on = two.flatMap { after2($0, made?.edits ?? []) }
        t.check(on?.file?.dial == ["web", "m0", "films"] && on?.simpleWhere("films").contains("two fingers") == true, "a menu made for the dial goes on the list")
        t.check(many(0)?.simpleAddMenu(named: "Films").edits == [.addMenu("films")], "with no list Tacquin puts it there itself")

        // Lists by hand that Tacquin rejects: shown as far as they can be, and an edit mends them.
        let long = many(8, dial: #"["m0", "m1", "m2", "m3", "m4", "m5", "m6", "m7", "web"]"#), none = many(0, dial: "[]"), odd = many(0, dial: #"["web", "nope", "web"]"#)
        t.check(long?.verdict.loads == false && long?.dial.count == 8 && long.flatMap { after2($0, $0.simpleDial { $0.swapAt(0, 1) }) }?.verdict.savable == true, "a list of nine")
        t.check(none?.verdict.loads == false && none?.dial.count == 2 && none.flatMap { after2($0, $0.simpleDial { $0.reverse() }) }?.verdict.savable == true, "an empty one")
        let o = odd?.simpleItems(at: .dial, names) ?? []
        t.check(o.map(\.off) == [false, true, false] && o.last?.menu == "web" && o[safe: 1]?.note?.contains("missing") == true && odd?.verdict.rejected.count == 2, "a menu that is not there says so")
        t.check(odd.flatMap { after2($0, $0.simpleDial { $0 = ["web", "default"] }) }?.verdict.savable == true, "and can be replaced")
        t.check((try? MenuDoc.open(Data(#"{"schema": 1, "menu": {"nodes": []}, "dial": ["default"]}"#.utf8), home: "").get()) == nil, "a schema 1 file with a list, which Tacquin ignores today, is not opened")

        // Where the editor is.
        var x = Editor(d)
        x.go(.dial)
        x.select(3)
        t.check(x.place == .dial && x.selected == 3 && x.ring == nil && !x.fromDial, "the dial is a place of its own")
        let kept = x
        t.check(x.enter(3) && x.place == Place("windows") && x.fromDial && x.selected == nil, "a menu on it opens from there")
        _ = x.perform([.empty(Place("windows"), 0)])
        x.back()
        t.check(x.place == .dial && x.selected == 3 && !x.fromDial, "and Back leads to its place")
        x.select(1)
        t.check(!x.enter(1) && x.place == .dial, "the open app's own has nothing to open")
        _ = x.enter(2)
        _ = x.enter(0)
        x.go(Place("dock"))
        x.back()
        t.check(x.place == Place("dock"), "a menu clicked in the list has no way back")
        t.check(x.going(to: kept).place == .dial && x.going(to: kept).selected == 3, "undo goes to the dial where the change was made there")
        x.go(.dial)
        x.select(3)
        _ = x.perform(d.simpleDial { $0.removeLast() })
        t.check(x.selected == nil && x.place == .dial, "a place that is gone is not selected")
    }

    /// A menu's name is its key: under another one it is still the same menu for everything that names it.
    static func rename(_ t: Checker) {
        guard let d = many(2, dial: #"["m0", "This app", "web"]"#) else { t.check(false, "the fixture opens"); return }
        let r = ConfigTests.ok(t, d, .renameMenu("web", to: "surf"), "a menu gets another name")
        t.check(r?.json.at([.key("menus"), .key("surf")]) == d.json.at([.key("menus"), .key("web")]) && r?.json.at([.key("menus"), .key("web")]) == nil && r?.json.at([.key("future")]) == d.json.at([.key("future")]),
                "the menu itself is as it was, unknown keys too")
        t.check(r?.appRows.map(\.menu) == ["surf", "surf", "default"] && r?.json.at([.key("apps"), .index(0), .key("note")]) == .string("kept") && r?.menuKey(for: "com.apple.safari") == "surf", "its apps still get it, by maker or by id")
        t.check(r?.file?.dial == ["m0", app, "surf"], "it keeps its place on the dial")
        ConfigTests.no(t, d, .renameMenu("web", to: "m0"), "exists", "a name that is taken: refused")
        ConfigTests.no(t, d, .renameMenu("web", to: "default"), "exists", "the default menu's name: refused")
        ConfigTests.no(t, d, .renameMenu("default", to: "x"), "renamed", "the default menu itself: refused")
        ConfigTests.no(t, d, .renameMenu("nope", to: "x"), "renamed", "a menu that is not there: refused")
        ConfigTests.no(t, d, .renameMenu("web", to: "My Web"), "not 1-64", "letters a menu's name cannot have: refused")
        t.check(d.simpleRename("web", "Müsic & Films") == [.renameMenu("web", to: "music-films")] && d.simpleRename("web", "M0") == [.renameMenu("web", to: "m0-2")], "typed words become a name Tacquin takes, and never one that is taken")
        t.check(d.simpleRename("web", " Web ").isEmpty && d.simpleRename("web", "  ").isEmpty, "the same name, or none typed: nothing to change")
        t.check(ConfigTests.refusal(d.applying(d.simpleRename("web", "🎬").last ?? .dial(nil))).map(Simple.plain)?.contains("letter") == true, "a name without a letter is refused in plain words")
        guard let auto = many(2) else { return }
        t.check(auto.simpleRename("m0", "Zoo") == [.renameMenu("m0", to: "zoo")], "from the menu's own page only the name changes")
        let named = after2(auto, auto.simpleRename("m0", "Zoo", onDial: true))
        t.check(auto.dial == ["default", app, "m0", "m1", "web"] && named?.dial == ["default", app, "zoo", "m1", "web"], "from the dial's page its place does not shift with the name")
        t.check(auto.simpleRenames("web") && !auto.simpleRenames("default") && !auto.simpleRenames(app), "the default menu and the open app's own keep theirs")
        let bad = ConfigTests.open(#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] }, "bad": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "a", "kind": "empty" } ] } }, "dial": ["bad", "default"] }"#)
        let left = bad?.simpleItems(at: .dial, names).first
        t.check(bad?.simpleRenames("bad") == false && left?.off == true && left?.note?.contains("mistake") == true, "one Tacquin leaves out keeps its name until it is mended, and the dial's page says that it is left out")
    }

    /// Every sentence about where a menu opens is checked against `Wheel.menus` itself, with each menu open.
    static func dialWhere(_ t: Checker) {
        let lists: [(String, MenuDoc?)] = [("no list", many(1)), ("no list, too many menus", many(8)), ("no list, just enough room", many(4)), ("two of them", many(3, dial: #"["m0", "This app"]"#)), ("eight", many(10, dial: #"["m0", "m1", "m2", "m3", "default", "m4", "m5", "m6"]"#)),
                                           ("eight with the default one last", many(10, dial: #"["m0", "m1", "m2", "m3", "m4", "m5", "m6", "default"]"#)), ("seven", many(10, dial: #"["m0", "m1", "m2", "m3", "m4", "m5", "m6"]"#)), ("only one", many(2, dial: #"["m1"]"#))]
        for (what, doc) in lists {
            guard let doc, let set = doc.verdict.set else { t.check(false, "\(what): opens"); continue }
            var wrong: [String] = []
            for key in doc.menuNames where key != "web" {
                let others: [String] = (doc.menuNames + [app]).filter { $0 != key }, says = doc.simpleWhere(key)
                let on: [Bool] = others.map { Wheel.menus(set, current: $0, app: true).contains(key) }
                let fine: Bool
                if key == "default" { fine = says.contains("bring up this menu") == Wheel.menus(set, current: app, app: true).contains(key) && says.contains("not on the two-finger dial") != says.contains("bring up this menu") }
                else if !on.contains(true) { fine = says.contains("nothing opens it now") != says.contains("has no room") && says.contains("has no room") == (doc.dial.count == 8) && !says.contains("To reach it") }
                else { fine = says.contains("To reach it") && says.contains("not always on it") == on.contains(false) }
                if !fine { wrong.append("\(key): \(says)") }
            }
            t.check(wrong.isEmpty, "\(what): where each menu says it opens is what Tacquin does", "\(wrong)")
        }
        let full = many(8, dial: #"["m0", "m1", "m2", "m3", "m4", "m5", "m6", "m7"]"#), new = full.flatMap { after2($0, $0.simpleAddMenu(named: "Films").edits) }
        t.check(new?.file?.dial?.count == 8 && new?.simpleWhere("films").contains("no room") == true, "a menu made for a dial that is full is not on it, and says so", new?.simpleWhere("films") ?? "-")
    }

    static func history(_ t: Checker) {
        var h = History(), e = Editor(MenuDoc.builtin(home: ConfigTests.home))
        t.check(h.undo == nil && h.redo == nil, "nothing to undo at first")
        let before = e
        _ = e.perform([.empty(root, 0)])
        h.did(before, e)
        let first = e
        _ = e.perform([.empty(root, 1)])
        h.did(first, e)
        t.check(h.undo?.doc == first.doc, "undo is the document before the last change")
        h.undid()
        t.check(h.undo?.doc == before.doc && h.redo?.doc == e.doc, "then the one before; redo is what was undone")
        h.redid()
        h.undid()
        h.did(first, e)
        t.check(h.redo == nil, "a new change ends redo")
        for _ in 0..<150 { h.did(before, e) }
        var steps = 0
        while h.undo != nil { h.undid(); steps += 1 }
        t.check(steps == 100, "it keeps a hundred steps")
        let saved = e.doc.stamped()
        e.reset(saved)
        let back = e.going(to: before)
        t.check(back.doc.stamped().file?.revision == (saved.file?.revision ?? 0) + 1 && back.doc.file?.menus == before.doc.file?.menus, "what undo saves is a newer revision of the older menus")
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

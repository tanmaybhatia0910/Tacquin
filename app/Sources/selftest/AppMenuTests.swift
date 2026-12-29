// The adaptive menu (2026-12-27): which commands go on the ring, when it opens, what a pick fires, and the reader's own rules.
// SAFETY: pure values and the reducer; no app is read, nothing is pressed.
import Foundation
import Platform
import InputCore
import ShellCore

enum AppMenuTests {
    static func part(_ title: String, _ from: UInt64, _ n: Int, shortcuts: Set<Int> = []) -> AppMenuPart {
        AppMenuPart(title: title, commands: (0..<n).map { AppCommand(id: from + UInt64($0), title: "\(title) \($0)", shortcut: shortcuts.contains($0)) })
    }
    static let rhino = [part("File", 100, 12, shortcuts: [0, 2, 5, 6, 11]), part("Edit", 200, 3), part("View", 300, 1), part("Empty", 400, 0)]

    static func opened(_ parts: [AppMenuPart], set: MenuSet, front: String) -> Session {
        var x = Session(ShellState(config: F.config))
        x.s.menuSet = set
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        x.send(.frontAppChanged(front), at: 9.1)
        x.send(.appMenuChanged(parts), at: 9.5)
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        return x
    }
    static func model(_ x: Session) -> RingModel? { RingModel.make(x.s, pinNames: Trace.names) }

    static func run(_ t: Checker) {
        build(t)
        opens(t)
        rules(t)
        edgeJobs(t)
    }

    static func edgeJobs(_ t: Checker) {
        t.section("the bottom edge's job: the app's own tab or zoom commands, by their shortcuts")
        func command(_ id: UInt64, _ key: String) -> AppCommand { AppCommand(id: id, title: "x\(id)", shortcut: true, key: key) }
        let tabs = AppMenuPart(title: "Window", commands: [command(1, "⌃⇥"), command(2, "⌃⇧⇥")]), zoom = AppMenuPart(title: "View", commands: [command(3, "⌘-"), command(4, "⌘+")])
        let both = EdgeJob.all(in: [zoom, tabs], app: "com.apple.Safari")
        t.check(both.map(\.kind) == [.tabs, .zoom] && both.first?.right == 1 && both.first?.left == 2 && both.last?.right == 4 && both.last?.left == 3, "tabs first, zoom where they are off; right is next and closer", "\(both)")
        t.check(EdgeJob.all(in: [zoom, tabs], app: "com.figma.Desktop").map(\.kind) == [.zoom, .tabs], "in a design app zoom comes first")
        let layers = AppMenuPart(title: "Arrange", commands: [command(5, "⇧⌘]"), command(6, "⇧⌘[")]), half = AppMenuPart(title: "View", commands: [command(7, "⌘+")])
        t.check(EdgeJob.all(in: [layers, half], app: nil).isEmpty, "⇧⌘] is not taken for tabs, and one command of a pair is no job")
        let sheet = [AppMenuPart(title: "Edit", commands: [command(8, "⌘-")]), AppMenuPart(title: "Insert", commands: [command(9, "⌘+")])]
        t.check(EdgeJob.all(in: sheet, app: nil).isEmpty, "⌘+ and ⌘- in two menus (insert and delete cells) are not zoom")
        t.check(AppCommand.key("\t", code: nil, modifiers: 12) == "⌃⇥" && AppCommand.key("", code: 48, modifiers: 13) == "⌃⇧⇥" && AppCommand.key("+", code: nil, modifiers: 0) == "⌘+", "the Tab key by its character or its code")
    }

    static func build(_ t: Checker) {
        t.section("adaptive menu: the app's own menus in their order; commands with a shortcut first; never more than 8, whatever the app has")
        let set = WheelTests.menus(["default": WheelTests.ownerNodes])
        var x = opened(rhino, set: set, front: "com.rhino")
        let root = model(x)
        t.check(x.hud?.menuKey == MenuSet.appKey && root?.slots.map(\.title) == ["File ▸", "Edit ▸", "View ▸"] && root?.slots.allSatisfy { $0.liveness == .live } == true,
                "File, Edit and View; a menu with nothing in it is left out", "\(String(describing: root?.slots.map(\.title)))")
        x.s.hud?.level = Level(path: [0])
        let file = model(x)?.slots.map(\.title)
        x.s.hud?.level = Level(path: [2])
        let view = model(x)?.slots.map(\.title)
        t.check(file == ["File 0", "File 2", "File 5", "File 6", "File 11"] && view == ["View 0", ""], "File shows its five with shortcuts, in order; a single command gets a gap beside it",
                "\(String(describing: file)) \(String(describing: view))")
        let big = (0..<12).map { part("M\($0)", UInt64($0) * 1000, 60, shortcuts: Set(0..<60)) }
        var y = opened(big, set: set, front: "com.big")
        let eight = model(y)?.slots.count
        y.s.hud?.level = Level(path: [7])
        t.check(eight == 8 && model(y)?.slots.count == 8, "12 menus of 60 commands: 8 and 8")
        let pile = "e" + String(repeating: "\u{301}", count: 90)
        let odd = AppMenuPart(title: "A\u{202E}b", commands: [AppCommand(id: 1, title: pile, shortcut: true), AppCommand(id: 2, title: " \n", shortcut: true), AppCommand(id: 3, title: String(repeating: "x", count: 5000), shortcut: true)])
        var z = opened([odd], set: set, front: "com.odd")
        let head = model(z)?.slots.map(\.title)
        z.s.hud?.level = Level(path: [0])
        t.check(head == ["Ab ▸", ""] && model(z)?.slots.count == 2 && z.hud?.menuKey == MenuSet.appKey, "odd titles are cleaned and cut, a blank one is dropped, and the menu survives them", "\(String(describing: head))")
    }

    static func opens(_ t: Checker) {
        t.section("adaptive menu: opens in an app the file has no menu for; the file's own menu wins; nothing to show falls back; always on the dial")
        guard let file = try? JSONDecoder().decode(MenuFile.self, from: Data(#"""
            {"schema": 2, "revision": 1, "writer": "t", "menus": {"default": {"nodes": [{"id": "a", "kind": "leaf", "action": {"type": "hide"}}, {"id": "b", "kind": "empty"}]},
             "web": {"nodes": [{"id": "a", "kind": "leaf", "action": {"type": "hide"}}, {"id": "b", "kind": "empty"}]}}, "apps": [{"bundleID": "com.apple.Safari", "menu": "web"}, {"prefix": "com.adobe.", "menu": "default"}]}
            """#.utf8)), let set = try? ValidatedMenu.compile(file, home: "").get().set else { t.check(false, "the fixture compiles"); return }
        t.check(opened(rhino, set: set, front: "com.apple.Safari").hud?.menuKey == "web" && opened(rhino, set: set, front: "com.adobe.Photoshop").hud?.menuKey == "default",
                "Safari has a row, Adobe's apps a prefix row: the file's menu opens")
        t.check([[], [part("File", 1, 1)], [part("File", 1, 0)]].allSatisfy { opened($0, set: set, front: "com.rhino").hud?.menuKey == "default" }, "no menu bar, a single command, or none: the default menu")
        var x = opened(rhino, set: set, front: "com.rhino")
        let r = WheelTests.orbit(&x, WheelTests.sweep(-80))
        t.check(r.before?.dial?.menus == ["default", MenuSet.appKey, "web"] && x.hud?.menuKey == "default", "on the dial it comes second, and one step back opens the default menu")
        var s = opened(rhino, set: set, front: "com.apple.Safari")
        WheelTests.orbit(&s, WheelTests.sweep(-80))
        t.check(s.hud?.menuKey == MenuSet.appKey && model(s)?.slots.count == 3, "from Safari's own menu one step opens the adaptive one", "\(String(describing: s.hud?.menuKey))")
        // A list that comes while the ring is open waits for the close; another app's list never shows.
        var h = opened(rhino, set: set, front: "com.rhino")
        h.send(.appMenuChanged([part("New", 900, 4)]), at: 10.5)
        let held = model(h)?.slots.count
        h.send(.threeFingerTap(F.ctx(2)), at: 11.5)
        h.send(.threeFingerTap(F.ctx(3)), at: 13)
        t.check(held == 3 && h.hud != nil && model(h)?.slots.map(\.title) == ["New ▸", ""], "a list read while the ring is open shows at the next open", "\(String(describing: model(h)?.slots.map(\.title)))")
        var g = opened(rhino, set: set, front: "com.rhino")
        g.send(.threeFingerTap(F.ctx(2)), at: 11.5)
        g.send(.frontAppChanged("com.other"), at: 12)
        g.send(.threeFingerTap(F.ctx(3)), at: 13)
        t.check(g.hud?.menuKey == "default" && g.s.appMenu == nil, "in another app the last app's commands are gone at once, before its own are read")
    }

    static func rules(_ t: Checker) {
        t.section("adaptive menu: an Option twin of the command above it is left out, and nothing else")
        t.check(!AppMenus.isTwin(key: "W", modifiers: 0, after: nil) && !AppMenus.isTwin(key: "", modifiers: 8, after: ("", 8))
                && !AppMenus.isTwin(key: "S", modifiers: 1, after: ("S", 0)), "Close, a command without a key, and Save As after Save are commands")
        t.check(AppMenus.isTwin(key: "W", modifiers: 2, after: ("W", 0))
                && !AppMenus.isTwin(key: "W", modifiers: 2, after: ("M", 0)), "Close All (\u{2325}\u{2318}W) right under Close (\u{2318}W), is a twin")
        t.section("adaptive menu: a pick fires the command's id only; no file can hold one; quit and delete are never offered; a dry run presses nothing")
        let set = WheelTests.menus(["default": WheelTests.ownerNodes])
        var x = opened(rhino, set: set, front: "com.rhino")
        x.s.hud?.level = Level(path: [0])
        let fx = x.click(sector: 1, at: 11)
        t.check(fired(fx) == .appCommand(id: 102) && x.hud == nil, "File's second command fires its own id, and the ring closes", "\(fx)")
        let printed = "\(fx)" + ClipRingTests.json(fx) + (x.records.last.map { ClipRingTests.json($0) } ?? "File 2")
        t.check(!printed.contains("File 2"), "no title in what the pick does or records")
        let node = try? JSONEncoder().encode(MenuAction.appCommand(id: 7, key: "⌘S"))
        let back = node.flatMap { try? JSONDecoder().decode(MenuAction.self, from: $0) }
        let typed = try? JSONDecoder().decode(MenuAction.self, from: Data(#"{"type":"appCommand","id":7}"#.utf8))
        t.check(back == .unsupported(type: "appCommand") && typed == back, "written to a file or typed into one, it is unsupported", "\(String(describing: back))")
        t.check(!AppMenus.offered(key: "q", code: nil, glyph: nil) && !AppMenus.offered(key: "", code: 51, glyph: nil) && !AppMenus.offered(key: "", code: nil, glyph: 0x17)
                && !AppMenus.offered(key: "\u{7F}", code: nil, glyph: nil) && AppMenus.offered(key: "S", code: nil, glyph: nil) && AppMenus.offered(key: "", code: nil, glyph: 0),
                "⌘Q and anything on a Delete key are left out by their keys, in any language")
        let keys = [AppCommand.key("s", code: nil, modifiers: 1), AppCommand.key("P", code: nil, modifiers: 0), AppCommand.key("", code: 123, modifiers: 6), AppCommand.key("\u{F704}", code: nil, modifiers: 8),
                    AppCommand.key("F", code: nil, modifiers: 16), AppCommand.key("", code: nil, modifiers: 0), AppCommand.key("\r", code: 36, modifiers: 8)]
        t.check(keys == ["⇧⌘S", "⌘P", "⌃⌥⌘←", "", "", "", "↩"], "a shortcut reads as menus write it; one without a plain sign shows none", "\(keys)")
        let named = AppMenuPart(title: "File", commands: [AppCommand(id: 1, title: "Save", shortcut: true, key: "⌘S"), AppCommand(id: 2, title: "Tips", shortcut: false)])
        var k = opened([named], set: set, front: "com.rhino")
        let head = model(k)?.faces.first
        k.s.hud?.level = Level(path: [0])
        t.check(head?.symbol == "" && model(k)?.faces.map(\.key) == ["⌘S", ""], "a command shows its shortcut; the app's menus are words alone")
        t.check(!EffectPolicy.executes(.appCommand(id: 1), dry: true) && EffectPolicy.executes(.appCommand(id: 1), dry: false), "a dry run presses nothing")
    }
}

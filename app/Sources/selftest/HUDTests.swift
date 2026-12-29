// What the HUD draws, as far as it is pure (2026-12-27): the recent files' names,
// the haptic tick and the icons. The HUD module itself is not linked here (no view, no window); its geometry and choices are
// ShellCore's. Registered after MenuWiringTests: its `Session.send` steps are not in the M3 trace.
// SAFETY: pure values, the reducer, one temp folder and fake readers; Spotlight is never asked, nothing is shown or felt.
import AppKit
import Foundation
import Platform
import ShellCore

enum HUDTests {
    @MainActor
    static func run(_ t: Checker) {
        recentFaces(t)
        recentNames(t)
        recentReader(t)
        haptic(t)
        icons(t)
    }

    static func model(_ x: Session) -> RingModel? { RingModel.make(x.s, pinNames: Trace.names) }

    // MARK: Recent files by name (docs/19 §4, owner ruling 2026-11-22)

    static func recentFaces(_ t: Checker) {
        t.section("recent names: the ring model carries the file's id and no name; a new list redraws the ring")
        guard let m = RecentTests.menu() else { t.check(false, "the recent fixture compiles"); return }
        let a = model(RecentTests.opened(m, recent: [7, 8])), b = model(RecentTests.opened(m, recent: [9, 10]))
        t.check(a?.faces.map(\.recent) == [nil, 7, 8, nil, nil, nil, nil, nil] && a?.faces.count == a?.slots.count,
                "each recent slot carries its file's id, every other slot and one past the end none", "\(String(describing: a?.faces.map(\.recent)))")
        t.check(a?.slots == b?.slots && a?.caption == b?.caption && a != b, "two lists with the same generic titles are different rings")
        let root = MenuRing([.leaf("mine", .openRecent(1), label: "Latest"), .leaf("r1", .openRecent(1))])
        guard let l = try? ValidatedMenu.compile(MenuFile(menus: ["default": root]), home: "", recent: true).get() else { t.check(false, "compiles"); return }
        var names = RecentNames<Int>()
        names.take([(7, "Budget.xlsx", 1)], open: [])
        let f = model(RecentTests.opened(l, recent: [7]))?.faces ?? []
        t.check(f.map { names.name($0) } == [nil, "Budget.xlsx"] && f.map { names.icon($0) } == [1, 1],
                "a node's own label wins over the file's name; the file's icon shows on both", "\(f)")
    }

    static func recentNames(_ t: Checker) {
        t.section("recent names: found by file id, frozen while the ring is open, gone with their ids and with the switch")
        func face(_ id: UInt64?) -> SlotFace { SlotFace(recent: id, labelled: false) }
        var n = RecentNames<Int>()
        n.take([(1, "One", 1), (2, "Two", 2)], open: [])
        t.check([1, 2, 3, nil].map { n.name(face($0)) } == ["One", "Two", nil, nil], "a name shows on its own file only; an unknown id and any other slot have none")
        // Open on [1, 2, 5]; 5 came without a name.
        n.take([(1, "Other", 9), (3, "Three", 3), (5, "Late", 5)], open: [1, 2, 5])
        t.check([1, 2, 3, 5].map { n.name(face($0)) } == ["One", "Two", "Three", nil] && n.icon(face(1)) == 1,
                "while the ring is open its files keep what they show, and a late name does not appear; the next list's names are held for the close")
        n.take([(4, "Four", nil)], open: [])
        t.check([1, 2, 3, 4].map { n.name(face($0)) } == [nil, nil, nil, "Four"], "after the close a new list replaces every name; expired ids keep none")
        n.take([(6, "Six", nil)], open: [4])
        n.clear()
        t.check([4, 6].allSatisfy { n.name(face($0)) == nil }, "the switch off drops every name, an open ring's too")
        n.take([(1, "a\u{202E}b\nc\u{07}", nil), (2, " \n ", 2)], open: [])
        t.check(n.name(face(1)) == "ab c" && n.name(face(2)) == nil && n.icon(face(2)) == 2,
                "control and direction-override characters never reach the ring; a blank name shows the generic title", "\(String(describing: n.name(face(1))))")
        n.take([(1, "secret", nil)], open: [])
        var dumped = ""
        dump(n, to: &dumped)
        t.check(!["\(n)", String(reflecting: n), dumped].contains { $0.contains("secret") }, "the table prints, reflects and dumps as a count")
    }

    static func recentReader(_ t: Checker) {
        t.section("recent names: the reader hands over ids, names and icons together, off Main; nothing prints a name")
        final class Box: @unchecked Sendable { var ids: [UInt64] = []; var shown: [RecentFiles.Shown] = []; var main = true; let sem = DispatchSemaphore(value: 0) }
        let b = Box(), d = MenuStoreTests.TempDir()
        d.write("secret-b.txt", Data("x".utf8))
        let found = [RecentFiles.Found(path: "/d/secret-a.pdf", used: 9, type: "com.adobe.pdf"), .init(path: d.path("secret-b.txt"), used: 8, type: "public.plain-text")]
        let r = RecentFiles(read: { found }, inspect: { _ in .mode(S_IFREG | 0o644) },
                            onShown: { b.shown = $0; b.main = Thread.isMainThread; b.sem.signal() }, onChange: { b.ids = $0 })
        r.refresh()
        _ = b.sem.wait(timeout: .now() + 5)
        let names = b.shown.map { ($0.name as NSString).deletingPathExtension }   // Finder may be set to hide extensions
        t.check(b.shown.map(\.id) == b.ids && b.ids == [1, 2] && names == ["secret-a", "secret-b"] && !b.main,
                "one entry per id, in the list's order, each with its own file's name, on the reader's queue", "\(b.ids) \(b.shown.count)")
        t.check(b.shown.allSatisfy { $0.icon?.width == 60 } && RecentFiles.icon(nil) == nil && RecentFiles.icon("no such type") == nil,
                "each has its type's icon, already drawn; an unknown type has none")
        var texts = b.shown.flatMap { ["\($0)", String(reflecting: $0)] } + ["\(b.shown)", "\(r)"], dumped = ""
        dump(b.shown, to: &dumped)
        texts.append(dumped)
        t.check(!texts.contains { $0.contains("secret") }, "an entry prints, reflects and dumps without the name")
        // The names go to the HUD's table; everything the reducer makes of the list carries ids.
        guard let m = RecentTests.menu() else { t.check(false, "the recent fixture compiles"); return }
        var x = RecentTests.opened(m, recent: b.shown.map(\.id))
        let ring = model(x)
        var table = RecentNames<CGImage>()
        table.take(b.shown.map { ($0.id, $0.name, $0.icon) }, open: [])
        let fx = x.click(sector: 1, at: 10.2)
        let all = [String(reflecting: ring), "\(x.s)", "\(fx)", ClipRingTests.json(fx)] + x.records.map { ClipRingTests.json($0) }
        t.check(ring.map { table.name($0.faces[1])?.hasPrefix("secret-a") == true && table.name($0.faces[2])?.hasPrefix("secret-b") == true } == true
                && !all.contains { $0.contains("secret") }, "the table names each dot; the ring model, state, effects and records never hold a name")
    }

    // MARK: The haptic tick (owner's request, 2026-12-27). Nothing is felt here: only the decision.

    static func haptic(_ t: Checker) {
        t.section("haptic tick: once each time another live item lights, by one finger or on the dial; never on a dimmed or empty one")
        var last: LitItem? = nil, ticks = 0
        func see(_ x: Session) {
            let now = LitItem(model(x), level: x.hud?.level)
            if LitItem.ticks(from: last, to: now) { ticks += 1 }
            last = now
        }
        // One finger over two of six items, resting on each, and through the dead zone back onto the second.
        var x = MenuNTests.opened(WheelTests.owner), t0 = 10.2
        func move(_ degrees: Double, _ r: Double = 20) { for _ in 0..<8 { x.send(.pad(F.one(degrees, r, downAt: 10.1)), at: t0); see(x); t0 += 0.01 } }
        see(x); let opened = ticks
        move(0); let first = ticks
        move(60); let second = ticks
        x = MenuNTests.opened(WheelTests.owner); last = nil; ticks = 0; t0 = 10.2     // short moves: a long path is a stroke
        move(60, 10); move(60, 0.5); let dark = ticks, off = last == nil
        move(60, 10); let again = ticks
        t.check([opened, first, second, dark, again] == [0, 1, 2, 1, 2] && off, "opening 0; one on each new item; none while it rests or goes dark; one when it lights again", "\([opened, first, second, dark, again])")
        // The dial: its opening and every menu it reaches, once.
        let set = WheelTests.menus(["default": WheelTests.ownerNodes, "web": WheelTests.webNodes, "dev": WheelTests.webNodes])
        var w = WheelTests.opened(set); last = nil; ticks = 0; t0 = 10.2
        var reached: [Int] = []
        for (d, mm) in WheelTests.along([(120, 12), (0, 0), (240, 12), (0, 0), (0, 12), (120, 12)]) {
            w.send(.pad(WheelTests.both(d, mm)), at: t0); see(w); t0 += 0.01
            if let i = model(w)?.dial?.index, i != reached.last { reached.append(i) }
        }
        t.check(reached == [1, 0, 2, 0, 1] && ticks == reached.count, "the dial: one tick as it opens and one for each menu it reaches", "\(ticks) \(reached)")
        // Nothing live: a menu of empty places and a pin that is not there.
        guard case .success(let dead) = CompiledMenu.compile(MenuTree(menu: MenuRing([.empty("a"), .empty("b"), .empty("c")]))) else { t.check(false, "compiles"); return }
        x = MenuNTests.opened(dead); last = nil; ticks = 0; t0 = 10.2
        move(0); move(120)
        t.check(ticks == 0 && model(x)?.dotOnPad != nil, "over empty places: none")
        x = MenuNTests.opened(WheelTests.owner); last = nil; t0 = 10.2
        move(0)
        let a = LitItem(model(x), level: .one), b = LitItem(model(x), level: Level(path: [2]))
        t.check(a != nil && LitItem.ticks(from: a, to: b) && !LitItem.ticks(from: a, to: a) && !LitItem.ticks(from: a, to: nil), "the same place on another ring is another item")
    }

    // MARK: Icons (2026-12-27)

    static func icons(_ t: Checker) {
        t.section("icons: every symbol exists in macOS; each verb shows its own; a node's icon from menu.json reaches the ring")
        let set = MenuAction.openSet([])
        let actions: [MenuAction] = SnapPlace.allCases.map { .snapWindow(to: $0.rawValue) } + ScreenshotTo.allCases.map { .screenshotArea(to: $0.rawValue) }
            + BackKind.allCases.map { .back($0) } + [set, .openURL("https://example.com"), .openFile(path: "/a/b.txt"), .openFile(path: "/a/b")]
        let missing = actions.filter { a in a.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) } == nil }
        t.check(missing.isEmpty, "macOS has a symbol for each snap place, screenshot, back verb, workspace, link, file and folder", "\(missing)")
        t.check(Set(SnapPlace.allCases.map(\.symbol)).count == SnapPlace.allCases.count && Set(BackKind.allCases.map { MenuAction.back($0).symbol }).count == 3,
                "no two snap places look the same, nor two back verbs")
        let folders = ["/Users/Shared", "/", "/a/b/", "/a.b/c", "/home/.config"], files = ["/a/b.txt", "/a/My notes.pdf"]
        t.check(folders.allSatisfy { MenuAction.openFile(path: $0).symbol == "folder" } && files.allSatisfy { MenuAction.openFile(path: $0).symbol == "doc" },
                "a path with an extension is a file, any other a folder")
        t.check([MenuAction.openApp(dock: 1), .hide, .quit, .reveal, .openRunning(1), .openRecent(1), .copyClip(index: 1)].allSatisfy { $0.symbol == nil },
                "apps, Hide, Quit, Reveal, recent files and clips keep the icon they had")
        let json = """
        {"schema": 2, "revision": 1, "writer": "test", "menus": {"default": {"nodes": [
          {"id": "a", "kind": "leaf", "icon": {"symbol": "star"}, "action": {"type": "openApp", "app": {"dock": 1}}},
          {"id": "b", "kind": "branch", "icon": {"symbol": "no such symbol"}, "label": "B", "ring": {"nodes": [
            {"id": "c", "kind": "leaf", "icon": {"symbol": "moon"}, "action": {"type": "hide"}}, {"id": "d", "kind": "empty"}, {"id": "f", "kind": "empty"},
            {"id": "q", "kind": "leaf", "icon": {"symbol": "sun.max"}, "action": {"type": "quit"}}]}},
          {"id": "e", "kind": "leaf", "action": {"type": "openURL", "url": "https://example.com"}}]}}}
        """
        guard let file = try? JSONDecoder().decode(MenuFile.self, from: Data(json.utf8)),
              let v = try? ValidatedMenu.compile(file, home: "").get() else { t.check(false, "the icon fixture compiles"); return }
        let faces = model(WheelTests.opened(v.set))?.faces ?? []
        t.check(faces.map(\.icon) == ["star", "no such symbol", nil] && faces.map(\.symbol) == [nil, nil, "link"], "the ring model carries each node's own icon beside its verb's", "\(faces)")
        var inner = WheelTests.opened(v.set)
        inner.s.hud?.level = Level(path: [1])
        t.check(model(inner)?.faces.map(\.icon) == ["moon", nil, nil, nil] && model(inner)?.slots[3].slot == .quit, "Quit keeps its own icon whatever the file says")
        t.check(v.set.iconSymbols == ["star", "no such symbol", "moon", "sun.max"], "every ring's icons are named for loading when the menu applies, not at open", "\(v.set.iconSymbols)")
    }
}

// The shelf (2026-12-29, docs/19 "Tools beside the ring"): what is on it, its place on the drop ring, its references to files, and the
// menu action that opens it. After the M3 trace: its `Session.send` steps are not in it.
// SAFETY: files are made, renamed and deleted inside this test's own temp folders only. No drag, pasteboard, window or app.
import AppKit
import ConfigCore
import InputCore
import ObjectModel
import Platform
import ShellCore

enum ShelfTests {
    static func run(_ t: Checker) {
        holds(t); empties(t); onTheRing(t); places(t); words(t); references(t); action(t); older(t); configApp(t); documented(t)
    }

    static func f(_ id: String, _ path: String? = nil) -> ShelfFile { ShelfFile(id: id, path: path ?? "/x/\(id)") }
    static func shelf(_ ids: String...) -> Shelf { var s = Shelf(); _ = s.add(ids.map { f($0) }); return s }

    static func holds(_ t: Checker) {
        t.section("shelf: what is on it")
        var s = Shelf()
        let one = s.add([f("a"), f("b"), f("c")]), two = s.add([f("d"), f("e")])
        t.check(one == (3, 0) && two == (2, 0) && s.files.map(\.id) == ["a", "b", "c", "d", "e"], "three files, then two from elsewhere: five, in the order they came")
        let again = s.add([f("b"), f("f"), f("f")])
        t.check(again == (1, 0) && s.files.map(\.id) == ["a", "b", "c", "d", "e", "f"], "a file that is on it already is not added twice, nor one given twice at once")
        t.check(s.add([f("a", "/elsewhere/a")]) == (0, 0) && s.files.count == 6, "the same file under another path is the same file")

        var full = Shelf()
        let most = full.add((0..<98).map { f("\($0)") }), over = full.add([f("5"), f("x"), f("y"), f("z"), f("w")])
        t.check(Shelf.most == 100 && most == (98, 0) && over == (2, 2) && full.files.count == 100 && full.files.last?.id == "y", "at most 100: the rest are counted as left out, one already there is not")

        s = shelf("a", "b", "c")
        let seen = s.files
        _ = s.add([f("new")])
        s.refresh(seen, [f("a", "/moved/a"), nil, f("c2", "/x/c")])
        t.check(s.files == [f("a", "/moved/a"), f("c2", "/x/c"), f("new")], "looked at again: a new path is kept, one that is gone leaves, one put there meanwhile stays", "\(s.files)")
        s.refresh(s.files, [f("a"), f("a"), f("new")])
        t.check(s.files.map(\.id) == ["a", "new"], "two that turn out to be one file are one")
        s.clear()
        t.check(s.files.isEmpty, "cleared: nothing")
    }

    static func empties(_ t: Checker) {
        t.section("shelf: what empties it")
        for op in [DropOps.copy, .move, .generic, .link, DropOps(rawValue: 32)] {
            var s = shelf("a", "b")
            s.ended(op, s.files)
            t.check(s.files.isEmpty, "taken (\(op.rawValue)): empty")
        }
        var s = shelf("a", "b")
        s.ended([], s.files)
        t.check(s.files.map(\.id) == ["a", "b"], "dropped nowhere, or Escape: everything stays")
        let taken = s.files
        _ = s.add([f("late")])
        s.ended(.copy, taken)
        t.check(s.files.map(\.id) == ["late"], "a file put on it while the others were on their way was not taken, so it stays")
        t.check(Shelf.offers == [.copy, .move], "the drag offers a copy or a move, which Finder and other apps choose from")
    }

    static func onTheRing(_ t: Checker) {
        t.section("shelf: its place on the drop ring")
        let folders = ["Desktop", "Documents", "Downloads"].map { DropTests.place($0) }, apps = ["A", "B", "C", "D"].map { DropTests.app($0) }
        let all = DropRules.withShelf(DropRules.targets(airDrop: true, folders: folders, opening: [apps], defaults: [], own: nil))
        t.check(all.map(\.title) == ["Shelf", "AirDrop", "Desktop", "Documents", "Downloads", "A", "B", "C"], "first, so at the top; with everything else there are eight, the most a ring holds", "\(all.map(\.title))")
        t.check((0...7).allSatisfy { n in
            let ring = DropRules.withShelf(Array(all.dropFirst().prefix(n))), k = ring.count
            let centres = (0..<k).map { RingGeometry.point(degrees: Double($0) * 360 / Double(k), radius: 130) }
            return DropRules.hit(Point(x: 0, y: 130), centres: centres, radius: 53).map { ring[$0] } == .shelf
        }, "straight up from the middle is the shelf, however many places there are, and with none")
        let finder: DropOps = [.copy, .link, .generic, .move]
        t.check(DropRules.answer(.shelf, finder, option: false) == .generic && DropRules.answer(.shelf, .copy, option: true) == .copy
                    && DropRules.answer(.shelf, .link, option: false) == .link && DropRules.answer(.shelf, [.move, .copy], option: false) == .copy
                    && DropRules.answer(.shelf, .move, option: false).isEmpty && DropRules.answer(.shelf, [], option: false).isEmpty,
                "putting files on it never tells their source that they moved")
        t.check(DropTarget.shelf.kind == "shelf" && DropTarget.shelf.caption(.generic) == "Put on the shelf", "its name in the log, and the caption")
        let m = RingModel.drop(all, lit: 0, caption: "")
        t.check(m.litSector == 0 && m.faces[0].icon == "tray.full" && m.slots.map(\.pin) == [nil, nil, nil, nil, nil, 6, 7, 8], "drawn with its symbol; the apps keep their own icons")
        t.check(DropRules.opens(on: true, dry: false, armed: true, ringOpen: false, up: false)
                    && !DropRules.opens(on: true, dry: false, armed: true, ringOpen: false, up: false, out: true), "files on their way off the shelf open no drop ring")
    }

    static func places(_ t: Checker) {
        t.section("shelf: where its panel goes")
        let s = Rect(x: 100, y: 50, width: 1000, height: 700)
        func at(_ x: Double, _ y: Double, _ w: Double = 132, _ h: Double = 132) -> Rect { let o = Shelf.place(width: w, height: h, at: Point(x: x, y: y), in: s); return Rect(x: o.x, y: o.y, width: w, height: h) }
        func holds(_ r: Rect, _ x: Double, _ y: Double) -> Bool { x >= r.minX && x <= r.maxX && y >= r.minY && y <= r.maxY }
        let mid = at(600, 400)
        t.check(mid.x > 600 && mid.x < 640 && mid.y + 66 == 400, "just right of the pointer, level with it", "\(mid)")
        t.check(at(1050, 400).maxX < 1050 && at(1050, 400).maxX > 1010, "left of it where the right has no room")
        let points = stride(from: 100.0, through: 1100, by: 50).flatMap { x in stride(from: 50.0, through: 750, by: 50).map { (x, $0) } }
        t.check(points.allSatisfy { x, y in [(132.0, 132.0), (420, 40)].allSatisfy { w, h in let r = at(x, y, w, h); return s.contains(r) && !holds(r, x, y) } },
                "anywhere: whole on the screen and never under the pointer")
        t.check([(20.0, 400.0), (1150, 400), (600, 790), (600, 0)].allSatisfy { let r = at($0, $1); return s.contains(r) && !holds(r, $0, $1) }, "also from beside the Dock or in the menu bar")
        let old = Rect(x: 110, y: 60, width: 132, height: 132), o = Shelf.turn(old, width: 420, height: 40, in: s)
        t.check(s.contains(Rect(x: o.x, y: o.y, width: 420, height: 40)) && o.y == 106, "when it changes size it keeps its middle, on the screen")
    }

    static func words(_ t: Checker) {
        t.section("shelf: its words")
        t.check([1, 2, 100].map(Shelf.count) == ["1 file", "2 files", "100 files"] && Shelf.full(12) == "Full: 12 left out", "how many, and how many found no room")
        t.check([Shelf.hint, Shelf.gone, Shelf.off].allSatisfy { !$0.contains("\n") && $0.count <= 70 } && Shelf.off.contains("Drop ring"), "one line each")
    }

    // MARK: The files

    static func references(_ t: Checker) {
        t.section("shelf: finding a file again (this test's temp folders only)")
        func now(_ s: ShelfFile?) -> ShelfFile? { s.flatMap(FileShelf.now) }
        func real(_ p: String) -> String { URL(fileURLWithPath: p).resolvingSymlinksInPath().path }
        func same(_ a: ShelfFile?, _ p: String) -> Bool { a.map { real($0.path) == real(p) } ?? false }
        let d = DropTests.fixture(["a b.txt", "b.txt", "c.txt", "s.txt", "t.txt"])
        let a = FileShelf.file(d.path("from/a b.txt"))
        t.check(a?.path == d.path("from/a b.txt") && a?.id.hasPrefix("file:///.file/id=") == true && now(a)?.id == a?.id, "a reference to the file itself, not to its path", a?.id ?? "nil")
        t.check(FileShelf.file(d.path("to/../from/a b.txt"))?.id == a?.id && FileShelf.file(d.path("from/b.txt"))?.id != a?.id, "one file however its path is spelled; another is another")
        rename(d.path("from/a b.txt"), d.path("from/new name.txt"))
        t.check(same(now(a), d.path("from/new name.txt")) && now(a)?.id == a?.id, "renamed: found")
        rename(d.path("from/new name.txt"), d.path("to/a.txt"))
        t.check(same(now(a), d.path("to/a.txt")), "moved to another folder: found")
        d.write("from/a b.txt", Data("another".utf8))
        t.check(same(now(a), d.path("to/a.txt")), "another file where it was is not taken for it")
        let folder = FileShelf.file(d.path("from"))
        rename(d.path("from"), d.path("gone"))
        t.check(same(now(folder), d.path("gone")), "a folder likewise")
        rename(d.path("gone"), d.path("from"))

        let b = FileShelf.file(d.path("from/b.txt"))
        unlink(d.path("from/b.txt"))
        t.check(b != nil && now(b) == nil && FileShelf.file(d.path("from/b.txt")) == nil, "deleted: gone")
        let s = FileShelf.file(d.path("from/s.txt"))
        try? Data("saved".utf8).write(to: URL(fileURLWithPath: d.path("from/s.txt")), options: .atomic)
        t.check(same(now(s), d.path("from/s.txt")) && now(s)?.id != s?.id, "saved again by an app that writes a new file in its place: found by its path")
        mkdir(d.path(".Trash"), 0o700)
        let c = FileShelf.file(d.path("from/c.txt"))
        rename(d.path("from/c.txt"), d.path(".Trash/c.txt"))
        t.check(c != nil && now(c) == nil, "thrown away: gone, not handed on from the Trash")
        let out = FileShelf.file(d.path(".Trash/c.txt"))
        t.check(same(now(out), d.path(".Trash/c.txt")), "one put on it from the Trash is still there")

        symlink(d.path("from/t.txt"), d.path("from/link"))
        let l = FileShelf.file(d.path("from/link"))
        rename(d.path("from/link"), d.path("to/link"))
        t.check(now(l).map { $0.path.hasSuffix("/to/link") } == true && l?.id != FileShelf.file(d.path("from/t.txt"))?.id, "a link stays the link, not what it points at")

        let plain = ShelfFile(id: d.path("from/t.txt"), path: d.path("from/t.txt"))
        t.check(same(now(plain), plain.path) && now(ShelfFile(id: "/none", path: "/none")) == nil, "on a disk without references its path is all there is")
        let looks = FileShelf.look([d.path("from/t.txt"), d.path("from")].compactMap(FileShelf.file))
        t.check(looks.count == 2 && looks.allSatisfy { $0.icon != nil && $0.url.isFileURL } && looks.map(\.url.hasDirectoryPath) == [false, true], "what a drag takes: each file's address and icon")
    }

    // MARK: The menu action

    static func dec(_ s: String) -> MenuAction? { try? JSONDecoder().decode(MenuAction.self, from: Data(s.utf8)) }

    static func action(_ t: Checker) {
        t.section("shelf: the menu action")
        let coded = (try? JSONEncoder().encode(MenuAction.shelf)).map { String(decoding: $0, as: UTF8.self) }
        t.check(dec(#"{"type":"shelf"}"#) == .shelf && dec(#"{"type":"shelf","to":"x"}"#) == .shelf && coded == #"{"type":"shelf"}"#, "one word, no value; written back as it was read")
        t.check(MenuAction.shelf.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) } != nil && MenuAction.shelf.symbol == "tray.full", "macOS has its symbol")
        let file = MenuFile(menus: ["default": MenuRing([.leaf("s", .shelf), .branch("b", label: "B", [.leaf("t", .shelf, label: "Mine"), .empty("e")])])])
        guard case .success(let m) = ValidatedMenu.compile(file, home: "") else { t.check(false, "compiles"); return }
        t.check(m.compiled.disabledCount == 0, "allowed on the first ring and in a folder")
        var x = MenuNTests.opened(m.compiled, object: ObjectSnapshot.unreadable(.timeout))
        let model = RingModel.make(x.s, pinNames: Trace.names)
        t.check(model?.slots[0].title == "Shelf" && model?.slots[0].slot == .file && model?.slots[0].liveness == .live && model?.faces[0].symbol == "tray.full", "\"Shelf\", live over anything")
        let before = x.s, fx = x.click(sector: 0, at: 10.5)
        let hid = fx.firstIndex { if case .hideHUD = $0 { return true } else { return false } } ?? .max
        t.check(fired(fx) == .shelf && x.s.hud == nil && hid < fx.count - 1 && fx.last == .fire(.shelf), "fires last, once the ring has closed", "\(fx)")
        t.check(Pick.from(before: before, effects: fx, eventTime: 10.5)?.fields["verb"] as? String == "shelf" && ObjectVerb(.shelf) == nil, "the pick record says shelf; it acts on no app")
        t.check(EffectPolicy.executes(.shelf, dry: false) && !EffectPolicy.executes(.shelf, dry: true), "never in a dry run")
        let data = (try? JSONEncoder().encode(x.records)) ?? Data()
        t.check((try? JSONDecoder().decode([ShellRecord].self, from: data)) == x.records, "a session with it can be replayed")
    }

    static func older(_ t: Checker) {
        t.section("shelf: a Tacquin that does not know an action shows it disabled and loads the rest")
        let json = #"{"schema":2,"menus":{"default":{"nodes":[{"id":"s","kind":"leaf","action":{"type":"shelfOfTomorrow"}},{"id":"h","kind":"leaf","action":{"type":"hide"}}]}}}"#
        guard case .success(let v) = MenuStore.decode(Data(json.utf8), home: "") else { t.check(false, "loads"); return }
        t.check(v.compiled.ring([]).map { $0.disabled != nil } == [true, false], "as every unknown action")
    }

    static func configApp(_ t: Checker) {
        t.section("shelf: Tacquin Config")
        var e = Editor(MenuDoc.starter(home: "/Users/x"))
        let at = Place("default")
        t.check(SimpleChoice.groups.first { $0.title == "Tools" }?.choices.contains(.shelf) == true && SimpleChoice.shelf.hint?.contains("menu-bar icon") == true, "offered under Tools, and says what it needs")
        t.check(e.perform([.action(at, 4, .shelf)]) == nil && e.doc.simpleItems(at: at, [:])[4].choice == .shelf && e.doc.simpleItems(at: at, [:])[4].automatic == "Shelf", "picked, it is accepted and shown as that")
    }

    static func documented(_ t: Checker) {
        t.section("shelf: the written menu format")
        let doc = MenuSetTests.repoFile("docs/menu-format.md").map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(doc.contains(#"{ "type": "shelf" }"#), "docs/menu-format.md has the action")
        guard let data = MenuSetTests.repoFile("examples/menu-feature-test.json"), case .success(let v) = MenuStore.decode(data, home: "/Users/x") else { t.check(false, "examples/menu-feature-test.json loads"); return }
        let nodes = v.set.menus.values.flatMap { $0.rings.values.joined() }
        t.check(v.set.dropped.isEmpty && nodes.contains { $0.action == .shelf && $0.disabled == nil }, "examples/menu-feature-test.json has one that loads")
    }
}

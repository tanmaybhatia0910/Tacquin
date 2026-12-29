// The drop ring (2026-12-29, docs/19 "Tools beside the ring"): its rules, and the one part that touches files.
// SAFETY: files are made, moved and copied inside this test's own temp folders only. No drag, pasteboard, monitor, window, app or
// AirDrop: DragBoard, FileDrop.look, open and airDrop are never called.
import Darwin
import Foundation
import InputCore
import Platform
import ShellCore
import TapCore

enum DropTests {
    static func run(_ t: Checker) {
        targets(t); answers(t); opening(t); midDrag(t); shake(t); session(t); names(t); words(t); files(t); refusals(t); volumes(t); race(t)
    }

    static func place(_ name: String, same: Bool = true, all: Bool = false) -> DropPlace {
        DropPlace(name: name, path: "/x/\(name)", symbol: "folder", sameVolume: same, holdsAll: all)
    }
    static func app(_ id: String, _ path: String? = nil) -> DropApp { DropApp(id: id, name: id, path: path ?? "/Applications/\(id).app") }

    static func targets(_ t: Checker) {
        t.section("drop ring: its places")
        let home = [place("Desktop"), place("Documents"), place("Downloads", all: true)]
        let text = ["TextEdit", "Tacquin", "Xcode", "Notes", "Pages"].map { app($0) }
        let one = DropRules.targets(airDrop: true, folders: home, opening: [text], defaults: [app("Notes")], own: "Tacquin")
        t.check(one.map(\.title) == ["AirDrop", "Desktop", "Documents", "Notes", "TextEdit", "Xcode"],
                "AirDrop at the top, the folders without the one the files are in, three apps with the default first, never Tacquin", "\(one.map(\.title))")
        t.check(DropRules.targets(airDrop: false, folders: home, opening: [], defaults: [], own: nil).map(\.title) == ["Desktop", "Documents"],
                "no AirDrop: the folders keep their order from the top")
        let both = DropRules.targets(airDrop: false, folders: [], opening: [text, [app("Preview"), app("Pages"), app("Xcode")]],
                                     defaults: [app("TextEdit"), app("Preview")], own: "Tacquin")
        t.check(both.map(\.title) == ["Xcode", "Pages"], "two kinds of file: only the apps that open both, and a default that cannot is not offered",
                "\(both.map(\.title))")
        let twice = DropRules.targets(airDrop: false, folders: [], opening: [[app("A", "/one"), app("A", "/two"), app("B")]], defaults: [app("A", "/one")], own: nil)
        t.check(twice.map(\.title) == ["A", "B"], "a second copy of an app is no second place")
        t.check(DropRules.targets(airDrop: true, folders: [place("Desktop"), place("Documents"), place("Downloads")], opening: [text], defaults: [], own: nil).count == 7,
                "never more than eight places")
        let ring = RingModel.drop(one, lit: 1, caption: "Move to Desktop")
        t.check(ring.litSector == 1 && ring.slots.map(\.pin) == [nil, nil, nil, 4, 5, 6] && ring.faces.prefix(3).allSatisfy { $0.icon != nil }
                    && ring.slots.allSatisfy { $0.liveness == .live } && ring.dotOnPad == nil,
                "as a ring for the HUD: the lit place, the apps' icons by number, a symbol for the others")
    }

    static func answers(_ t: Checker) {
        t.section("drop ring: move, copy or refuse")
        let here = DropTarget.folder(place("Desktop")), away = DropTarget.folder(place("Desktop", same: false)), finder: DropOps = [.copy, .link, .generic, .move]
        t.check(DropRules.answer(here, finder, option: false) == .generic && DropRules.answer(here, [.move, .copy], option: false) == .move,
                "the same volume: a move")
        t.check(DropRules.answer(away, finder, option: false) == .copy && DropRules.answer(here, finder, option: true) == .copy, "another volume, or Option: a copy")
        t.check(DropRules.answer(here, .copy, option: false) == .copy && DropRules.answer(here, [.copy, .link], option: false) == .copy
                    && DropRules.answer(here, [.copy, .generic], option: false) == .copy && DropRules.answer(here, .generic, option: false) == .generic,
                "a source that allows no move is never moved from: a copy")
        t.check(DropRules.answer(away, [.move, .generic], option: false).isEmpty && DropRules.answer(here, .generic, option: true).isEmpty
                    && DropRules.answer(here, .link, option: false).isEmpty && DropRules.answer(here, [], option: false).isEmpty,
                "no copy allowed where one is needed: refused")
        t.check(DropRules.answer(.app(app("A")), finder, option: false) == .generic && DropRules.answer(.airDrop, .copy, option: true) == .copy
                    && DropRules.answer(.app(app("A")), .move, option: false).isEmpty, "an app or AirDrop never tells the source its file has moved")
        t.check(here.caption(.generic) == "Move to Desktop" && here.caption(.copy) == "Copy to Desktop" && here.kind == "folder", "the caption says which it is")
    }

    static func opening(_ t: Checker) {
        t.section("drop ring: when it may open")
        func opens(on: Bool = true, dry: Bool = false, armed: Bool = true, ringOpen: Bool = false, up: Bool = false) -> Bool {
            DropRules.opens(on: on, dry: dry, armed: armed, ringOpen: ringOpen, up: up)
        }
        t.check(opens() && !opens(on: false) && !opens(dry: true) && !opens(armed: false) && !opens(ringOpen: true) && !opens(up: true),
                "not with the switch off, in a dry run, paused, with the ring open, or twice")
        var paused = RunConditions()
        paused.tapEnabled = true
        let ready = paused.armed
        paused.paused = true
        t.check(ready && !paused.armed, "paused is not armed")

        var w = DragWatch(idle: 7), asked = 0
        func types(_ s: [String]) -> [String] { asked += 1; return s }
        t.check(!w.isFileDrag(button: true, count: 7, types: types(["public.file-url"])) && asked == 0,
                "an unchanged drag pasteboard is an old drag's: not even its types are looked at")
        t.check(w.isFileDrag(button: true, count: 8, types: types(["public.file-url", "public.url"])), "changed since the last drag, with files: a file drag")
        t.check(!w.isFileDrag(button: false, count: 8, types: types(["public.file-url"])), "no button down: none")
        t.check(!w.isFileDrag(button: true, count: 8, types: types(["public.utf8-plain-text"]))
                    && !w.isFileDrag(button: true, count: 8, types: types(["com.apple.pasteboard.promised-file-url"])), "text, or a file only promised: none")
        w.ended(count: 8)
        t.check(!w.isFileDrag(button: true, count: 8, types: types(["public.file-url"])), "the next press, before it drags anything: none")
    }

    /// The shipped recogniser fires beside a finger that rests, so a tap in the middle of a drag reaches the gate.
    static func midDrag(_ t: Checker) {
        t.section("a three-finger tap in the middle of a drag: the menu ring stays shut")
        func fires(holdingMoves: Bool) -> Bool {
            let r = TapRecognizer(params: .frozenM1)
            var fired = false
            for k in 0...120 {
                var p: [(Int32, Float, Float)] = [(1, 40 + (holdingMoves ? Float(k) * 0.2 : 0), 30)]
                if (80..<92).contains(k) { p += [(2, 80, 40), (3, 95, 42), (4, 110, 40)] }
                if r.feed(EdgeTests.frame(Double(k) / 100, p))?.isFire == true { fired = true }
            }
            return fired
        }
        t.check(fires(holdingMoves: false) && !fires(holdingMoves: true), "beside a finger that holds still the tap is one; beside one that moves it is not")

        let g = Gate()
        var owned = ButtonOwnership()
        func left(_ k: MouseKind) -> Bool {
            let swallowed = TapRouter.route(k, button: 0, gateOpen: g.isOpen, owned: &owned)
            g.dragging.store(TapRouter.dragging(k, swallowed: swallowed), ordering: .releasing)
            return swallowed
        }
        let down = left(.down)
        t.check(!down && !g.dragging.load(ordering: .acquiring), "a press alone is no drag")
        let drag = left(.dragged)
        t.check(!drag && g.dragging.load(ordering: .acquiring) && g.openIfClosed(at: 5) == nil && !g.isOpen && g.generation == 0,
                "dragging: the tap opens no gate, so nothing is swallowed, frozen or shown")
        let more = left(.dragged), up = left(.up)
        t.check(!more && !up && !g.dragging.load(ordering: .acquiring), "the drag and its mouse-up reach the app")
        t.check(g.openIfClosed(at: 6) == 1, "after it the ring opens as always")
        g.close()
        _ = left(.down); _ = left(.dragged)
        t.check(g.openIfClosed(at: 7, midDrag: true) == 2 && !left(.up), "Main can still open it for a drag of no files, and the mouse-up passes")
        g.close()
        g.dragging.store(true, ordering: .releasing)
        t.check(g.openIfClosed(at: 8, tapStart: 0, midDrag: true) == nil, "and a tap that began before the last close opens nothing then either")
        t.check(!TapRouter.dragging(.dragged, swallowed: true) && !TapRouter.dragging(.down, swallowed: false) && !TapRouter.dragging(.up, swallowed: false),
                "a drag the ring swallowed is none")
    }

    static func shake(_ t: Checker) {
        t.section("drop ring: shaking the pointer")
        /// Back and forth: `legs` legs of `w` points, each `s` seconds, drifting `dy` a leg.
        func shaken(_ legs: Int, _ w: Double, _ s: Double, dy: Double = 0) -> Bool {
            var k = ShakeTracker(), x = 0.0, y = 0.0, now = 1.0, got = false
            for l in 0..<legs {
                for _ in 0..<10 {
                    x += (l % 2 == 0 ? 1 : -1) * w / 10; y += dy / 10; now += s / 10
                    if k.feed(x: x, y: y, at: now) { got = true }
                }
            }
            return got
        }
        t.check(shaken(4, 80, 0.12) && shaken(5, 60, 0.15), "four quick legs are a shake")
        t.check(!shaken(3, 80, 0.12), "one turn short is none")
        t.check(!shaken(8, 30, 0.08), "nor is a tremble")
        t.check(!shaken(8, 80, 0.4), "nor going slowly to and fro")
        t.check(!shaken(1, 900, 0.5) && !shaken(8, 50, 0.1, dy: 90), "nor a straight drag, nor one mostly up or down")
        var bad = ShakeTracker()
        t.check(!bad.feed(x: .nan, y: 0, at: 1) && !bad.feed(x: 10, y: .infinity, at: .nan), "odd numbers are no shake")
    }

    static func session(_ t: Checker) {
        t.section("drop ring: while it is up")
        let centres = DialLayout(count: 6, within: 184, gap: 4).centres, orbit = 130.0
        let ring = (0..<6).map { RingGeometry.point(degrees: Double($0) * 60, radius: orbit) }
        t.check(centres.count == 6 && DropRules.hit(Point(x: 0, y: 0), centres: ring, radius: 53) == nil, "the middle, where it opens, is no place")
        t.check(DropRules.hit(Point(x: 5, y: 120), centres: ring, radius: 53) == 0 && DropRules.hit(Point(x: 112, y: 65), centres: ring, radius: 53) == 1
                    && DropRules.hit(Point(x: 0, y: 190), centres: ring, radius: 53) == nil, "places run clockwise from the top; outside is none")

        var s = DropSession()
        t.check(!s.takesMouse, "no ring: the panel lets every click through")
        s.hover(1, takes: true, now: 0)
        t.check(s.lit == nil && s.take() == nil, "nothing lights or drops without one")
        s.open(at: 100, under: nil)
        t.check(s.takesMouse && s.lit == nil && s.tick(now: 100.1, button: true, escape: false) == nil, "open: it takes the drag, nothing lit")
        s.hover(2, takes: true, now: 101)
        let lit = s.lit
        s.hover(3, takes: false, now: 101.1)
        t.check(lit == 2 && s.lit == nil, "a place that would refuse the drop does not light")
        s.hover(2, takes: true, now: 102)
        let stays = s.tick(now: 102.1, button: false, escape: false)
        t.check(stays == nil && s.takesMouse && s.take() == 2 && !s.takesMouse && s.take() == nil, "let go on a place: the drop arrives, once, and the mouse is free")

        s.open(at: 200, under: nil)
        t.check(s.tick(now: 200.2, button: false, escape: false) == "released" && !s.takesMouse, "let go elsewhere: gone at once")
        s.open(at: 300, under: nil)
        s.hover(0, takes: true, now: 300.1)
        _ = s.tick(now: 300.2, button: false, escape: false)
        t.check(s.tick(now: 300.6, button: true, escape: false) == nil && s.tick(now: 300.8, button: true, escape: false) == "released" && !s.takesMouse,
                "let go on a place but no drop comes: gone after a moment, even if the button is down again")
        s.open(at: 400, under: nil)
        s.hover(0, takes: true, now: 401)
        t.check(s.tick(now: 401.1, button: true, escape: true) == "escape" && !s.takesMouse && s.lit == nil, "Escape: gone")
        s.open(at: 500, under: nil)
        t.check(s.tick(now: 514.9, button: true, escape: false) == nil && s.tick(now: 515.1, button: true, escape: false) == "idle" && !s.takesMouse,
                "15 s over no place: gone")
        s.open(at: 600, under: nil)
        s.hover(1, takes: true, now: 610)
        t.check(s.tick(now: 624, button: true, escape: false) == nil, "the 15 s count from the last place")

        s.open(at: 700, under: 4)
        s.hover(4, takes: true, now: 700.1)
        let under = s.lit
        s.hover(nil, takes: false, now: 700.2)
        s.hover(4, takes: true, now: 700.3)
        t.check(under == nil && s.lit == 4, "moved in from a screen edge: the place that opened under the pointer counts once the file has left it")
        let p = Placement.place(cursor: Point(x: 5, y: 5), visibleFrame: F.screen)
        t.check(F.screen.contains(p.box) && p.centre != p.cursor, "in a corner the whole ring stays on screen")
    }

    static func names(_ t: Checker) {
        t.section("drop ring: a name that is taken")
        func n(_ s: String, _ k: Int = 2, folder: Bool = false) -> String { DropName.numbered(s, k, folder: folder) }
        t.check(n("a.txt", 1) == "a.txt" && n("a.txt") == "a 2.txt" && n("a.txt", 3) == "a 3.txt" && n("a 2.txt") == "a 2 2.txt", "the number goes before the extension")
        t.check(n(".zshrc") == ".zshrc 2" && n("Makefile") == "Makefile 2" && n("odd.") == "odd. 2" && n(".a.txt") == ".a 2.txt" && n("..x") == "..x 2",
                "a leading dot is no extension")
        t.check(n("archive.tar.gz") == "archive 2.tar.gz" && n(".tar.gz") == ".tar 2.gz" && n("star.gz") == "star 2.gz", "tar.gz is one extension")
        t.check(n("My.Folder v1.2", folder: true) == "My.Folder v1.2 2" && n("Foo.app") == "Foo 2.app", "a folder has none; a package does")
    }

    static func words(_ t: Checker) {
        t.section("drop ring: its last words and codes")
        func l(_ d: DropTally, move: Bool = true) -> String { d.line("Desktop", move: move) }
        t.check(l(DropTally(moved: 2)) == "Moved to Desktop" && l(DropTally(copied: 1), move: false) == "Copied to Desktop"
                    && l(DropTally(moved: 1, copied: 1)) == "Moved and copied to Desktop" && l(DropTally(already: 1)) == "Already in Desktop", "what was done")
        t.check(l(DropTally(failed: 1)) == "Couldn't move 1 file" && l(DropTally(failed: 2), move: false) == "Couldn't copy 2 files"
                    && l(DropTally(moved: 2, failed: 1)) == "Couldn't move 1 of 3 files", "what was not")
        t.check(DropTally(moved: 1).code == "done" && DropTally(failed: 1).code == "failed" && DropTally(copied: 1, failed: 1).code == "partial", "codes for the log")
    }

    // MARK: The files

    typealias Temp = MenuStoreTests.TempDir

    /// `from` and `to`, two folders of a temp folder of the test's own, with `files` in `from`, each holding its own name.
    static func fixture(_ files: [String], taken: [String] = []) -> Temp {
        let d = Temp()
        for f in ["from", "to"] { mkdir(d.path(f), 0o700) }
        for f in files { d.write("from/" + f, Data(f.utf8)) }
        for f in taken { d.write("to/" + f, Data("old".utf8)) }
        return d
    }
    static func list(_ d: Temp, _ folder: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: d.path(folder))) ?? ["missing"]).sorted() }
    static func text(_ d: Temp, _ name: String) -> String? { d.bytes(name).map { String(decoding: $0, as: UTF8.self) } }

    static func files(_ t: Checker) {
        t.section("drop ring: moving and copying (this test's temp folders only)")
        var d = fixture(["a.txt", "b.txt"])
        var r = FileDrop.put([d.path("from/a.txt"), d.path("from/b.txt")], into: d.path("to"), move: true, copy: true)
        t.check(r == DropTally(moved: 2) && list(d, "from").isEmpty && list(d, "to") == ["a.txt", "b.txt"] && text(d, "to/a.txt") == "a.txt", "moved, as they were")

        d = fixture(["a.txt"], taken: ["a.txt", "a 2.txt"])
        r = FileDrop.put([d.path("from/a.txt")], into: d.path("to"), move: true, copy: true)
        t.check(r == DropTally(moved: 1) && list(d, "to") == ["a 2.txt", "a 3.txt", "a.txt"] && text(d, "to/a.txt") == "old" && text(d, "to/a 2.txt") == "old"
                    && text(d, "to/a 3.txt") == "a.txt", "a move onto taken names takes the next one and leaves both files alone", "\(r) \(list(d, "to"))")

        d = fixture(["a.txt"], taken: ["a.txt"])
        r = FileDrop.put([d.path("from/a.txt")], into: d.path("to"), move: false, copy: true)
        t.check(r == DropTally(copied: 1) && list(d, "from") == ["a.txt"] && text(d, "to/a.txt") == "old" && text(d, "to/a 2.txt") == "a.txt",
                "a copy likewise, and the original stays")

        func clash(_ at: String) -> Error { CocoaError(.fileWriteFileExists, userInfo: ["NSDestinationFilePath": at]) }
        t.check(FileDrop.isTaken(clash("/x/Trip"), "/x/Trip") && !FileDrop.isTaken(clash("/x/Trip/readme"), "/x/Trip"), "two names that clash inside a copied folder are not a taken name: one try, not 999")

        for move in [true, false] {
            d = fixture(["a.txt"])
            symlink(d.path("nowhere"), d.path("to/a.txt"))                                       // dangling: a plain write would go through it
            symlink(d.path("from"), d.path("to/a 2.txt"))
            r = FileDrop.put([d.path("from/a.txt")], into: d.path("to"), move: move, copy: true)
            let link = (try? FileManager.default.destinationOfSymbolicLink(atPath: d.path("to/a.txt"))) ?? ""
            t.check(r.failed == 0 && text(d, "to/a 3.txt") == "a.txt" && link == d.path("nowhere") && !FileManager.default.fileExists(atPath: d.path("nowhere"))
                        && list(d, "from") == (move ? [] : ["a.txt"]), "\(move ? "move" : "copy"): links at the destination are neither followed nor replaced")
        }

        d = fixture([])
        for f in ["from/Trip", "to/Trip", "from/Box.app", "to/Box.app"] { mkdir(d.path(f), 0o700) }
        d.write("from/Trip/new", Data("new".utf8)); d.write("to/Trip/old", Data("old".utf8))
        r = FileDrop.put([d.path("from/Trip")], into: d.path("to"), move: true, copy: true)
        t.check(r == DropTally(moved: 1) && list(d, "to/Trip") == ["old"] && list(d, "to/Trip 2") == ["new"], "a folder is never merged into one of its name")
        r = FileDrop.put([d.path("from/Box.app")], into: d.path("to"), move: false, copy: true)
        t.check(r == DropTally(copied: 1) && list(d, "to").contains("Box 2.app"), "a package keeps its extension", "\(list(d, "to"))")

        d = fixture(["a.txt"])
        symlink(d.path("from/a.txt"), d.path("from/link"))
        r = FileDrop.put([d.path("from/link")], into: d.path("to"), move: false, copy: true)
        t.check(r.copied == 1 && (try? FileManager.default.destinationOfSymbolicLink(atPath: d.path("to/link"))) == d.path("from/a.txt"), "a dragged link stays a link")
    }

    static func refusals(_ t: Checker) {
        t.section("drop ring: what it leaves alone")
        var d = fixture(["a.txt"])
        mkdir(d.path("from/In"), 0o700); mkdir(d.path("from/In/Deep"), 0o700); mkdir(d.path("from/In.app"), 0o700)
        symlink(d.path("from/In/Deep"), d.path("way"))
        for move in [true, false] {
            let into = ["from/In", "from/In/Deep", "way"].map { FileDrop.put([d.path("from/In")], into: d.path($0), move: move, copy: true) }
            t.check(into.allSatisfy { $0 == DropTally(failed: 1) } && list(d, "from/In") == ["Deep"] && list(d, "from/In/Deep").isEmpty,
                    "\(move ? "move" : "copy"): a folder never goes into itself or below, however the path is spelled")
            let same = FileDrop.put([d.path("from/a.txt"), d.path("from/In")], into: d.path("from") + "/../from", move: move, copy: true)
            t.check(same == DropTally(already: 2) && list(d, "from") == ["In", "In.app", "a.txt"], "\(move ? "move" : "copy"): nor to the folder it is in")
        }

        d = fixture(["a.txt", "c.txt"])
        mkdir(d.path("shut"), 0o700); d.write("shut/b.txt", Data("b".utf8)); chmod(d.path("shut"), 0o500)
        let r = FileDrop.put([d.path("from/a.txt"), d.path("shut/b.txt"), d.path("from/gone"), d.path("from/c.txt")], into: d.path("to"), move: true, copy: true)
        t.check(r == DropTally(moved: 2, failed: 2, denied: true) && list(d, "to") == ["a.txt", "c.txt"] && list(d, "shut") == ["b.txt"],
                "one that may not leave and one that is gone fail alone; the others go", "\(r)")
        chmod(d.path("shut"), 0o700)
        d.write("from/secret", Data("s".utf8), mode: 0)
        let s = FileDrop.put([d.path("from/secret")], into: d.path("to"), move: false, copy: true)
        t.check(s == DropTally(failed: 1, denied: true) && !list(d, "to").contains("secret") && list(d, "from") == ["secret"], "a file that cannot be read is not copied, and stays", "\(s)")
        chmod(d.path("to"), 0o500)
        d.write("from/e", Data("e".utf8))
        let e = FileDrop.put([d.path("from/e")], into: d.path("to"), move: true, copy: true)
        t.check(e == DropTally(failed: 1, denied: true) && text(d, "from/e") == "e", "a folder macOS will not let it write to: the file stays")
        chmod(d.path("to"), 0o700)
        let n = FileDrop.put([d.path("from/e")], into: d.path("to/a.txt"), move: true, copy: true), g = FileDrop.put([d.path("from/e")], into: d.path("none"), move: true, copy: true)
        t.check(n.failed == 1 && g.failed == 1 && text(d, "from/e") == "e" && text(d, "to/a.txt") == "a.txt", "a destination that is a file, or is gone: the file stays")
    }

    static func volumes(_ t: Checker) {
        t.section("drop ring: another volume")
        for e in [EXDEV, ENOTSUP] {
            let d = fixture(["a.txt"], taken: ["a.txt"])
            var asked = 0
            let refuses: (String, String) -> Int32 = { asked += 1; return FileManager.default.fileExists(atPath: $1) ? EEXIST : e }
            let only = FileDrop.put([d.path("from/a.txt")], into: d.path("to"), move: true, copy: false, rename: refuses)
            t.check(only == DropTally(failed: 1) && list(d, "to") == ["a.txt"] && list(d, "from") == ["a.txt"], "errno \(e): no copy allowed, so nothing happens")
            let r = FileDrop.put([d.path("from/a.txt")], into: d.path("to"), move: true, copy: true, rename: refuses)
            t.check(r == DropTally(copied: 1) && text(d, "to/a 2.txt") == "a.txt" && text(d, "to/a.txt") == "old" && list(d, "from") == ["a.txt"] && asked == 4,
                    "errno \(e): copied, and the original stays", "\(r) \(asked)")
        }
        let d = fixture(["a.txt", "b.txt"], taken: ["c.txt"])
        let copied = FileDrop.put([d.path("from/a.txt")], into: d.path("to"), move: false, copy: true, rename: { _, _ in t.check(false, "a copy never renames"); return EIO })
        t.check(copied == DropTally(copied: 1), "a copy asks for no rename at all")
        let folders = [("From", d.path("from"), "s"), ("To", d.path("to"), "s"), ("None", d.path("none"), "s"), ("File", d.path("to/c.txt"), "s")]
        let one = FileDrop.places([d.path("from/a.txt"), d.path("from/b.txt")], folders), two = FileDrop.places([d.path("from/b.txt"), d.path("to/c.txt")], folders)
        t.check(one.map(\.name) == ["From", "To"] && one.map(\.holdsAll) == [true, false] && one.allSatisfy(\.sameVolume), "the folder that holds all the files is known, and one that is not there left out")
        t.check(two.map(\.holdsAll) == [false, false], "files from two folders: neither holds them all")
        t.check(FileDrop.places(["/dev/null"], folders).allSatisfy { !$0.sameVolume }, "a file on another volume is known (read only)")
    }

    /// Eight drops at once, all with the same name for the same folder: every file arrives, under a name of its own.
    static func race(_ t: Checker) {
        t.section("drop ring: two drops at the same moment")
        for move in [true, false] {
            let d = Temp(), n = 8
            mkdir(d.path("to"), 0o700)
            for k in 0..<n { mkdir(d.path("f\(k)"), 0o700); d.write("f\(k)/a.txt", Data("\(k)".utf8)) }
            let paths = (0..<n).map { d.path("f\($0)/a.txt") }, to = d.path("to")
            nonisolated(unsafe) var tallies = [DropTally](repeating: DropTally(), count: n)
            tallies.withUnsafeMutableBufferPointer { b in
                nonisolated(unsafe) let out = b
                DispatchQueue.concurrentPerform(iterations: n) { out[$0] = FileDrop.put([paths[$0]], into: to, move: move, copy: true) }
            }
            let held = Set(list(d, "to").compactMap { text(d, "to/" + $0) })
            t.check(tallies.allSatisfy { $0.failed == 0 && $0.moved + $0.copied == 1 } && list(d, "to").count == n && held == Set((0..<n).map(String.init)),
                    "\(move ? "moves" : "copies"): eight files, eight names, nothing lost", "\(list(d, "to"))")
        }
    }
}

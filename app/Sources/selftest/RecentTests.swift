// docs/19 §5 row D3: `recent` as a menu source, built gate-off (owner's instruction, 2026-11-16). The leaf form
// `openFile {"recent": k}`, the gate (off: every recent node disabled in place exactly as before D3, in both compiles and
// the loader; on: the shorthand equals the hand-written form, k 1...16), `.recentIndex(k)`, the snapshot held while open
// and the fire carrying the open's id, short sources, the launcher filter on synthetic descriptors, the newest-first
// choice, the probe's line and the marker (temp folders), the reader with fakes, and privacy: no path or file name in
// a log line, an effect, a pick, a record or the printed state. Files & Folders (2026-11-18): the open's codes and the
// status line, on a temp home only (TCC itself cannot be raised here; the real home's folders are never opened).
// Registered after MenuWiringTests: its `Session.send` steps are not in the M3 trace.
// SAFETY: pure values, the reducer, temp folders and fake readers only. Spotlight is never queried (RecentFiles.query is
// not called), the real marker in ~/Library is never read or written, and ActionExecutor.open is reached only with dry
// or with a target it refuses before any open.
import Darwin
import Foundation
import InputCore
import ObjectModel
import Platform
import ShellCore

enum RecentTests {
    @MainActor
    static func run(_ t: Checker) {
        leafForm(t)
        gateOff(t)
        gateOn(t)
        liveness(t)
        snapshot(t)
        shortSource(t)
        filter(t)
        choose(t)
        probeLine(t)
        marker(t)
        reader(t)
        folders(t)
        privacy(t)
        executor(t)
    }

    // MARK: Fixtures

    static let home = DynamicTests.home
    static func set(_ menus: [String: MenuRing], recent: Bool) -> MenuSet? {
        try? MenuSet.compile(MenuFile(menus: menus), home: home, recent: recent).get()
    }
    static func branch(_ ring: MenuRing) -> [String: MenuRing] { ["default": MenuRing([DynamicTests.dyn("b", ring), .empty("e")])] }
    static let reg: mode_t = S_IFREG | 0o644

    // MARK: The leaf form

    static func leafForm(_ t: Checker) {
        t.section("D3: openFile {\"recent\": k} (docs/19 §4): exactly one of path and recent; encodes and back")
        t.check(DynamicTests.action(#"{"type":"openFile","recent":3}"#) == .openRecent(3)
                && DynamicTests.action(#"{"type":"openFile","path":"/Users/Shared"}"#) == .openFile(path: "/Users/Shared"),
                "{\"recent\": 3} decodes as recent file 3; a path alone is still openFile")
        let odd: [(String, String)] = [
            ("path and recent", #"{"type":"openFile","path":"/a","recent":1}"#), ("recent as a string", #"{"type":"openFile","recent":"1"}"#),
            ("recent as a fraction", #"{"type":"openFile","recent":1.5}"#), ("neither", #"{"type":"openFile"}"#),
        ]
        for (name, json) in odd {
            t.check(DynamicTests.action(json) == .unsupported(type: "openFile"), "\(name): unsupported (disabled in place)",
                    "\(String(describing: DynamicTests.action(json)))")
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let coded = (try? enc.encode(MenuAction.openRecent(7))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(coded == #"{"recent":7,"type":"openFile"}"# && DynamicTests.action(coded) == .openRecent(7),
                "openRecent encodes as {\"type\":\"openFile\",\"recent\":7} and back", coded)
    }

    // MARK: The gate, off (the default everywhere)

    static func gateOff(_ t: Checker) {
        t.section("D3 gate off (no recorded probe pass): every recent node is disabled in place, exactly as before D3")
        let why = "action type \"recent\" is not supported by this build"
        let today = set(branch(MenuRing((1...4).map { .leaf("b-\($0)", .unsupported(type: "recent")) })), recent: false)
        let off = set(branch(DynamicTests.src("recent", 4)), recent: false)
        t.check(off != nil && off == today && off?.default.ring([0]).allSatisfy { $0.disabled == why && $0.action == nil } == true,
                "the shorthand compiles to the pre-D3 menu: four leaves, each disabled with the same reason, no action")
        let hand = set(["default": MenuRing([.leaf("r1", .openRecent(1)), .leaf("dock-1", .openApp(dock: 1))])], recent: false)?.default
        t.check(hand?.ring([])[0].disabled == why && hand?.ring([])[0].live == [.never] && hand?.ring([])[1].disabled == nil,
                "a hand-written recent leaf loads disabled in place (live never); its sibling loads")
        let one = MenuTree(menu: MenuRing([.leaf("r1", .openRecent(1)), .empty("e")]))
        let direct = try? CompiledMenu.compile(one).get()
        t.check(direct?.ring([])[0].disabled == why, "the schema 1 compile is gated too: disabled in place")
        let json = DynamicTests.file(#"{"source":"recent","count":8,"start":1}"#)
        let loaded = try? MenuStore.decode(Data(json.utf8), home: home).get()
        t.check(loaded?.compiled.ring([0]).count == 8 && loaded?.compiled.disabledCount == 8,
                "the loader's default (no gate passed in) disables all eight")
        let on = try? MenuStore.decode(Data(json.utf8), home: home, recent: true).get()
        let back = on.flatMap { try? JSONEncoder().encode($0) }.flatMap { try? JSONDecoder().decode(ValidatedMenu.self, from: $0) }
        t.check(on?.compiled.disabledCount == 0 && back?.compiled.disabledCount == 8,
                "a replayed menuChanged compiles gate-off: its recent nodes load disabled (fail closed)")
        t.check(MenuStore(directory: URL(fileURLWithPath: "/nonexistent")).recent == false, "a MenuStore made without the gate has it off")
    }

    // MARK: The gate, on

    static func gateOn(_ t: Checker) {
        t.section("D3 gate on: the shorthand equals the hand-written form; k 1...16 or disabled in place; scope none; a document slot")
        let dynamic = set(branch(DynamicTests.src("recent")), recent: true)
        let hand = set(["default": MenuRing([.branch("b", (1...8).map { .leaf("b-\($0)", .openRecent($0)) }), .empty("e")])], recent: true)
        t.check(dynamic != nil && dynamic == hand && dynamic?.default.disabledCount == 0,
                "recent, count 8 from 1: eight hand-written leaves b-1 ... b-8, none disabled")
        guard let m = set(["default": MenuRing([.branch("b", [0, 1, 16, 17, -1].map { .leaf("k\($0 < 0 ? "m" : "")\(abs($0))", .openRecent($0)) }),
                                                .empty("e")])], recent: true)?.default else {
            t.check(false, "the k fixture compiles")
            return
        }
        let r = m.ring([0])
        t.check(r.map { $0.disabled == nil } == [false, true, true, false, false] && r[3].disabled == "recent 17 outside 1...16"
                && r[1].live == [.recentIndex(1)] && r[2].live == [.recentIndex(16)] && r[1].action == .openRecent(1)
                && r[1].compareScope == .none && r[1].reversibility == .reversible,
                "k 1 and 16 load (live rule recentIndex(k), no object, reversible); 0, 17 and -1 disabled in place")
        t.check(SlotMap.slot(sector: 1, level: Level(path: [0]), menu: m).id == .file, "a recent slot is .file to the HUD (its document symbol)")
    }

    static func liveness(_ t: Checker) {
        t.section("D3: .recentIndex(k) is live when item k exists; a caller with no count sees it dimmed")
        func live(_ k: Int, _ n: Int) -> Liveness { SlotMap.liveness(.recentIndex(k), pins: .unreadable, resolution: .resolving, recent: n) }
        t.check([1, 2, 3].allSatisfy { live($0, 3) == .live } && [0, 4, 16, -1, Int.max, Int.min].allSatisfy { live($0, 3) == .dimmed }
                && SlotMap.liveness(.recentIndex(1), pins: .unreadable, resolution: .resolving) == .dimmed,
                "3 items: 1-3 live, the rest dimmed, never resolving; no count passed: dimmed")
    }

    // MARK: Snapshot held while open, and what fires

    /// Root: N branch over recent 1-8, NE recent 1, E recent 2, SE dock 1, S hide, SW and W empty, NW recent 16. Gate on.
    static func menu() -> ValidatedMenu? {
        let root = MenuRing([DynamicTests.dyn("rec", DynamicTests.src("recent")), .leaf("r1", .openRecent(1)), .leaf("r2", .openRecent(2)),
                             .leaf("dock-1", .openApp(dock: 1)), .leaf("hide", .hide), .empty("e5"), .empty("e6"), .leaf("r16", .openRecent(16))])
        return try? ValidatedMenu.compile(MenuFile(menus: ["default": root]), home: home, recent: true).get()
    }

    static func opened(_ m: ValidatedMenu, recent: [UInt64]?) -> Session {
        var x = Session(ShellState(config: F.config))
        x.send(.menuChanged(m), at: 7)
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        if let r = recent { x.send(.recentChanged(r), at: 9.5) }
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        return x
    }

    static func titles(_ x: Session) -> [String] { RingModel.make(x.s, pinNames: Trace.names)?.slots.map(\.title) ?? [] }

    static func snapshot(_ t: Checker) {
        t.section("D3: recentChanged applies at once while closed; while open it waits for the close; the fire carries the open's id")
        guard let m = menu() else { t.check(false, "the snapshot fixture compiles"); return }
        var closed = Session(ShellState(config: F.config))
        let fx = closed.send(.recentChanged([5, 6, 7]), at: 1)
        t.check(fx.isEmpty && closed.s.recent == [5, 6, 7] && closed.s.pendingRecent == nil && ShellEvent.recentChanged([]).routingWhileOpen == .notAnInput,
                "while closed: applied, no effect, not an input")
        closed.send(.recentChanged(Array(1...20)), at: 2)
        t.check(closed.s.recent == Array(1...8), "a list of 20 keeps its first 8 (CompiledMenu.maxRecentItems)")

        var x = opened(m, recent: [41, 42, 43])
        let shown = titles(x)
        t.check(shown[1] == "Recent 1" && shown[2] == "Recent 2" && shown[7] == "" && x.s.slotLiveness[7] == .dimmed && x.s.slotLiveness[0] == .live,
                "open: NE and E read Recent 1 and 2 (generic, no name); NW (recent 16) is empty and dimmed; the branch is live", "\(shown)")
        x.send(.recentChanged([90, 91, 92, 93]), at: 10.1)
        t.check(x.s.recent == [41, 42, 43] && x.s.pendingRecent == [90, 91, 92, 93] && titles(x) == shown,
                "a new list mid-open waits: the ring keeps the list it opened with")
        let fire = x.click(sector: 2, at: 10.2)
        t.check(fired(fire) == .openRecent(id: 42) && x.s.hud == nil && x.s.recent == [90, 91, 92, 93] && x.s.pendingRecent == nil,
                "a click on recent 2 fires the open's id (42, not the newer list's 91); the list applies at the close",
                "\(String(describing: fired(fire)))")
        var held = opened(m, recent: [41, 42, 43])
        held.send(.recentChanged([90]), at: 10.05)
        let lift = HoldReleaseTests.holdRelease(&held, F.axis(1), downAt: 10.1, liftAt: 10.5)
        t.check(fired(lift) == .openRecent(id: 41) && held.s.recent == [90], "a held release on recent 1 fires the open's id too",
                "\(String(describing: fired(lift)))")
    }

    static func shortSource(_ t: Checker) {
        t.section("D3: a short or empty recent list gives empty, dimmed, inert slots; slots never close up")
        guard let m = menu() else { t.check(false, "the short-source fixture compiles"); return }
        var x = opened(m, recent: [7, 8])
        x.click(sector: 0, at: 10.2)
        t.check(x.s.hud?.level == Level(path: [0]) && x.s.ring(x.s.hud?.level ?? .one).count == 8
                && x.s.slotLiveness == [.live, .live] + Array(repeating: .dimmed, count: 6)
                && titles(x) == ["Recent 1", "Recent 2", "", "", "", "", "", ""], "two items: two live slots, six empty and dimmed", "\(titles(x))")
        let inert = x.click(sector: 4, at: 10.4, id: 2)
        t.check(fired(inert) == nil && x.s.hud?.level == Level(path: [0]) && inert.contains(.pulseHub), "a click on an empty slot is inert (hub pulse)")
        let labelled = MenuRing([.leaf("r1", .openRecent(1), label: "Latest"), .leaf("dock-1", .openApp(dock: 1))])
        if let lm = try? ValidatedMenu.compile(MenuFile(menus: ["default": labelled]), home: home, recent: true).get() {
            var y = opened(lm, recent: [])
            let v = RingModel.make(y.s, pinNames: Trace.names)
            let fx = y.click(sector: 0, at: 10.2)
            t.check(v?.slots[0].title == "" && v?.slots[0].slot == .empty && y.s.slotLiveness[0] == .dimmed && fired(fx) == nil && fx.contains(.pulseHub)
                    && RingModel.make(opened(lm, recent: [9]).s, pinNames: Trace.names)?.slots[0].title == "Latest",
                    "a labelled recent leaf with no item: untitled, empty, dimmed and inert; with one it shows its label")
        } else {
            t.check(false, "the labelled fixture compiles")
        }
        var none = opened(m, recent: nil)
        t.check(fired(none.click(sector: 1, at: 10.2)) == nil && none.s.slotLiveness[0] == .dimmed && none.s.slotLiveness[3] == .live,
                "never reported (gate off, no reader): recent slots and their branch dimmed and inert; the rest of the ring works")
    }

    // MARK: The launcher filter (synthetic descriptors)

    static func filter(_ t: Checker) {
        t.section("D3: launcher types are never offered: a regular, non-executable document of a known content type only")
        let yes: [(String, String, String?, RecentFiles.Look)] = [
            ("a PDF", "/Users/someone/Documents/a.pdf", "com.adobe.pdf", .mode(reg)),
            ("plain text", "/Users/someone/notes.txt", "public.plain-text", .mode(S_IFREG | 0o600)),
        ]
        let no: [(String, String, String?, RecentFiles.Look)] = [
            ("a text file with an execute bit", "/Users/someone/a.txt", "public.plain-text", .mode(S_IFREG | 0o744)),
            ("an executable", "/Users/someone/bin/tool", "public.unix-executable", .mode(S_IFREG | 0o755)),
            ("an executable without its bit", "/Users/someone/bin/tool", "public.unix-executable", .mode(reg)),
            ("an .app bundle (a folder)", "/Applications/X.app", "com.apple.application-bundle", .mode(S_IFDIR | 0o755)),
            ("an .app named as a file", "/Users/someone/X.app", "public.plain-text", .mode(reg)),
            ("a .command", "/Users/someone/go.command", "com.apple.terminal.shell-script", .mode(reg)),
            ("a .terminal", "/Users/someone/x.terminal", "public.plain-text", .mode(reg)),
            ("a shell script by type, no extension", "/Users/someone/build", "public.shell-script", .mode(reg)),
            ("a .sh", "/Users/someone/x.sh", "public.plain-text", .mode(reg)),
            ("a Python script", "/Users/someone/x.py", "public.python-script", .mode(reg)),
            ("an AppleScript", "/Users/someone/x.scpt", "com.apple.applescript.script", .mode(reg)),
            ("a symlink to a document", "/Users/someone/link.pdf", "com.adobe.pdf", .mode(S_IFLNK | 0o755)),
            ("a symlink with no execute bit", "/Users/someone/link.pdf", "com.adobe.pdf", .mode(S_IFLNK | 0o644)),
            ("a socket or device", "/Users/someone/a.pdf", "com.adobe.pdf", .mode(S_IFSOCK | 0o644)),
            ("an alias file", "/Users/someone/a alias", "com.apple.alias-file", .mode(reg)),
            ("a .webloc", "/Users/someone/a.webloc", "com.apple.web-internet-location", .mode(reg)),
            ("a folder", "/Users/someone/Documents", "public.folder", .mode(S_IFDIR | 0o700)),
            ("an unknown type", "/Users/someone/a.qqq", "com.example.unknown-type", .mode(reg)),
            ("a dynamic type", "/Users/someone/a.qqq", "dyn.ah62d4rv4ge80q55", .mode(reg)),
            ("no type", "/Users/someone/a.pdf", nil, .mode(reg)),
            ("a raw data type", "/Users/someone/a.bin", "public.data", .mode(reg)),
            ("a relative path", "Documents/a.pdf", "com.adobe.pdf", .mode(reg)),
            ("a path with ..", "/Users/someone/../other/a.pdf", "com.adobe.pdf", .mode(reg)),
            ("lstat refused (privacy)", "/Users/someone/Desktop/a.pdf", "com.adobe.pdf", .denied),
            ("gone since Spotlight saw it", "/Users/someone/a.pdf", "com.adobe.pdf", .gone),
        ]
        for (name, p, type, l) in yes { t.check(RecentFiles.offered(path: p, type: type, look: l), "\(name): offered") }
        for (name, p, type, l) in no { t.check(!RecentFiles.offered(path: p, type: type, look: l), "\(name): never offered") }
        // The real lstat on a temp folder: a symlink is seen as one (never followed).
        let d = MenuStoreTests.TempDir()
        d.write("doc.txt", Data("x".utf8))
        symlink(d.path("doc.txt"), d.path("link.txt"))
        if case .mode(let m) = RecentFiles.look(d.path("link.txt")), case .mode(let f) = RecentFiles.look(d.path("doc.txt")) {
            t.check(m & S_IFMT == S_IFLNK && f & S_IFMT == S_IFREG && RecentFiles.look(d.path("nothing")) == .gone,
                    "look: a symlink reads as a link, a file as a file, a missing path as gone")
        } else {
            t.check(false, "look reads the temp files")
        }
    }

    static func choose(_ t: Checker) {
        t.section("D3: choose: most recently used first, each path once, at most 8 offered and 64 checked; refusals counted")
        func f(_ p: String, _ used: Double, _ type: String = "com.adobe.pdf") -> RecentFiles.Found { .init(path: "/d/\(p)", used: used, type: type) }
        let found = [f("old.pdf", 1), f("new.pdf", 9), f("mid.pdf", 5), f("new.pdf", 2), f("x.sh", 8, "public.shell-script"),
                     f("nan.pdf", .nan), f("tie-b.pdf", 3), f("tie-a.pdf", 3)]
        let c = RecentFiles.choose(found) { $0.hasSuffix("mid.pdf") ? .denied : .mode(reg) }
        t.check(c.paths == ["/d/new.pdf", "/d/tie-a.pdf", "/d/tie-b.pdf", "/d/old.pdf"] && c.denied == 1 && c.checked == 6,
                "newest first, ties by path, a repeat once, a script and a refused file left out, NaN dates skipped", "\(c.paths) \(c.checked)")
        let many = (0..<100).map { f("f\($0).pdf", Double($0)) }
        let all = RecentFiles.choose(many) { _ in .mode(reg) }
        t.check(all.paths.count == CompiledMenu.maxRecentItems && all.paths.first == "/d/f99.pdf" && all.checked == 8, "100 documents: the 8 newest")
        var looked = 0
        let bounded = RecentFiles.choose(many) { _ in looked += 1; return .gone }
        t.check(bounded.paths.isEmpty && looked == RecentFiles.maxChecked && bounded.checked == RecentFiles.maxChecked,
                "nothing offerable: lstat stops at \(RecentFiles.maxChecked)")
    }

    // MARK: The probe's line and the marker

    static func probeLine(_ t: Checker) {
        t.section("D3 probe: the one-line verdict, counts and codes only; only an exact, whole pass line passes")
        func chosen(_ n: Int, denied: Int = 0) -> RecentFiles.Chosen { RecentFiles.choose((0..<n).map { .init(path: "/d/f\($0).pdf", used: Double($0), type: "com.adobe.pdf") }) { p in
            denied > 0 && p == "/d/f\(n - 1).pdf" ? .denied : .mode(reg) } }   // the newest: always checked
        let pass = RecentFiles.resultLine(found: 120, chosen: chosen(8), queryMS: 85)
        t.check(pass.pass && pass.line == "tacquin-recent-probe 1 pass found=120 offered=8 checked=8 denied=0 ms=85\n" && RecentFiles.isPass(Data(pass.line.utf8)),
                "8 offered in 85 ms: pass, and the line reads back as a pass", pass.line)
        let fails: [(String, (pass: Bool, line: String))] = [
            ("query_failed", RecentFiles.resultLine(found: nil, chosen: nil, queryMS: 5)),
            ("too_few", RecentFiles.resultLine(found: 3, chosen: chosen(3), queryMS: 5)),
            ("too_slow", RecentFiles.resultLine(found: 9, chosen: chosen(8), queryMS: 1001)),
            ("denied", RecentFiles.resultLine(found: 9, chosen: chosen(9, denied: 1), queryMS: 5)),
        ]
        for (code, r) in fails {
            t.check(!r.pass && r.line.contains(" fail \(code) ") && !RecentFiles.isPass(Data(r.line.utf8)), "\(code): fail, never read as a pass", r.line)
        }
        let bytes = Array(pass.line.utf8)
        let cut = (0..<bytes.count).filter { RecentFiles.isPass(Data(bytes[0..<$0])) }
        t.check(cut.isEmpty, "the pass line cut at every byte (\(bytes.count) cuts): never a pass")
        let bad = ["tacquin-recent-probe 1 pass found=120 offered=3 checked=8 denied=0 ms=85\n",
                   "tacquin-recent-probe 1 pass found=120 offered=8 checked=8 denied=1 ms=85\n",
                   "tacquin-recent-probe 2 pass found=120 offered=8 checked=8 denied=0 ms=85\n",
                   "tacquin-recent-probe 1 pass found=120 offered=+8 checked=8 denied=0 ms=85\n",
                   " tacquin-recent-probe 1 pass found=120 offered=8 checked=8 denied=0 ms=85\n",
                   "tacquin-recent-probe 1 pass found=120 offered=8 checked=8 denied=0 ms=85\n\n",
                   "tacquin-recent-probe 1 pass found=120 offered=8 checked=8 denied=0 ms=85 x=1\n",
                   "tacquin-recent-probe 1 pass offered=8 found=120 checked=8 denied=0 ms=85\n", "pass\n", "", "\u{0}"]
        t.check(bad.allSatisfy { !RecentFiles.isPass(Data($0.utf8)) } && !RecentFiles.isPass(Data(repeating: 0x41, count: 4096)),
                "a pass line with failing numbers, another version, a sign, extra space, line or key, keys out of order, garbage: no")
    }

    static func marker(_ t: Checker) {
        t.section("D3 gate marker (temp folders only): written 0600 on a pass, removed on a fail; read only through MenuStore's checks")
        let d = MenuStoreTests.TempDir()
        let line = RecentFiles.resultLine(found: 20, chosen: RecentFiles.Chosen.sample, queryMS: 10).line
        t.check(!RecentFiles.probePassed(directory: d.url), "no marker: off")
        _ = RecentFiles.record(line, pass: true, directory: d.url)
        var st = stat()
        let wrote = lstat(RecentFiles.markerPath(d.url), &st) == 0 && st.st_mode & 0o777 == 0o600 && st.st_mode & S_IFMT == S_IFREG
        t.check(wrote && RecentFiles.probePassed(directory: d.url), "a pass writes the marker, mode 0600, and the gate reads on")
        _ = RecentFiles.record("tacquin-recent-probe 1 fail too_few found=1 offered=1 checked=1 denied=0 ms=3\n", pass: false, directory: d.url)
        t.check(!FileManager.default.fileExists(atPath: RecentFiles.markerPath(d.url)) && !RecentFiles.probePassed(directory: d.url),
                "a later failing probe removes the earlier pass: off")
        d.write(RecentFiles.markerName, Data(line.utf8), mode: 0o666)
        t.check(!RecentFiles.probePassed(directory: d.url), "a pass line writable by group or others: off")
        d.write(RecentFiles.markerName, Data("garbage\n".utf8))
        t.check(!RecentFiles.probePassed(directory: d.url), "a marker that is not a pass line: off")
        d.write("elsewhere", Data(line.utf8))
        unlink(RecentFiles.markerPath(d.url))
        symlink(d.path("elsewhere"), RecentFiles.markerPath(d.url))
        t.check(!RecentFiles.probePassed(directory: d.url), "a symlink to a valid pass line: off (never followed)")
        let fresh = MenuStoreTests.TempDir()
        let sub = fresh.url.appendingPathComponent("Tacquin", isDirectory: true)
        _ = RecentFiles.record(line, pass: true, directory: sub)
        var ds = stat()
        t.check(RecentFiles.probePassed(directory: sub) && lstat(sub.path, &ds) == 0 && ds.st_mode & 0o777 == 0o700,
                "with no Tacquin folder yet, the probe makes it (0700) and records the pass")
    }

    // MARK: The reader, with fakes

    static func reader(_ t: Checker) {
        t.section("D3 reader (fakes): ids only out, most recent first; a refresh within 30 s is skipped; old ids stay resolvable a while")
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var clock = 100.0, fail = false, files: [RecentFiles.Found] = []
            var got: [[UInt64]] = []
            let sem = DispatchSemaphore(value: 0)
        }
        let b = Box()
        b.files = (0..<3).map { .init(path: "/d/f\($0).pdf", used: Double($0), type: "com.adobe.pdf") }
        let r = RecentFiles(now: { b.lock.withLock { b.clock } }, read: { b.lock.withLock { b.fail ? nil : b.files } },
                            inspect: { _ in .mode(S_IFREG | 0o644) },
                            onChange: { ids in b.lock.withLock { b.got.append(ids) }; b.sem.signal() })
        func wait() -> Bool { b.sem.wait(timeout: .now() + 5) == .success }
        r.refresh()
        let first = wait() ? b.lock.withLock { b.got.last } : nil
        t.check(first == [1, 2, 3] && r.path(1) == "/d/f2.pdf" && r.path(3) == "/d/f0.pdf" && r.path(4) == nil,
                "the first refresh: three ids, newest first, each resolving to its path; an id never issued resolves to nothing", "\(String(describing: first))")
        r.refresh()
        t.check(b.sem.wait(timeout: .now() + 0.3) == .timedOut, "a refresh within the minimum interval does nothing (no polling)")
        b.lock.withLock { b.clock += RecentFiles.minInterval }
        r.refresh()
        let second = wait() ? b.lock.withLock { b.got.last } : nil
        t.check(second == [4, 5, 6] && r.path(1) == "/d/f2.pdf" && r.path(6) == "/d/f0.pdf",
                "after the interval: new ids (never reused); the open's older ids still open the same file", "\(String(describing: second))")
        for _ in 0..<10 {   // ids 7 ... 36
            b.lock.withLock { b.clock += RecentFiles.minInterval }
            r.refresh()
            _ = wait()
        }
        t.check(r.path(1) == nil && r.path(4) == nil && r.path(5) != nil && r.path(36) != nil,
                "ids older than the last 32 issued are gone (an open of one refuses)")
        b.lock.withLock { b.clock += RecentFiles.minInterval; b.fail = true }
        let before = b.lock.withLock { b.got.count }
        r.refresh()
        t.check(b.sem.wait(timeout: .now() + 0.3) == .timedOut && b.lock.withLock { b.got.count } == before && r.path(36) != nil,
                "a query that cannot run sends nothing and keeps the ids")
    }

    // MARK: Files & Folders (owner's instruction, 2026-11-18)

    static func folders(_ t: Checker) {
        t.section("D3 Files & Folders (temp home only): each folder opened once, codes only; the line names the refused folders")
        t.check(RecentFiles.accessCode(fd: 3, errno: EPERM) == "ok" && RecentFiles.accessCode(fd: 0, errno: 0) == "ok"
                && RecentFiles.accessCode(fd: -1, errno: EPERM) == "denied" && RecentFiles.accessCode(fd: -1, errno: EACCES) == "denied"
                && RecentFiles.accessCode(fd: -1, errno: ENOENT) == "other" && RecentFiles.accessCode(fd: -1, errno: ENOTDIR) == "other",
                "an open that succeeded: ok; EPERM or EACCES: denied; anything else: other")
        let d = MenuStoreTests.TempDir()
        mkdir(d.path("Desktop"), 0o700)
        mkdir(d.path("Documents"), 0o000)   // stat still works on it; only a read (the open) is refused, with EACCES
        d.write("Downloads", Data("not a folder".utf8))
        let codes = RecentFiles.folderAccess(home: d.url.path)
        chmod(d.path("Documents"), 0o700)   // so the temp folder can be removed
        t.check(codes == ["desktop": "ok", "documents": "denied", "downloads": "other"],
                "a folder: ok; one it may not read: denied; a file in its place: other", "\(codes)")
        unlink(d.path("Downloads"))
        t.check(RecentFiles.folderAccess(home: d.url.path)["downloads"] == "other", "a missing folder: other (fails open)")
        let line = " in System Settings ▸ Privacy & Security ▸ Files & Folders"
        t.check(RecentFiles.accessProblem(codes) == "Recent files: allow Documents" + line
                && RecentFiles.accessProblem(["desktop": "denied", "documents": "ok", "downloads": "denied"]) == "Recent files: allow Desktop, Downloads" + line,
                "the status line names the refused folders, in order", "\(String(describing: RecentFiles.accessProblem(codes)))")
        t.check(RecentFiles.accessProblem(["desktop": "ok", "documents": "other", "downloads": "ok"]) == nil && RecentFiles.accessProblem([:]) == nil,
                "nothing refused (ok, other or never asked): no line")
        let texts = codes.keys.sorted() + codes.values.sorted() + [RecentFiles.accessProblem(codes) ?? ""]
        t.check(!texts.contains { $0.contains(d.url.lastPathComponent) || $0.contains("/") }, "the codes and the line carry no path")
    }

    // MARK: Privacy

    static func privacy(_ t: Checker) {
        t.section("D3 privacy: no path or file name in a printed line, an effect, a pick, a record or the state; ShellCore sees ids only")
        let secret = "/Users/someone/Documents/txt-secret-name.pdf"
        let f = RecentFiles.Found(path: secret, used: 1, type: "com.adobe.pdf")
        let c = RecentFiles.choose([f]) { _ in .mode(S_IFREG | 0o644) }
        let rep = RecentFiles.report(found: 1, chosen: c, queryMS: 3, checkMS: 1)
        var dumped = ""
        dump(c, to: &dumped)
        dump(f, to: &dumped)
        t.check(c.paths == [secret] && !(rep.lines + [rep.line, "\(c)", "\(f)", String(reflecting: c), String(reflecting: f), dumped]).contains { $0.contains("secret") },
                "the probe's lines, its recorded line, and Found and Chosen printed, reflected or dumped carry no path or name")
        guard let m = menu() else { t.check(false, "the privacy fixture compiles"); return }
        final class Box: @unchecked Sendable { var ids: [UInt64] = []; let sem = DispatchSemaphore(value: 0) }
        let b = Box()
        let r = RecentFiles(read: { [f] }, inspect: { _ in .mode(S_IFREG | 0o644) }, onChange: { b.ids = $0; b.sem.signal() })
        r.refresh()
        _ = b.sem.wait(timeout: .now() + 5)
        var x = opened(m, recent: b.ids)
        let v = RingModel.make(x.s, pinNames: Trace.names)
        let before = x.s
        let fx = x.click(sector: 1, at: 10.2)
        let pick = Pick.from(before: before, effects: fx, eventTime: 10.2)
        let fields = pick.map { $0.fields.values.map { "\($0)" } } ?? ["?"]
        let texts = fields + [ClipRingTests.json(fx), "\(fx)", "\(x.s)", "\(r)"] + x.records.map { ClipRingTests.json($0) } + (v?.slots.map(\.title) ?? [])
        t.check(b.ids.count == 1 && fired(fx) == .openRecent(id: b.ids[0]) && r.path(b.ids[0]) == secret && Pick.verbName(.openRecent(id: 1)) == "openRecent"
                && pick?.slot == .file && !texts.contains { $0.contains("secret") || $0.contains("Documents") },
                "the fire carries the reader's id (which resolves to the file); slot titles, pick, effects, records, state and reader print no path or name",
                texts.filter { $0.contains("secret") }.joined(separator: " | "))
    }

    // MARK: The executor (never opens anything here)

    @MainActor
    static func executor(_ t: Checker) {
        t.section("D3: openRecent is blocked under --dry before its id is looked up; an id no longer listed opens nothing")
        var asked = 0
        let dry = ActionExecutor.open(.openRecent(id: 5), dry: true, recent: { _ in asked += 1; return "/Users/Shared" }) { _ in }
        t.check(dry == .notExecuted && asked == 0 && !EffectPolicy.executes(.openRecent(id: 5), dry: true) && ObjectVerb(.openRecent(id: 5)) == nil,
                "dry: not executed, the reader is never asked; not an object verb")
        // Not dry: the lookup answers nothing, or a launcher type, so VerbGuard refuses before any open is requested.
        let gone = ActionExecutor.open(.openRecent(id: 5), dry: false, recent: { _ in nil }) { _ in }
        let launcher = ActionExecutor.open(.openRecent(id: 6), dry: false, recent: { _ in "/nonexistent/tacquin-selftest/run.command" }) { _ in }
        t.check(gone == .refused("no longer in the recent list") && launcher == .refused("a .command is a launcher type, never opened"),
                "a gone id refuses; a launcher path refuses through openFile's own guard", "\(gone) \(launcher)")
    }
}

extension RecentFiles.Chosen {
    /// Eight synthetic documents, for the marker fixture.
    static var sample: RecentFiles.Chosen {
        RecentFiles.choose((0..<8).map { .init(path: "/d/f\($0).pdf", used: Double($0), type: "com.adobe.pdf") }) { _ in .mode(S_IFREG | 0o644) }
    }
}

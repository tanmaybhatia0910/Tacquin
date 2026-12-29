// Slice M6 of docs/18: the menu loader. Hostile files fall back without changing the active menu, the last-good chain,
// `menuChanged` deferred while the HUD is open, the folder watch, and the owner's example file. Runs after the M3 trace.
//
// SAFETY: every file lives in a fresh temporary folder made here (or is the repo's examples/ file, read only). Nothing
// reads or writes Tacquin's real Application Support folder: every MenuStore gets `directory:` a temp folder.
import Foundation
import Platform
import ShellCore

enum MenuStoreTests {
    static func run(_ t: Checker) {
        pureChecks(t)
        truncatedGolden(t)
        hostileFiles(t)
        lastGoodChain(t)
        deferredWhileOpen(t)
        watcher(t)
        example(t)
    }

    // MARK: Fixtures

    final class TempDir {
        let url: URL
        init() {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("tacquin-menu-test-\(UUID().uuidString)", isDirectory: true)
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        deinit { try? FileManager.default.removeItem(at: url) }
        func path(_ name: String) -> String { url.appendingPathComponent(name).path }
        /// Replaces `name` (unlink, then create), mode set explicitly.
        func write(_ name: String, _ data: Data, mode: mode_t = 0o600) {
            unlink(path(name))
            FileManager.default.createFile(atPath: path(name), contents: data)
            chmod(path(name), mode)
        }
        func bytes(_ name: String) -> Data? { FileManager.default.contents(atPath: path(name)) }
        var names: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }
    }

    static func json(_ s: String) -> Data { Data(s.utf8) }

    /// Two small valid menus, A and B, and the trees they decode to.
    static let menuA = json(#"{"schema":1,"menu":{"nodes":[{"id":"a1","kind":"leaf","action":{"type":"openApp","app":{"dock":1}}},{"id":"a2","kind":"leaf","label":"Hide","action":{"type":"hide"}}]}}"#)
    static let menuB = json(#"{"schema":1,"menu":{"nodes":[{"id":"b1","kind":"leaf","action":{"type":"openURL","url":"https://www.apple.com"}},{"id":"b2","kind":"empty"},{"id":"b3","kind":"leaf","action":{"type":"openApp","app":{"dock":2}}}]}}"#)
    static func valid(_ d: Data) -> ValidatedMenu? { try? MenuStore.decode(d).get() }

    /// A chain of `depth` rings, each a branch plus an empty node, ending in two leaves.
    static func chainJSON(_ depth: Int) -> Data {
        var ring = #"{"nodes":[{"id":"leaf","kind":"leaf","action":{"type":"hide"}},{"id":"e0","kind":"empty"}]}"#
        for k in 1..<depth { ring = #"{"nodes":[{"id":"b\#(k)","kind":"branch","ring":"# + ring + #"},{"id":"e\#(k)","kind":"empty"}]}"# }
        return json(#"{"schema":1,"menu":"# + ring + "}")
    }

    static func ring(_ n: Int, prefix: String = "n") -> Data {
        json(#"{"schema":1,"menu":{"nodes":["# + (0..<n).map { #"{"id":"\#(prefix)\#($0)","kind":"empty"}"# }.joined(separator: ",") + "]}}")
    }

    // MARK: Pure checks

    static func pureChecks(_ t: Checker) {
        t.section("M6: the file checks before any decode (docs/18 §3): mode, owner, type, size, nesting")
        let me = getuid(), cap = Int64(MenuStore.maxBytes)
        let reg = S_IFREG
        let cases: [(String, mode_t, uid_t, Int64, MenuProblem?)] = [
            ("0600 own file", reg | 0o600, me, 10, nil), ("0644", reg | 0o644, me, 10, nil), ("0400", reg | 0o400, me, 10, nil),
            ("exactly 256 KB", reg | 0o600, me, cap, nil),
            ("group-writable 0620", reg | 0o620, me, 10, .writableByOthers), ("other-writable 0602", reg | 0o602, me, 10, .writableByOthers),
            ("0666", reg | 0o666, me, 10, .writableByOthers), ("another user's file", reg | 0o600, me &+ 1, 10, .notOwned),
            ("root's file", reg | 0o644, 0, 10, me == 0 ? nil : .notOwned),
            ("a directory", S_IFDIR | 0o700, me, 10, .notRegularFile), ("a FIFO", S_IFIFO | 0o600, me, 0, .notRegularFile),
            ("a symlink", S_IFLNK | 0o755, me, 10, .symlink), ("256 KB + 1", reg | 0o600, me, cap + 1, .tooLarge),
        ]
        for (name, mode, uid, size, want) in cases {
            let got = MenuStore.statProblem(mode: mode, uid: uid, size: size, ownUID: me)
            t.check(got == want, "\(name): \(want?.code ?? "accepted")", "\(String(describing: got))")
        }
        // A real file this user does not own, read only (the owner check needs no root to show).
        let hosts = MenuStore.read("/private/etc/hosts")
        t.check(me == 0 || hosts == .failure(.notOwned), "a real root-owned file (/private/etc/hosts) is refused: not owned by you")

        let lim = MenuStore.maxNesting
        t.check(MenuStore.maxNesting < 64 && MenuStore.maxNesting >= 3 * CompiledMenu.maxDepth + 3,
                "the nesting bound (\(lim)) fits a menu at maxDepth and is far below the decoder's own ~512")
        let deep = Data(repeating: 0x5B, count: 200_000)
        t.check(MenuStore.nestingExceeds(deep, limit: lim) && MenuStore.decode(deep) == .failure(.tooDeep),
                "200 000 open brackets: refused by the pre-scan, before the decoder")
        let atLimit = json(String(repeating: "[", count: lim) + String(repeating: "]", count: lim))
        let overLimit = json(String(repeating: "[", count: lim + 1) + String(repeating: "]", count: lim + 1))
        t.check(!MenuStore.nestingExceeds(atLimit, limit: lim) && MenuStore.nestingExceeds(overLimit, limit: lim),
                "exactly \(lim) deep passes the pre-scan; \(lim + 1) does not")
        let inString = json(#"{"a":"\"[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[[["}"#)
        t.check(!MenuStore.nestingExceeds(inString, limit: lim), "brackets inside a string (after an escaped quote) do not count")
        let codes: Set<String> = ["missing", "symlink", "not_regular_file", "not_owned", "writable_by_others", "too_large", "too_deep",
                                  "unreadable", "not_json", "newer_schema", "invalid"]
        let samples: [MenuProblem] = [.missing, .symlink, .notRegularFile, .notOwned, .writableByOthers, .tooLarge, .tooDeep,
                                      .unreadable(EACCES), .notJSON("x \"secret\""), .newerSchema(9), .rejected(["menu: id \"secret\""])]
        t.check(samples.allSatisfy { codes.contains($0.code) && !$0.code.contains("secret") },
                "log reason codes are a fixed set: nothing from the file reaches the log")
    }

    // MARK: Truncation

    static func truncatedGolden(_ t: Checker) {
        t.section("M6: the golden file truncated at every byte offset never crashes and never loads a wrong menu")
        let g = Data(MenuTests.golden.utf8)
        t.check(valid(g)?.tree == MenuTree.builtin && valid(g)?.compiled == CompiledMenu.builtin, "the whole golden file loads the built-in menu")
        var wrong = 0, loaded = 0
        for k in 0..<g.count {
            if case .success(let m) = MenuStore.decode(g.prefix(k)) {
                if m.tree == MenuTree.builtin { loaded += 1 } else { wrong += 1 }
            }
        }
        t.check(wrong == 0 && loaded == 0, "all \(g.count) truncations are rejected; none loads another menu", "wrong \(wrong), loaded \(loaded)")
        // The same through the store's files: the active menu (A) stays for every 64th offset.
        let d = TempDir()
        let store = MenuStore(directory: d.url)
        d.write("menu.json", menuA)
        store.reloadNow()
        var moved = 0
        for k in stride(from: 0, to: g.count, by: 64) {
            d.write("menu.json", g.prefix(k))
            let l = store.reloadNow()
            if l.changed || l.menu != valid(menuA) || l.problem == nil { moved += 1 }
        }
        t.check(moved == 0 && d.bytes("menu.lastgood.json") == menuA, "as menu.json, each truncation keeps menu A and the last good copy")
    }

    // MARK: Hostile files

    static func hostileFiles(_ t: Checker) {
        t.section("M6: hostile files are rejected and the active menu stays (docs/18 §3, §7)")
        let d = TempDir(), other = TempDir()
        let store = MenuStore(directory: d.url)
        d.write("menu.json", menuA)
        let first = store.reloadNow()
        t.check(first.source == .custom && first.changed && first.menu == valid(menuA) && first.wroteLastGood,
                "menu A loads: custom, changed, last good copy written")
        let padded = { (n: Int) -> Data in menuA + Data(repeating: 0x20, count: n - menuA.count) }
        other.write("b.json", menuB)
        let cases: [(String, () -> Void, String)] = [
            ("256 KB + 1 bytes (valid JSON padded)", { d.write("menu.json", padded(MenuStore.maxBytes + 1)) }, "too_large"),
            ("200 000 nested brackets", { d.write("menu.json", Data(repeating: 0x5B, count: 200_000)) }, "too_deep"),
            ("a symlink to a valid menu", { unlink(d.path("menu.json")); symlink(other.path("b.json"), d.path("menu.json")) }, "symlink"),
            ("mode 0666", { d.write("menu.json", menuB, mode: 0o666) }, "writable_by_others"),
            ("mode 0620 (group-writable)", { d.write("menu.json", menuB, mode: 0o620) }, "writable_by_others"),
            ("a folder named menu.json", { unlink(d.path("menu.json")); mkdir(d.path("menu.json"), 0o700) }, "not_regular_file"),
            ("a FIFO named menu.json", { rmdir(d.path("menu.json")); mkfifo(d.path("menu.json"), 0o600) }, "not_regular_file"),
            ("half-written JSON", { d.write("menu.json", menuB.prefix(menuB.count / 2)) }, "not_json"),
            ("an empty file", { d.write("menu.json", Data()) }, "not_json"),
            ("not UTF-8", { d.write("menu.json", Data([0x7B, 0xFF, 0xFE, 0x7D])) }, "not_json"),
            ("schema 3 (newer)", { d.write("menu.json", json(String(decoding: menuB, as: UTF8.self).replacingOccurrences(of: "\"schema\":1", with: "\"schema\":3"))) }, "newer_schema"),
            ("schema 0", { d.write("menu.json", json(String(decoding: menuB, as: UTF8.self).replacingOccurrences(of: "\"schema\":1", with: "\"schema\":0"))) }, "invalid"),
            ("schema as a string", { d.write("menu.json", json(String(decoding: menuB, as: UTF8.self).replacingOccurrences(of: "\"schema\":1", with: "\"schema\":\"1\""))) }, "not_json"),
            ("no schema", { d.write("menu.json", json(#"{"menu":{"nodes":[{"id":"a","kind":"empty"},{"id":"b","kind":"empty"}]}}"#)) }, "not_json"),
            ("duplicate ids", { d.write("menu.json", json(#"{"schema":1,"menu":{"nodes":[{"id":"a","kind":"empty"},{"id":"a","kind":"empty"}]}}"#)) }, "invalid"),
            ("9 rings deep (maxDepth 8)", { d.write("menu.json", chainJSON(9)) }, "invalid"),
            ("a ring of 1 node", { d.write("menu.json", ring(1)) }, "invalid"),
            ("a ring of 9 nodes", { d.write("menu.json", ring(9)) }, "invalid"),
        ]
        for (name, make, code) in cases {
            make()
            let l = store.reloadNow()
            t.check(!l.changed && l.source == .custom && l.menu == valid(menuA) && l.problem?.code == code && !l.wroteLastGood,
                    "\(name): rejected (\(code)), menu A stays", "\(l.problem?.code ?? "accepted"), changed \(l.changed)")
        }
        t.check(d.bytes("menu.lastgood.json") == menuA && d.names == ["menu.json", "menu.lastgood.json"],
                "after every rejection the last good copy is still A, and the folder holds only menu.json and it")
        let deep8 = chainJSON(8)
        d.write("menu.json", deep8)
        t.check(store.reloadNow().changed && valid(deep8) != nil, "8 rings deep (the limit) loads")
        let exact = padded(MenuStore.maxBytes)
        d.write("menu.json", exact)
        let l = store.reloadNow()
        t.check(exact.count == MenuStore.maxBytes && l.changed && l.menu == valid(menuA), "exactly 256 KB (valid JSON padded) loads")
        t.check(d.bytes("menu.json") == exact, "the store never writes menu.json (its bytes are exactly what the test wrote)")
    }

    // MARK: Last good chain

    static func lastGoodChain(_ t: Checker) {
        t.section("M6: the fallback chain: memory, then menu.lastgood.json (same checks), then built-in (docs/18 §3)")
        let d = TempDir()
        d.write("menu.json", menuA)
        let s1 = MenuStore(directory: d.url)
        let a = s1.reloadNow()
        var st = stat()
        let mode = stat(d.path("menu.lastgood.json"), &st) == 0 ? st.st_mode & 0o777 : 0
        t.check(a.source == .custom && a.wroteLastGood && d.bytes("menu.lastgood.json") == menuA && mode == 0o600
                && d.names == ["menu.json", "menu.lastgood.json"],
                "a valid menu.json writes menu.lastgood.json: same bytes, mode 0600, no temp file left")
        let again = s1.reloadNow()
        t.check(!again.changed && !again.wroteLastGood, "the same file again: nothing changes, nothing is written")

        d.write("menu.json", menuB.prefix(20))
        let s2 = MenuStore(directory: d.url)              // a relaunch
        let lg = s2.reloadNow()
        t.check(lg.source == .lastGood && lg.changed && lg.menu == valid(menuA) && lg.problem?.code == "not_json",
                "at launch, a rejected menu.json falls back to the last good copy (and names the problem)")
        chmod(d.path("menu.lastgood.json"), 0o666)
        let s3 = MenuStore(directory: d.url)
        let bi = s3.reloadNow()
        t.check(bi.source == .builtin && !bi.changed && bi.menu == .builtin && bi.problem?.code == "not_json",
                "a last good copy that fails the same checks (0666) is not used: the built-in menu")
        unlink(d.path("menu.lastgood.json"))
        let elsewhere = TempDir()
        elsewhere.write("a.json", menuA)
        symlink(elsewhere.path("a.json"), d.path("menu.lastgood.json"))
        let s4 = MenuStore(directory: d.url)
        t.check(s4.reloadNow().source == .builtin, "a last good copy that is a symlink is not used: the built-in menu")
        unlink(d.path("menu.lastgood.json"))

        // At run time: memory first, never the file copy.
        let r = TempDir()
        r.write("menu.json", menuA)
        let s5 = MenuStore(directory: r.url)
        s5.reloadNow()
        r.write("menu.json", menuB)
        let b = s5.reloadNow()
        t.check(b.source == .custom && b.changed && b.menu == valid(menuB) && r.bytes("menu.lastgood.json") == menuB,
                "a new valid menu applies and becomes the last good copy")
        unlink(r.path("menu.json"))
        let gone = s5.reloadNow()
        t.check(gone.source == .builtin && gone.changed && gone.menu == .builtin && gone.problem == nil,
                "recovery: deleting menu.json goes back to the built-in menu")
        r.write("menu.json", menuA.prefix(10))
        let kept = s5.reloadNow()
        t.check(kept.source == .builtin && !kept.changed && kept.problem?.code == "not_json",
                "rejected while running: the menu in memory (built-in here) stays; the last good copy is for a launch")

        let missing = TempDir()
        let nope = missing.url.appendingPathComponent("Tacquin", isDirectory: true)
        let s6 = MenuStore(directory: nope)
        let none = s6.reloadNow()
        t.check(none.source == .builtin && none.problem == nil && !FileManager.default.fileExists(atPath: nope.path),
                "no folder: the built-in menu, and the folder is not created")
        let ro = TempDir()
        ro.write("menu.json", menuA)
        let checked = MenuStore.load(ro.path("menu.json"))
        t.check((try? checked.get())?.menu == valid(menuA) && ro.names == ["menu.json"],
                "the read-only verdict (check menu's MenuStore.load) writes nothing, not even a last good copy")
    }

    // MARK: Reducer: applied only while closed

    static func deferredWhileOpen(_ t: Checker) {
        t.section("M6: menuChanged applies only while the HUD is closed; one arriving while open waits for the close")
        guard let b = valid(menuB), let a = valid(menuA) else {
            t.check(false, "fixtures decode")
            return
        }
        var c = Session(ShellState(config: F.config))
        let fxClosed = c.send(.menuChanged(b), at: 1)
        t.check(c.s.menu == b.compiled && c.s.pendingMenu == nil && fxClosed.isEmpty, "while closed: applied at once, no effect")

        var x = Session.open()
        let ringBefore = RingModel.make(x.s, pinNames: Trace.names)
        x.send(.menuChanged(b), at: 10.1)
        let ringDuring = RingModel.make(x.s, pinNames: Trace.names)
        t.check(x.s.menu == .builtin && x.s.pendingMenu == b.compiled && ringDuring == ringBefore && ringDuring?.slots.count == 8,
                "while open: the menu and the ring do not change; the new menu waits")
        x.send(.menuChanged(a), at: 10.2)
        x.send(.escapeKey, at: 10.3)
        t.check(x.phase == .closed && x.s.menu == a.compiled && x.s.pendingMenu == nil, "at the close the newest one applies")

        var f = Session.open()
        f.send(.menuChanged(b), at: 10.1)
        let fx = f.click(sector: 1, at: 10.3)
        t.check(fired(fx) == .openPin(bundleID: F.bundleIDs[0]) && f.s.menu == b.compiled && f.phase == .closed,
                "a pick while one waits fires from the menu that was showing; the new one applies at that close")

        t.check(ShellEvent.menuChanged(b).routingWhileOpen == .notAnInput, "menuChanged is not an input")
        let enc = JSONEncoder(), dec = JSONDecoder()
        let rec = ShellRecord(t: 1, event: .menuChanged(b))
        let back = (try? enc.encode(rec)).flatMap { try? dec.decode(ShellRecord.self, from: $0) }
        t.check(back == rec, "a recorded menuChanged round-trips (it is coded as its tree)")
        let bad = json(#"{"t":1,"event":{"menuChanged":{"_0":{"schema":1,"menu":{"nodes":[{"id":"x","kind":"empty"}]}}}}}"#)
        let good = (try? enc.encode(ShellRecord(t: 1, event: .menuChanged(a)))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(good.contains("\"menuChanged\"") && (try? dec.decode(ShellRecord.self, from: bad)) == nil,
                "a recorded menuChanged whose tree the validator rejects does not decode: no event carries an unvalidated menu")
        var withMenu = ShellState()
        withMenu.menu = b.compiled
        withMenu.pendingMenu = a.compiled
        let decoded = (try? enc.encode(withMenu)).flatMap { try? dec.decode(ShellState.self, from: $0) }
        t.check(decoded?.menu == .builtin && decoded?.pendingMenu == nil, "ShellState's coding leaves the menu out: a decoded state has the built-in one")
    }

    // MARK: Folder watch

    final class Loads: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [MenuLoad] = []
        let sem = DispatchSemaphore(value: 0)
        func add(_ l: MenuLoad) { lock.lock(); items.append(l); lock.unlock(); sem.signal() }
        var last: MenuLoad? { lock.lock(); defer { lock.unlock() }; return items.last }
        func next(_ seconds: Double = 4) -> MenuLoad? { sem.wait(timeout: .now() + seconds) == .success ? last : nil }
    }

    static func watcher(_ t: Checker) {
        t.section("M6: the folder watch loads a saved menu (by rename, and written in place), debounced, off the main thread")
        let d = TempDir()
        d.write("menu.json", menuA)
        let store = MenuStore(directory: d.url)
        let loads = Loads()
        store.start { l in loads.add(l) }
        let l0 = loads.next()
        t.check(l0?.source == .custom && l0?.menu == valid(menuA), "start: the first load, menu A")
        // A save by rename (how the config app and most editors save).
        try? menuB.write(to: d.url.appendingPathComponent("menu.json"), options: .atomic)
        let l1 = loads.next()
        t.check(l1?.changed == true && l1?.menu == valid(menuB), "a save by rename is seen: menu B")
        // A write in place (`cp` over the file): the folder does not change; the 1 s check sees it.
        if let h = FileHandle(forWritingAtPath: d.path("menu.json")) {
            h.truncateFile(atOffset: 0)
            h.write(menuA)
            h.closeFile()
        }
        let l2 = loads.next()
        t.check(l2?.changed == true && l2?.menu == valid(menuA), "a write in place is seen: menu A again")
        if let h = FileHandle(forWritingAtPath: d.path("menu.json")) {
            h.truncateFile(atOffset: 0)
            h.write(menuB.prefix(12))
            h.closeFile()
        }
        let l3 = loads.next()
        t.check(l3?.changed == false && l3?.menu == valid(menuA) && l3?.problem?.code == "not_json",
                "a broken save is seen and rejected: menu A stays, the problem is reported")
        store.stop()
    }

    // MARK: The owner's example

    static func example(_ t: Checker) {
        t.section("M6: examples/menu-6-4.json (the owner's hand test) is valid: 6 at the root, a branch of 4, a 3-deep path")
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let path = repo.appendingPathComponent("examples/menu-6-4.json").path
        guard case .success(let (menu, _)) = MenuStore.load(path) else {
            t.check(false, "examples/menu-6-4.json loads", "\(MenuStore.load(path))")
            return
        }
        let m = menu.compiled
        let plain = m.rings.values.joined().allSatisfy { n in
            switch n.action {
            case .openApp?, .openFixedApp?, .openURL?, .openFile?, nil: return true
            default: return false
            }
        }
        t.check(m.ring([]).count == 6 && m.ring([1]).count == 4 && m.ring([1, 1]).count == 3 && m.rings.count == 3
                && m.disabledCount == 0 && plain && m.ringCounts == [6, 4, 3],
                "6 + 4 + 3 rings, nothing disabled, only openApp, openURL and openFile")
        var x = Session(ShellState(config: F.config))
        x.send(.menuChanged(menu), at: 7)
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        x.click(degrees: 60, at: 10.3)
        let l1 = x.s.hud?.level
        x.click(degrees: 90, at: 10.6)
        let l2 = x.s.hud?.level
        let fx = x.click(degrees: 0, at: 10.9)
        t.check(l1 == Level(path: [1]) && l2 == Level(path: [1, 1]) && fired(fx) == .openURL("https://www.swift.org"),
                "through the reducer: Web ▸ (60°), Dev ▸ (90°), Swift (0°) fires its URL")
    }
}

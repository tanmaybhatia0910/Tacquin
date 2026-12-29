// docs/19 §9 (owner request 2026-11-21): `{"type":"screenshotArea","to":"clipboard"|"file"}`. The leaf's decode, the
// validator (closed `to` list, disabled in place in its words; reversible, root allowed), schema 1 and 2 loader paths, the
// reducer's fire (the ring closes first), a replay round trip, the fixed argument arrays, the file name and its place
// (directly on the Desktop), the result mapping, the runner's one-at-a-time, permission, refusal, timeout and stale-timer
// logic on a fake environment and clock, the child slot that Safety signals, the dry gate, privacy (codes only), the
// config app's two choices, and the example file. Registered after the M3 trace: its `Session.send` steps are not in it.
// SAFETY: no process is spawned, no permission asked, nothing read or written: every run uses `Fake`; the live
// environment (`Screenshot.live`, /usr/sbin/screencapture) is never started here.
import ConfigCore
import Foundation
import InputCore
import ObjectModel
import Platform
import ShellCore

enum ScreenshotTests {
    @MainActor
    static func run(_ t: Checker) {
        leaf(t)
        validate(t)
        reducer(t)
        replay(t)
        builders(t)
        results(t)
        runner(t)
        fileRuns(t)
        timeouts(t)
        childSlot(t)
        dryGate(t)
        privacy(t)
        configApp(t)
        example(t)
    }

    // MARK: Fixtures

    static let home = "/Users/someone"
    static let desk = "/Users/someone/Desktop"
    static let date = Date(timeIntervalSince1970: 1_795_356_309)   // 2026-11-22 14:05:09 UTC
    static func dec(_ s: String) -> MenuAction? { try? JSONDecoder().decode(MenuAction.self, from: Data(s.utf8)) }
    static func node(_ to: String) -> CompiledNode? {
        guard case .success(let m) = MenuSet.compile(MenuFile(menus: ["default": MenuRing([.leaf("s", .screenshotArea(to: to)), .empty("e")])]), home: home)
        else { return nil }
        return m.default.ring([]).first
    }

    // MARK: The leaf

    static func leaf(_ t: Checker) {
        t.section("docs/19 §9: screenshotArea decodes its word as given; no word, or not a string, is unsupported; it encodes back")
        t.check(dec(#"{"type":"screenshotArea","to":"clipboard"}"#) == .screenshotArea(to: "clipboard")
                && dec(#"{"type":"screenshotArea","to":"file"}"#) == .screenshotArea(to: "file")
                && dec(#"{"type":"screenshotArea","to":"Desktop"}"#) == .screenshotArea(to: "Desktop"),
                "clipboard, file and any other word decode as the file gives them (the validator judges the word)")
        for (name, json) in [("no to", #"{"type":"screenshotArea"}"#), ("to a number", #"{"type":"screenshotArea","to":1}"#),
                             ("to null", #"{"type":"screenshotArea","to":null}"#), ("to an array", #"{"type":"screenshotArea","to":["file"]}"#)] {
            t.check(dec(json) == .unsupported(type: "screenshotArea"), "\(name): unsupported (disabled in place)", "\(String(describing: dec(json)))")
        }
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        let coded = (try? enc.encode(MenuAction.screenshotArea(to: "file"))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        t.check(coded == #"{"to":"file","type":"screenshotArea"}"# && dec(coded) == .screenshotArea(to: "file"), "encodes as the file shape and back", coded)
    }

    // MARK: The validator and the loaders

    static func validate(_ t: Checker) {
        t.section("docs/19 §9: to is clipboard or file; any other word disables the node in place; reversible, scope none, always live, root allowed")
        for to in ["clipboard", "file"] {
            let c = node(to)
            t.check(c?.disabled == nil && c?.action == .screenshotArea(to: to) && c?.compareScope == CompareScope.none
                    && c?.reversibility == .reversible && c?.live == [.always] && c?.sector == 0,
                    "\(to): enabled on the root ring, reversible, scope none, always live", c?.disabled ?? "")
        }
        for word in ["Clipboard", "desktop", "", "files", " file"] {
            let c = node(word)
            let want = "screenshot to \"\(word)\" is not one of clipboard, file"
            t.check(c?.disabled == want && c?.action == nil && c?.live == [.never], "\"\(word)\": disabled, \"\(want)\"", c?.disabled ?? "enabled")
        }
        let long = String(repeating: "x", count: 500)
        t.check(node(long)?.disabled == "screenshot to \"\(String(repeating: "x", count: 64))\" is not one of clipboard, file",
                "a 500-character word is quoted at most 64 characters", node(long)?.disabled ?? "")
        let one = try? CompiledMenu.compile(MenuTree(menu: MenuRing([.leaf("s", .screenshotArea(to: "file")), .empty("e")]))).get()
        t.check(one?.ring([])[0].disabled == nil && one?.ring([])[0].action == .screenshotArea(to: "file"), "the schema 1 compile loads it")
        let v1 = Data(#"{"schema":1,"menu":{"nodes":[{"id":"s","kind":"leaf","action":{"type":"screenshotArea","to":"clipboard"}},{"id":"e","kind":"empty"}]}}"#.utf8)
        let v2 = Data(#"{"schema":2,"menus":{"default":{"nodes":[{"id":"s","kind":"leaf","action":{"type":"screenshotArea","to":"file"}},{"id":"b","kind":"branch","ring":{"nodes":[{"id":"x","kind":"leaf","action":{"type":"screenshotArea","to":"Desktop"}},{"id":"y","kind":"empty"}]}}]}}}"#.utf8)
        if case .success(let v) = MenuStore.decode(v1, home: home) {
            t.check(v.compiled.ring([])[0].action == .screenshotArea(to: "clipboard") && v.compiled.disabledCount == 0, "a schema 1 file through Tacquin's loader: loads enabled")
        } else { t.check(false, "a schema 1 file loads") }
        if case .success(let v) = MenuStore.decode(v2, home: home) {
            t.check(v.compiled.ring([])[0].action == .screenshotArea(to: "file") && v.compiled.ring([1])[0].disabled == "screenshot to \"Desktop\" is not one of clipboard, file"
                    && v.compiled.disabledCount == 1,
                    "a schema 2 file: the good leaf loads, a bad word in a child ring is disabled in place (the file still loads)")
        } else { t.check(false, "a schema 2 file loads") }
    }

    // MARK: The reducer

    static func reducer(_ t: Checker) {
        t.section("docs/19 §9: a click fires screenshotArea after the close (gate, pointer, panel), with no re-resolve; titles and the file symbol")
        let ring = MenuRing([.leaf("clip", .screenshotArea(to: "clipboard")), .leaf("file", .screenshotArea(to: "file")),
                             .leaf("grab", .screenshotArea(to: "clipboard"), label: "Grab"), .empty("e")])
        guard let menu = try? CompiledMenu.compile(MenuTree(menu: ring)).get() else { t.check(false, "compiles"); return }
        var x = MenuNTests.opened(menu)
        let model = RingModel.make(x.s, pinNames: Trace.names)
        t.check(model?.slots.prefix(3).map(\.title) == ["Shot to clip", "Shot to file", "Grab"]
                && model?.slots.prefix(3).allSatisfy { $0.slot == .file && $0.liveness == .live } == true,
                "unlabelled: \"Shot to clip\" and \"Shot to file\"; a label wins; the document symbol (no new SlotID), live",
                "\(String(describing: model?.slots.map(\.title)))")
        let before = x.s
        let fx = x.click(sector: 0, at: 10.5)
        let at = { (p: (Effect) -> Bool) in fx.firstIndex(where: p) ?? -1 }
        let gate = at { $0 == .closeGate }, pointer = at { $0 == .releasePointer }
        let panel = at { if case .hideHUD = $0 { return true } else { return false } }
        let fire = at { if case .fire = $0 { return true } else { return false } }
        t.check(fired(fx) == .screenshotArea(to: .clipboard) && hidden(fx) == .fired && x.s.hud == nil
                && gate >= 0 && gate < pointer && pointer < panel && panel < fire && fire == fx.count - 1,
                "fires screenshotArea(clipboard) as the last effect, after closeGate, releasePointer and hideHUD", "\(fx)")
        t.check(!fx.contains { if case .reResolve = $0 { return true } else { return false } }, "no re-resolve (no object)")
        let pick = Pick.from(before: before, effects: fx, eventTime: 10.5)
        t.check(pick?.fields["verb"] as? String == "screenshotArea" && pick?.fields["slot"] as? String == "file",
                "the pick record names the verb screenshotArea and the slot file")
        let fileMenu = try? CompiledMenu.compile(MenuTree(menu: MenuRing([.leaf("file", .screenshotArea(to: "file")), .empty("e")]))).get()
        var objectless = MenuNTests.opened(fileMenu ?? menu, object: ObjectSnapshot.unreadable(.timeout))
        t.check(fired(objectless.click(sector: 0, at: 10.5)) == .screenshotArea(to: .file), "it needs no object: fires over an unreadable one too")
    }

    // MARK: Replay

    static func replay(_ t: Checker) {
        t.section("docs/19 §9: a session with a screenshot leaf replays from its records to the same fire")
        let f = MenuFile(menus: ["default": MenuRing([.leaf("shot", .screenshotArea(to: "file")), .leaf("dock-1", .openApp(dock: 1))])])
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
        t.check(back == x.records && steps.last?.effects == live && fired(live) == .screenshotArea(to: .file),
                "the records decode equal and the replay fires the same screenshot", "\(back.count) of \(x.records.count)")
    }

    // MARK: Pure builders

    static func builders(_ t: Checker) {
        t.section("docs/19 §9: the fixed argument arrays; the file name from fixed parts; the path directly on the Desktop")
        let p = desk + "/Tacquin Screenshot 2026-11-22 at 14.05.09.png"
        t.check(Screenshot.arguments(.clipboard, path: nil) == ["-i", "-s", "-c"] && Screenshot.arguments(.file, path: p) == ["-i", "-s", p],
                "clipboard: [-i, -s, -c]; file: [-i, -s, <path>] (the path one argument, spaces and all)")
        t.check(Screenshot.arguments(.file, path: nil) == nil && Screenshot.arguments(.file, path: "-c") == nil
                && Screenshot.arguments(.file, path: "Desktop/x.png") == nil && Screenshot.arguments(.clipboard, path: p) == nil,
                "no array for a file run without an absolute path (never an option word) or a clipboard run given a path")
        let utc = TimeZone(identifier: "UTC")!, india = TimeZone(identifier: "Asia/Kolkata")!
        let name = Screenshot.fileName(date, timeZone: utc)
        t.check(name == "Tacquin Screenshot 2026-11-22 at 14.05.09.png" && Screenshot.fileName(date, timeZone: india) == "Tacquin Screenshot 2026-11-22 at 19.35.09.png",
                "the name: \"Tacquin Screenshot yyyy-MM-dd at HH.mm.ss.png\" in the Mac's time zone", name)
        let early = Screenshot.fileName(Date(timeIntervalSince1970: 1_767_229_205), timeZone: utc)   // 2026-01-01 01:00:05
        t.check(early == "Tacquin Screenshot 2026-01-01 at 01.00.05.png" && name.unicodeScalars.allSatisfy(\.isASCII) && !name.contains("/"),
                "24-hour, zero-padded, ASCII only, no slash", early)
        let got = Screenshot.path(desktop: desk, date: date, timeZone: utc)
        t.check(got == p && Screenshot.path(desktop: desk + "/", date: date, timeZone: utc) == p
                && (got as NSString?)?.deletingLastPathComponent == desk && (got as NSString?)?.lastPathComponent == name,
                "the path is the Desktop plus the name, nothing deeper (a trailing slash on the Desktop changes nothing)", got ?? "nil")
        t.check(Screenshot.path(desktop: "Desktop", date: date) == nil && Screenshot.path(desktop: "", date: date) == nil
                && Screenshot.path(desktop: "/Users/someone/../other", date: date) == nil,
                "no path for a relative Desktop, an empty one, or one with ..")
        t.check(Screenshot.tool == "/usr/sbin/screencapture" && Screenshot.startDelay == 0.3 && Screenshot.timeout == 90,
                "the system tool by absolute path; start 0.3 s after the pick (SPEC NOTE: the close fade); 90 s timeout")
    }

    static func results(_ t: Checker) {
        t.section("docs/19 §9: results: a file run by the file Tacquin chose, a clipboard run by the exit status (SPEC NOTE: unverified codes)")
        let rows: [(ScreenshotTo, Int32, Bool, Int?, ScreenshotResult)] = [
            (.clipboard, 0, false, nil, .done), (.clipboard, 1, false, nil, .cancelled), (.clipboard, 15, false, nil, .cancelled),
            (.clipboard, 0, true, nil, .cancelled),
            (.file, 0, false, 52_000, .done), (.file, 1, false, 52_000, .done), (.file, 0, true, 9, .done),
            (.file, 0, false, nil, .cancelled), (.file, 1, false, nil, .cancelled), (.file, 0, false, 0, .failed),
        ]
        for (to, status, timedOut, size, want) in rows {
            let got = Screenshot.result(to, status: status, timedOut: timedOut, size: size)
            t.check(got == want, "\(to.rawValue), status \(status)\(timedOut ? ", timed out" : ""), file \(size.map { "\($0) bytes" } ?? "absent"): \(want.rawValue)", got.rawValue)
        }
    }

    // MARK: The runner, on a fake environment and clock

    struct Thrown: Error {}

    final class Fake: @unchecked Sendable {
        var t = 0.0
        var timers: [(at: Double, f: @Sendable () -> Void)] = []
        var allowed = true
        var preflights = 0, requests = 0, stops = 0
        var desktop: String? = desk
        var files: [String: Int] = [:]
        var spawns: [[String]] = []
        var exits: [@Sendable (Int32) -> Void] = []
        var throwsOnSpawn = false
        var endsAtSpawn: Int32?
        var results: [ScreenshotResult] = []

        var env: CaptureRun.Env {
            CaptureRun.Env(
                preflight: { self.preflights += 1; return self.allowed },
                request: { self.requests += 1 },
                after: { d, f in self.timers.append((self.t + d, f)) },
                main: { f in MainActor.assumeIsolated { f() } },
                desktop: { self.desktop }, size: { self.files[$0] }, now: { date },
                spawn: { args, onExit in
                    if self.throwsOnSpawn { throw Thrown() }
                    self.spawns.append(args)
                    self.exits.append(onExit)
                    if let s = self.endsAtSpawn { onExit(s) }
                    return { self.stops += 1 }
                })
        }

        /// Runs the timers due by `to` in time order (a timer may add timers), then sets the clock to `to`.
        func advance(to: Double) {
            while let i = timers.indices.filter({ timers[$0].at <= to }).min(by: { timers[$0].at < timers[$1].at }) {
                let x = timers.remove(at: i)
                t = x.at
                x.f()
            }
            t = to
        }
    }

    @MainActor
    static func start(_ r: CaptureRun, _ f: Fake, _ to: ScreenshotTo) { r.start(to) { f.results.append($0) } }

    @MainActor
    static func runner(_ t: Checker) {
        t.section("docs/19 §9: one capture at a time: started 0.3 s after the pick; a pick meanwhile is busy; Esc cancels; a failed spawn fails")
        let f = Fake(), r = CaptureRun(env: f.env)
        start(r, f, .clipboard)
        f.advance(to: 0.29)
        t.check(r.busy && f.spawns.isEmpty && f.preflights == 0 && f.results.isEmpty, "nothing checked or spawned before 0.3 s; busy at once")
        start(r, f, .file)
        t.check(f.results == [.busy], "a pick during the wait answers busy at once")
        f.advance(to: 0.3)
        t.check(f.preflights == 1 && f.spawns == [["-i", "-s", "-c"]], "at 0.3 s: the permission checked, the clipboard run spawned with its array")
        start(r, f, .clipboard)
        f.advance(to: 5)
        t.check(f.results == [.busy, .busy] && f.spawns.count == 1, "a pick while the crosshair is up answers busy and spawns nothing")
        f.exits[0](0)
        t.check(f.results == [.busy, .busy, .done] && !r.busy && f.stops == 0, "exit 0: done, and the runner is free again")
        start(r, f, .clipboard)
        f.advance(to: 10)
        f.exits[1](1)
        t.check(f.spawns.count == 2 && f.results.last == .cancelled && !r.busy, "the next pick runs; Esc (exit 1): cancelled")

        t.section("docs/19 §9: no permission: nothing spawned, not_done, the system prompt asked once per launch")
        let d = Fake(), dr = CaptureRun(env: d.env)
        d.allowed = false
        start(dr, d, .file)
        d.advance(to: 1)
        start(dr, d, .clipboard)
        d.advance(to: 2)
        t.check(d.results == [.notDone, .notDone] && d.requests == 1 && d.spawns.isEmpty && d.preflights == 2 && !dr.busy,
                "two picks: not_done twice, the prompt once, no spawn")
        d.allowed = true
        start(dr, d, .clipboard)
        d.advance(to: 3)
        t.check(d.spawns.count == 1 && d.requests == 1, "granted later: the next pick spawns (no prompt)")

        t.section("docs/19 §9: a spawn that throws (or runs after a restore) fails and frees the runner; a child that ends at once is done once")
        let e = Fake(), er = CaptureRun(env: e.env)
        e.throwsOnSpawn = true
        start(er, e, .clipboard)
        e.advance(to: 1)
        t.check(e.results == [.failed] && !er.busy, "the spawn threw: failed, not busy")
        e.throwsOnSpawn = false
        e.endsAtSpawn = 0
        start(er, e, .clipboard)
        e.advance(to: 200)
        t.check(e.results == [.failed, .done] && e.stops == 0 && !er.busy, "it ended inside the spawn: done once; its timeout stops nothing")
    }

    @MainActor
    static func fileRuns(_ t: Checker) {
        t.section("docs/19 §9: a file run: the path on the Desktop; done by the file there; refused with no Desktop or anything at the path")
        let want = Screenshot.path(desktop: desk, date: date) ?? "?"
        let f = Fake(), r = CaptureRun(env: f.env)
        start(r, f, .file)
        f.advance(to: 0.3)
        f.files[want] = 52_000
        f.exits[0](0)
        t.check(f.spawns == [["-i", "-s", want]] && f.results == [.done], "spawned with [-i, -s, <Desktop>/Tacquin Screenshot ….png]; the file there: done", "\(f.spawns)")
        f.files = [:]
        start(r, f, .file)
        f.advance(to: 1)
        f.exits[1](1)
        t.check(f.results.last == .cancelled, "no file after the exit (Esc): cancelled")
        start(r, f, .file)
        f.advance(to: 2)
        f.files[want] = 0
        f.exits[2](0)
        t.check(f.results.last == .failed, "an empty file: failed")
        // Something already at the path (the empty file above): never overwritten.
        start(r, f, .file)
        f.advance(to: 3)
        t.check(f.results.last == .refused && f.spawns.count == 3 && !r.busy, "anything already at the path: refused, nothing spawned")
        f.files = [:]
        f.desktop = nil
        start(r, f, .file)
        f.advance(to: 4)
        t.check(f.results.last == .refused && f.spawns.count == 3, "no writable Desktop: refused, nothing spawned")
        start(r, f, .clipboard)
        f.advance(to: 5)
        t.check(f.spawns.count == 4 && f.spawns.last == ["-i", "-s", "-c"], "a clipboard run needs no Desktop")

        // The real check behind "never overwrite" (lstat, no link followed), in a temp folder only.
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("tacquin-shot-\(UUID().uuidString)").path
        defer { try? fm.removeItem(atPath: dir) }
        let made = (try? fm.createDirectory(atPath: dir + "/folder", withIntermediateDirectories: true)) != nil
            && fm.createFile(atPath: dir + "/empty.png", contents: Data()) && fm.createFile(atPath: dir + "/shot.png", contents: Data(count: 7))
            && (try? fm.createSymbolicLink(atPath: dir + "/link.png", withDestinationPath: dir + "/missing.png")) != nil
        t.check(made && Screenshot.size(atPath: dir + "/none.png") == nil && Screenshot.size(atPath: dir + "/shot.png") == 7
                && Screenshot.size(atPath: dir + "/empty.png") == 0 && Screenshot.size(atPath: dir + "/folder") == 0
                && Screenshot.size(atPath: dir + "/link.png") == 0,
                "the real lstat: absent = nil; a file = its bytes; an empty file, a folder and a dangling link = 0 (all count as there)")
    }

    @MainActor
    static func timeouts(_ t: Checker) {
        t.section("docs/19 §9: after 90 s the child is terminated and the run reads cancelled; an old run's timer never stops a new one")
        let f = Fake(), r = CaptureRun(env: f.env)
        start(r, f, .clipboard)
        f.advance(to: 90.29)
        t.check(f.stops == 0 && r.busy, "not before 90 s after the spawn")
        f.advance(to: 90.3)
        t.check(f.stops == 1 && r.busy, "at 90 s: terminated once (still busy until it exits)")
        f.exits[0](0)
        t.check(f.results == [.cancelled] && !r.busy, "it then exits (even with status 0): cancelled")
        let file = Screenshot.path(desktop: desk, date: date) ?? "?"
        start(r, f, .file)
        f.advance(to: 200)
        f.files[file] = 10
        f.exits[1](15)
        t.check(f.stops == 2 && f.results.last == .done, "a file run timed out but its file is there: done")
        f.files = [:]
        start(r, f, .clipboard)
        f.advance(to: 201)
        f.exits[2](0)
        start(r, f, .clipboard)                 // run 3's timer is due at 290.3 s, run 4's (spawned at 201.3) at 291.3
        f.advance(to: 291)
        t.check(f.stops == 2 && r.busy, "run 3's timer (due at 290.3 s) does not stop run 4")
        f.advance(to: 291.3)
        t.check(f.stops == 3, "run 4's own timer does")
    }

    // MARK: The child slot Safety signals

    static func childSlot(_ t: Checker) {
        t.section("docs/19 §9: the child slot: a restore takes the pid once; a restore racing the spawn still stops it; an exit forgets it")
        let s = ChildSlot()
        t.check(!s.adopt(41, tripped: { false }) && s.take() == 41 && s.take() == 0, "adopted: a restore takes it once (a second restore gets 0)")
        t.check(s.adopt(42, tripped: { true }) && s.take() == 0, "a restore ran before the adopt: the spawn stops it itself; nothing left for later")
        t.check(!s.adopt(43, tripped: { s.take() == 43 }) && s.take() == 0, "a restore took it between store and check: signalled once, by the restore")
        _ = s.adopt(44, tripped: { false })
        s.release(45)
        let kept = s.take()
        _ = s.adopt(46, tripped: { false })
        s.release(46)
        t.check(kept == 44 && s.take() == 0, "release forgets only the pid it names")
        t.check(safetyChild.take() == 0, "no child exists in the selftest")
    }

    // MARK: The dry gate

    @MainActor
    static func dryGate(_ t: Checker) {
        t.section("docs/19 §9: a dry run checks, asks and spawns nothing; any other action is not this path; not an object verb")
        let f = Fake(), r = CaptureRun(env: f.env)
        f.allowed = false
        let a = Action.screenshotArea(to: .file)
        let o = ActionExecutor.screenshot(a, dry: true, run: r) { f.results.append($0) }
        f.advance(to: 200)
        t.check(o == .notExecuted && f.preflights == 0 && f.requests == 0 && f.spawns.isEmpty && f.results.isEmpty && !r.busy,
                "dry: not executed; no permission check, no prompt, no spawn, no result")
        t.check(!EffectPolicy.executes(a, dry: true) && EffectPolicy.executes(a, dry: false)
                && EffectPolicy.drops(.fire(a), flags: DebugFlags(neverAck: true), dry: false) && EffectPolicy.drops(.fire(a), flags: DebugFlags(), dry: true),
                "EffectPolicy: dry and every debug flag drop it")
        t.check(ActionExecutor.screenshot(.openURL("https://x.org/"), dry: false, run: r) { f.results.append($0) } == .notExecuted
                && ObjectVerb(a) == nil && Pick.verbName(a) == "screenshotArea",
                "another action: not executed here; screenshot is no object verb; verb screenshotArea")
        f.allowed = true
        let live = ActionExecutor.screenshot(Action.screenshotArea(to: .clipboard), dry: false, run: r) { f.results.append($0) }
        f.advance(to: 201)
        t.check(live == .requested && f.spawns == [["-i", "-s", "-c"]], "not dry: requested, and the (fake) child spawned")
    }

    // MARK: Privacy

    @MainActor
    static func privacy(_ t: Checker) {
        t.section("docs/19 §9 privacy: the record is codes only; no path, name or Desktop in a record, a pick, a print or an effect")
        let all: [ScreenshotResult] = [.done, .cancelled, .busy, .refused, .notDone, .failed]
        let records = ScreenshotTo.allCases.flatMap { to in all.map { Screenshot.record(to, $0) } }
        t.check(records.allSatisfy { Set($0.keys) == ["type", "to", "result"] && $0["type"] == "screenshot" }
                && Set(records.compactMap { $0["result"] }) == ["done", "cancelled", "busy", "refused", "not_done", "failed"]
                && Set(records.compactMap { $0["to"] }) == ["clipboard", "file"],
                "{\"type\":\"screenshot\",\"to\":\"clipboard|file\",\"result\":\"done|cancelled|busy|refused|not_done|failed\"}")
        guard let menu = try? CompiledMenu.compile(MenuTree(menu: MenuRing([.leaf("s", .screenshotArea(to: "file")), .empty("e")]))).get() else {
            t.check(false, "the privacy fixture compiles"); return
        }
        var x = MenuNTests.opened(menu)
        let before = x.s
        let fx = x.click(sector: 0, at: 10.5)
        let pick = Pick.from(before: before, effects: fx, eventTime: 10.5)
        var dumped = ""
        if let a = fired(fx) { dump(a, to: &dumped) }
        let texts = records.map { "\($0)" } + (pick.map { $0.fields.values.map { "\($0)" } } ?? ["?"])
            + ["\(fx)", dumped, ClipRingTests.json(fx), ClipRingTests.json(x.records)]
        t.check(fired(fx) == .screenshotArea(to: .file) && !texts.contains { $0.contains("Desktop/") || $0.contains("Tacquin Screenshot") || $0.contains(".png") || $0.contains(home) },
                "the action carries no path; no record, pick field, effect, dump or JSON names a path or the file",
                texts.filter { $0.contains(".png") || $0.contains("Tacquin Screenshot") }.joined(separator: " | "))
    }

    // MARK: The config app

    static func configApp(_ t: Checker) {
        t.section("docs/19 §9: Tacquin Config: a screenshot to the clipboard or the Desktop applies on the root ring")
        let at = Place("default")
        var e = Editor(MenuDoc.builtin(home: home))
        for (to, title) in [("clipboard", "Shot to clip"), ("file", "Shot to file")] {
            t.check(e.perform([.action(at, 3, .screenshotArea(to: to))]) == nil && e.ring?.slots[3].title == title && e.doc.simpleItems(at: at, [:])[3].choice == .screenshot,
                    "to \(to): applies, titled \"\(title)\", shown as that choice")
        }
        let json = #"{"schema":2,"menus":{"default":{"nodes":[{"id":"s","kind":"leaf","action":{"type":"screenshotArea","to":"Desktop"}},{"id":"e","kind":"empty"}]}}}"#
        let doc = try? MenuDoc.open(Data(json.utf8), home: home).get()
        t.check(doc.map { $0.simpleItems(at: at, [:])[0].choice == nil } == true, "a hand-written word outside the list shows as no choice")
    }

    // MARK: The example

    static func example(_ t: Checker) {
        t.section("docs/19 §9: examples/menu-screenshot.json loads in Tacquin's own loader with no disabled node: Screenshot ▸ holds both leaves")
        let data = MenuSetTests.repoFile("examples/menu-screenshot.json") ?? Data()
        guard case .success(let v) = MenuStore.decode(data, home: home) else { t.check(false, "examples/menu-screenshot.json loads", "\(data.count) bytes"); return }
        let m = v.compiled
        t.check(m.disabledCount == 0 && m.ring([])[0].id == "shot" && m.ring([])[0].label == "Screenshot" && m.ring([])[0].kind == .branch
                && m.ring([0]).map(\.action) == [.screenshotArea(to: "clipboard"), .screenshotArea(to: "file")],
                "no disabled node; Screenshot ▸ (N) holds to clipboard then to file", "\(m.disabledCount) disabled, \(m.ring([0]).map(\.id))")
    }
}

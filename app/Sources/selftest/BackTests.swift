// docs/19 §9 (owner request 2026-11-21): the back leaves `{"type":"backToApp"}`, `{"type":"unhideLast"}` and
// `{"type":"reopenLastQuit"}`. The leaf's decode (no fields, extra keys ignored), the validator (reversible, root allowed,
// scope none, always live), the reducer's fire (the ring closes first), a replay round trip, the pure memory (the back
// stack: each app once, cap 8, Tacquin and non-regular apps skipped, the toggle; the one-slot hide and quit memories:
// set, replace, clear, gone at exactly 10 minutes, ended by the app's own activation or launch; what perform records),
// the executor on a fake environment (every result, the guard, one undo per hide or quit), the dry gate, privacy (codes
// only), the config app's three choices, and the example file. Registered after the M3 trace.
// SAFETY: nothing is activated, unhidden or launched: every executor run uses `Fake`; `BackRun.live` is never called
// here (the one live call is a dry run, which EffectPolicy stops before the environment).
import ConfigCore
import Foundation
import InputCore
import ObjectModel
import Platform
import ShellCore

enum BackTests {
    @MainActor
    static func run(_ t: Checker) {
        leaf(t)
        validate(t)
        reducer(t)
        replay(t)
        stack(t)
        slots(t)
        recording(t)
        backToApp(t)
        unhide(t)
        reopen(t)
        dryGate(t)
        privacy(t)
        configApp(t)
        example(t)
    }

    // MARK: Fixtures

    static let home = "/Users/someone"
    static func dec(_ s: String) -> MenuAction? { try? JSONDecoder().decode(MenuAction.self, from: Data(s.utf8)) }
    static func node(_ a: MenuAction) -> CompiledNode? {
        guard case .success(let m) = MenuSet.compile(MenuFile(menus: ["default": MenuRing([.leaf("b", a), .empty("e")])]), home: home)
        else { return nil }
        return m.default.ring([]).first
    }
    static func facts(_ pid: Int32, _ id: String?, regular: Bool = true, launch: Double? = 500, terminated: Bool = false) -> AppFacts {
        AppFacts(pid: pid, bundleID: id, name: "App \(pid)", bundlePath: id.map { "/Applications/\($0).app" }, regular: regular,
                 launchDate: launch, terminated: terminated)
    }

    /// The executor's environment, recorded: every call is listed in `calls`; nothing reaches the OS.
    @MainActor
    final class Fake {
        var front: String?
        var apps: [AppFacts] = []
        var hiddenPIDs: Set<Int32> = []
        var bundles: [String: String] = [:]
        var activateOK = true, unhideOK = true
        var t = 1000.0
        var calls: [String] = []
        var launches: [String] = []
        var failed: (@MainActor () -> Void)?
        let ownPID: Int32 = 99

        var env: BackRun.Env {
            BackRun.Env(front: { self.calls.append("front"); return self.front },
                        running: { id in self.calls.append("running"); return self.apps.filter { $0.bundleID == id && !$0.terminated } },
                        process: { pid in self.calls.append("process"); return self.apps.first { $0.pid == pid } },
                        isHidden: { pid in self.calls.append("isHidden"); return self.hiddenPIDs.contains(pid) },
                        bundleID: { p in self.calls.append("bundleID"); return self.bundles[p] },
                        activate: { pid in self.calls.append("activate \(pid)"); return self.activateOK },
                        unhide: { pid in self.calls.append("unhide \(pid)"); return self.unhideOK },
                        launch: { p, f in self.calls.append("launch"); self.launches.append(p); self.failed = f },
                        ownPID: ownPID, now: { self.t })
        }
        var acted: [String] { calls.filter { $0.hasPrefix("activate") || $0.hasPrefix("unhide") || $0 == "launch" } }
    }

    @MainActor
    static func fire(_ k: BackKind, _ m: inout BackMemory, _ f: Fake, failed: @escaping @MainActor () -> Void = {}) -> BackResult? {
        BackRun.run(.back(k), dry: false, memory: &m, env: f.env, launchFailed: failed)
    }

    // MARK: The leaf

    static func leaf(_ t: Checker) {
        t.section("docs/19 §9: backToApp, unhideLast and reopenLastQuit decode with no fields (extra keys ignored, as hide's) and encode back")
        for k in BackKind.allCases {
            t.check(dec(#"{"type":"\#(k.rawValue)"}"#) == .back(k) && dec(#"{"type":"\#(k.rawValue)","app":{"dock":1},"to":"x","index":3}"#) == .back(k),
                    "\(k.rawValue): decodes; extra keys are ignored")
            let enc = JSONEncoder()
            enc.outputFormatting = .sortedKeys
            let coded = (try? enc.encode(MenuAction.back(k))).map { String(decoding: $0, as: UTF8.self) } ?? ""
            t.check(coded == #"{"type":"\#(k.rawValue)"}"# && dec(coded) == .back(k), "\(k.rawValue): encodes as the file shape and back", coded)
        }
        t.check(dec(#"{"type":"BackToApp"}"#) == .unsupported(type: "BackToApp") && dec(#"{"type":"back"}"#) == .unsupported(type: "back")
                && dec(#"{"type":"undo"}"#) == .unsupported(type: "undo"),
                "the type is case-sensitive; \"back\" and \"undo\" are not types (unsupported, disabled in place)")
        t.check(BackKind.allCases.map(\.rawValue) == ["backToApp", "unhideLast", "reopenLastQuit"]
                && BackKind.allCases.map(\.title) == ["Back", "Unhide", "Reopen"] && BackKind.allCases.allSatisfy { $0.title.count <= 12 },
                "three kinds; titles \"Back\", \"Unhide\", \"Reopen\" (at most 12 characters, the hub's limit)")
    }

    // MARK: The validator and the loaders

    static func validate(_ t: Checker) {
        t.section("docs/19 §9: each back leaf loads enabled on the root ring: reversible, scope none, always live; both schemas")
        for k in BackKind.allCases {
            let c = node(.back(k))
            t.check(c?.disabled == nil && c?.action == .back(k) && c?.compareScope == CompareScope.none && c?.reversibility == .reversible
                    && c?.live == [.always] && c?.sector == 0,
                    "\(k.rawValue): enabled on the root ring, reversible, scope none, always live", c?.disabled ?? "")
        }
        let one = try? CompiledMenu.compile(MenuTree(menu: MenuRing([.leaf("b", .back(.unhideLast)), .empty("e")]))).get()
        t.check(one?.ring([])[0].disabled == nil && one?.ring([])[0].action == .back(.unhideLast), "the schema 1 compile loads it")
        let v1 = Data(#"{"schema":1,"menu":{"nodes":[{"id":"b","kind":"leaf","action":{"type":"backToApp","extra":true}},{"id":"e","kind":"empty"}]}}"#.utf8)
        let v2 = Data(#"{"schema":2,"menus":{"default":{"nodes":[{"id":"b","kind":"branch","ring":{"nodes":[{"id":"x","kind":"leaf","action":{"type":"reopenLastQuit"}},{"id":"y","kind":"leaf","action":{"type":"unhideLast"}}]}},{"id":"e","kind":"empty"}]}}}"#.utf8)
        if case .success(let v) = MenuStore.decode(v1, home: home) {
            t.check(v.compiled.ring([])[0].action == .back(.backToApp) && v.compiled.disabledCount == 0, "a schema 1 file through Tacquin's loader: loads enabled")
        } else { t.check(false, "a schema 1 file loads") }
        if case .success(let v) = MenuStore.decode(v2, home: home) {
            t.check(v.compiled.ring([0]).map(\.action) == [.back(.reopenLastQuit), .back(.unhideLast)] && v.compiled.disabledCount == 0
                    && v.compiled.ring([])[0].live == [.always, .always],
                    "a schema 2 file: a branch of back leaves loads, and its gate is always live")
        } else { t.check(false, "a schema 2 file loads") }
    }

    // MARK: The reducer

    static func reducer(_ t: Checker) {
        t.section("docs/19 §9: a click fires back(kind) after the close (gate, pointer, panel), with no re-resolve; titles and the app symbol")
        let ring = MenuRing([.leaf("a", .back(.backToApp)), .leaf("u", .back(.unhideLast)), .leaf("r", .back(.reopenLastQuit)),
                             .leaf("m", .back(.backToApp), label: "Mine")] + (4..<8).map { .empty("e\($0)") })
        guard let menu = try? CompiledMenu.compile(MenuTree(menu: ring)).get() else { t.check(false, "compiles"); return }
        let x0 = MenuNTests.opened(menu)
        let model = RingModel.make(x0.s, pinNames: Trace.names)
        t.check(model?.slots.prefix(4).map(\.title) == ["Back", "Unhide", "Reopen", "Mine"]
                && model?.slots.prefix(4).allSatisfy { $0.slot == .app && $0.liveness == .live } == true,
                "unlabelled: \"Back\", \"Unhide\", \"Reopen\"; a label wins; the app symbol (no new SlotID), live",
                "\(String(describing: model?.slots.map(\.title)))")
        for (i, k) in BackKind.allCases.enumerated() {
            var x = MenuNTests.opened(menu)
            let before = x.s
            let fx = x.click(sector: i, at: 10.5)
            let at = { (p: (Effect) -> Bool) in fx.firstIndex(where: p) ?? -1 }
            let gate = at { $0 == .closeGate }, pointer = at { $0 == .releasePointer }
            let panel = at { if case .hideHUD = $0 { return true } else { return false } }
            let fire = at { if case .fire = $0 { return true } else { return false } }
            t.check(fired(fx) == .back(k) && hidden(fx) == .fired && x.s.hud == nil
                    && gate >= 0 && gate < pointer && pointer < panel && panel < fire && fire == fx.count - 1
                    && !fx.contains { if case .reResolve = $0 { return true } else { return false } },
                    "\(k.rawValue): fires as the last effect, after closeGate, releasePointer and hideHUD; no re-resolve", "\(fx)")
            let pick = Pick.from(before: before, effects: fx, eventTime: 10.5)
            t.check(pick?.fields["verb"] as? String == k.rawValue && pick?.fields["slot"] as? String == "app",
                    "\(k.rawValue): the pick record names the verb \(k.rawValue) and the slot app")
        }
        var objectless = MenuNTests.opened(menu, object: ObjectSnapshot.unreadable(.timeout))
        t.check(fired(objectless.click(sector: 2, at: 10.5)) == .back(.reopenLastQuit), "it needs no object: fires over an unreadable one too")
    }

    // MARK: Replay

    static func replay(_ t: Checker) {
        t.section("docs/19 §9: a session with a back leaf replays from its records to the same fire")
        let f = MenuFile(menus: ["default": MenuRing([.leaf("back", .back(.unhideLast)), .leaf("dock-1", .openApp(dock: 1))])])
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
        t.check(back == x.records && steps.last?.effects == live && fired(live) == .back(.unhideLast),
                "the records decode equal and the replay fires the same back", "\(back.count) of \(x.records.count)")
    }

    // MARK: The pure memory

    static func stack(_ t: Checker) {
        t.section("docs/19 §9: the back stack: regular apps only, never Tacquin, each app once at its newest place, at most 8; the toggle")
        var m = BackMemory()
        m.activated(bundleID: "a", pid: 1, regular: true, own: false)
        m.activated(bundleID: "a", pid: 1, regular: true, own: false)
        m.activated(bundleID: "b", pid: 2, regular: true, own: false)
        t.check(m.apps == ["b", "a"], "newest first; the same app twice in a row is kept once", "\(m.apps)")
        m.activated(bundleID: "a", pid: 1, regular: true, own: false)
        t.check(m.apps == ["a", "b"], "an app already on the stack moves to the top (each app once)", "\(m.apps)")
        m.activated(bundleID: "tacquin", pid: 7, regular: true, own: true)
        m.activated(bundleID: "agent", pid: 8, regular: false, own: false)
        m.activated(bundleID: nil, pid: 9, regular: true, own: false)
        m.activated(bundleID: "", pid: 10, regular: true, own: false)
        t.check(m.apps == ["a", "b"], "Tacquin itself, a non-regular app, and an app with no bundle id are never kept", "\(m.apps)")
        var most = 0
        for i in 1...12 {
            m.activated(bundleID: "app\(i)", pid: Int32(100 + i), regular: true, own: false)
            most = max(most, m.apps.count)
        }
        t.check(m.apps == (5...12).reversed().map { "app\($0)" } && most == 8 && BackMemory.capacity == 8,
                "at most 8 after every activation: the oldest go", "\(m.apps), at most \(most)")
        let up: Set = ["app12", "app11", "app9"]
        t.check(m.previous(front: "app12", isRunning: up.contains) == "app11" && m.previous(front: "app11", isRunning: up.contains) == "app12"
                && m.previous(front: "app12", isRunning: { $0 != "app11" && up.contains($0) }) == "app9"
                && m.previous(front: nil, isRunning: up.contains) == "app12" && m.previous(front: "app12", isRunning: { _ in false }) == nil,
                "previous: the newest that is not in front and still runs (skips the front, skips quit apps); none: nil")
        // The toggle: each pick's activation comes back as an activation, as the system sends it.
        var s = BackMemory()
        for id in ["a", "b", "c"] { s.activated(bundleID: id, pid: 0, regular: true, own: false) }
        var front = "c"
        var went: [String] = []
        for _ in 0..<4 {
            guard let p = s.previous(front: front, isRunning: { _ in true }) else { break }
            went.append(p)
            s.activated(bundleID: p, pid: 0, regular: true, own: false)
            front = p
        }
        t.check(went == ["b", "c", "b", "c"], "a, b, c: repeated picks toggle between the last two apps (b, c, b, c)", "\(went)")
    }

    static func slots(_ t: Checker) {
        t.section("docs/19 §9: the one-slot memories: set, replace, clear; gone at exactly 10 minutes; ended by that app's own activation or launch")
        var s = BackMemory.Slot<String>()
        t.check(s.get(now: 0) == nil, "empty: nil")
        s.set("x", now: 100)
        t.check(s.get(now: 100) == "x" && s.get(now: 100 + 599.999) == "x" && s.get(now: 100 + 600) == nil && s.get(now: 5000) == nil
                && BackMemory.ttl == 600, "kept for 10 minutes: there at 599.999 s, gone at exactly 600 s")
        s.set("y", now: 1000)
        t.check(s.get(now: 1000) == "y" && s.get(now: 1500) == "y", "a newer one replaces it (one slot) and restarts the 10 minutes")
        s.clear()
        t.check(s.get(now: 1000) == nil, "cleared: nil")
        var m = BackMemory()
        let x = AppIdentity(pid: 40, bundleID: "x", launchDate: 5)
        m.did(.hide(x), requested: true, bundlePath: nil, now: 10)
        m.activated(bundleID: "y", pid: 41, regular: true, own: false)
        t.check(m.hidden.get(now: 11) == x, "another app coming to the front keeps the hide memory")
        m.activated(bundleID: "x", pid: 40, regular: true, own: false)
        t.check(m.hidden.get(now: 11) == nil, "the hidden app itself coming to the front ends it (shown again another way: not Tacquin's to undo)")
        m.did(.quit(x), requested: true, bundlePath: "/Applications/X.app", now: 10)
        m.launched(bundleID: "y")
        m.launched(bundleID: nil)
        t.check(m.quit.get(now: 11) == BackMemory.Quit(bundleID: "x", bundlePath: "/Applications/X.app"), "another app launching keeps the quit memory")
        m.launched(bundleID: "x")
        t.check(m.quit.get(now: 11) == nil, "the quit app launching again ends it (opened another way: a later quit is not Tacquin's)")
    }

    static func recording(_ t: Checker) {
        t.section("docs/19 §9: perform's record: a hide or quit the app accepted is remembered (the last one only); nothing else is")
        let x = AppIdentity(pid: 40, bundleID: "x", launchDate: 5), y = AppIdentity(pid: 41, bundleID: "y", launchDate: 6)
        var m = BackMemory()
        m.did(.hide(x), requested: false, bundlePath: nil, now: 1)
        m.did(.quit(x), requested: false, bundlePath: "/Applications/X.app", now: 1)
        t.check(m == BackMemory(), "declined by the app (hide() or terminate() said no): nothing remembered")
        m.did(.hide(x), requested: true, bundlePath: nil, now: 1)
        m.did(.hide(y), requested: true, bundlePath: nil, now: 2)
        t.check(m.hidden.get(now: 3) == y, "hidden: the last hide only")
        m.did(.quit(x), requested: true, bundlePath: "/Applications/X.app", now: 1)
        t.check(m.quit.get(now: 2) == BackMemory.Quit(bundleID: "x", bundlePath: "/Applications/X.app"), "quit: its bundle id and bundle path")
        m.did(.quit(y), requested: true, bundlePath: nil, now: 2)
        t.check(m.quit.get(now: 3) == nil, "a later quit with no bundle path is not remembered, and ends the older one (only the last quit reopens)")
        m.did(.quit(x), requested: true, bundlePath: "Applications/X.app", now: 3)
        let before = m
        m.did(.quit(AppIdentity(pid: 42, bundleID: nil, launchDate: nil)), requested: true, bundlePath: "/Applications/Z.app", now: 3)
        t.check(before.quit.get(now: 4) == nil && m.quit.get(now: 4) == nil, "a relative path, or no bundle id: not remembered")
        let held = m
        for a in [Action.raiseWindow(app: x, window: F.win(1, "w")), .revealInFinder(x, bundleURL: "/Applications/X.app"), .openPin(bundleID: "x"),
                  .back(.unhideLast), .screenshotArea(to: .file)] {
            m.did(a, requested: true, bundlePath: "/Applications/X.app", now: 5)
        }
        t.check(m == held, "raise, reveal, open, back and screenshot change nothing")
    }

    // MARK: The executor, on a fake environment

    @MainActor
    static func backToApp(_ t: Checker) {
        t.section("docs/19 §9: backToApp activates the newest running app that is not in front; nothing; the guard; activate refused")
        let f = Fake()
        var m = BackMemory()
        t.check(fire(.backToApp, &m, f) == .nothing && f.acted.isEmpty, "an empty stack: nothing, and nothing activated")
        for (pid, id) in [(11, "a"), (12, "b"), (13, "c")] { m.activated(bundleID: id, pid: Int32(pid), regular: true, own: false) }
        f.apps = [facts(11, "a"), facts(13, "c")]   // b has quit
        f.front = "c"
        t.check(fire(.backToApp, &m, f) == .done && f.acted == ["activate 11"], "front c, b gone: a is activated (done)", "\(f.calls)")
        // The toggle through the executor: the system's activation comes back to the memory.
        m.activated(bundleID: "a", pid: 11, regular: true, own: false)
        f.front = "a"
        f.calls = []
        t.check(fire(.backToApp, &m, f) == .done && f.acted == ["activate 13"], "picked again (a now in front): back to c", "\(f.calls)")
        f.calls = []
        f.activateOK = false
        t.check(fire(.backToApp, &m, f) == .failed && f.acted == ["activate 13"], "activate refused by the system: failed")
        f.activateOK = true
        f.apps = [facts(11, "a"), facts(13, "c", regular: false)]
        f.calls = []
        t.check(fire(.backToApp, &m, f) == .refused && f.acted.isEmpty, "the instance running now is not a regular app: refused, nothing activated")
        f.apps = [facts(11, "a"), facts(f.ownPID, "c")]
        f.calls = []
        t.check(fire(.backToApp, &m, f) == .refused && f.acted.isEmpty, "the instance is Tacquin's own process: refused (never targets Tacquin)")
        f.apps = [facts(11, "a"), facts(1, "c")]
        f.calls = []
        t.check(fire(.backToApp, &m, f) == .refused && f.acted.isEmpty, "pid 1 (a system process): refused")
        f.apps = [facts(11, "a")]
        f.calls = []
        t.check(fire(.backToApp, &m, f) == .nothing && f.acted.isEmpty, "only the front app still runs: nothing")
    }

    @MainActor
    static func unhide(_ t: Checker) {
        t.section("docs/19 §9: unhideLast unhides the app Tacquin hid while it runs and is hidden; the identity guard; 10 minutes; once")
        let f = Fake()
        var m = BackMemory()
        let x = AppIdentity(pid: 40, bundleID: "x", launchDate: 500)
        t.check(fire(.unhideLast, &m, f) == .nothing && f.calls.isEmpty, "nothing remembered: nothing, nothing asked", "\(f.calls)")
        m.did(.hide(x), requested: true, bundlePath: nil, now: 1000)
        f.apps = [facts(40, "x")]
        f.hiddenPIDs = [40]
        f.t = 1000 + 600
        t.check(fire(.unhideLast, &m, f) == .nothing && f.calls.isEmpty, "10 minutes after the hide: nothing, and the system is not asked", "\(f.calls)")
        f.t = 1000 + 599
        f.apps = []
        t.check(fire(.unhideLast, &m, f) == .nothing && f.acted.isEmpty, "the app has quit: nothing")
        f.apps = [facts(40, "x", terminated: true)]
        t.check(fire(.unhideLast, &m, f) == .nothing && f.acted.isEmpty, "terminated: nothing")
        f.apps = [facts(40, "other")]
        t.check(fire(.unhideLast, &m, f) == .refused && f.acted.isEmpty, "the pid is another app now: refused (VerbRules)")
        f.apps = [facts(40, "x", launch: 900)]
        t.check(fire(.unhideLast, &m, f) == .refused && f.acted.isEmpty, "the same bundle id relaunched (another launch date): refused")
        f.apps = [facts(40, "x", regular: false)]
        t.check(fire(.unhideLast, &m, f) == .refused && f.acted.isEmpty, "no longer a regular app: refused")
        f.apps = [facts(40, "x")]
        f.hiddenPIDs = []
        t.check(fire(.unhideLast, &m, f) == .nothing && f.acted.isEmpty, "shown again already (not hidden): nothing")
        f.hiddenPIDs = [40]
        f.unhideOK = false
        t.check(fire(.unhideLast, &m, f) == .failed && f.acted == ["unhide 40"] && m.hidden.get(now: f.t) == x,
                "unhide() said no: failed, and the memory is kept for another try")
        f.unhideOK = true
        f.calls = []
        t.check(fire(.unhideLast, &m, f) == .done && f.acted == ["unhide 40"], "running and hidden: unhidden (done)", "\(f.calls)")
        f.calls = []
        t.check(fire(.unhideLast, &m, f) == .nothing && f.acted.isEmpty, "picked again: nothing (one undo per hide)")
    }

    @MainActor
    static func reopen(_ t: Checker) {
        t.section("docs/19 §9: reopenLastQuit launches the app Tacquin quit, only once it no longer runs, from the same bundle; 10 minutes; once")
        let f = Fake()
        var m = BackMemory()
        let x = AppIdentity(pid: 40, bundleID: "x", launchDate: 500), path = "/Applications/X.app"
        t.check(fire(.reopenLastQuit, &m, f) == .nothing && f.acted.isEmpty, "nothing remembered: nothing")
        m.did(.quit(x), requested: true, bundlePath: path, now: 1000)
        f.bundles = [path: "x"]
        f.t = 1600
        t.check(fire(.reopenLastQuit, &m, f) == .nothing && f.calls.isEmpty, "10 minutes after the quit: nothing, and the system is not asked")
        f.t = 1100
        f.apps = [facts(40, "x")]
        t.check(fire(.reopenLastQuit, &m, f) == .nothing && f.acted.isEmpty, "the quit never completed (a save sheet; still running): nothing")
        f.apps = [facts(77, "x", launch: 1050)]
        t.check(fire(.reopenLastQuit, &m, f) == .nothing && f.acted.isEmpty, "another instance of it runs: nothing")
        f.apps = []
        f.bundles = [path: "y"]
        t.check(fire(.reopenLastQuit, &m, f) == .refused && f.acted.isEmpty, "the path holds another app now: refused, nothing launched")
        f.bundles = [:]
        t.check(fire(.reopenLastQuit, &m, f) == .refused && f.acted.isEmpty, "the bundle is gone (moved or deleted): refused")
        f.bundles = [path: "x"]
        var failures = 0
        t.check(fire(.reopenLastQuit, &m, f, failed: { failures += 1 }) == .done && f.launches == [path] && failures == 0,
                "no instance runs and the bundle is the same app: launched from its path (done)")
        f.failed?()
        t.check(failures == 1, "a launch macOS reports failed later reaches launchFailed (RunMode logs a second record, failed)")
        f.calls = []
        t.check(fire(.reopenLastQuit, &m, f) == .nothing && f.acted.isEmpty, "picked again: nothing (one undo per quit)")
    }

    // MARK: The dry gate

    @MainActor
    static func dryGate(_ t: Checker) {
        t.section("docs/19 §9: a dry run reads and does nothing; any other action is not this path; not an object verb")
        let f = Fake()
        var m = BackMemory()
        m.activated(bundleID: "a", pid: 11, regular: true, own: false)
        m.activated(bundleID: "b", pid: 12, regular: true, own: false)
        m.did(.hide(AppIdentity(pid: 11, bundleID: "a", launchDate: 500)), requested: true, bundlePath: nil, now: 1000)
        m.did(.quit(AppIdentity(pid: 13, bundleID: "c", launchDate: 500)), requested: true, bundlePath: "/Applications/c.app", now: 1000)
        f.apps = [facts(11, "a"), facts(12, "b")]
        f.hiddenPIDs = [11]
        f.bundles = ["/Applications/c.app": "c"]
        f.front = "b"
        let held = m
        let dry = BackKind.allCases.map { BackRun.run(.back($0), dry: true, memory: &m, env: f.env, launchFailed: {}) }
        t.check(dry == [nil, nil, nil] && f.calls.isEmpty && m == held, "dry: nil for each kind; the environment is never asked; the memory unchanged")
        t.check(BackRun.run(.hide(AppIdentity(pid: 1, bundleID: "a", launchDate: 500)), dry: false, memory: &m, env: f.env, launchFailed: {}) == nil
                && f.calls.isEmpty, "another action: not this path")
        t.check(ActionExecutor.back(.back(.reopenLastQuit), dry: true, launchFailed: {}) == nil, "the app's own entry with dry: not executed")
        t.check(BackKind.allCases.allSatisfy { k in
                    let a = Action.back(k)
                    return !EffectPolicy.executes(a, dry: true) && EffectPolicy.executes(a, dry: false) && ObjectVerb(a) == nil
                        && EffectPolicy.drops(.fire(a), flags: DebugFlags(neverAck: true), dry: false) && EffectPolicy.drops(.fire(a), flags: DebugFlags(), dry: true)
                }, "EffectPolicy: dry and every debug flag drop it; it is no object verb")
        let live = fire(.backToApp, &m, f)
        t.check(live == .done && f.acted == ["activate 11"], "not dry: the (fake) activation runs")
    }

    // MARK: Privacy

    @MainActor
    static func privacy(_ t: Checker) {
        t.section("docs/19 §9 privacy: the record is codes only; no bundle id, name or path in a record, a pick, an effect or the words")
        let all: [BackResult] = [.done, .nothing, .refused, .failed]
        let records = BackKind.allCases.flatMap { k in all.map { BackRun.record(k, $0) } }
        t.check(records.allSatisfy { Set($0.keys) == ["type", "kind", "result"] && $0["type"] == "back" }
                && Set(records.compactMap { $0["kind"] }) == ["backToApp", "unhideLast", "reopenLastQuit"]
                && Set(records.compactMap { $0["result"] }) == ["done", "nothing", "refused", "failed"],
                "{\"type\":\"back\",\"kind\":\"backToApp|unhideLast|reopenLastQuit\",\"result\":\"done|nothing|refused|failed\"}")
        let ring = MenuRing([.leaf("a", .back(.backToApp)), .leaf("u", .back(.unhideLast)), .leaf("r", .back(.reopenLastQuit)), .empty("e")])
        guard let menu = try? CompiledMenu.compile(MenuTree(menu: ring)).get() else { t.check(false, "the privacy fixture compiles"); return }
        var x = MenuNTests.opened(menu)
        let before = x.s
        let fx = x.click(sector: 0, at: 10.5)
        let pick = Pick.from(before: before, effects: fx, eventTime: 10.5)
        var dumped = ""
        if let a = fired(fx) { dump(a, to: &dumped) }
        let words = BackKind.allCases.flatMap { [$0.words, $0.title] }
        let texts = records.map { "\($0)" } + (pick.map { $0.fields.values.map { "\($0)" } } ?? ["?"])
            + ["\(fx)", dumped, ClipRingTests.json(fx), ClipRingTests.json(fired(fx))] + words
        // F.object() is TextEdit's window: the fire must carry none of it (the app comes from the memory at execution).
        t.check(fired(fx) == .back(.backToApp) && !texts.contains { $0.contains("com.apple") || $0.contains("TextEdit") || $0.contains(".app") || $0.contains("Applications") || $0.contains("/System") },
                "the action carries no app; no record, pick field, effect, dump, JSON or word names an app, bundle id or path",
                texts.filter { $0.contains("com.apple") || $0.contains("TextEdit") }.joined(separator: " | "))
    }

    // MARK: The config app

    static func configApp(_ t: Checker) {
        t.section("docs/19 §9: Tacquin Config: the three ways back apply on the root ring")
        let at = Place("default")
        var e = Editor(MenuDoc.builtin(home: home))
        for k in BackKind.allCases {
            t.check(e.perform([.action(at, 3, .back(k))]) == nil && e.ring?.slots[3].title == k.title && e.doc.simpleItems(at: at, [:])[3].choice == .back,
                    "\(k): applies on the root ring, titled \"\(k.title)\", shown as \"Go back\"")
        }
    }

    // MARK: The example

    static func example(_ t: Checker) {
        t.section("docs/19 §9: examples/menu-undo.json loads in Tacquin's own loader with no disabled node: Back ▸ holds the three leaves")
        let data = MenuSetTests.repoFile("examples/menu-undo.json") ?? Data()
        guard case .success(let v) = MenuStore.decode(data, home: home) else { t.check(false, "examples/menu-undo.json loads", "\(data.count) bytes"); return }
        let m = v.compiled
        t.check(m.disabledCount == 0 && m.ring([])[0].id == "back" && m.ring([])[0].label == "Back" && m.ring([])[0].kind == .branch
                && m.ring([0]).map(\.action) == [.back(.backToApp), .back(.unhideLast), .back(.reopenLastQuit)]
                && m.ring([])[2].action == .hide && m.ring([3]).contains { $0.action == .quit && $0.disabled == nil },
                "no disabled node; Back ▸ (N) holds back, unhide, reopen; Hide on the root; More ▸ holds Quit (for the hand test)",
                "\(m.disabledCount) disabled, \(m.ring([0]).map(\.id))")
    }
}

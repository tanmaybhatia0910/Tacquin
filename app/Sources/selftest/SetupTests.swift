// 2026-12-25, what a stranger meets on day one (docs/19 §4, §6) and the small known fixes (design notes): the
// trackpad settings that compete with the tap, the guided setup's steps, words and presses (and, in a child `tacquin check
// first-run`, the real window built but never shown), the editor inside the app, the Recent files switch (the bounded check, folders asked first, the marker, the words
// when it stays off, the loader's gate flipping at run time), one set at a time, a late quit is not Reopen's, a screenshot
// holds the ring back for a bounded time. No reducer steps; registered after MenuWiringTests all the same.
// SAFETY: temp folders and fakes only. No setting, permission, Spotlight or clipboard is read, no window is shown, nothing opens.
import Darwin
import Foundation
import InputCore
import Platform
import ShellCore

enum SetupTests {
    @MainActor
    static func run(_ t: Checker) {
        conflicts(t)
        rows(t)
        editor(t)
        window(t)
        check(t)
        words(t)
        switching(t)
        stopping(t)
        gate(t)
        sets(t)
        lateQuit(t)
        capture(t)
        escape(t)
    }

    // MARK: Trackpad settings

    static func conflicts(_ t: Checker) {
        t.section("setup: Look up on three fingers and three-finger drag compete with the tap; read per trackpad, never written")
        let tap = "TrackpadThreeFingerTapGesture", drag = "TrackpadThreeFingerDrag"
        let mine = GestureConflict.builtInDomain, bt = GestureConflict.bluetoothDomain
        func found(_ v: [String: Int], external: Bool = false) -> [GestureConflict] { GestureConflict.found(external: external) { v["\($0) \($1)"] } }
        t.check(mine == "com.apple.AppleMultitouchTrackpad" && bt == "com.apple.driver.AppleBluetoothMultitouch.trackpad"
                && GestureConflict.lookUp.key == tap && GestureConflict.threeFingerDrag.key == drag, "the two domains and the two keys, as m0 and macOS name them")
        t.check(found(["\(mine) \(tap)": 2]) == [.lookUp] && found(["\(mine) \(drag)": 1]) == [.threeFingerDrag]
                && found(["\(mine) \(tap)": 2, "\(mine) \(drag)": 1]) == [.lookUp, .threeFingerDrag],
                "built-in trackpad: any value but 0 is on; both can be")
        t.check(found([:], external: true).isEmpty && found(["\(mine) \(tap)": 0, "\(mine) \(drag)": 0, "\(bt) \(tap)": 0], external: true).isEmpty,
                "0 or no such key: no conflict (nothing is claimed about a setting that cannot be read)")
        let away = ["\(mine) \(tap)": 0, "\(bt) \(tap)": 2]
        t.check(found(away, external: true) == [.lookUp] && found(away).isEmpty,
                "the Bluetooth trackpad's own setting counts only while one may be connected: unconnected, Settings could not clear it")
        var asked: [String] = []
        _ = GestureConflict.found(external: true) { asked.append("\($0) \($1)"); return 0 }
        t.check(Set(asked) == ["\(mine) \(tap)", "\(mine) \(drag)", "\(bt) \(tap)", "\(bt) \(drag)"], "it reads those four values and no other", "\(asked)")
        t.check(GestureConflict.lookUp.sentence.contains("System Settings > Trackpad > Point & Click") && GestureConflict.lookUp.sentence.contains("Look up & data detectors")
                && GestureConflict.threeFingerDrag.sentence.contains("System Settings > Accessibility > Pointer Control > Trackpad Options")
                && GestureConflict.threeFingerDrag.menuLine.contains("Pointer Control") && GestureConflict.lookUp.menuLine.contains("Point & Click"),
                "each says what to change and where, in full (the link may only reach the pane)")
        t.check(GestureConflict.lookUp.settingsURL == "x-apple.systempreferences:com.apple.preference.trackpad"
                && GestureConflict.threeFingerDrag.settingsURL.hasPrefix("x-apple.systempreferences:com.apple.preference.universalaccess")
                && GestureConflict.allCases.allSatisfy { URL(string: $0.settingsURL)?.scheme == "x-apple.systempreferences" }, "the links: the Trackpad and Accessibility panes")
    }

    // MARK: The setup window

    static let app = "/Applications/Tacquin.app"
    static let all = Permission.allCases

    /// The flow driven as RunMode does: one `screen` per poll.
    struct Drive {
        var flow: SetupFlow, first = true, missing: [Permission], conflicts: [GestureConflict] = [], refused: Permission?, now = 100.0
        init(_ appPath: String? = SetupTests.app, first: Bool = true, missing: [Permission] = Permission.allCases, conflicts: [GestureConflict] = []) {
            (flow, self.first, self.missing, self.conflicts) = (SetupFlow(appPath: appPath), first, missing, conflicts)
        }
        mutating func screen() -> SetupScreen? { flow.screen(SetupNow(first: first, missing: missing, conflicts: conflicts, refused: refused, now: now)) }
        mutating func poll() -> SetupScreen? { now += 1; return screen() }
        /// The big button, or the other one, of what is on show. `read`: the permissions as read at the press.
        mutating func press(second: Bool = false, read: [Permission]? = nil) -> [SetupAct] {
            guard let s = screen(), let b = second ? s.second : s.main else { return [] }
            return flow.press(b, missing: read ?? missing)
        }
    }

    static func rows(_ t: Checker) {
        t.section("setup: one step at a time, whatever is done left out; once until dismissed on a first launch, and whenever a permission is missing")
        t.check(Setup.isWanted(first: true, missing: []) && Setup.isWanted(first: true, missing: all) && Setup.isWanted(first: false, missing: [.inputMonitoring])
                && !Setup.isWanted(first: false, missing: []), "wanted: first launch with nothing missing too; later only while something is missing")
        t.check(Setup.title(missing: []) == "Welcome to Tacquin" && Setup.title(missing: [.accessibility]) == "Tacquin needs permission", "the title says which")
        func steps(_ first: Bool, _ missing: [Permission], _ c: [GestureConflict] = [], _ path: String? = app) -> [SetupStep] {
            Setup.steps(SetupNow(first: first, missing: missing, conflicts: c, now: 0), appPath: path)
        }
        t.check(steps(true, all, GestureConflict.allCases) == [.permission(.accessibility), .permission(.inputMonitoring), .conflict(.lookUp), .conflict(.threeFingerDrag), .tryIt],
                "first launch: Accessibility, Input Monitoring, each trackpad setting, then try it")
        t.check(steps(true, []) == [.tryIt] && steps(true, [.inputMonitoring]) == [.permission(.inputMonitoring), .tryIt], "what is done is not a step")
        t.check(steps(false, [.inputMonitoring], GestureConflict.allCases) == [.permission(.inputMonitoring)] && steps(false, [], GestureConflict.allCases).isEmpty,
                "taken away later: only the missing one, and nothing at all once it is back")
        let odd = ["/Volumes/Tacquin/Tacquin.app", "/private/var/folders/ab/T/AppTranslocation/0C-1/d/Tacquin.app"]
        t.check(odd.allSatisfy { steps(true, all, [.lookUp], $0) == [.move] && steps(false, all, [], $0) == [.move] && steps(true, [], [], $0) == [.move] }
                && !Setup.isMisplaced("/Volumes/Drive/Applications/Tacquin.app") && !Setup.isMisplaced(app) && !Setup.isMisplaced("/Users/x/Volumes/Tacquin.app") && !Setup.isMisplaced(nil),
                "from a disk image or macOS's hidden copy: move it first, and no other step")
        t.check(odd.allSatisfy { steps(false, [], [], $0) == [.move] }, "an update opened from its disk image says so too, though everything is allowed")

        var d = Drive(conflicts: [.lookUp])
        let one = d.screen()
        t.check(one?.step == .permission(.accessibility) && one?.ticked == false && one?.position == 1 && one?.count == 4 && one?.main?.title == "Open Settings", "step 1 of 4", "\(String(describing: one))")
        t.check(d.poll() == one, "nothing changed: the same screen, so it is not drawn anew")
        d.missing = [.inputMonitoring]
        let tick = d.poll(), again = d.screen()
        t.check(tick?.step == .permission(.accessibility) && tick?.ticked == true && tick?.position == 1 && tick?.main == nil && tick?.title == "Accessibility is on"
                && tick?.picture == .toggle(setting: "Privacy & Security  \u{203A}  Accessibility", name: "Tacquin", on: true), "switched on: a tick on that step", "\(String(describing: tick))")
        t.check(again == tick, "a second look within the same poll keeps the tick (grantsChanged, then the poll itself)")
        let two = d.poll()
        t.check(two?.step == .permission(.inputMonitoring) && two?.position == 2 && two?.ticked == false, "the next poll goes on by itself")
        d.missing = []
        t.check(d.poll()?.ticked == true && d.poll()?.step == .conflict(.lookUp), "then the trackpad setting")
        d.conflicts = []
        t.check(d.poll()?.title == "That setting is changed" && d.poll()?.step == .tryIt, "changed in System Settings: a tick too, then try it")

        var both = Drive()
        _ = both.screen()
        both.missing = []
        t.check(both.poll()?.step == .permission(.accessibility) && both.poll()?.step == .tryIt, "Accessibility turned out to give both: step 2 never shows")
        var back = Drive(first: true, missing: [.inputMonitoring])
        t.check(back.screen()?.position == 2 && back.screen()?.count == 3, "opened again by macOS after step 1: carries on at step 2 of 3")
        var undone = Drive()
        _ = undone.screen()
        undone.missing = [.inputMonitoring]
        _ = undone.poll()
        undone.missing = all
        t.check(undone.screen()?.ticked == false && undone.screen()?.step == .permission(.accessibility), "switched off again at once: no tick")

        var skip = Drive(missing: [], conflicts: GestureConflict.allCases)
        t.check(skip.screen()?.second?.title == "Skip" && skip.press(second: true).isEmpty && skip.screen()?.step == .conflict(.threeFingerDrag) && skip.screen()?.ticked == false,
                "Skip: straight to the next one, no tick, nothing done to the Mac")
        t.check(skip.press(second: true).isEmpty && skip.poll()?.step == .tryIt && skip.poll()?.step == .tryIt, "skipped stays skipped")

        var last = Drive(missing: [])
        t.check(last.screen()?.title.hasPrefix("Try it") == true && last.screen()?.ticked == false && last.screen()?.main?.does == .done, "try it: Done is there before any tap")
        last.flow.ringOpened()
        t.check(last.poll()?.title == "That\u{2019}s it" && last.poll()?.ticked == true && last.poll()?.main?.does == .done, "the ring opened: that's it, for as long as the window is up")
        t.check(last.press() == [.dismiss], "Done dismisses")
        last.flow.dismissed()
        last.first = false
        t.check(last.poll() == nil, "dismissed: no window")
        last.missing = [.accessibility]
        let later = last.poll()
        t.check(later?.title == "Tacquin needs Accessibility again" && later?.count == 0 && later?.closable == false && later?.text.contains("back on under Accessibility") == true, "taken away later: says so, one step, no count")
        last.missing = []
        t.check(last.poll()?.ticked == true && last.poll() == nil, "and given back: a tick, then the window goes")
        var early = Drive(missing: [], conflicts: [.lookUp])
        _ = early.screen()
        early.flow.ringOpened()
        t.check(early.press(second: true).isEmpty && early.screen()?.ticked == false, "a ring opened on an earlier step is not the try")

        texts(t)
        presses(t)
        tile(t)
    }

    static func texts(_ t: Checker) {
        t.section("setup: each screen names the setting, says why, and leaves a way out")
        for path in [app, nil] {
            var d = Drive(path)
            let a = d.screen()
            d.missing = [.inputMonitoring]
            _ = d.poll()
            let i = d.poll(), who = path == nil ? "your terminal app" : "Tacquin"
            t.check(a?.text.contains("\(who) under Accessibility") == true && i?.text.contains("\(who) under Input Monitoring") == true && i?.text.contains("will then quit. Click Quit & Reopen") == true && i?.note?.contains("never records what you type") == true,
                    "\(path == nil ? "terminal" : "app"): the exact setting, for \(who); it says before the switch that the app will quit, and how it comes back (owner, 2026-12-29)", "\(String(describing: i))")
            t.check([a, i].allSatisfy { $0?.second?.title == "Quit Tacquin" && $0?.closable == false }, "a permission is missing: not closable, but Quit is in sight")
        }
        var c = Drive(missing: [], conflicts: GestureConflict.allCases)
        for g in GestureConflict.allCases {
            let s = c.screen()
            t.check(s?.text == g.sentence && s?.main?.title == g.button && s?.closable == true && c.press() == [.open(g.settingsURL)], "\(g.rawValue): what to change and where, and its own button")
            _ = c.press(second: true)
        }
        let try_ = "\(c.screen()?.text ?? "") \(c.screen()?.note ?? "")"
        t.check(["Click a side", "Press Escape", "menu-bar icon", "Edge controls", "Window swipes", "Drop ring", "Clipboard history", "off until"].allSatisfy(try_.contains),
                "try it: how to pick and leave, and what is off until switched on", try_)
        var m = Drive("/Volumes/Tacquin/Tacquin.app")
        let move = m.screen()
        t.check(move?.main?.title == "Quit Tacquin" && move?.second == nil && move?.closable == false && move?.count == 0 && m.press() == [.quit], "move: one button, Quit Tacquin")
        m.missing = []
        t.check(m.poll()?.step == .move && m.poll()?.ticked == false, "move: nothing goes on from there")
        var r = Drive()
        r.refused = .accessibility
        t.check(r.screen()?.note?.hasPrefix("Already on?") == true, "on in System Settings, yet macOS refuses the tap: quit and open it again")
    }

    static func presses(_ t: Checker) {
        t.section("setup: macOS is asked only on the press, and only for the missing permission of the step on show")
        var d = Drive()
        t.check(d.press() == [.ask(.accessibility), .open(Permission.accessibility.settingsURL)], "step 1: asks for Accessibility, then opens its pane")
        t.check(d.press(read: [.inputMonitoring]) == [.open(Permission.accessibility.settingsURL)], "given since the last poll: not asked again")
        let stale = d.screen()?.main
        d.missing = [.inputMonitoring]
        _ = d.poll()
        t.check(stale.map { d.flow.press($0, missing: all).isEmpty } == true, "during the tick there is nothing to ask for")
        _ = d.poll()
        t.check(d.press(read: all) == [.ask(.inputMonitoring), .open(Permission.inputMonitoring.settingsURL)], "step 2: Input Monitoring only, even with both missing")
        t.check(d.press(second: true) == [.quit], "Quit only quits")
        var asked: [SetupAct] = []
        for path in [app, nil, "/Volumes/T/Tacquin.app"] {
            for missing in [[], [.accessibility], [.inputMonitoring], all] as [[Permission]] {
                for first in [true, false] {
                    var x = Drive(path, first: first, missing: missing, conflicts: GestureConflict.allCases)
                    for _ in 0..<12 {
                        let s = x.poll()
                        for b in [s?.main, s?.second].compactMap({ $0 }) {
                            var y = x
                            for case .ask(let p) in y.flow.press(b, missing: missing) where s?.step != .permission(p) || !missing.contains(p) || b.does != .openSettings { asked.append(.ask(p)) }
                        }
                        if s?.second?.does == .skip { _ = x.press(second: true) }
                    }
                }
            }
        }
        t.check(asked.isEmpty, "every screen, every button: no other press asks for anything", "\(asked)")
        // The two calls that can raise macOS's own window: once each in the source, in Permissions.ask, which only RunMode's `.ask` runs.
        let src = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        var uses: [String] = []
        for dir in ["App", "Platform", "InputCore", "HUD", "ClipCapture", "ObjectModel", "ShellCore"] {
            for case let f as URL in FileManager.default.enumerator(at: src.appendingPathComponent(dir), includingPropertiesForKeys: nil) ?? .init() where f.pathExtension == "swift" {
                for line in ((try? String(contentsOf: f, encoding: .utf8)) ?? "").split(separator: "\n") where !line.drop(while: { $0 == " " }).hasPrefix("//") {
                    for call in ["AXIsProcessTrustedWithOptions(", "CGRequestListenEventAccess(", "Permissions.ask("] where line.contains(call) { uses.append("\(f.lastPathComponent) \(call)") }
                }
            }
        }
        t.check(uses.sorted() == ["Permissions.swift AXIsProcessTrustedWithOptions(", "Permissions.swift CGRequestListenEventAccess(", "RunMode.swift Permissions.ask("], "one place in the source asks macOS, and one place calls it", "\(uses)")
    }

    static func tile(_ t: Checker) {
        t.section("setup: the app itself to drag into the list, once Settings was opened and the switch is still off")
        func drags(_ s: SetupScreen?) -> Bool { s?.picture == .drag(path: app) }
        var d = Drive()
        t.check(!drags(d.screen()) && d.screen()?.floats == false, "before Settings is opened: the picture of the switch, a normal window")
        _ = d.press()
        let w = d.screen()
        t.check(drags(w) && w?.floats == true && w?.main?.title == "Open Settings" && w?.note?.contains("click + under the list and choose Tacquin in Applications") == true,
                "opened, still off: the app to drag, + as the second way, and the window stays above Settings", "\(String(describing: w))")
        d.missing = [.inputMonitoring]
        t.check(!drags(d.poll()) && d.screen()?.floats == true, "switched on: the tick, no tile")
        t.check(!drags(d.poll()) && d.screen()?.floats == true, "step 2 has its own turn: no tile before its Settings is opened; still above Settings, so it is seen")
        _ = d.press()
        t.check(drags(d.screen()), "step 2, opened: the tile")
        d.missing = []
        _ = d.poll()
        t.check(d.poll()?.floats == false && d.screen()?.step == .tryIt, "both given: a normal window again")
        t.check(w?.note?.contains("Already on?") == true, "still waiting with the switch perhaps on: it says what to do then, so nobody is stuck", "\(String(describing: w?.note))")
        var c = Drive(missing: [], conflicts: GestureConflict.allCases)
        t.check(c.screen()?.floats == false && !c.press().isEmpty && c.screen()?.floats == true, "a trackpad setting: above Settings once it was opened")
        _ = c.press(second: true)
        t.check(c.screen()?.step == .conflict(.threeFingerDrag) && c.screen()?.floats == false, "and not for the next one before its own turn")
        var term = Drive(nil)
        _ = term.press()
        t.check(term.screen()?.picture == .toggle(setting: "Privacy & Security  \u{203A}  Accessibility", name: "Your terminal app", on: false) && term.screen()?.note?.contains("choose your terminal app") == true && term.screen()?.floats == true,
                "a terminal run offers nothing to drag, only +")
        var r = Drive()
        _ = r.press()
        r.refused = .accessibility
        t.check(!drags(r.screen()), "on already but refused: dragging would not help, so it is not offered")
        var elsewhere = Drive("/Users/x/Apps/Tacquin.app")
        _ = elsewhere.press()
        t.check(elsewhere.screen()?.picture == .drag(path: "/Users/x/Apps/Tacquin.app") && elsewhere.screen()?.note?.contains("Tacquin in Apps") == true, "it is this very app, wherever it is")
        let p = Setup.beside(width: 480, height: 540, in: Rect(x: 0, y: 80, width: 1440, height: 790))
        t.check(p == Point(x: 16, y: 205) && Setup.beside(width: 480, height: 900, in: Rect(x: 100, y: 0, width: 1024, height: 700)).y == 0, "beside Settings: the left edge, half way up; its top may be cut, never its buttons")
        // That drag is a file drag like any other: nothing of Tacquin's own may take it for one of its drops.
        t.check(all.allSatisfy { m in
            var c = RunConditions()
            (c.tapEnabled, c.missing) = (true, [m])
            return !c.armed && !DropRules.opens(on: true, dry: false, armed: c.armed, ringOpen: false, up: false)
        }, "while either permission is missing no shake or tap opens the drop ring, even switched on")
        var watch = DragWatch(idle: 5)
        t.check(watch.isFileDrag(button: true, count: 6, types: ["public.file-url"]), "the drag's file stays on macOS's drag pasteboard afterwards")
        watch.ended(count: 6)
        t.check(!watch.isFileDrag(button: true, count: 6, types: ["public.file-url"]), "so its end is reported: the next plain drag is not taken for a file")
    }

    static func editor(_ t: Checker) {
        t.section("Edit Menu: Tacquin Config inside Tacquin.app comes first, and only if it is that")
        let inside = "/Applications/Tacquin.app/Contents/Helpers/TacquinConfig.app"
        func find(_ apps: [String: String], _ bundle: String = app) -> String? { EditorApp.path(in: bundle) { apps[$0] } }
        t.check(find([inside: EditorApp.bundleID]) == inside && EditorApp.bundleID == "dev.tacquin.TacquinConfig", "there: its own copy")
        t.check(find([:]) == nil && find([inside: "com.example.other"]) == nil, "missing, or another app in its place: not that (macOS is asked instead)")
        t.check(find([inside: EditorApp.bundleID], "/repo/app/.build/release") == nil, "a terminal run has none inside")
        t.check(AppLookup.url("com.apple.finder")?.lastPathComponent == "Finder.app" && AppLookup.url("dev.tacquin.no-such-app") == nil, "every other app: as macOS says")
    }

    /// `tacquin check first-run`: the real window, built in a child process and never shown.
    static func window(_ t: Checker) {
        t.section("setup window, the real one (tacquin check first-run, a child process; built, never shown)")
        guard let bin = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("tacquin"), FileManager.default.isExecutableFile(atPath: bin.path) else {
            print("  PASS-SKIP no tacquin next to selftest (swift build builds it): nothing run")
            return
        }
        let p = Process(), pipe = Pipe()
        p.executableURL = bin
        p.arguments = ["check", "first-run"]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { t.check(false, "tacquin check first-run starts", "\(error)"); return }
        DispatchQueue.global().asyncAfter(deadline: .now() + 60) { if p.isRunning { p.terminate() } }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let lines = out.split(separator: "\n").map(String.init)
        for l in lines where l.hasPrefix("ok ") || l.hasPrefix("FAILED ") { t.check(l.hasPrefix("ok "), "window: " + l.drop { $0 != " " }.dropFirst()) }
        t.check(p.terminationStatus == 0 && lines.filter { $0.hasPrefix("ok ") }.count >= 8, "tacquin check first-run exits 0 after at least 8 checks", "exit \(p.terminationStatus)\n\(out)")
    }

    // MARK: The recent-files check and switch

    final class Box: @unchecked Sendable {
        let lock = NSLock()
        private var n = 0
        var reads: Int { get { lock.withLock { n } } set { lock.withLock { n = newValue } } }
        var got: RecentFiles.Switched?
        var ids: [[UInt64]] = []
        let sem = DispatchSemaphore(value: 0)
    }
    static func docs(_ n: Int) -> [RecentFiles.Found] { (0..<n).map { .init(path: "/d/secret\($0).pdf", used: Double($0), type: "com.adobe.pdf") } }
    static let plain: @Sendable (String) -> RecentFiles.Look = { _ in .mode(S_IFREG | 0o644) }

    static func check(_ t: Checker) {
        t.section("recent files: the probe's and the switch's one check gives up after its limit, and a stuck one is not joined by a second")
        let ok = RecentFiles.check(limit: 5, read: { docs(9) }, inspect: plain)
        t.check(ok.found == 9 && ok.chosen?.paths.count == 8 && RecentFiles.resultLine(found: ok.found, chosen: ok.chosen, queryMS: ok.queryMS).pass, "9 documents, answered at once: a pass")
        t.check(RecentFiles.checkLimit == 10, "the limit is 10 s")
        let b = Box(), release = DispatchSemaphore(value: 0), t0 = Date()
        let stuck = RecentFiles.check(limit: 0.2, read: { b.reads += 1; _ = release.wait(timeout: .now() + 3); return docs(9) }, inspect: plain)
        let waited = Date().timeIntervalSince(t0)
        let line = RecentFiles.resultLine(found: stuck.found, chosen: stuck.chosen, queryMS: 10_000)
        t.check(stuck.found == nil && stuck.chosen == nil && waited < 1.5 && !line.pass && line.line.contains(" fail too_slow "),
                "Spotlight never answers: given up after the limit, too_slow, never a pass", String(format: "%.2f s %@", waited, line.line))
        let second = RecentFiles.check(limit: 0.2, read: { b.reads += 10; return docs(9) }, inspect: plain)
        t.check(second.found == nil && b.reads == 1, "tried again while the first is stuck: gives up too, and no second search starts", "\(b.reads)")
        release.signal()
        t.check(RecentFiles.report(found: nil, chosen: nil, queryMS: 10_000, checkMS: 0).lines.contains { $0.contains("no answer within 10000 ms") }
                && RecentFiles.report(found: nil, chosen: nil, queryMS: 5, checkMS: 0).lines.contains { $0.contains("the query could not run") }, "the probe's lines tell the two apart")
        let after = RecentFiles.check(limit: 5, read: { docs(4) }, inspect: plain)
        t.check(after.found == 4, "once the stuck one ends, the check works again")
    }

    static func words(_ t: Checker) {
        t.section("recent files: when it stays off, the status item says why in plain words; folders macOS refused are named first")
        let ok = ["desktop": "ok", "documents": "ok", "downloads": "ok"], no = ["desktop": "denied", "documents": "ok", "downloads": "denied"]
        func why(_ c: String, _ n: Int = 0, _ a: [String: String] = ok) -> String { RecentFiles.offReason(code: c, offered: n, access: a) ?? "nil" }
        t.check(why("pass", 8) == "nil" && why("pass", 8, no) == "nil", "a pass: nothing to say")
        t.check(why("too_few", 2) == "Recent files stays off: only 2 recent documents found, it needs 4. Use a few more, then switch it on again", "too few: how many, and how many it needs", why("too_few", 2))
        t.check(why("too_few", 1).contains("only 1 recent document found"), "one document, singular", why("too_few", 1))
        t.check(why("too_few", 0, no) == "Recent files stays off: allow Desktop, Downloads in System Settings ▸ Privacy & Security ▸ Files & Folders, then switch it on again"
                && why("denied", 9, no) == why("too_few", 0, no), "refused folders are the reason, not the count", why("too_few", 0, no))
        t.check(why("denied", 9).contains("Files & Folders") && why("too_slow").contains("took too long") && why("query_failed").contains("Spotlight") && why("not_saved").contains("could not save"),
                "a refused file, a slow search, a failed one, an unsaved switch: each its own words")
        t.check(why("too_slow", 0, no).contains("took too long"), "a slow search is not blamed on a folder")
        let all = ["too_few", "denied", "too_slow", "query_failed", "not_saved"].map { why($0) }
        t.check(all.allSatisfy { $0.hasPrefix("Recent files stays off: ") } && Set(all).count == 5, "all start the same way and differ")
    }

    static func switching(_ t: Checker) {
        t.section("recent files switch (temp folders and fakes): folders asked first, then the check, then the marker; off removes it")
        let d = MenuStoreTests.TempDir(), h = MenuStoreTests.TempDir()
        for f in ["Desktop", "Documents", "Downloads"] { mkdir(h.path(f), 0o700) }
        chmod(h.path("Desktop"), 0)
        let b = Box(), desk = h.path("Desktop")
        // The search itself unlocks Desktop: only an open made BEFORE it reads "denied".
        let r = RecentFiles(read: { chmod(desk, 0o700); return docs(9) }, inspect: plain, onChange: { ids in b.lock.withLock { b.ids.append(ids) }; b.sem.signal() })
        func flip(_ r: RecentFiles, limit: Double = 5) -> RecentFiles.Switched? {
            b.got = nil
            r.switchOn(directory: d.url, home: h.url.path, limit: limit) { b.got = $0; b.sem.signal() }
            return b.sem.wait(timeout: .now() + 6) == .success ? b.got : nil
        }
        t.check(!RecentFiles.probePassed(directory: d.url), "no marker to start with: off by default")
        let on = flip(r)
        t.check(on?.on == true && on?.code == "pass" && on?.problem == nil && RecentFiles.probePassed(directory: d.url), "the check passes: on, and the marker is written (it is what the next launch and `check menu` read)", "\(String(describing: on))")
        t.check(on?.access == ["desktop": "denied", "documents": "ok", "downloads": "ok"], "the folders are opened before the search (macOS hides their files until allowed)", "\(on?.access ?? [:])")
        t.check(RecentFiles.switchOff(directory: d.url) == nil && !FileManager.default.fileExists(atPath: RecentFiles.markerPath(d.url)), "off: the marker is gone, nothing to report")
        t.check(RecentFiles.switchOff(directory: d.url) == nil, "off twice: still nothing to report")
        _ = RecentFiles.record(RecentFiles.resultLine(found: 20, chosen: .sample, queryMS: 10).line, pass: true, directory: d.url)
        let few = flip(RecentFiles(read: { docs(2) }, inspect: plain, onChange: { _ in }))
        t.check(few?.on == false && few?.code == "too_few" && few?.problem?.contains("only 2 recent documents") == true && !RecentFiles.probePassed(directory: d.url), "too few documents: stays off, says why, and leaves no marker", "\(String(describing: few))")
        let release = DispatchSemaphore(value: 0)
        let slow = flip(RecentFiles(read: { _ = release.wait(timeout: .now() + 3); return docs(9) }, inspect: plain, onChange: { _ in }), limit: 0.2)
        release.signal()
        t.check(slow?.on == false && slow?.code == "too_slow" && slow?.problem?.contains("took too long") == true && !RecentFiles.probePassed(directory: d.url), "Spotlight never answers: off within the limit, and says so", "\(String(describing: slow))")
        chmod(d.url.path, 0o500)
        let unsaved = flip(RecentFiles(read: { docs(9) }, inspect: plain, onChange: { _ in }))
        chmod(d.url.path, 0o700)
        t.check(unsaved?.on == false && unsaved?.code == "not_saved", "the marker cannot be written: off, not on until the next launch only", "\(String(describing: unsaved))")
        let texts = [on, few, slow, unsaved].map { "\(String(describing: $0))" }
        t.check(!texts.contains { $0.contains("secret") || $0.contains(h.url.lastPathComponent) }, "nothing it reports names a file or a path")
    }

    static func stopping(_ t: Checker) {
        t.section("recent files off: the reader forgets its paths, searches no more and sends nothing late")
        let b = Box(), hold = DispatchSemaphore(value: 0)
        let clock = Box()
        let r = RecentFiles(now: { Double(clock.reads) * 100 }, read: { b.reads += 1; if b.reads == 2 { _ = hold.wait(timeout: .now() + 3) }; return docs(3) }, inspect: plain,
                            onChange: { ids in b.lock.withLock { b.ids.append(ids) }; b.sem.signal() })
        clock.reads = 1
        r.refresh()
        _ = b.sem.wait(timeout: .now() + 5)
        t.check(r.path(1) != nil && b.reads == 1, "on: ids resolve")
        clock.reads = 2
        r.refresh()                               // its search is running when the switch goes off
        while b.reads < 2 { usleep(1000) }
        r.stop()
        hold.signal()
        clock.reads = 3
        r.refresh()
        let late = b.sem.wait(timeout: .now() + 0.3) == .success
        t.check(!late && b.ids.count == 1, "a search running at the switch sends nothing")
        t.check(b.reads == 2 && r.path(1) == nil && r.path(4) == nil, "no later refresh searches, and no id opens anything", "\(b.reads) searches")
    }

    static func gate(_ t: Checker) {
        t.section("recent files: flipping the switch re-reads the running menu with the new gate, at once, bytes unchanged")
        let d = MenuStoreTests.TempDir()
        let json = Data(DynamicTests.file(#"{"source":"recent","count":8,"start":1}"#).utf8)
        d.write("menu.json", json)
        final class Got: @unchecked Sendable { var loads: [MenuLoad] = []; let lock = NSLock(); let sem = DispatchSemaphore(value: 0) }
        let g = Got()
        let s = MenuStore(directory: d.url)
        s.start { l in g.lock.withLock { g.loads.append(l) }; g.sem.signal() }
        func next() -> MenuLoad? { g.sem.wait(timeout: .now() + 3) == .success ? g.lock.withLock { g.loads.last } : nil }
        t.check(next()?.menu.compiled.disabledCount == 8, "off: eight recent nodes, all disabled")
        s.setRecent(true)
        let on = next()
        t.check(on?.changed == true && on?.menu.compiled.disabledCount == 0 && on?.source == .custom && on?.problem == nil, "on: the same file is sent again as changed, its nodes enabled", "\(String(describing: on?.changed)) \(String(describing: on?.menu.compiled.disabledCount))")
        s.setRecent(true)
        t.check(g.sem.wait(timeout: .now() + 0.4) == .timedOut, "on again: nothing sent")
        d.write("menu.json", Data("{ broken".utf8))
        let broken = next()
        t.check(broken?.problem != nil && broken?.changed == false, "the file is then broken: the menu in memory stays")
        s.setRecent(false)
        let off = next()
        t.check(off?.changed == true && off?.menu.compiled.disabledCount == 8 && off?.problem?.code == broken?.problem?.code && off?.source == .custom,
                "off while the file is broken: the menu in memory changes too, and the problem is still reported", "\(String(describing: off?.changed)) \(String(describing: off?.problem))")
        s.stop()
        let e = MenuStoreTests.TempDir(), plainStore = MenuStore(directory: e.url)
        _ = plainStore.reloadNow()
        plainStore.setRecent(true)
        t.check(plainStore.reloadNow().changed == false, "the built-in menu (no recent nodes): nothing changes")
    }

    // MARK: Small known fixes

    @MainActor
    static func sets(_ t: Checker) {
        t.section("openSet: one set at a time; a second pick while one opens is refused, and the next one after it runs")
        let a = Action.openSet(items: [.url("ftp://x.invalid/"), .path("/nonexistent/tacquin-selftest/run.command"), .invalid])   // each refused before any open
        var asked = [0, 0, 0], done: [Int?] = [nil, nil, nil]
        func go(_ i: Int) -> ActionExecutor.Outcome { ActionExecutor.openSet(a, dry: false, live: { asked[i] += 1; return true }, onError: {}) { done[i] = $0 } }
        let first = go(0), second = go(1)
        OpenSetTests.spin(until: { done[0] != nil }, seconds: 3)
        t.check(first == .requested && second == .refused("a set is still opening") && asked == [3, 0, 0] && done[1] == nil, "the second is refused at once; the first opens all its items", "\(second) \(asked)")
        let third = go(2)
        OpenSetTests.spin(until: { done[2] != nil }, seconds: 3)
        t.check(third == .requested && asked[2] == 3, "after the first ends the next runs", "\(third)")
        let dry = ActionExecutor.openSet(a, dry: true, live: { true }, onError: {}) { _ in }
        t.check(dry == .notExecuted && ActionExecutor.openSet(a, dry: false, live: { false }, onError: {}) { done[0] = $0 + 100 } == .requested, "a dry run never holds the next one back")
        OpenSetTests.spin(until: { done[0] == 100 }, seconds: 3)
    }

    static func lateQuit(_ t: Checker) {
        t.section("reopenLastQuit: an app that ended long after Tacquin asked (a cancelled save sheet, then quit by hand) is not Tacquin's to reopen")
        let x = AppIdentity(pid: 40, bundleID: "x", launchDate: 5)
        func after(_ s: Double, _ id: String? = "x") -> Bool {
            var m = BackMemory()
            m.did(.quit(x), requested: true, bundlePath: "/Applications/X.app", now: 100)
            m.terminated(bundleID: id, now: 100 + s)
            return m.quit.get(now: 100 + s + 1) != nil
        }
        t.check(after(0.5) && after(20) && BackMemory.quitGrace == 20, "it ended within 20 s (at once, or after a quick answer to its save sheet): kept")
        t.check(!after(20.1) && !after(300), "it ended later: forgotten, Reopen does nothing")
        t.check(after(300, "y") && after(300, nil), "another app ending changes nothing")
    }

    @MainActor
    static func capture(_ t: Checker) {
        t.section("a screenshot holds the ring back: from the pick to the capture's end, or a time limit if it never ends")
        let f = ScreenshotTests.Fake(), r = CaptureRun(env: f.env)
        t.check(!r.blocksOpens(now: 0), "no capture: nothing held back")
        r.start(.clipboard, at: 1000) { f.results.append($0) }
        t.check(r.blocksOpens(now: 1000) && r.blocksOpens(now: 1060), "from the pick on, its 0.3 s wait included")
        r.start(.clipboard, at: 1050) { f.results.append($0) }
        t.check(f.results == [.busy] && r.blocksOpens(now: 1060), "a second pick answers busy and does not end the hold")
        t.check(r.blocksOpens(now: 1000 + 95.2) && !r.blocksOpens(now: 1000 + 95.4) && Screenshot.openHold == 95.3 && r.busy,
                "a capture that never ends (its child ignores the 90 s stop): the ring is back 5 s later, whatever busy says")
        t.check(!r.blocksOpens(now: 999), "a clock that ran backwards: not held (doubt opens)")
        f.advance(to: 1)
        f.exits[0](0)
        t.check(!r.blocksOpens(now: 1010) && f.results.last == .done, "it ends: the ring is back at once")
        var c = RunConditions()
        c.tapEnabled = true
        c.capturing = true
        let held = c.status
        c.secureInput = true
        t.check(held == .capturing && held.text == "Off while you take a screenshot" && c.status == .secureInput, "the recogniser is disarmed and the status line says why; a lasting reason comes first")
        c.secureInput = false
        c.capturing = false
        t.check(c.armed, "armed again after")
    }

    @MainActor
    static func escape(_ t: Checker) {
        t.section("a clipboard screenshot that put nothing on the clipboard was cancelled, whatever its exit status")
        t.check(Screenshot.result(.clipboard, status: 0, timedOut: false, size: nil, copied: false) == .cancelled
                && Screenshot.result(.clipboard, status: 0, timedOut: false, size: nil, copied: true) == .done
                && Screenshot.result(.clipboard, status: 1, timedOut: false, size: nil, copied: true) == .cancelled
                && Screenshot.result(.file, status: 0, timedOut: false, size: 9, copied: false) == .done, "clipboard: done needs status 0 and a changed clipboard; a file run still goes by its file")
        final class Count: @unchecked Sendable { var n: Int? = 7 }
        for (name, before, after, want) in [("unchanged", 7, 7, ScreenshotResult.cancelled), ("changed", 7, 8, .done), ("unreadable", nil, nil, .done)] as [(String, Int?, Int?, ScreenshotResult)] {
            let f = ScreenshotTests.Fake(), n = Count()
            n.n = before
            var env = f.env
            env.clipboard = { n.n }
            let r = CaptureRun(env: env)
            r.start(.clipboard) { f.results.append($0) }
            f.advance(to: 1)
            n.n = after
            f.exits[0](0)
            t.check(f.results == [want], "exit 0, the clipboard's change count \(name): \(want.rawValue)", "\(f.results)")
        }
    }
}

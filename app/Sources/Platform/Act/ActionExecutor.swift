// Platform — ActionExecutor (docs/13-architecture.md §7): the verbs of docs/12-object-model.md §4 and no others.
// Slice 4: switch to a pinned app, or launch it (rows "NE, SE, SW, NW" and "pins 5–12"; moved from r17probe's
// `activate` and `launch`). Slice 5: raise window (N ▸ k), hide (S), quit (W ▸ S), reveal in Finder (W ▸ N).
// docs/18 M5: open an http or https URL, open a document or folder (`open`), both through `NSWorkspace.open` only:
// never Process, never a shell. A fixed-app node fires `openPin`, unchanged. docs/19 C5: copy a clipboard item back
// (`copyClip`), through a write App injects: Platform cannot name ClipCapture (scripts/check-imports.sh). docs/19 §9:
// open a set (`openSet`): each item through `openPin` or `open` above, in order, waits on its own queue (`SetRun`).
// docs/19 §9: screenshot an area (`screenshotArea`, Screenshot.swift): the one Process Tacquin spawns, the system's own
// /usr/sbin/screencapture with a fixed argument array, never a shell, never a string from the menu. docs/19 §9: the
// back leaves (`back`, Back.swift); a hide or quit that the app accepted is remembered for them (`backMemory`).
//
// OWNER ONLY at run time (design notes): this brings apps and windows forward, hides and quits apps. Agents never
// call it. It is reached only from `tacquin run` without `--dry` and without any debug flag, after the reducer
// has closed the gate and released the pointer (Effect order). `perform` checks InputCore.EffectPolicy itself as
// well, so a dry run cannot reach a verb even through a wrong call site.
//
// Rules for every object verb: the process is looked up by pid at execution and must still be the app the commit
// compared (ObjectModel.VerbRules: same bundle id and launch date), regular, and not this process. Quit additionally
// refuses Finder, terminals, editors, system UI, this process's terminal and parent chain, and an ambiguous bundle;
// it sends `terminate()` (a request the app may refuse, e.g. with a save sheet) and never force-quits. Accessibility
// work (the raise, the snap) runs on the Resolve queue, never on Main (13 §3). docs/19 §9: snap reads the screens on
// Main (AppKit), moves and sizes the window on the Resolve queue, and keeps restore's memory on Main, in memory only.
import AppKit
import Foundation
import InputCore
import ObjectModel
import ShellCore

@MainActor
public enum ActionExecutor {
    public enum Request: Equatable, Sendable {
        /// `NSRunningApplication.activate(options:)` returned true.
        case activated
        /// `activate` returned false; the first R17 fallback was requested (13 §12: workspace open-application).
        case activateRefusedOpened
        /// Not running: `NSWorkspace.openApplication(at:)` with `activates = true` was requested.
        case launching
        /// The app was already frontmost; nothing was requested.
        case alreadyFrontmost
        /// Uninstalled since the pins were read (12 §4: inert).
        case notInstalled
        /// The bundle id is this process (never acts on itself).
        case ownProcess

        public var name: String {
            switch self {
            case .activated: return "activate"
            case .activateRefusedOpened: return "activate_refused_then_open"
            case .launching: return "launch"
            case .alreadyFrontmost: return "already_frontmost"
            case .notInstalled: return "not_installed"
            case .ownProcess: return "own_process"
            }
        }
    }

    /// 12 §4: the pin is looked up by bundle id at commit, so it never goes stale. Running: activate. Not running
    /// (or quit meanwhile): launch with `activates = true`. Uninstalled meanwhile: inert. `onError` is called on
    /// Main if an asynchronous open fails.
    public static func openPin(bundleID: String, onError: @escaping @MainActor (String) -> Void) -> Request {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).filter { !$0.isTerminated }
        if let app = running.first {
            if app.processIdentifier == getpid() { return .ownProcess }
            if app.isActive { return .alreadyFrontmost }
            if app.activate(options: []) { return .activated }
            // SPEC NOTE: 12 §4 names `activate` only; 13 §12 (R17) lists workspace open-application as the first
            // fallback. Used only when `activate` itself reports failure; on a running app it activates, never
            // starts a second instance. Logged as its own request kind so R17 data stays separable.
            guard let url = app.bundleURL else { return .notInstalled }
            open(url, onError: onError)
            return .activateRefusedOpened
        }
        guard let url = AppLookup.url(bundleID),
              FileManager.default.fileExists(atPath: url.path) else { return .notInstalled }
        open(url, onError: onError)
        return .launching
    }

    // MARK: Object verbs (slice 5)

    public enum Outcome: Equatable, Sendable {
        /// `hide()` / `terminate()` returned true, the reveal was requested, or the window was raised and its app
        /// activated.
        case requested
        /// The app answered no: `hide()` or `terminate()` returned false (a save sheet, a busy app).
        case declinedByApp
        /// Raised, but `activate` returned false (R17: activation refused; no fallback is tried).
        case raisedNotActivated
        /// The guard refused (VerbRules), with the reason.
        case refused(String)
        /// The window is not exactly one of the app's windows any more (12 §8), or its list could not be read.
        case windowGone
        /// Unminimise or raise failed with this AX error.
        case axError(Int32)
        /// EffectPolicy: `--dry` or a debug flag. Nothing was touched.
        case notExecuted

        public var name: String {
            switch self {
            case .requested: return "requested"
            case .declinedByApp: return "declined_by_app"
            case .raisedNotActivated: return "raised_not_activated"
            case .refused: return "refused"
            case .windowGone: return "window_gone"
            case .axError: return "ax_error"
            case .notExecuted: return "not_executed"
            }
        }
    }

    /// Raise window, hide, quit or reveal. `dry` is the run's dry flag (`--dry` or any debug flag). `axQueue` is the
    /// Resolve queue. `done` runs on Main, once; for every verb but the raise it runs before this returns.
    public static func perform(_ a: Action, dry: Bool, axQueue: DispatchQueue, done: @escaping @MainActor (Outcome) -> Void) {
        guard EffectPolicy.executes(a, dry: dry), let verb = ObjectVerb(a) else { done(.notExecuted); return }
        switch a {
        case .openPin, .openURL, .openFile, .copyClip, .openRecent, .openSet, .screenshotArea, .back, .appCommand, .shelf:
            done(.notExecuted)                   // openPin, open, openSet, copyClip, screenshot and back are their own paths
        case .snapWindow(let id, let window, let place):
            let (_, why) = VerbGuard.check(verb, id)
            guard why == nil else { done(.refused(why ?? "not running")); return }
            let screens = snapScreens()
            let key = window.id.map { SnapMemory.Key(pid: id.pid, window: $0) }
            let remembered = key.flatMap { snapMemory.restore($0) }
            let deadline = MachClock.now() + 0.5   // as the raise: a hung app holds the Resolve queue no longer
            axQueue.async {
                let r = WindowList.snap(pid: id.pid, target: window, place: place, screens: screens, remembered: remembered,
                                        deadline: deadline)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        switch r {
                        case .done(let before, let after):
                            if let key {
                                if place == .restore { snapMemory.forget(key) } else { snapMemory.snapped(key, from: before, to: after) }
                            }
                            done(.requested)
                        case .refused(let why): done(.refused(why))
                        case .listUnreadable, .windowGone: done(.windowGone)
                        case .axError(let e): done(.axError(e))
                        }
                    }
                }
            }
        case .hide(let id):
            let (app, why) = VerbGuard.check(verb, id)
            guard why == nil, let app else { done(.refused(why ?? "not running")); return }
            let ok = app.hide()
            backMemory.did(a, requested: ok, bundlePath: nil, now: BackRun.now())   // docs/19 §9: unhideLast's memory
            done(ok ? .requested : .declinedByApp)
        case .quit(let id):
            // Checked immediately before the request; there is no wait in between.
            let (app, why) = VerbGuard.check(verb, id)
            guard why == nil, let app else { done(.refused(why ?? "not running")); return }
            let ok = app.terminate()   // a request; never forceTerminate
            backMemory.did(a, requested: ok, bundlePath: app.bundleURL?.path, now: BackRun.now())   // reopenLastQuit's memory
            done(ok ? .requested : .declinedByApp)
        case .revealInFinder(let id, let path):
            let (app, why) = VerbGuard.check(verb, id)
            guard why == nil, let app else { done(.refused(why ?? "not running")); return }
            // The bundle revealed is the running app's own, and it must exist.
            guard app.bundleURL?.path == path, FileManager.default.fileExists(atPath: path) else {
                done(.refused("the bundle path is not the running app's")); return
            }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            done(.requested)
        case .raiseWindow(let id, let window):
            let (_, why) = VerbGuard.check(verb, id)
            guard why == nil else { done(.refused(why ?? "not running")); return }
            let pid = id.pid
            // SPEC NOTE: 12 §4 gives the raise no deadline of its own (the HUD is already closed). 500 ms bounds every
            // AX call of it, so a hung app cannot hold the Resolve queue for the next open for longer.
            let deadline = MachClock.now() + 0.5
            axQueue.async {
                let r = WindowList.raise(pid: pid, target: window, deadline: deadline)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        switch r {
                        case .listUnreadable, .windowGone: done(.windowGone)
                        case .axError(let e): done(.axError(e))
                        case .raised:
                            // 12 §4: raise alone may not bring a background app forward; then activate. The app is
                            // checked again: it may have quit while the raise ran.
                            let (app, why) = VerbGuard.check(.raiseWindow, id)
                            guard why == nil, let app else { done(.refused(why ?? "not running")); return }
                            done(app.isActive || app.activate(options: []) ? .requested : .raisedNotActivated)
                        }
                    }
                }
            }
        }
    }

    // MARK: openURL and openFile (docs/18 §2, M5)

    /// Opens an http or https URL, or a document or folder, in its default app: `NSWorkspace.open` with `activates`, as
    /// `openPin` does, and nothing more. EffectPolicy is checked here too, and the argument again (VerbGuard): a URL
    /// must still be http or https; a file must pass the type test on its resolved target, which is what is opened.
    /// Returns once the open is requested; `onError` is called on Main if it fails.
    /// docs/19 D3: `.openRecent(id)` asks `recent` (App's RecentFiles.path) for the path, then opens it exactly as
    /// `.openFile`, type test included. An id no longer listed opens nothing.
    public static func open(_ a: Action, dry: Bool, recent: (UInt64) -> String? = { _ in nil },
                            onError: @escaping @MainActor (String) -> Void) -> Outcome {
        guard EffectPolicy.executes(a, dry: dry) else { return .notExecuted }
        let url: URL
        switch a {
        case .openRecent(let id):
            guard let p = recent(id) else { return .refused("no longer in the recent list") }
            return open(.openFile(path: p), dry: dry, onError: onError)
        case .openURL(let s):
            guard let u = VerbGuard.webURL(s) else { return .refused("not an http or https URL") }
            url = u
        case .openFile(let p):
            switch VerbGuard.openableFile(p) {
            case .success(let u): url = u
            case .failure(let r): return .refused(r.why)
            }
        case .openPin, .raiseWindow, .hide, .quit, .revealInFinder, .copyClip, .snapWindow, .openSet, .screenshotArea, .back, .appCommand, .shelf:
            return .notExecuted                  // their own paths
        }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open(url, configuration: cfg) { _, err in
            guard let err else { return }
            let text = err.localizedDescription
            DispatchQueue.main.async { MainActor.assumeIsolated { onError(text) } }
        }
        return .requested
    }

    // MARK: snapWindow (docs/19 §9)

    /// Restore's memory (SnapMemory): Main only, never written to disk.
    static var snapMemory = SnapMemory()

    /// The displays in AX space, `NSScreen.screens[0]` (the primary) giving the flip's height. Main only (AppKit).
    static func snapScreens() -> [SnapGeometry.Screen] {
        let all = NSScreen.screens
        guard let h = all.first.map({ Double($0.frame.height) }) else { return [] }
        func rect(_ r: CGRect) -> ShellCore.Rect {
            SnapGeometry.flip(ShellCore.Rect(x: Double(r.minX), y: Double(r.minY), width: Double(r.width), height: Double(r.height)),
                              primaryHeight: h)
        }
        return all.map { SnapGeometry.Screen(frame: rect($0.frame), visible: rect($0.visibleFrame)) }
    }

    /// The run log's `snap` record: fixed codes only (the place, the result, and for a refusal one of
    /// `SnapGeometry.refusals` or `guard`, whose text can name the app). Never a window, app or screen.
    public static func snapRecord(_ to: SnapPlace, _ o: Outcome) -> [String: String] {
        var d = ["type": "snap", "to": to.rawValue]
        switch o {
        case .requested: d["result"] = "done"
        case .refused(let why):
            d["result"] = "refused"
            d["why"] = SnapGeometry.refusals.contains(why) ? why : "guard"
        // Accessibility gone (apiDisabled) is "not done", as a dry run. Secure Event Input never gets here: Tacquin disarms
        // and the ring does not open.
        case .notExecuted, .axError(AXError.apiDisabled.rawValue): d["result"] = "not_done"
        case .declinedByApp, .raisedNotActivated, .windowGone, .axError: d["result"] = "failed"
        }
        return d
    }

    // MARK: openSet (docs/19 §9)

    /// The gap between two items' opens, and the set's budget: no item starts later than this after the pick (a stalled
    /// check never opens something seconds later).
    public static let setStagger = 0.15
    public static let setBudget = 5.0
    /// The set's own serial queue: its waits run here, never on Main, Input or Touch.
    nonisolated static let setQueue = DispatchQueue(label: "tacquin.open-set", qos: .userInitiated)

    /// A set is still opening (Main only): one at a time, so two picks never interleave up to 16 opens.
    private static var setOpening = false

    /// Opens the items in order, each through its single action's own path (`openItem`, on Main as every open is), on
    /// `SetRun`'s schedule. EffectPolicy first: a dry run schedules nothing and asks nothing. `live` is asked before each
    /// item (a finished run starts no more). `onError`: an item's asynchronous open failed (no text: macOS's can name the
    /// file or URL). `done(opened)` runs on Main once, after the last item started.
    public static func openSet(_ a: Action, dry: Bool, live: @escaping @MainActor () -> Bool,
                               onError: @escaping @MainActor () -> Void, done: @escaping @MainActor (Int) -> Void) -> Outcome {
        guard EffectPolicy.executes(a, dry: dry), case .openSet(let items) = a else { return .notExecuted }
        guard !setOpening else { return .refused("a set is still opening") }
        setOpening = true
        SetRun.start(items.count, stagger: setStagger, budget: setBudget, now: { MachClock.now() },
                     after: { d, f in setQueue.asyncAfter(deadline: .now() + d, execute: f) },
                     open: { i in
                         // Main never waits on setQueue, so this cannot deadlock.
                         DispatchQueue.main.sync { MainActor.assumeIsolated { live() ? openItem(items[i], dry: dry, onError: onError) : nil } }
                     },
                     done: { n in DispatchQueue.main.async { MainActor.assumeIsolated { setOpening = false; done(n) } } })
        return .requested
    }

    /// One item through its single action's path, checks included (VerbGuard). True when the open was requested, or an
    /// app was already in front; a later asynchronous failure goes to `onError` and is not taken back from the count.
    static func openItem(_ item: SetItem, dry: Bool, onError: @escaping @MainActor () -> Void) -> Bool {
        switch item {
        case .app(let id):
            switch openPin(bundleID: id, onError: { _ in onError() }) {
            case .activated, .activateRefusedOpened, .launching, .alreadyFrontmost: return true
            case .notInstalled, .ownProcess: return false
            }
        case .url(let u): return open(.openURL(u), dry: dry, onError: { _ in onError() }) == .requested
        case .path(let p): return open(.openFile(path: p), dry: dry, onError: { _ in onError() }) == .requested
        case .invalid: return false
        }
    }

    /// The run log's `open_set` record: counts only, never an item.
    public static func setRecord(items: Int, opened: Int) -> [String: Any] {
        ["type": "open_set", "items": items, "opened": opened]
    }

    // MARK: copyClip (docs/19 §2, C5)

    /// Puts clipboard item `id` back on the clipboard: `write` is App's `ClipCapture.copy`, which looks the id up again
    /// and writes nothing when it is gone (expired, cleared, switched off). EffectPolicy is checked here too, so a dry
    /// run never reaches the write, even through a wrong call site. No keystroke, no Accessibility: the owner presses ⌘V.
    public static func copyClip(_ a: Action, dry: Bool, write: (UInt64) -> Void) -> Outcome {
        guard EffectPolicy.executes(a, dry: dry), case .copyClip(let id) = a else { return .notExecuted }
        write(id)
        return .requested
    }

    static func open(_ url: URL, onError: @escaping @MainActor (String) -> Void) {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, err in
            guard let err else { return }
            let text = err.localizedDescription
            DispatchQueue.main.async { MainActor.assumeIsolated { onError(text) } }
        }
    }
}

/// docs/19 §9: an `openSet`'s schedule, apart from what an open does (selftested with a fake clock and fake opens; the app
/// passes MachClock, `ActionExecutor.setQueue` and the real opens). Item 0 starts on the first `after`, item i + 1
/// `stagger` after item i returned; no item starts once `budget` has passed since `start` was called. `open(i)`: true
/// opened, false failed (skipped, the rest go on), nil stop (the run finished). `done(opened)` once, after the last.
public enum SetRun {
    public static func start(_ n: Int, stagger: Double, budget: Double, now: @escaping @Sendable () -> Double,
                             after: @escaping @Sendable (Double, @escaping @Sendable () -> Void) -> Void,
                             open: @escaping @Sendable (Int) -> Bool?, done: @escaping @Sendable (Int) -> Void) {
        let t0 = now()
        @Sendable func step(_ i: Int, _ opened: Int) {
            guard i < n, now() - t0 <= budget, let ok = open(i) else { done(opened); return }
            let count = opened + (ok ? 1 : 0)
            guard i + 1 < n else { done(count); return }
            after(stagger) { step(i + 1, count) }
        }
        after(0) { step(0, 0) }
    }
}

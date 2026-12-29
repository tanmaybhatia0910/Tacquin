// Platform — docs/19 §9 (owner request 2026-11-21): the three back leaves. `backToApp` activates the newest app on the
// back stack that is not in front and still runs; `unhideLast` unhides the app Tacquin's hide verb last hid, if it still
// runs and is still hidden; `reopenLastQuit` launches the app Tacquin's quit verb last quit, only once no instance of it
// runs. The memory is `ActionExecutor.backMemory` (ShellCore.BackMemory, Main only, in memory only): RunMode feeds it the
// activations and launches, `perform` the hides and quits the app accepted. A remembered hide or quit lasts 10 minutes
// on a clock that counts sleep (`now`). Nothing found is `nothing`: never an alert.
//
// Guard (VerbRules, the rules every non-quit verb meets): a process that is gone, pid 0 or 1, Tacquin itself, an app that
// is not regular, and for unhide a pid that is no longer the app Tacquin hid (bundle id and launch date, 12 §1), refuse.
// SPEC NOTE: back is by bundle id (the stack holds bundle ids only, as the brief says), as openPin is: whatever instance
// of the previous app runs now is the one activated, so there is no launch date to compare; the guard checks that
// instance. Reopen has no process to check: it launches only when no instance of the bundle id runs, and only the copy at
// the remembered path, only while that path still holds an app with the same bundle id. Tacquin itself is never on the
// stack (its own pid is skipped; Tacquin.app is not a regular app) and never in a slot (its hide and quit refuse it).
//
// OWNER ONLY at run time (design notes): the selftest drives `BackRun.run` with a fake environment only; agents never
// call the live one.
import AppKit
import Darwin
import InputCore
import ObjectModel
import ShellCore

/// The `back` record's result codes.
public enum BackResult: String, Sendable {
    case done, nothing, refused, failed
}

@MainActor
public enum BackRun {
    /// What a back pick reads and does, apart from the OS (the selftest passes a fake; the app's is `live`). Main only.
    public struct Env {
        /// The frontmost app's bundle id.
        public var front: @MainActor () -> String?
        /// The instances of a bundle id that have not terminated.
        public var running: @MainActor (String) -> [AppFacts]
        /// The process at a pid now, nil if none.
        public var process: @MainActor (Int32) -> AppFacts?
        public var isHidden: @MainActor (Int32) -> Bool
        /// The bundle id of the app bundle at a path, nil if none is there.
        public var bundleID: @MainActor (String) -> String?
        /// `NSRunningApplication.activate(options:)` and `unhide()` on that pid: true when the app said yes.
        public var activate: @MainActor (Int32) -> Bool
        public var unhide: @MainActor (Int32) -> Bool
        /// Requests the launch of the app bundle at a path (activates it); the closure runs on Main if macOS says it failed.
        public var launch: @MainActor (String, @escaping @MainActor () -> Void) -> Void
        public var ownPID: Int32
        /// Seconds on the clock the slots were stamped with (`BackRun.now` in the app).
        public var now: @MainActor () -> Double

        public init(front: @escaping @MainActor () -> String?, running: @escaping @MainActor (String) -> [AppFacts],
                    process: @escaping @MainActor (Int32) -> AppFacts?, isHidden: @escaping @MainActor (Int32) -> Bool,
                    bundleID: @escaping @MainActor (String) -> String?, activate: @escaping @MainActor (Int32) -> Bool,
                    unhide: @escaping @MainActor (Int32) -> Bool, launch: @escaping @MainActor (String, @escaping @MainActor () -> Void) -> Void,
                    ownPID: Int32, now: @escaping @MainActor () -> Double) {
            self.front = front; self.running = running; self.process = process; self.isHidden = isHidden; self.bundleID = bundleID
            self.activate = activate; self.unhide = unhide; self.launch = launch; self.ownPID = ownPID; self.now = now
        }
    }

    /// Seconds since boot, sleep included (mach_continuous_time): a hide before a two-hour sleep is long expired after it.
    public nonisolated static func now() -> Double { MachClock.seconds(mach_continuous_time()) }

    public static let live = Env(
        front: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
        running: { NSRunningApplication.runningApplications(withBundleIdentifier: $0).filter { !$0.isTerminated }.map(AppReader.facts) },
        process: { AppReader.facts(pid: $0) },
        isHidden: { NSRunningApplication(processIdentifier: $0)?.isHidden == true },
        bundleID: { FileManager.default.fileExists(atPath: $0) ? Bundle(path: $0)?.bundleIdentifier : nil },
        activate: { NSRunningApplication(processIdentifier: $0)?.activate(options: []) == true },
        unhide: { NSRunningApplication(processIdentifier: $0)?.unhide() == true },
        launch: { p, failed in ActionExecutor.open(URL(fileURLWithPath: p)) { _ in failed() } },   // macOS's text can name the app
        ownPID: getpid(), now: { BackRun.now() })

    /// EffectPolicy first: a dry run (or a debug flag) reads and does nothing and answers nil. Otherwise the kind's
    /// result; a relaunch is `done` once requested, and `launchFailed` runs on Main if macOS reports it failed later.
    public static func run(_ a: Action, dry: Bool, memory m: inout BackMemory, env: Env,
                           launchFailed: @escaping @MainActor () -> Void) -> BackResult? {
        guard EffectPolicy.executes(a, dry: dry), case .back(let kind) = a else { return nil }
        let rules = GuardEnvironment(ownPID: env.ownPID)
        switch kind {
        case .backToApp:
            guard let id = m.previous(front: env.front(), isRunning: { !env.running($0).isEmpty }) else { return .nothing }
            let all = env.running(id)
            guard let app = all.first else { return .nothing }
            guard VerbRules.refusal(.hide, identity: app.identity, target: app, instances: all.count, env: rules) == nil else { return .refused }
            return env.activate(app.pid) ? .done : .failed
        case .unhideLast:
            guard let id = m.hidden.get(now: env.now()) else { return .nothing }
            guard let app = env.process(id.pid), !app.terminated else { return .nothing }   // it quit: nothing to show
            guard VerbRules.refusal(.hide, identity: id, target: app, instances: 1, env: rules) == nil else { return .refused }
            guard env.isHidden(app.pid) else { return .nothing }
            guard env.unhide(app.pid) else { return .failed }
            m.hidden.clear()   // one undo per hide
            return .done
        case .reopenLastQuit:
            guard let q = m.quit.get(now: env.now()) else { return .nothing }
            // A quit cancelled at a save sheet, then done by hand, is no longer in the slot (BackMemory.terminated).
            guard env.running(q.bundleID).isEmpty else { return .nothing }   // the quit never completed, or it is open again
            guard env.bundleID(q.bundlePath) == q.bundleID else { return .refused }   // moved, deleted or replaced
            m.quit.clear()   // one undo per quit
            env.launch(q.bundlePath, launchFailed)
            return .done
        }
    }

    /// The run log's `back` record: codes only, never a bundle id, name or path.
    public static func record(_ kind: BackKind, _ r: BackResult) -> [String: String] {
        ["type": "back", "kind": kind.rawValue, "result": r.rawValue]
    }
}

extension ActionExecutor {
    /// The back leaves' memory (BackMemory): Main only, never written anywhere; gone when Tacquin quits.
    static var backMemory = BackMemory()

    /// RunMode: an app came to the front (didActivateApplication, and once at launch).
    public static func appActivated(bundleID: String?, pid: Int32?, regular: Bool) {
        backMemory.activated(bundleID: bundleID, pid: pid, regular: regular, own: pid == getpid())
    }

    /// RunMode: an app launched (didLaunchApplication).
    public static func appLaunched(bundleID: String?) { backMemory.launched(bundleID: bundleID) }

    /// RunMode: an app ended (didTerminateApplication). `BackRun.now`: the clock the quit was stamped with.
    public static func appTerminated(bundleID: String?) { backMemory.terminated(bundleID: bundleID, now: BackRun.now()) }

    /// docs/19 §9: a back pick on the app's memory and the live environment (`BackRun.run`).
    public static func back(_ a: Action, dry: Bool, launchFailed: @escaping @MainActor () -> Void) -> BackResult? {
        BackRun.run(a, dry: dry, memory: &backMemory, env: BackRun.live, launchFailed: launchFailed)
    }
}

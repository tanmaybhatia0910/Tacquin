// Platform — docs/19 §9 (owner request 2026-11-21): `screenshotArea`. The pick has closed the ring first (Effect order:
// gate closed and move tap off, pointer released and cursor shown, panel hiding), then `ActionExecutor.screenshot` asks
// `CaptureRun`, which waits `startDelay` off Main and runs the system's own selector: `/usr/sbin/screencapture -i -s`
// (interactive, mouse selection only, Esc cancels) with `-c` (the clipboard) or one path on the Desktop built from fixed
// parts. A fixed argument array: never a shell, never a string from the menu, nothing on stdin, stdout or stderr. Tacquin
// never reads the image: the tool itself writes the clipboard or the file. Around a clipboard run Tacquin reads the clipboard's
// change count, and only that, to tell a capture from an Esc.
//
// Permission: Screen & System Audio Recording, for the responsible process (Tacquin.app; the terminal under `go`).
// Without it a capture holds only the wallpaper and Tacquin's own windows, so each pick checks first with the public
// CGPreflightScreenCaptureAccess (no prompt): false = nothing spawned, CGRequestScreenCaptureAccess (the system prompt)
// once per launch, result `not_done`. No Info.plist key exists for it (SDK CGWindow.h names none), so build-app.sh is
// unchanged.
//
// The child must not outlive Tacquin (a crosshair left on screen): its pid sits in `safetyChild`, which Safety.restoreAll
// (every signal, both timeouts, atexit, finish) and the crash handlers SIGTERM. A SIGKILL of Tacquin cannot be caught: that
// crosshair stays until the owner presses Esc (and, if the child kept Tacquin's lock file open, so does the lock).
//
// OWNER ONLY at run time (design notes): the selftest runs `CaptureRun` on a fake environment only; agents never
// start the live one.
import AppKit
import CoreGraphics
import Darwin
import Foundation
import InputCore
import ShellCore
import Synchronization

/// The `screenshot` record's result codes.
public enum ScreenshotResult: String, Sendable {
    case done, cancelled, busy, refused, notDone = "not_done", failed
}

public enum Screenshot {
    public static let tool = "/usr/sbin/screencapture"
    /// SPEC NOTE: the brief's ~150 ms is shorter than the HUD's close fade (Ink.closeDuration 0.18 s, then orderOut at most
    /// 0.1 s later), so 0.3 s: the panel is gone and the cursor back before the crosshair. shortcut: a fixed delay, not the
    /// panel's own "gone" signal; upgrade if the close animation ever grows past about 0.25 s.
    public static let startDelay = 0.3
    /// The owner may walk away: the child is terminated after this, and the run reads as cancelled.
    public static let timeout = 90.0
    /// A tap opens no ring from a pick until its capture ends, or for this long at most (a child that ignores the stop).
    public static let openHold = startDelay + timeout + 5
    /// The status item's line while the permission is missing (a later pick that passes the check hides it).
    public static let permissionLine = "Screenshot: allow Tacquin in System Settings > Privacy & Security > Screen & System Audio Recording"

    /// The child's arguments, fixed. nil for a file run without an absolute path (so it can never read as an option) and
    /// for a clipboard run given one.
    public static func arguments(_ to: ScreenshotTo, path: String?) -> [String]? {
        switch to {
        case .clipboard: return path == nil ? ["-i", "-s", "-c"] : nil
        case .file:
            guard let path, path.hasPrefix("/") else { return nil }
            return ["-i", "-s", path]
        }
    }

    /// "Tacquin Screenshot 2026-11-22 at 14.05.09.png": fixed parts, ASCII digits and the Gregorian calendar whatever the
    /// owner's locale. `timeZone` is the Mac's (the selftest passes its own).
    public static func fileName(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "Tacquin Screenshot \(f.string(from: date)).png"
    }

    /// The file's path: directly in `desktop` (absolute, no ".." component), never anywhere else.
    public static func path(desktop: String, date: Date, timeZone: TimeZone = .current) -> String? {
        guard desktop.hasPrefix("/"), !desktop.split(separator: "/").contains("..") else { return nil }
        return (desktop.hasSuffix("/") ? desktop : desktop + "/") + fileName(date, timeZone: timeZone)
    }

    /// SPEC NOTE (unverified on a real Mac: the owner's hand test sends the results back): screencapture documents no
    /// exit codes. A file run is judged by the path Tacquin chose: there with bytes = done, there but empty or not a plain
    /// file = failed, absent = cancelled (Esc, the timeout, or a write macOS refused: one answer here). A clipboard run has
    /// no file: status 0, no timeout and a clipboard that changed (`copied`; nil = could not tell) = done, else cancelled.
    public static func result(_ to: ScreenshotTo, status: Int32, timedOut: Bool, size: Int?, copied: Bool? = nil) -> ScreenshotResult {
        switch to {
        case .file: return size.map { $0 > 0 ? .done : .failed } ?? .cancelled
        case .clipboard: return status == 0 && !timedOut && copied != false ? .done : .cancelled
        }
    }

    /// The run log's `screenshot` record: codes only, never the path, the name or a pixel.
    public static func record(_ to: ScreenshotTo, _ r: ScreenshotResult) -> [String: String] {
        ["type": "screenshot", "to": to.rawValue, "result": r.rawValue]
    }

    // MARK: The live environment (the app's; never started by the selftest)

    /// Every wait, check and spawn runs here: never on Main, Input or Touch.
    static let queue = DispatchQueue(label: "tacquin.screenshot", qos: .userInitiated)

    enum SpawnError: Error { case restored }

    public static let live = CaptureRun.Env(
        preflight: { CGPreflightScreenCaptureAccess() },
        request: { queue.async { _ = CGRequestScreenCaptureAccess() } },
        after: { d, f in queue.asyncAfter(deadline: .now() + d, execute: f) },
        main: { f in DispatchQueue.main.async { MainActor.assumeIsolated { f() } } },
        desktop: desktopFolder, size: size(atPath:), now: { Date() }, clipboard: { NSPasteboard.general.changeCount }, spawn: spawn)

    /// The Desktop, if it is a folder Tacquin may write (POSIX bits only: a Files & Folders refusal shows as no file).
    static func desktopFolder() -> String? {
        guard let u = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return nil }
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue,
              FileManager.default.isWritableFile(atPath: u.path) else { return nil }
        return u.path
    }

    /// What is at `p`, without following a link: nil = nothing; else its size, 0 for anything but a plain file.
    public static func size(atPath p: String) -> Int? {
        var st = stat()
        guard lstat(p, &st) == 0 else { return nil }
        return (st.st_mode & S_IFMT) == S_IFREG ? Int(st.st_size) : 0
    }

    /// The real child. Never after a restore; its pid is in `safetyChild` from just after it starts until it exits.
    static func spawn(_ args: [String], onExit: @escaping @Sendable (Int32) -> Void) throws -> @Sendable () -> Void {
        guard !Safety.tripped else { throw SpawnError.restored }
        nonisolated(unsafe) let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.terminationHandler = { ended in
            safetyChild.release(ended.processIdentifier)
            onExit(ended.terminationStatus)
        }
        try p.run()
        let pid = p.processIdentifier
        if safetyChild.adopt(pid, tripped: { Safety.tripped }) { p.terminate() }   // a restore ran meanwhile
        if !p.isRunning { safetyChild.release(pid) }   // it ended before adopt: never keep a reaped pid
        return { p.terminate() }
    }
}

/// docs/19 §9: a child that must not outlive Tacquin (the screenshot's): its pid, 0 = none. Lock-free, so the crash handlers
/// may read it. The spawn stores, then checks Safety.tripped; restoreAll sets tripped, then takes: one of the two always
/// signals it, and `take` hands a pid out once (restoreAll runs on several paths).
public final class ChildSlot: Sendable {
    private let pid = Atomic<Int32>(0)
    public init() {}

    /// After the spawn: holds `p`. True when the caller must stop it now (a restore ran meanwhile and took nothing).
    public func adopt(_ p: Int32, tripped: () -> Bool) -> Bool {
        pid.store(p, ordering: .sequentiallyConsistent)
        return tripped() && pid.compareExchange(expected: p, desired: 0, ordering: .sequentiallyConsistent).exchanged
    }

    /// It ended: forget `p`, only if it is still the one held, so no later restore signals a reused pid.
    public func release(_ p: Int32) { _ = pid.compareExchange(expected: p, desired: 0, ordering: .sequentiallyConsistent) }

    /// The pid to signal, once; 0 = none.
    public func take() -> Int32 { pid.exchange(0, ordering: .sequentiallyConsistent) }
}

/// docs/19 §9: one capture at a time, apart from the OS (the selftest drives it with a fake environment and clock; the
/// app's is `Screenshot.live`). Its state is Main's only: the environment's `after` runs the waits, the checks and the
/// spawn off Main, and `main` brings each answer back. `done` runs once per `start`, on Main.
/// SPEC NOTE: the brief's "preflight at pick time" runs `startDelay` after the pick, off Main (a TCC query never waits on
/// Main), and always before anything is spawned; busy is decided at the pick itself.
@MainActor
public final class CaptureRun {
    public struct Env: Sendable {
        /// Off Main: CGPreflightScreenCaptureAccess (no prompt).
        public var preflight: @Sendable () -> Bool
        /// Called on Main, once per launch: CGRequestScreenCaptureAccess (the system prompt; the app runs it off Main).
        public var request: @Sendable () -> Void
        /// Runs the closure off Main after this many seconds.
        public var after: @Sendable (Double, @escaping @Sendable () -> Void) -> Void
        /// Runs the closure on Main.
        public var main: @Sendable (@escaping @MainActor @Sendable () -> Void) -> Void
        /// The Desktop folder if Tacquin may write it, else nil.
        public var desktop: @Sendable () -> String?
        /// What is at a path (not following a link): nil = nothing, else its size.
        public var size: @Sendable (String) -> Int?
        public var now: @Sendable () -> Date
        /// The clipboard's change count, off Main (never its contents or types); nil: cannot tell.
        public var clipboard: @Sendable () -> Int?
        /// Starts the child with these arguments; `onExit(status)` once when it ends; returns how to terminate it.
        public var spawn: @Sendable ([String], @escaping @Sendable (Int32) -> Void) throws -> @Sendable () -> Void

        public init(preflight: @escaping @Sendable () -> Bool, request: @escaping @Sendable () -> Void,
                    after: @escaping @Sendable (Double, @escaping @Sendable () -> Void) -> Void,
                    main: @escaping @Sendable (@escaping @MainActor @Sendable () -> Void) -> Void,
                    desktop: @escaping @Sendable () -> String?, size: @escaping @Sendable (String) -> Int?,
                    now: @escaping @Sendable () -> Date, clipboard: @escaping @Sendable () -> Int? = { nil },
                    spawn: @escaping @Sendable ([String], @escaping @Sendable (Int32) -> Void) throws -> @Sendable () -> Void) {
            self.preflight = preflight; self.request = request; self.after = after; self.main = main
            self.desktop = desktop; self.size = size; self.now = now; self.clipboard = clipboard; self.spawn = spawn
        }
    }

    let env: Env
    /// A capture is waiting, checking or on screen: another pick answers `busy` and changes nothing.
    public private(set) var busy = false
    private var startedAt = 0.0
    private var asked = false
    private var token = 0
    private var stop: (@Sendable () -> Void)?
    private var timedOut = false
    private var done: (@MainActor (ScreenshotResult) -> Void)?

    public init(env: Env) { self.env = env }

    /// Whether a tap must open no ring now. Bounded by `Screenshot.openHold`, whatever `busy` says; doubt opens.
    public func blocksOpens(now: Double) -> Bool {
        guard busy, now >= startedAt else { return false }
        return now - startedAt < Screenshot.openHold
    }

    public func start(_ to: ScreenshotTo, at now: Double = MachClock.now(), done: @escaping @MainActor (ScreenshotResult) -> Void) {
        guard !busy else { done(.busy); return }
        busy = true
        startedAt = now
        token += 1
        timedOut = false
        stop = nil
        self.done = done
        let t = token, env = self.env
        env.after(Screenshot.startDelay) {
            guard env.preflight() else { env.main { self.denied(t) }; return }
            var path: String?
            if to == .file {
                // Never overwrite: anything already at the path (a file, a folder, a link) refuses.
                guard let dir = env.desktop(), let p = Screenshot.path(desktop: dir, date: env.now()), env.size(p) == nil else {
                    env.main { self.finish(t, .refused) }
                    return
                }
                path = p
            }
            guard let args = Screenshot.arguments(to, path: path) else { env.main { self.finish(t, .refused) }; return }
            let chosen = path
            let before = to == .clipboard ? env.clipboard() : nil
            do {
                let stop = try env.spawn(args) { status in
                    let size = chosen.flatMap(env.size)   // off Main, on the exit's thread
                    let copied = before.flatMap { b in env.clipboard().map { $0 != b } }
                    env.main { self.finish(t, Screenshot.result(to, status: status, timedOut: self.timedOut, size: size, copied: copied)) }
                }
                env.main { self.started(t, stop) }
                env.after(Screenshot.timeout) { env.main { self.timeUp(t) } }
            } catch {
                env.main { self.finish(t, .failed) }
            }
        }
    }

    private func denied(_ t: Int) {
        if !asked {   // once per launch: macOS shows its prompt once, then only Settings can grant it
            asked = true
            env.request()
        }
        finish(t, .notDone)
    }

    private func started(_ t: Int, _ s: @escaping @Sendable () -> Void) {
        guard busy, t == token else { return }   // it already ended
        stop = s
    }

    private func timeUp(_ t: Int) {
        guard busy, t == token, let stop else { return }
        timedOut = true
        stop()
    }

    private func finish(_ t: Int, _ r: ScreenshotResult) {
        guard busy, t == token else { return }
        busy = false
        stop = nil
        let d = done
        done = nil
        d?(r)
    }
}

extension ActionExecutor {
    /// The app's one runner (Main), so `busy` holds across picks.
    static let capture = CaptureRun(env: Screenshot.live)

    /// RunMode, on every arming check: a screenshot holds the ring back (`CaptureRun.blocksOpens`).
    public static func capturing(now: Double) -> Bool { capture.blocksOpens(now: now) }

    /// docs/19 §9: EffectPolicy first (a dry run checks, asks and spawns nothing), then `run` (the app's by default).
    /// `.requested` = handed to the runner (it may answer busy); `done` gets the result on Main, once.
    public static func screenshot(_ a: Action, dry: Bool, run: CaptureRun? = nil,
                                  done: @escaping @MainActor (ScreenshotResult) -> Void) -> Outcome {
        guard EffectPolicy.executes(a, dry: dry), case .screenshotArea(let to) = a else { return .notExecuted }
        (run ?? capture).start(to, done: done)
        return .requested
    }
}

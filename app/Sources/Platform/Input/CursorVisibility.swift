// Platform — D13 (owner instruction 2026-11-14): the system cursor is invisible while the pointer is frozen (the gate
// is open); the HUD's own finger dot stays. Hidden from PointerFreeze.freeze() (Main, on open). Shown from
// PointerFreeze.release() (every close: normal, watchdog, Escape and keys, tap disabled, the frozen-or-hidden-while-
// closed backstop), Safety.restoreAll() (the safety timeout, every signal, atexit, uncaught exceptions), the crash
// signal handlers (lock-free), RunMode.system (sleep, lock, wake) and, best effort, `tacquin restore`.
// InputCore.CursorLedger keeps the count: at most one hide outstanding, and one show undoes it.
//
// A background process cannot normally hide the cursor: the window server applies a hide only for the frontmost app.
// The route used: the private CoreGraphics call CGSSetConnectionProperty(conn, conn, "SetsCursorInBackground", true),
// loaded with dlopen/dlsym only and never linked (design notes), then the public CGDisplayHideCursor and
// CGDisplayShowCursor. Fail open (13 §1): a missing symbol, a refused property or a failed hide leaves the cursor
// visible, is reported once (a notice Main logs), and never blocks or fails the open.
//
// [assumption] The window server drops a connection's cursor hides when its process exits, so ending tacquin
//   (pkill, the safety timeout's hard exit) brings the cursor back whatever state this file was in.
// [assumption] Every thread of this process talks to the window server on the one main connection (nothing here sets
//   a per-thread connection), so a show from the Input thread or a signal queue undoes a hide made on Main, as
//   CGAssociateMouseAndMouseCursorPosition already relies on.
//
// Locking: one Mutex serialises hide and show, so a show can never land between a hide's count and its OS call and
// leave the cursor hidden with nothing outstanding. Nothing ever waits on it where waiting is unsafe: the Input
// thread's shows only try the lock (a busy lock means Main is mid-hide or someone else is showing; the backstop then
// retries every 25 ms), restoreAll tries for at most 50 ms (and a hide that sees safetyTripped after its OS call undoes
// itself), and the crash handlers never touch it.
import CoreGraphics
import Darwin
import Foundation
import InputCore
import Synchronization

/// Lock-free mirror for the crash handlers, the backstop and the show fast path: true from just before an OS hide
/// until the show that undoes it.
let safetyCursorHidden = Atomic<Bool>(false)

/// Something the run should log once (Main drains it with `takeNotice`).
public enum CursorNotice: Sendable, Equatable {
    /// At launch: the background-cursor property could not be set; the cursor stays visible for the whole run.
    case unavailable(String)
    /// During the run: CGDisplayHideCursor returned this CGError; undone at once, not tried again.
    case hideFailed(Int32)

    public var text: String {
        switch self {
        case .unavailable(let why): return "cursor hiding unavailable (\(why)); the cursor stays visible"
        case .hideFailed(let code): return "CGDisplayHideCursor failed (CGError \(code)); the cursor stays visible for the rest of the run"
        }
    }
}

public enum CursorVisibility {
    struct State {
        var ledger = CursorLedger()
        var notice: CursorNotice?
    }

    /// The Mutex lives in a heap object built by the global's lazy initialiser. SPEC NOTE: a bare `static let` Mutex
    /// of this struct read back all-zero in release builds (mode `.on`, the zero tag, instead of the default
    /// `.unavailable`), found by the selftest; a class instance is always initialised at runtime.
    private final class Store: Sendable {
        let lock = Mutex(State())
    }
    private static let store = Store()

    // MARK: Launch

    /// Main, once at launch, before any open. `hide == false` (`--keep-cursor`) never touches the private call.
    /// Returns the mode the run will use; a failure leaves a notice for `takeNotice`.
    @discardableResult
    public static func configure(hide: Bool) -> CursorMode {
        var mode = CursorMode.keepCursor
        var notice: CursorNotice?
        if hide {
            if let why = enableBackgroundCursor() {
                mode = .unavailable
                notice = .unavailable(why)
            } else {
                mode = .on
            }
        }
        store.lock.withLock { st in
            st.ledger.configure(mode)
            if let notice { st.notice = notice }
        }
        return mode
    }

    typealias ConnectionFn = @convention(c) () -> Int32
    typealias SetPropertyFn = @convention(c) (Int32, Int32, UnsafeRawPointer, UnsafeRawPointer) -> Int32

    /// Sets "SetsCursorInBackground" on this process's own connection. nil on success, else why not. Private API,
    /// resolved with dlsym from the already-loaded CoreGraphics (which re-exports it from SkyLight), else SkyLight.
    /// It changes nothing visible by itself: it only lets this background process's own hides and shows take effect.
    static func enableBackgroundCursor() -> String? {
        let images = ["/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
                      "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"]
        var tried: [String] = []
        for path in images {
            guard let h = dlopen(path, RTLD_LAZY) else { tried.append("no \(path)"); continue }   // never dlclose'd
            guard let c = dlsym(h, "_CGSDefaultConnection") ?? dlsym(h, "CGSMainConnectionID") ?? dlsym(h, "SLSMainConnectionID"),
                  let p = dlsym(h, "CGSSetConnectionProperty") ?? dlsym(h, "SLSSetConnectionProperty") else {
                tried.append("symbols missing in \((path as NSString).lastPathComponent)")
                continue
            }
            let connection = unsafeBitCast(c, to: ConnectionFn.self)
            let setProperty = unsafeBitCast(p, to: SetPropertyFn.self)
            let cid = connection()
            guard cid != 0 else { return "no window-server connection" }
            let key = "SetsCursorInBackground" as CFString
            let err: Int32 = withExtendedLifetime(key) {
                setProperty(cid, cid, UnsafeRawPointer(Unmanaged.passUnretained(key).toOpaque()),
                            UnsafeRawPointer(Unmanaged.passUnretained(kCFBooleanTrue!).toOpaque()))
            }
            return err == CGError.success.rawValue ? nil : "CGSSetConnectionProperty returned \(err)"
        }
        return tried.joined(separator: "; ")
    }

    /// `tacquin check`, read-only: whether the private symbols resolve. dlsym only; nothing is called or set.
    public static func symbolsPresent() -> Bool {
        guard let h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY) else { return false }
        let conn = dlsym(h, "_CGSDefaultConnection") ?? dlsym(h, "CGSMainConnectionID")
        return conn != nil && dlsym(h, "CGSSetConnectionProperty") != nil
    }

    // MARK: Hide and show

    /// Main only, from PointerFreeze.freeze() just after the cursor was dissociated. Idempotent: a no-op while a hide
    /// is outstanding, after a safety restore, under `--keep-cursor`, or when unavailable. Never fails the freeze.
    static func hide() {
        if safetyTripped.load(ordering: .acquiring) { return }
        store.lock.withLock { st in
            guard st.ledger.beginHide() else { return }
            safetyCursorHidden.store(true, ordering: .sequentiallyConsistent)   // before the call: a crash mid-call shows
            let err = CGDisplayHideCursor(CGMainDisplayID())
            if err != .success {
                if st.ledger.hideFailed() { st.notice = .hideFailed(err.rawValue) }
                showLocked(&st)                                     // compensating show: forced visible
                return
            }
            // A safety restore that found the lock busy relies on this: undo the hide at once.
            if safetyTripped.load(ordering: .sequentiallyConsistent) {
                if st.ledger.trip() > 0 { issueShow() }
                safetyCursorHidden.store(false, ordering: .sequentiallyConsistent)
            }
        }
    }

    /// Any thread, never waits. Undoes every outstanding hide (one show per hide, so 0 or 1) and so forces the cursor
    /// visible as far as this process goes. Returns false only if the lock was busy (Main mid-hide, or another thread
    /// showing): the backstop then retries. A no-op costing one atomic load when nothing is hidden.
    @discardableResult
    public static func show() -> Bool {
        guard safetyCursorHidden.load(ordering: .acquiring) else { return true }
        return store.lock.withLockIfAvailable { showLocked(&$0) } != nil
    }

    /// Safety.restoreAll: never hide again, then show. Tries the lock for at most 50 ms; if it stays busy, the holder is
    /// a show (the cursor ends visible) or a hide, which sees safetyTripped after its OS call and undoes itself.
    static func restore() {
        for _ in 0..<50 {
            let done: Void? = store.lock.withLockIfAvailable { st in
                if st.ledger.trip() > 0 { issueShow() }
                safetyCursorHidden.store(false, ordering: .sequentiallyConsistent)
            }
            if done != nil { return }
            usleep(1000)
        }
    }

    /// Crash signal handlers only: no lock, no allocation. One show if a hide may be outstanding (an unbalanced show
    /// in a dying process can only make the cursor visible).
    static func showFromCrashHandler() {
        if safetyCursorHidden.load(ordering: .relaxed) { issueShow() }
    }

    private static func showLocked(_ st: inout State) {
        let n = st.ledger.beginShow()
        for _ in 0..<n { issueShow() }
        safetyCursorHidden.store(false, ordering: .sequentiallyConsistent)
    }

    private static func issueShow() { _ = CGDisplayShowCursor(CGMainDisplayID()) }

    // MARK: Reading

    /// Lock-free: a hide may be outstanding (for the backstop and the watchdog cadence).
    public static var isHidden: Bool { safetyCursorHidden.load(ordering: .acquiring) }

    /// Main: the one notice to log, if any (each is returned once).
    public static func takeNotice() -> CursorNotice? {
        store.lock.withLock { st in
            defer { st.notice = nil }
            return st.notice
        }
    }

    /// Main, for the run summary.
    public static var ledger: CursorLedger { store.lock.withLock { $0.ledger } }

    // MARK: `tacquin restore` (another process)

    /// Best effort, from a fresh process: sets the background property and issues one show. [assumption] Cursor
    /// hides are counted per window-server connection, so this cannot undo a hide that a still-running tacquin
    /// holds; ending that process does. It can only make the cursor more visible, never hide it.
    public static func recoveryShow() -> String {
        let why = enableBackgroundCursor()
        let err = CGDisplayShowCursor(CGMainDisplayID())
        return "CGDisplayShowCursor -> \(err == .success ? "success" : "error \(err.rawValue)")"
            + (why.map { " (background property not set: \($0))" } ?? "")
    }
}

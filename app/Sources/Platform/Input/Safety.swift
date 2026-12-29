// Platform — state restoration for every mode that can leave the Mac hard to use: an active (swallowing) event tap,
// a cursor dissociated from the mouse, (D13) a hidden cursor, and (docs/19 §9) a screenshot child with its crosshair up. Adapted from m0/Sources/m0/Safety.swift, the reviewed pattern
// (design notes), with the Gate and the listen-only key tap added.
//
// Every path restores: normal finish, the hard safety timeout, SIGINT/SIGTERM/SIGHUP/SIGQUIT/SIGTSTP (Ctrl-Z exits
// rather than suspends), atexit, uncaught Objective-C exceptions, and crash signals (best effort: SIGSEGV, SIGBUS,
// SIGILL, SIGFPE, SIGABRT, SIGTRAP), and in Tacquin.app (slice 9) the stuck-state timeout in place of the hard one.
// An event tap also dies with its process. SIGSTOP and SIGKILL cannot be caught:
// see the recovery command in app/README.md.
import AppKit
import CoreGraphics
import Darwin
import Foundation
import InputCore
import Synchronization

/// Read from signal handlers, so plain globals: set before arming, cleared after.
nonisolated(unsafe) public var safetyActiveTap: CFMachPort?
nonisolated(unsafe) public var safetyListenTap: CFMachPort?
/// The move tap (EventTapThread (4)): drops pointer moves while the HUD is open.
nonisolated(unsafe) public var safetyMoveTap: CFMachPort?
nonisolated(unsafe) public var safetyGate: Gate?
nonisolated(unsafe) var safetySavedTermios: termios?
let safetyDissociated = Atomic<Bool>(false)
/// Where freeze() found the cursor (InputCore.PointerHold.pack; 0 = none): the Input thread's warp-back target. Cleared
/// before every re-association, so no warp follows a release.
let safetyFrozenAt = Atomic<UInt64>(0)
/// Set by restoreAll. Once set, nothing swallows, freezes or re-enables a tap again in this process.
public let safetyTripped = Atomic<Bool>(false)
/// docs/19 §9: the screenshot's child (screencapture), signalled on every restore so its crosshair never outlives Tacquin.
public let safetyChild = ChildSlot()

public enum Safety {
    /// Idempotent, any thread. Stops swallowing at once, stops listening, closes the gate, re-associates the cursor,
    /// restores the terminal, and last shows the cursor and stops it ever hiding again (D13; waits at most 50 ms).
    public static func restoreAll() {
        safetyTripped.store(true, ordering: .sequentiallyConsistent)
        let child = safetyChild.take()           // after tripped: a spawn racing this sees it (ChildSlot)
        if child > 0 { kill(child, SIGTERM) }
        if let tap = safetyActiveTap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let tap = safetyListenTap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let tap = safetyMoveTap { CGEvent.tapEnable(tap: tap, enable: false) }
        safetyGate?.close()
        safetyFrozenAt.store(0, ordering: .sequentiallyConsistent)
        if safetyDissociated.exchange(false, ordering: .sequentiallyConsistent) {
            _ = CGAssociateMouseAndMouseCursorPosition(1)
        }
        restoreTerminal()
        CursorVisibility.restore()
    }

    public static var tripped: Bool { safetyTripped.load(ordering: .acquiring) }

    public static func restoreTerminal() {
        if var t = safetySavedTermios {
            tcsetattr(STDIN_FILENO, TCSANOW, &t)
        }
    }

    // MARK: Signals and crashes

    nonisolated(unsafe) private static var signalSources: [DispatchSourceSignal] = []

    /// SIGINT/SIGTERM/SIGHUP/SIGQUIT/SIGTSTP: restore on a background queue at once (main may be stuck), then ask
    /// main to finish and flush the log; hard exit after 3 s regardless.
    public static func installTerminationHandlers(onMain: @escaping @Sendable (Int32) -> Void) {
        let q = DispatchQueue(label: "tacquin.signals")
        for sig in [SIGINT, SIGTERM, SIGHUP, SIGQUIT, SIGTSTP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: q)
            src.setEventHandler {
                restoreAll()
                DispatchQueue.main.async { onMain(sig) }
                q.asyncAfter(deadline: .now() + 3) {
                    FileHandle.standardError.write(Data("tacquin: main thread did not finish in 3 s; exiting\n".utf8))
                    _exit(128 + sig)
                }
            }
            src.activate()
            signalSources.append(src)
        }
    }

    public static func installCrashHandlers() {
        _ = safetyChild.take()   // initialises the global here, so a crash handler never runs its lazy init (holds 0 now)
        atexit { Safety.restoreAll() }
        NSSetUncaughtExceptionHandler { _ in Safety.restoreAll() }
        for sig in [SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP] {
            var action = sigaction()
            action.__sigaction_u.__sa_handler = { s in
                // Not async-signal-safe; the process is dying anyway and this is the last chance.
                let child = safetyChild.take()       // lock-free; kill is async-signal-safe
                if child > 0 { kill(child, SIGTERM) }
                if let tap = safetyActiveTap { CGEvent.tapEnable(tap: tap, enable: false) }
                if let tap = safetyListenTap { CGEvent.tapEnable(tap: tap, enable: false) }
                if let tap = safetyMoveTap { CGEvent.tapEnable(tap: tap, enable: false) }
                if safetyDissociated.load(ordering: .relaxed) { _ = CGAssociateMouseAndMouseCursorPosition(1) }
                CursorVisibility.showFromCrashHandler()      // D13: lock-free
                if var t = safetySavedTermios { tcsetattr(STDIN_FILENO, TCSANOW, &t) }
                signal(s, SIG_DFL)
                raise(s)
            }
            action.sa_flags = SA_RESETHAND
            sigemptyset(&action.sa_mask)
            sigaction(sig, &action, nil)
        }
    }

    // MARK: Hard safety timeout

    nonisolated(unsafe) private static var timeout: DispatchSourceTimer?

    /// Auto-off after `seconds` (SafetyLimits: default 60 s, at most 1 h, cannot be disabled). Runs on its own queue
    /// so a stuck main thread cannot hold it off; hard exit 3 s later regardless.
    public static func armTimeout(seconds: Double, onMain: @escaping @Sendable () -> Void) {
        let q = DispatchQueue(label: "tacquin.safety-timeout")
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + seconds)
        t.setEventHandler {
            FileHandle.standardError.write(Data(
                "\ntacquin: SAFETY TIMEOUT after \(Int(seconds)) s: taps disabled, gate closed, cursor re-associated and shown.\n".utf8))
            restoreAll()
            DispatchQueue.main.async { onMain() }
            q.asyncAfter(deadline: .now() + 3) { _exit(5) }
        }
        t.activate()
        timeout = t
    }

    // MARK: Stuck-state timeout (slice 9: the installed app)

    nonisolated(unsafe) private static var stuckTimer: DispatchSourceTimer?
    /// Touched only on the stuck-state queue.
    nonisolated(unsafe) private static var stuckRule = StuckState()

    /// Tacquin.app's replacement for `armTimeout` (SPEC NOTE, InputCore.StuckState): cannot be disabled; if the gate is
    /// open, the pointer frozen or the cursor hidden without a break for more than 30 s, restoreAll() runs. Its own
    /// queue and its own 1 s timer, apart from the Input thread's watchdog, so a stuck Main or Input thread cannot hold
    /// it off. `onTrip` (on this queue, so it runs even when Main is stuck) logs what was held; then Main finishes;
    /// hard exit 3 s later regardless, like the safety timeout.
    public static func armStuckStateTimeout(onTrip: @escaping @Sendable (String) -> Void,
                                            onMain: @escaping @Sendable () -> Void) {
        let q = DispatchQueue(label: "tacquin.stuck-state")
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler {
            let open = safetyGate?.isOpen ?? false, frozen = PointerFreeze.isFrozen, hidden = CursorVisibility.isHidden
            guard stuckRule.check(held: open || frozen || hidden, generation: safetyGate?.generation ?? 0,
                                  now: MachClock.now()) else { return }
            stuckTimer?.cancel()
            let held = [open ? "gate_open" : nil, frozen ? "pointer_frozen" : nil, hidden ? "cursor_hidden" : nil]
                .compactMap { $0 }.joined(separator: ",")
            FileHandle.standardError.write(Data(
                "\nTacquin: STUCK-STATE TIMEOUT (\(held) for over \(Int(StuckState.limit)) s): taps disabled, gate closed, cursor re-associated and shown.\n".utf8))
            restoreAll()
            onTrip(held)
            DispatchQueue.main.async { onMain() }
            q.asyncAfter(deadline: .now() + 3) { _exit(5) }
        }
        t.activate()
        stuckTimer = t
    }
}

// MARK: - Terminal keys (Escape, q)

public enum TerminalKey: Sendable {
    case escape, quit
}

/// Reads single keys from the terminal tacquin runs in, without waiting for Return. ISIG stays on, so Ctrl-C and
/// Ctrl-Z still work. This is the process's own stdin, not an event tap: it sees keys only while that terminal is in
/// front, and it keeps nothing but "Escape" or "q" (and, only when `onNext` is set, "Enter or space").
@MainActor
public final class KeyReader {
    private var source: DispatchSourceRead?
    public var onKey: ((TerminalKey) -> Void)?
    /// `record-strokes` only (docs/19 C0): Enter or space. nil (run, observe): those keys stay ignored, as before.
    public var onNext: (() -> Void)?

    public init() {}

    public func start() {
        guard isatty(STDIN_FILENO) != 0 else { return }
        var t = termios()
        if tcgetattr(STDIN_FILENO, &t) == 0 {
            safetySavedTermios = t
            var raw = t
            raw.c_lflag &= ~tcflag_t(ICANON | ECHO)
            tcsetattr(STDIN_FILENO, TCSANOW, &raw)
        }
        let src = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        src.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                var buf = [UInt8](repeating: 0, count: 64)
                let n = read(STDIN_FILENO, &buf, 64)
                guard n > 0, let self else { return }
                if n == 1 && buf[0] == 27 { self.onKey?(.escape); return }
                if buf[0] == 27 { return }   // an arrow key or other escape sequence
                if buf[0..<n].contains(where: { $0 == UInt8(ascii: "q") || $0 == UInt8(ascii: "Q") }) { self.onKey?(.quit); return }
                if let next = self.onNext, buf[0..<n].contains(where: { $0 == 10 || $0 == 13 || $0 == 32 }) { next() }
            }
        }
        src.activate()
        source = src
    }

    public func stop() {
        source?.cancel()
        source = nil
        Safety.restoreTerminal()
    }
}

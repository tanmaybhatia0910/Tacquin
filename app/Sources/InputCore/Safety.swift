// InputCore — limits every swallowing or freezing mode must obey (design notes), and the debug flags of
// docs/15 §6 test 12, as pure functions.
import ShellCore

public enum SafetyLimits {
    /// The reviewed m0 pattern: auto-off after 60 s unless extended; at most 1 h. It can be extended, never disabled.
    public static let defaultSeconds: Double = 60
    public static let minSeconds: Double = 10
    public static let maxSeconds: Double = 3600

    /// Parses `--safety-seconds`. nil = the default. Anything that is not a finite number in [min, max] is refused,
    /// so no spelling (0, -1, inf, "off") turns the timeout off.
    public static func safetySeconds(_ raw: String?) -> Result<Double, SafetyError> {
        guard let raw else { return .success(defaultSeconds) }
        guard let v = Double(raw), v.isFinite else { return .failure(.notANumber(raw)) }
        guard v >= minSeconds, v <= maxSeconds else { return .failure(.outOfRange(v)) }
        return .success(v)
    }
}

/// Slice 9 SPEC NOTE (owner to confirm): the installed app (Tacquin.app, started at login) cannot have `SafetyLimits`'
/// whole-process timeout, so it gets this instead, and it cannot be disabled either: "held" means the gate is open, the
/// pointer frozen or the cursor hidden. Held without a break for more than `limit` means every other fail-open path
/// (the 10 s cap, the 12 s watchdog, the 250 ms frozen-while-closed backstop) missed it: Platform runs restoreAll().
/// A healthy open is closed by 12 s at the latest. Pure; Platform samples it about once a second on its own queue.
public struct StuckState: Sendable, Equatable {
    public static let limit: Double = 30
    public private(set) var since: Double?
    private var generation: UInt64 = 0
    public init() {}

    /// `generation` is the gate's: a new open between two samples is a break even if no sample saw the gate closed,
    /// so back-to-back sessions never add up. Returns true when state must be restored now. A clock that runs
    /// backwards past the watchdog's tolerance also returns true (doubt fails open).
    public mutating func check(held: Bool, generation g: UInt64, now: Double) -> Bool {
        guard held else { since = nil; return false }
        guard let s = since, g == generation else { since = now; generation = g; return false }
        return now - s > StuckState.limit || now < s - WatchdogRules.futureTolerance
    }
}

/// Slice 9: how the tacquin binary knows it is Tacquin.app. Started from the bundle with no command (Finder, `open`,
/// login) = the installed app; any command, even from inside the bundle, is the CLI. `-psn_…` is the process serial
/// number some launchers still add.
public enum InstalledApp {
    public static func isLaunch(arguments: [String], inAppBundle: Bool) -> Bool {
        inAppBundle && arguments.allSatisfy { $0.hasPrefix("-psn_") }
    }
}

public enum SafetyError: Error, Equatable, CustomStringConvertible {
    case notANumber(String)
    case outOfRange(Double)
    public var description: String {
        switch self {
        case .notANumber(let s): return "--safety-seconds must be a number, got '\(s)'"
        case .outOfRange(let v):
            return "--safety-seconds must be between \(Int(SafetyLimits.minSeconds)) and \(Int(SafetyLimits.maxSeconds)), got \(v)"
        }
    }
}

/// docs/15 §6 test 12 debug flags. They exist only in debug builds (the App refuses them in release builds).
public struct DebugFlags: Sendable, Equatable {
    /// (a) Main never acknowledges an open: the Input watchdog must close the gate by 250 ms.
    public var neverAck: Bool = false
    /// (b) idleClose and the 10 s cap are not scheduled: only the 12 s watchdog (row 2) can close the gate.
    public var noCloseTimers: Bool = false
    public init(neverAck: Bool = false, noCloseTimers: Bool = false) {
        self.neverAck = neverAck; self.noCloseTimers = noCloseTimers
    }
    public var any: Bool { neverAck || noCloseTimers }
}

public enum EffectPolicy {
    /// Slice 5: the verbs 12 §4 assigns, and no others: `.openPin` (corners, E ▸), `.raiseWindow` (N ▸ k), `.hide` (S),
    /// `.quit` (W ▸ S) and `.revealInFinder` (W ▸ N). `dry` (`run --dry`, and every debug run, see `drops`) executes
    /// none of them: the pick is logged and nothing is touched. Who a verb may act on is decided again at execution
    /// (ObjectModel.VerbRules); this decides only whether a verb runs at all. docs/18 M5 adds `.openURL` and
    /// `.openFile` (their targets are checked again at execution, Platform VerbGuard), under the same dry rule.
    /// docs/19 C5 adds `.copyClip` (a clipboard write; ClipCapture checks the id again), so `--dry` and every debug run
    /// never write the clipboard. docs/19 D3 adds `.openRecent` (an open through openFile's guard), under the same rule.
    /// docs/19 §9 adds `.snapWindow` (moves and resizes another app's window) and `.openSet` (several opens), under the same rule,
    /// and `.screenshotArea` (spawns the system's screencapture; writes the clipboard or a Desktop file), under the same rule,
    /// and `.back` (activates, unhides or relaunches an app), under the same rule. So is `.shelf` (shows a panel that can hand out files).
    public static func executes(_ a: Action, dry: Bool) -> Bool {
        guard !dry else { return false }
        switch a {
        case .openPin, .raiseWindow, .hide, .quit, .revealInFinder, .openURL, .openFile, .copyClip, .openRecent, .snapWindow, .appCommand, .openSet,
             .screenshotArea, .back, .shelf: return true
        }
    }

    /// Whether the platform skips an effect. Closing, releasing and hiding are never skipped, whatever the flags.
    public static func drops(_ e: Effect, flags: DebugFlags, dry: Bool) -> Bool {
        switch e {
        case .closeGate, .releasePointer, .hideHUD, .stopTimer, .permissionNeeded:
            return false
        case .ackOpen:
            return flags.neverAck
        case .startTimer(let id, _):
            return flags.noCloseTimers && (id == .idleClose || id == .maxOpenWithoutInput)
        case .fire(let a):
            return !executes(a, dry: dry || flags.any)
        case .showHUD, .freezePointer, .resolve, .fetchCards, .reResolve, .render, .pulseHub, .strokeTick:
            return false
        }
    }

    /// Whether `startTimer(.maxOpenWithoutInput, deadline)` re-acknowledges the gate (13 §5 row 2: Main
    /// re-acknowledges on every state-changing input, the same clock as the 10 s cap). The ack time is the input's
    /// own time, so a timer re-armed with the same deadline never moves the watchdog.
    public static func reAckTime(_ e: Effect, timing: Timing, flags: DebugFlags) -> Double? {
        guard !flags.neverAck, case .startTimer(.maxOpenWithoutInput, let d) = e else { return nil }
        return d - timing.maxOpenWithoutInput
    }
}

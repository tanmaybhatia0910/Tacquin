// InputCore — slice 8 (docs/15 §2 row 8). The permission front door (12 §7, 11 §10: no grant, no HUD), the run
// conditions that decide whether the recogniser may be armed (13 §5 rows 5, 6, 8, 9), and the one status line the
// status item shows. PURE: Platform reads the OS (Permissions, Lifecycle) and RunMode fills these in.
import ShellCore

/// A grant the run needs on its host process: Tacquin.app (slice 9), or the terminal app for `tacquin run`.
public enum Permission: String, CaseIterable, Sendable {
    /// The active tap that swallows clicks, and every Accessibility read (12 §7).
    case accessibility
    /// The listen-only key/scroll tap, so Escape, a key or a scroll can close the ring (S7 F1, 12 §7 row 2).
    case inputMonitoring

    public var name: String { self == .accessibility ? "Accessibility" : "Input Monitoring" }

    /// The System Settings pane (12 §7 deep-link form).
    public var settingsURL: String {
        switch self {
        case .accessibility: return "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        case .inputMonitoring: return "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
        }
    }

    /// The permission window's sentence. Accessibility is 12 §7 verbatim with the D14 name; Input Monitoring follows its form.
    public var sentence: String {
        switch self {
        case .accessibility:
            return "Tacquin needs Accessibility access to see which app is under your pointer and to catch the click "
                + "that picks an action; until you allow it, nothing opens."
        case .inputMonitoring:
            return "Tacquin needs Input Monitoring so that Escape, any key or a scroll can close the ring; until you "
                + "allow it, nothing opens."
        }
    }
}

/// What Platform read, never prompting.
public struct Grants: Equatable, Sendable {
    public var accessibility: Bool
    public var inputMonitoring: Bool
    public init(accessibility: Bool, inputMonitoring: Bool) {
        self.accessibility = accessibility; self.inputMonitoring = inputMonitoring
    }
    /// In `Permission.allCases` order.
    public var missing: [Permission] {
        Permission.allCases.filter { $0 == .accessibility ? !accessibility : !inputMonitoring }
    }
}

/// What the status item shows, highest priority first. Exactly one of them is `.armed`.
public enum RunStatus: Equatable, Sendable {
    case ending
    case needsPermission([Permission])
    case paused
    case suspended
    case secureInput
    case tapOff
    /// docs/19 §9: Tacquin's own screenshot is being taken.
    case capturing
    case armed

    public var text: String {
        switch self {
        case .ending: return "Stopping"
        case .needsPermission(let m): return "Needs permission: " + m.map(\.name).joined(separator: ", ")
        case .paused: return "Paused"
        case .suspended: return "Off while asleep or locked"
        case .secureInput: return "Off while a password field has the keyboard"
        case .tapOff: return "Off: the event tap is not running"
        case .capturing: return "Off while you take a screenshot"
        case .armed: return "On: a three-finger tap opens the ring"
        }
    }
}

/// Everything that can keep the recogniser disarmed. `armed` is derived from `status`, so the status item can never
/// read "On" while the recogniser is off, or the other way round.
public struct RunConditions: Equatable, Sendable {
    /// The run is finishing, or a safety restore tripped.
    public var ending = false
    /// 12 §7: no grant, no HUD.
    public var missing: [Permission] = []
    /// 13 §5 row 8: the owner chose Pause.
    public var paused = false
    /// 13 §5 row 6. Kept apart from `locked`, so a wake on the lock screen stays off until the unlock.
    public var asleep = false
    public var locked = false
    /// When `locked` last became true (seconds, the run's clock).
    public var lockedAt = 0.0
    /// 13 §5 row 9 (S7 F1).
    public var secureInput = false
    /// The active tap exists and is enabled (13 §4: no tap, no HUD).
    public var tapEnabled = false
    /// docs/19 §9: a screenshot capture runs, so a tap must not open the ring over its crosshair. App derives it on every
    /// poll from CaptureRun.blocksOpens, which ends with the capture or a time limit, whichever is first.
    public var capturing = false

    public init() {}

    public var status: RunStatus {
        if ending { return .ending }
        if !missing.isEmpty { return .needsPermission(missing) }
        if paused { return .paused }
        if asleep || locked { return .suspended }
        if secureInput { return .secureInput }
        if !tapEnabled { return .tapOff }
        if capturing { return .capturing }
        return .armed
    }

    public var armed: Bool { status == .armed }

    /// 13 §5 row 6: sleep and lock disarm; wake ends only the sleep, unlock only the lock.
    public mutating func apply(_ c: SystemChange, at now: Double) {
        switch c {
        case .sleep: asleep = true
        case .wake: asleep = false
        case .screenLock:
            if !locked { lockedAt = now }
            locked = true
        case .unlock: locked = false
        case .appSwitch, .spaceChange, .displayChange, .systemSwipe: break
        }
    }

    public static let staleLockSeconds = 10.0

    /// R1 (the trigger must not stay dead after wake): an unlock notification that never came. True only after
    /// `staleLockSeconds` locked with the session reading unlocked and on the console; nil (unreadable) never clears.
    public func lockIsStale(now: Double, sessionLocked: Bool?) -> Bool {
        locked && sessionLocked == false && now - lockedAt >= RunConditions.staleLockSeconds
    }
}

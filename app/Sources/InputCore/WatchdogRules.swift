// InputCore — 13 §5 rows 1 and 2 as a pure rule. The Input thread evaluates it on a timer and on every mouse
// event; Platform/Input/Watchdog applies the verdict (close the gate, release the pointer, tell Main).
import ShellCore

/// A consistent reading of the Gate's atomics, in seconds on the Main/Input clock.
public struct GateView: Sendable, Equatable {
    public var open: Bool
    public var generation: UInt64
    public var openedAt: Double
    /// Main acknowledged this generation (13 §4 `mainAcked`).
    public var acked: Bool
    /// Main's last acknowledgement: the open, then every state-changing input (13 §5 row 2, corrected 2026-11-13).
    public var lastAckAt: Double

    public init(open: Bool, generation: UInt64, openedAt: Double, acked: Bool, lastAckAt: Double) {
        self.open = open; self.generation = generation; self.openedAt = openedAt; self.acked = acked; self.lastAckAt = lastAckAt
    }
}

public enum WatchdogVerdict: Sendable, Equatable {
    case none
    /// Row 1: Main did not acknowledge within `ackLimit` of the open.
    case closeNotAcknowledged
    /// Row 2: `openLimit` passed since Main's last acknowledgement.
    case closeTooLong

    public var reason: GateForceReason? {
        switch self {
        case .none: return nil
        case .closeNotAcknowledged: return .openNotAcknowledged
        case .closeTooLong: return .openTooLong
        }
    }
}

public enum WatchdogRules {
    /// A recorded time this far in the future of `now` means the clock or the gate is corrupt: close (doubt fails open).
    public static let futureTolerance: Double = 1.0

    public static func check(_ g: GateView, now: Double, ackLimit: Double = Timing.ackLimit,
                             openLimit: Double = Timing.gateOpenLimit) -> WatchdogVerdict {
        guard g.open else { return .none }
        if g.openedAt > now + futureTolerance { return g.acked ? .closeTooLong : .closeNotAcknowledged }
        if !g.acked {
            return now - g.openedAt >= ackLimit ? .closeNotAcknowledged : .none
        }
        if g.lastAckAt > now + futureTolerance { return .closeTooLong }
        return now - g.lastAckAt >= openLimit ? .closeTooLong : .none
    }
}

/// Backstop (fail open, beyond 13 §5): the pointer must never stay frozen while the gate is closed. Main freezes only
/// for an open gate and releases in the same turn that closes it, so "frozen and closed" lasts microseconds when Main
/// is healthy. If it lasts `limit`, Main is stuck after a close (or lost the race with a close on the Input thread):
/// the Input thread releases the pointer itself. Pure; the Input thread holds one value.
public struct FrozenWhileClosed: Sendable, Equatable {
    public static let limit: Double = 0.250
    public private(set) var since: Double?
    public init() {}

    /// Returns true when the pointer should be released now.
    public mutating func check(frozen: Bool, gateOpen: Bool, now: Double) -> Bool {
        guard frozen, !gateOpen else { since = nil; return false }
        guard let s = since else { since = now; return false }
        if now - s >= FrozenWhileClosed.limit || now < s - WatchdogRules.futureTolerance {
            since = nil
            return true
        }
        return false
    }
}

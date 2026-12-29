// ShellCore — every time constant of the shell: dwell, idleClose, preview, resolution, the motion table and the
// watchdog limits. Units: seconds. Sources: docs/11-interaction.md §2, §3.3, §3.4, §4.4, §5, §9; docs/13-architecture.md §5.

public struct Timing: Sendable, Equatable, Codable {
    /// No commit for this long at level 1 blooms the HUD (11 §5). *Provisional* 600 ms; the rule below replaces it.
    public var dwell: Double = 0.600
    /// idleClose at compass state (11 §2).
    public var idleCloseCompass: Double = 4.0
    /// idleClose once bloomed (11 §2).
    public var idleCloseBloomed: Double = 10.0
    /// A single active contact must be down this long before it previews (11 §3.4).
    public var previewOnset: Double = 0.030
    /// The highlight changes only after the finger crosses a boundary by this many degrees (11 §3.4).
    public var hysteresisDegrees: Double = 3.0
    /// Object resolution deadline, at open and at commit (11 §4.4, 12 §2 and §4).
    public var resolveDeadline: Double = 0.150
    /// Hard cap (planner ruling 2026-11-13): the HUD closes this long after the last input that changed state
    /// (open, commit attempt, level change, step back), whatever is on the pad. Below `gateOpenLimit`, so the reducer
    /// closes before the platform watchdog does.
    public var maxOpenWithoutInput: Double = 10.0
    /// A lifted contact is still the click contact if it lifted no more than this before the mouse-down (ruling on
    /// 11 §13.2, tap to click).
    public var clickContactLiftWindow: Double = 0.500
    /// Hold and release (owner ruling 2026-11-15, 11 §3.3): a single eligible contact down at least this long commits
    /// the sector lit when it lifts, exactly like a click there. A shorter touch stays on the tap-to-click path.
    /// `[assumption]` 250 ms, the owner's starting value.
    /// SPEC NOTE: run logs of 2026-11-14 show system tap-clicks after touches of 201 ms and 250 ms
    /// (and none after still touches of 274-290 ms). A touch near 250 ms can therefore both release-commit and
    /// tap-click. While the HUD stays open the second is inert (one touch commits once); after a leaf fires the gate is
    /// closed, so that click reaches the app behind. Raising this above the longest tap-click (about 300 ms) removes it.
    public var holdCommit: Double = 0.250

    public init() {}

    /// The values the spec states today.
    public static let m1 = Timing()

    /// Two times are "the same moment" within this (1 µs). Times arrive as Double seconds; a deadline computed as
    /// `openedAt + dwell` must count as reached by a timer stamped at exactly that moment.
    public static let epsilon: Double = 1e-6

    /// 11 §5: dwell = p95 of the owner's open-to-first-commit time on the fast path + 50 ms, clamped to 350–900 ms.
    public static func dwell(fromFastPathP95 p95: Double) -> Double {
        min(max(p95 + 0.050, 0.350), 0.900)
    }

    // MARK: Watchdog limits (13 §5). Enforced by the Input thread (Platform), never by the reducer.

    /// Main must acknowledge an open within this, or Input closes the gate itself (13 §5 row 1).
    public static let ackLimit: Double = 0.250
    /// A gate open longer than this is closed by Input and the pointer released (13 §5 row 2). Must exceed the
    /// longest idleClose.
    public static let gateOpenLimit: Double = 12.0
    /// Event-tap callback budget, p99 (13 §5).
    public static let tapCallbackBudgetP99: Double = 0.0005
}

/// 11 §9, the motion table (D10). Durations in seconds. No animation gates input; all are opacity or transform.
public struct Motion: Sendable, Equatable, Codable {
    public var open: Double = 0.050
    public var previewOn: Double = 0
    public var previewOff: Double = 0.060
    public var afterimage: Double = 0.090
    public var descend: Double = 0.060
    public var bloom: Double = 0.120
    /// Bloom: cards travel this far outward to rest (pt).
    public var bloomTravel: Double = 6
    public var inertPulse: Double = 0.120
    public var close: Double = 0.060

    public init() {}

    /// D10: no transition longer than this.
    public static let ceiling: Double = 0.120
    /// Bloom easing, cubic-bezier control points (x1, y1, x2, y2). Every other row is linear.
    public static let bloomEasing: [Double] = [0.2, 0, 0, 1]

    public static let standard = Motion()

    /// Reduced Motion (11 §9): no travel; every duration becomes 0 except open (50 ms).
    public static let reduced: Motion = {
        var m = Motion()
        m.previewOn = 0
        m.previewOff = 0
        m.afterimage = 0
        m.descend = 0
        m.bloom = 0
        m.bloomTravel = 0
        m.inertPulse = 0
        m.close = 0
        return m
    }()

    public var durations: [Double] { [open, previewOn, previewOff, afterimage, descend, bloom, inertPulse, close] }
}

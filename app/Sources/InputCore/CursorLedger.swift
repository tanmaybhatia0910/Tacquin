// InputCore — D13 (owner instruction 2026-11-14): the system cursor is hidden while the gate is open (the pointer is
// frozen) and shown again on every path that frees the pointer or restores state. This is the pure bookkeeping
// behind Platform.CursorVisibility: idempotent and counted, so this process never holds more hides than shows once
// anything closes. 13 §1 fail open: whatever is unknown or has failed leaves the cursor visible. Selftested.

/// Whether `run` hides the cursor, as configured at launch.
public enum CursorMode: String, Sendable, Equatable {
    /// Hiding is on: the default for `run`, `--dry` and the debug flags included.
    case on
    /// `run --keep-cursor`: never hidden.
    case keepCursor = "keep_cursor"
    /// Not configured, or the background-cursor call could not be loaded or was refused at launch: never hidden.
    case unavailable
    /// A hide failed during the run: undone at once and never tried again in this process.
    case failed
}

public enum CursorPolicy {
    /// Whether `run` tries to hide the cursor. `--dry` and the debug flags do not change it (D13: hiding is a visual
    /// change only, and every restore path, the safety timeout included, still shows it); only `--keep-cursor` does.
    public static func wantsHide(keepCursor: Bool) -> Bool { !keepCursor }
}

/// The hide count of this process. Invariants (checked by `consistent`, selftested on random sequences): `outstanding`
/// is 0 or 1, and `hides == shows + outstanding`. So after any show, hides == shows.
public struct CursorLedger: Sendable, Equatable {
    public private(set) var mode: CursorMode
    /// Hides issued and not yet undone: 0 or 1.
    public private(set) var outstanding = 0
    /// OS hides issued, and OS shows issued, over the run (summary: want equal).
    public private(set) var hides = 0
    public private(set) var shows = 0
    /// Set by a safety restore: nothing hides again in this process (mirrors Platform's safetyTripped).
    public private(set) var tripped = false
    public private(set) var failures = 0

    /// Unconfigured is `.unavailable`: a ledger nobody configured never hides.
    public init(mode: CursorMode = .unavailable) { self.mode = mode }

    /// Set once at launch. A ledger already tripped or failed keeps refusing to hide whatever is set later.
    public mutating func configure(_ m: CursorMode) {
        guard mode != .failed else { return }
        mode = m
    }

    /// Whether to issue the OS hide now. Never while one is outstanding (idempotent), never after a safety restore,
    /// never unless hiding is on. A true return counts the hide as outstanding until a show.
    public mutating func beginHide() -> Bool {
        guard mode == .on, !tripped, outstanding == 0 else { return false }
        outstanding = 1
        hides += 1
        return true
    }

    /// The OS hide just issued reported an error. Hiding stops for the rest of the run. The hide stays outstanding, so
    /// the caller's next `beginShow` issues a compensating show: in case the failed call hid it anyway, the cursor is
    /// forced visible (fail open). True the first time, so the caller logs once.
    public mutating func hideFailed() -> Bool {
        failures += 1
        let first = mode != .failed
        mode = .failed
        return first
    }

    /// How many OS shows to issue now: every outstanding hide (0 or 1). Afterwards nothing is outstanding.
    public mutating func beginShow() -> Int {
        let n = outstanding
        outstanding = 0
        shows += n
        return n
    }

    /// A safety restore: never hide again. Returns the shows to issue now, as `beginShow`.
    public mutating func trip() -> Int {
        tripped = true
        return beginShow()
    }

    public var isHidden: Bool { outstanding > 0 }

    public var consistent: Bool { (outstanding == 0 || outstanding == 1) && hides == shows + outstanding && shows >= 0 }
}

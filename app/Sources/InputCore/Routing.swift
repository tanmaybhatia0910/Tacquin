// InputCore — the gate table of 13 §4 as S7 F1 (docs/16 §2) changed it, as pure functions the Input thread calls.
//
// Active (swallowing) tap: mouse down, up and dragged, for left, right and other buttons. Nothing else.
//   gate closed: pass everything (except the up and drags of a down that was swallowed).
//   gate open:   swallow every down; a swallowed down owns its button until its up.
// Listen-only tap (enabled only while the HUD is open): a scroll closes the gate; the event has already passed through. While the
// move tap is on it decides scrolls instead (ScrollOwnership: a trackpad scroll on a wheel ring is dropped, else passed and closing).
// Keys: no tap asks for them (owner, 2026-12-29: no Input Monitoring). While the HUD is open macOS's count of key presses is compared
// with the count at the open; Escape is a key like any other, and every key reaches the app.
// design notes: a mouse-up is swallowed only if its mouse-down was.
import ShellCore

public enum MouseKind: Sendable, Equatable {
    case down, up, dragged
}

/// Which buttons have a swallowed down still waiting for its up. Button numbers 0...31 (CGEvent
/// mouseEventButtonNumber: 0 left, 1 right, 2+ other), one bit each, so other buttons never share ownership.
public struct ButtonOwnership: Sendable, Equatable {
    public private(set) var bits: UInt32 = 0
    public init() {}

    public static func valid(_ button: Int) -> Bool { button >= 0 && button < 32 }

    public func owns(_ button: Int) -> Bool {
        ButtonOwnership.valid(button) && bits & (UInt32(1) << UInt32(button)) != 0
    }

    mutating func set(_ button: Int, _ on: Bool) {
        guard ButtonOwnership.valid(button) else { return }
        let m = UInt32(1) << UInt32(button)
        bits = on ? bits | m : bits & ~m
    }

    /// After the tap was disabled (13 §5 row 3) an up may have been missed: forget every button that is no longer
    /// physically down, so a later up of a fresh, passed press is never swallowed.
    public mutating func forgetReleased(isDown: (Int) -> Bool) {
        for b in 0..<32 where owns(b) && !isDown(b) { set(b, false) }
    }

    public var any: Bool { bits != 0 }
}

public enum TapRouter {
    /// Decides one mouse event. Returns true to swallow. `gateOpen` is the Gate's phase read by the Input thread
    /// (false also when safety has tripped). Invalid button numbers always pass.
    public static func route(_ kind: MouseKind, button: Int, gateOpen: Bool, owned: inout ButtonOwnership) -> Bool {
        guard ButtonOwnership.valid(button) else { return false }
        switch kind {
        case .down:
            // A down passed while the gate is closed clears any stale ownership of its button, so its own up and
            // drags pass too (never swallow an up whose down passed).
            owned.set(button, gateOpen)
            return gateOpen
        case .dragged:
            return owned.owns(button)
        case .up:
            if owned.owns(button) {
                owned.set(button, false)
                return true
            }
            return false
        }
    }

    /// Whether the left button is dragging something once this event of it has been routed: only a drag that passed is one.
    public static func dragging(_ kind: MouseKind, swallowed: Bool) -> Bool { kind == .dragged && !swallowed }
}

/// What closed the gate from the listening side. Of a key only that one was pressed (13 §4 key privacy): which one is never known.
public enum ListenInput: Sendable, Equatable {
    case keyDown
    case scroll
}

public enum ListenRouter {
    /// macOS virtual key code of Escape (kVK_Escape), for the drop ring: the only key ever read by name.
    public static let escapeKeyCode: Int64 = 53

    /// `count`: macOS's running count of key-downs. Not equal rather than greater: it wraps round.
    public static func keyPressed(count: UInt32, atOpen: UInt32) -> Bool { count != atOpen }

    /// The reducer event for a listened input. Carries no key data.
    public static func shellEvent(_ i: ListenInput) -> ShellEvent {
        switch i {
        case .keyDown: return .otherKeyDown
        case .scroll: return .scroll
        }
    }

    /// Whether a scroll event moves anything: a nonzero line, fixed-point or pixel delta on either axis (NaN counts as
    /// moved). macOS can also send scroll events that carry only a phase. Logged per scroll close (`scroll_close`);
    /// not a filter: a scroll still closes whatever it carries.
    public static func scrollMoves(_ deltas: Double...) -> Bool { deltas.contains { $0 != 0 } }
}

/// SPEC NOTE: an opening rule docs/11 §2 and docs/13 §3 do not state (proposed text in the 2026-11-15 report).
/// A three-finger tap belongs to the HUD that was open when its first contact landed. If a scroll or key closed the
/// gate before the tap's last lift, the tap opens nothing (it used to open a new HUD at once: owner's report and
/// run log 2026-11-15, generations 2→4 and 20→22). A tie or clock slop counts as "opens nothing": nothing is swallowed.
public enum TapOwnership {
    public static func mayOpen(tapStart: Double, lastClose: Double) -> Bool { tapStart > lastClose }
}

/// docs/11 §15, owner ruling A (2026-11-26; replaces slice 3a's pair-level rule): while a wheel ring is open every trackpad
/// scroll is dropped and the HUD stays, since two fingers on the pad are the dial (their swipe is a scroll to macOS). A
/// mouse wheel (neither phase) still closes, and so does every scroll on any other ring (11 §2). Main publishes the ring-level
/// flag at the open, before the tap is enabled: the pair-level flag of slice 3a came after the pad frame, so the pair's first
/// scroll closed the ring (run log 2026-11-26 21:45, 4 of 5 opens). A dropped gesture owns the rest of it (its later phases
/// and momentum), as a swallowed down owns its up, even if the ring stops being a wheel ring meanwhile. A gesture not seen
/// starting in this open began before it: the app has its beginning, so the rest passes too and closes, as before.
/// Ownership and the phase history never outlive the open (keyed to the gate generation). `phase` and `momentum` are
/// CGScrollPhase and CGMomentumScrollPhase raw values.
public struct ScrollOwnership: Sendable, Equatable {
    public static let began: Int64 = 1, mayBegin: Int64 = 128
    /// The gate generation whose scroll gesture is being dropped; 0 = none.
    public private(set) var owner: UInt64 = 0
    var last: Int64 = 0
    /// The generation `last` was seen in: a may-begin from the last open (whose rest the tap never saw) must not make this
    /// open's began a continuation (the 21:45 log's fifth open).
    var lastGeneration: UInt64 = 0
    public init() {}

    /// Returns true to drop the scroll (the HUD stays), false to pass it (the caller closes the HUD). Never drops with the
    /// gate closed or after a safety restore (fail open).
    public mutating func drops(phase: Int64, momentum: Int64, wheelRing: Bool, gateOpen: Bool, tripped: Bool,
                               generation: UInt64) -> Bool {
        if generation != lastGeneration {
            last = 0
            lastGeneration = generation
        }
        // A new gesture: a may-begin, a began that does not follow a may-begin, or a scroll with neither phase (a mouse wheel).
        let starts = phase == Self.mayBegin || (phase == Self.began && last != Self.mayBegin) || (phase == 0 && momentum == 0)
        last = phase
        guard gateOpen, !tripped else { owner = 0; return false }
        if starts { owner = wheelRing && phase != 0 ? generation : 0 }
        if owner != generation { owner = 0 }
        return owner != 0
    }
}

/// docs/14 §7.5's fallback, built 2026-11-21 (owner: the hidden cursor still moved with the finger, woke hovers and the
/// Dock; `drift_px` read at clicks while still frozen reached 640 px). CGAssociateMouseAndMouseCursorPosition acts only for
/// the foreground app (CGRemoteOperation.h) and Tacquin never is one, so the Input thread holds the pointer itself: a second
/// active tap, mouse-moved only and on only while the HUD is open, drops every move, and each dropped move or swallowed
/// drag warps the hidden cursor back to where the open froze it.
public enum PointerHold {
    /// Whether to drop a pointer move and put the cursor back. Only with the gate open, the pointer frozen at a known point
    /// (`frozenAt` from `pack`; 0 = none) and no safety restore; anything else passes untouched.
    public static func holds(gateOpen: Bool, frozenAt: UInt64, tripped: Bool) -> Bool {
        gateOpen && frozenAt != 0 && !tripped
    }

    /// The frozen point (CG global) in one word, two Float32 bit patterns, so another thread reads it in one atomic load
    /// (Float32 keeps 0.002 px at 16 000 px). 0 means none, so a point at exactly (0, 0) is never held: the fail-open side.
    public static func pack(x: Double, y: Double) -> UInt64 {
        UInt64(Float(x).bitPattern) << 32 | UInt64(Float(y).bitPattern)
    }

    public static func unpack(_ bits: UInt64) -> (x: Double, y: Double) {
        (Double(Float(bitPattern: UInt32(truncatingIfNeeded: bits >> 32))), Double(Float(bitPattern: UInt32(truncatingIfNeeded: bits))))
    }
}

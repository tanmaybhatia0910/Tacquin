// Platform — 13 §5 "pointer freeze and release ... idempotent". Dissociates the cursor from the mouse so the
// pointer does not move while the HUD reads the pad (D8). Called from Main on open and close and from Input when
// it closes the gate itself. Registered with Safety, so every exit path re-associates it.
// D13: the system cursor is hidden with the freeze and shown with every release (CursorVisibility), so every path
// that frees the pointer also makes the cursor visible again.
// 2026-11-21: the dissociation alone does not hold the cursor (it acts only for the foreground app, CGRemoteOperation.h),
// so freeze() also records the point the Input thread warps the hidden cursor back to (InputCore.PointerHold).
import CoreGraphics
import InputCore
import Synchronization

public enum PointerFreeze {
    /// Idempotent. Returns whether this call froze it.
    @discardableResult
    public static func freeze() -> Bool {
        if safetyTripped.load(ordering: .acquiring) { return false }   // never freeze after a safety restore
        guard !safetyDissociated.exchange(true, ordering: .sequentiallyConsistent) else { return false }
        safetyFrozenAt.store(cursorCG().map { PointerHold.pack(x: $0.x, y: $0.y) } ?? 0, ordering: .releasing)
        _ = CGAssociateMouseAndMouseCursorPosition(0)
        CursorVisibility.hide()       // D13: a no-op under --keep-cursor or when unavailable; never fails the freeze
        return true
    }

    /// Idempotent, any thread, never waits. Returns whether this call released it. The cursor is shown whether or not
    /// this call released the pointer, so a hide that outlived its freeze is undone too (the pointer goes first).
    @discardableResult
    public static func release() -> Bool {
        safetyFrozenAt.store(0, ordering: .sequentiallyConsistent)   // first: no warp-back once a release has begun
        let mine = safetyDissociated.exchange(false, ordering: .sequentiallyConsistent)
        if mine { _ = CGAssociateMouseAndMouseCursorPosition(1) }
        CursorVisibility.show()
        return mine
    }

    public static var isFrozen: Bool { safetyDissociated.load(ordering: .acquiring) }

    /// Where freeze() found the cursor, while frozen at a known point: the Input thread's warp-back target.
    public static var frozenAt: CGPoint? {
        let bits = safetyFrozenAt.load(ordering: .acquiring)
        guard bits != 0 else { return nil }
        let p = PointerHold.unpack(bits)
        return CGPoint(x: p.x, y: p.y)
    }

    /// Frozen, or the cursor hidden: either one with the gate closed is the backstop's to undo (Watchdog).
    public static var isHeld: Bool { isFrozen || CursorVisibility.isHidden }

    /// Cursor position in CG global space (origin top-left of the primary display), for the drift check.
    public static func cursorCG() -> CGPoint? { CGEvent(source: nil)?.location }
}

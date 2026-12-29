// Platform — slice 8, 13 §5 row 6. The notifications (sleep, wake, lock, unlock, Space, display, app switch) are
// RunMode's (slice 2); this is the one read they lack: whether the session is locked now, for the backstop that keeps a
// missed unlock notification from leaving the trigger dead (R1, InputCore.RunConditions.lockIsStale). Read-only.
import CoreGraphics
import Foundation

public enum Lifecycle {
    /// true: the screen is locked or this session is not on the console; false: unlocked and on the console;
    /// nil: unreadable. `CGSSessionScreenIsLocked` is an undocumented key, absent when unlocked `[assumption]`; a
    /// wrong reading only ends a lock early (the behaviour before slice 8), never keeps the trigger off.
    public static func sessionLocked() -> Bool? {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any],
              let onConsole = (d[kCGSessionOnConsoleKey] as? NSNumber)?.boolValue else { return nil }
        let locked = (d["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false
        return locked || !onConsole
    }
}

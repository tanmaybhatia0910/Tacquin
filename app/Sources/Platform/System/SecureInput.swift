// Platform — 13 §5 row 9 (S7 F1, docs/16 §2 change 3): Secure Event Input is on (`IsSecureEventInputEnabled()`,
// polled by Main every 1 s and on every app activation, cached in an atomic). While it is on the recogniser is
// disarmed, as Pause: a tap may then see no key events, so typing could not close the HUD and a palm click could
// send the rest of a password to whatever app came forward.
import Carbon
import Synchronization

public enum SecureInput {
    private static let cached = Atomic<Bool>(false)

    /// Main thread: reads the system flag and caches it. Returns the new value.
    @discardableResult
    public static func refresh() -> Bool {
        let on = IsSecureEventInputEnabled()
        cached.store(on, ordering: .releasing)
        return on
    }

    /// Any thread: the last value read by `refresh()`.
    public static var isOn: Bool { cached.load(ordering: .acquiring) }
}

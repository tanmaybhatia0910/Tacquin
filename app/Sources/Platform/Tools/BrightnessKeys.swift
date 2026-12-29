// Platform — the display's brightness by the Mac's own brightness keys (owner, 2026-12-29: the one exception to "Tacquin sends no
// keys"; macOS has no public way to set it on Apple silicon). These two keys and no others; reached only from an edge slide, as
// EdgeVolume is, and OWNER ONLY at run time.
import AppKit

public enum BrightnessKeys {
    /// NX_KEYTYPE_BRIGHTNESS_UP and _DOWN (IOKit hidsystem/ev_keymap.h).
    static let up = 2, down = 3

    /// What a media-key event carries (IOLLEvent.h, NX_SUBTYPE_AUX_CONTROL_BUTTONS): the key, then pressed (0xA) or let go (0xB).
    public static func data(up: Bool, pressed: Bool) -> Int { (up ? Self.up : Self.down) << 16 | (pressed ? 0xA : 0xB) << 8 }

    /// One press a step, up positive, each a 16th as on the keyboard. With a modifier held the keys mean something else (Option opens
    /// Displays settings): nothing.
    @MainActor static func press(_ steps: Int) {
        guard NSEvent.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return }
        for _ in 0..<min(abs(max(steps, -16)), 16) {
            for pressed in [true, false] {
                NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: pressed ? 0xA00 : 0xB00), timestamp: 0, windowNumber: 0,
                                   context: nil, subtype: 8, data1: data(up: steps > 0, pressed: pressed), data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
            }
        }
    }
}

// ShellCore — the haptic tick's one decision (owner's request, 2026-12-27): a tick when what a click or a release would pick
// becomes something else: another live item under the finger, or another menu on the dial. Pure; the HUD asks AppKit for the tick.

public enum LitItem: Equatable, Sendable {
    /// The live item that is lit: its ring and its place on it.
    case slot(Level, Int)
    /// The dial's menu, by its place.
    case menu(Int)

    /// nil when nothing live is lit (`SlotView.lit` is only ever a live slot).
    public init?(_ m: RingModel?, level: Level?) {
        if let d = m?.dial { self = .menu(d.index); return }
        guard let s = m?.litSector, let level else { return nil }
        self = .slot(level, s)
    }

    /// Going dark is silent; lighting the same item again after that ticks again.
    public static func ticks(from old: LitItem?, to new: LitItem?) -> Bool { new != nil && new != old }
}

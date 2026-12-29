// Platform — the Gate of 13 §3 and §4: the only state the Input thread consults to swallow or pass.
// Writers: Touch opens (in the same call that recognises the tap); Main and Input close. Main acknowledges.
// Readers: Input (routing, watchdog), Main (guards). Atomics only; no locks; nothing here can block.
import InputCore
import Synchronization

public final class Gate: @unchecked Sendable {
    private let phase = Atomic<Bool>(false)
    private let gen = Atomic<UInt64>(0)
    private let openedBits = Atomic<UInt64>(0)       // Double seconds, bit pattern
    private let ackedGen = Atomic<UInt64>(0)         // generation Main acknowledged (0 = none)
    private let lastAckBits = Atomic<UInt64>(0)      // Double seconds, bit pattern
    private let closedBits = Atomic<UInt64>(0)       // Double seconds, bit pattern: the last open -> closed change
    /// The left button is held and has moved (a drag the gate let pass). Written by Input; while it is set the Touch thread opens
    /// nothing, and Main decides what the tap was for: files may be on their way (docs/19, the drop ring).
    public let dragging = Atomic<Bool>(false)
    /// Opens refused because the gate was already open (diagnostics).
    public let opensWhileOpen = Atomic<UInt64>(0)

    public init() {}

    /// Touch thread only (serialised by the engine). Opens a new generation if the gate is closed and returns it;
    /// nil if it was already open (the tap then belongs to the open HUD: close or step back), or if the tap began at or
    /// before the last close (SPEC NOTE, `TapOwnership`: it belonged to the HUD that closed under it). `tapStart` is on the same
    /// clock as `close()`'s stamp (MachClock); the default never refuses. Nil too in the middle of a drag, unless `midDrag`.
    @inline(__always)
    public func openIfClosed(at seconds: Double, tapStart: Double = .infinity, midDrag: Bool = false) -> UInt64? {
        if phase.load(ordering: .acquiring) {
            opensWhileOpen.add(1, ordering: .relaxed)
            return nil
        }
        guard midDrag || !dragging.load(ordering: .acquiring) else { return nil }
        guard TapOwnership.mayOpen(tapStart: tapStart, lastClose: closedAt) else { return nil }
        let g = gen.load(ordering: .relaxed) &+ 1
        openedBits.store(seconds.bitPattern, ordering: .relaxed)
        lastAckBits.store(0, ordering: .relaxed)
        gen.store(g, ordering: .relaxed)
        phase.store(true, ordering: .releasing)       // publishes the fields above to readers that see it open
        return g
    }

    /// Any thread. Idempotent. Returns whether it was open.
    @discardableResult
    public func close() -> Bool {
        let was = phase.exchange(false, ordering: .acquiringAndReleasing)
        // Only a real open -> closed change moves the stamp (Main's later closeGate after Input's close does not).
        if was { closedBits.store(MachClock.now().bitPattern, ordering: .releasing) }
        return was
    }

    /// Closes only if `generation` is still the open one (the watchdog's close). A race with a newer open can only
    /// close that newer gate too, which is the fail-open direction.
    @discardableResult
    public func close(generation g: UInt64) -> Bool {
        guard gen.load(ordering: .acquiring) == g else { return false }
        return close()
    }

    /// Main: acknowledges (or re-acknowledges) generation `g` at time `seconds`. Ignored unless `g` is open.
    @discardableResult
    public func acknowledge(generation g: UInt64, at seconds: Double) -> Bool {
        guard phase.load(ordering: .acquiring), gen.load(ordering: .acquiring) == g else { return false }
        lastAckBits.store(seconds.bitPattern, ordering: .relaxed)
        ackedGen.store(g, ordering: .releasing)
        return true
    }

    public var isOpen: Bool { phase.load(ordering: .acquiring) }

    public func isOpen(generation g: UInt64) -> Bool {
        phase.load(ordering: .acquiring) && gen.load(ordering: .acquiring) == g
    }

    public var generation: UInt64 { gen.load(ordering: .acquiring) }

    public var openedAt: Double { Double(bitPattern: openedBits.load(ordering: .acquiring)) }

    /// When the gate last went from open to closed (MachClock seconds; 0 before the first close).
    public var closedAt: Double { Double(bitPattern: closedBits.load(ordering: .acquiring)) }

    /// A reading for WatchdogRules.
    public var view: GateView {
        let open = phase.load(ordering: .acquiring)
        let g = gen.load(ordering: .acquiring)
        let acked = ackedGen.load(ordering: .acquiring) == g
        return GateView(open: open, generation: g, openedAt: Double(bitPattern: openedBits.load(ordering: .relaxed)),
                        acked: acked, lastAckAt: Double(bitPattern: lastAckBits.load(ordering: .relaxed)))
    }
}

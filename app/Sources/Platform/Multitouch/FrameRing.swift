// Platform — the shared ring of 13 §3: "fixed-size single-writer ring with a sequence check; readers retry, never
// block the writer". The Touch thread publishes one PadFrameState per frame; the Input thread reads the newest
// state at or before a mouse-down; Main reads the newest for pad updates. Plus two single-producer,
// single-consumer rings from Touch to Main (fires, lifts). All storage is allocated once, at init.
import InputCore
import Synchronization

final class SeqCell: @unchecked Sendable {
    let seq = Atomic<UInt64>(0)
}

public final class FrameRing: @unchecked Sendable {
    public static let slotCount = 16
    private let cells: [SeqCell]
    private let payload: UnsafeMutablePointer<PadFrameState>
    /// Number of states published so far.
    private let head = Atomic<UInt64>(0)

    public init() {
        cells = (0..<FrameRing.slotCount).map { _ in SeqCell() }
        payload = UnsafeMutablePointer<PadFrameState>.allocate(capacity: FrameRing.slotCount)
        payload.initialize(repeating: .blank, count: FrameRing.slotCount)
    }

    deinit { payload.deallocate() }

    /// Writer side: the Touch thread only, serialised by the engine. Never blocks, never allocates.
    @inline(__always)
    public func publish(_ s: PadFrameState) {
        let h = head.load(ordering: .relaxed)
        let i = Int(h % UInt64(FrameRing.slotCount))
        let cell = cells[i]
        let v = cell.seq.load(ordering: .relaxed)
        cell.seq.store(v &+ 1, ordering: .relaxed)          // odd: being written
        atomicMemoryFence(ordering: .releasing)
        payload[i] = s
        cell.seq.store(v &+ 2, ordering: .releasing)        // even: stable
        head.store(h &+ 1, ordering: .releasing)
    }

    /// Reader side, any thread. The newest state whose arrival is at or before `t` (any state if `t` is nil), or nil
    /// if none is found or no consistent read was possible in a few retries. Callers treat nil as "no pad data",
    /// which makes a click inert (the safe direction).
    public func read(atOrBefore t: Double? = nil) -> PadFrameState? {
        for _ in 0..<4 {
            let h = head.load(ordering: .acquiring)
            if h == 0 { return nil }
            let depth = min(h, UInt64(FrameRing.slotCount - 1))   // never the slot the writer laps into next
            var k: UInt64 = 0
            var torn = false
            while k < depth {
                let n = h &- 1 &- k                                // publication number wanted
                let i = Int(n % UInt64(FrameRing.slotCount))
                let expected = 2 &* (n / UInt64(FrameRing.slotCount) &+ 1)
                let cell = cells[i]
                let s1 = cell.seq.load(ordering: .acquiring)
                if s1 != expected { torn = true; break }
                let copy = payload[i]
                atomicMemoryFence(ordering: .acquiring)
                let s2 = cell.seq.load(ordering: .relaxed)
                if s1 != s2 { torn = true; break }
                if t == nil || copy.arrival <= t! { return copy }
                k &+= 1
            }
            if !torn { return nil }
        }
        return nil
    }
}

/// Single producer, single consumer, preallocated. The producer never blocks or allocates; a full ring drops.
public final class SPSCRing<Element: BitwiseCopyable>: @unchecked Sendable {
    public let capacity: Int
    private let buf: UnsafeMutablePointer<Element>
    private let head = Atomic<UInt64>(0)
    private let tail = Atomic<UInt64>(0)
    public let dropped = Atomic<UInt64>(0)

    public init(capacity: Int, blank: Element) {
        self.capacity = capacity
        buf = UnsafeMutablePointer<Element>.allocate(capacity: capacity)
        buf.initialize(repeating: blank, count: capacity)
    }

    deinit { buf.deallocate() }

    @inline(__always) public func push(_ e: Element) {
        let h = head.load(ordering: .relaxed)
        let t = tail.load(ordering: .acquiring)
        if h &- t >= UInt64(capacity) {
            dropped.add(1, ordering: .relaxed)
            return
        }
        buf[Int(h % UInt64(capacity))] = e
        head.store(h &+ 1, ordering: .releasing)
    }

    /// Consumer side (one thread only).
    public func drain(_ body: (Element) -> Void) {
        let t = tail.load(ordering: .relaxed)
        let h = head.load(ordering: .acquiring)
        var s = t
        while s < h {
            body(buf[Int(s % UInt64(capacity))])
            s &+= 1
        }
        tail.store(h, ordering: .releasing)
    }
}

/// One recogniser fire, stamped on the Touch thread. Plain data.
public struct TouchFire: Sendable, BitwiseCopyable {
    public var device: Int32
    /// Callback arrival of the deciding frame (seconds).
    public var arrival: Double
    /// This fire opened the gate (run mode); false if the gate was already open, the recogniser disarmed, or observe.
    public var openedGate: Bool
    /// The gate generation it opened, or the current one.
    public var generation: UInt64
    /// The recogniser was disarmed (no tap, no grant, Secure Event Input, safety tripped): the gate stayed closed.
    public var disarmed: Bool
    /// The gate was closed and stayed closed: the tap began before its last close (`TapOwnership`, a mid-tap scroll).
    public var stale: Bool
    /// The gate stayed closed because the left button was dragging something: Main decides (RunMode.fire).
    public var midDrag: Bool
    /// When the tap began, on the arrival clock.
    public var start: Double
    public init(device: Int32, arrival: Double, openedGate: Bool, generation: UInt64, disarmed: Bool, stale: Bool = false, midDrag: Bool = false,
                start: Double = 0) {
        self.device = device; self.arrival = arrival; self.openedGate = openedGate; self.generation = generation
        self.disarmed = disarmed; self.stale = stale; self.midDrag = midDrag; self.start = start
    }
    public static let blank = TouchFire(device: -1, arrival: 0, openedGate: false, generation: 0, disarmed: false)
}

// InputCore — per-contact lifecycle on the Touch thread: when each contact touched down (callback arrival time),
// how far it travelled, and the most recently lifted contact. PURE: no clock reads, no OS calls, no allocation per
// frame (fixed-capacity storage). Time arrives as the frame's callback arrival, in seconds; frame timestamps are not
// used because they do not share the system clock (design notes).
import TapCore

/// One down contact as published to the Input and Main threads. Plain data.
public struct PadContact: Sendable, Equatable, BitwiseCopyable {
    public var id: Int32
    /// mm, pad origin bottom-left, y up (TapCore's frame).
    public var xMM: Float
    public var yMM: Float
    /// Arrival time of the first frame this contact was down in (seconds, the Main/Input clock).
    public var downAt: Double
    /// Greatest distance from its first position (mm).
    public var travelMM: Float
    /// S5 §4 resting rule, from the recogniser's ContactTracker.
    public var resting: Bool

    public init(id: Int32, xMM: Float, yMM: Float, downAt: Double, travelMM: Float, resting: Bool) {
        self.id = id; self.xMM = xMM; self.yMM = yMM; self.downAt = downAt; self.travelMM = travelMM; self.resting = resting
    }
    public static let empty = PadContact(id: -1, xMM: 0, yMM: 0, downAt: 0, travelMM: 0, resting: false)
}

/// A contact that lifted: its last position while down, when it touched down and when it lifted (arrival times).
public struct PadLift: Sendable, Equatable, BitwiseCopyable {
    public var device: Int32
    public var id: Int32
    public var xMM: Float
    public var yMM: Float
    public var downAt: Double
    public var liftedAt: Double
    public var travelMM: Float

    public init(device: Int32, id: Int32, xMM: Float, yMM: Float, downAt: Double, liftedAt: Double, travelMM: Float) {
        self.device = device; self.id = id; self.xMM = xMM; self.yMM = yMM
        self.downAt = downAt; self.liftedAt = liftedAt; self.travelMM = travelMM
    }
    public static let empty = PadLift(device: -1, id: -1, xMM: 0, yMM: 0, downAt: 0, liftedAt: 0, travelMM: 0)
    public var duration: Double { liftedAt - downAt }
}

/// The pad after one frame of one device. Fixed size, so publishing it never allocates.
public struct PadFrameState: Sendable, BitwiseCopyable {
    public static let capacity = 16
    /// Callback arrival of the frame (seconds).
    public var arrival: Double
    public var device: Int32
    /// Down contacts stored (resting included).
    public private(set) var count: Int = 0
    /// More contacts were down than `capacity`. Readers treat the frame as unreadable (inert, conservative).
    public var overflow: Bool = false
    public var hasLift: Bool = false
    /// The most recently lifted contact of this device, if any (any age; readers apply their own windows).
    public var lastLift: PadLift = .empty
    @usableFromInline var storage = InlineArray<16, PadContact>(repeating: .empty)

    public init(arrival: Double, device: Int32) {
        self.arrival = arrival
        self.device = device
    }

    public mutating func append(_ c: PadContact) {
        if count < PadFrameState.capacity {
            storage[count] = c
            count += 1
        } else {
            overflow = true
        }
    }

    public subscript(i: Int) -> PadContact {
        precondition(i >= 0 && i < count, "PadFrameState index out of range")
        return storage[i]
    }

    public static let blank = PadFrameState(arrival: 0, device: -1)
}

/// Tracks one device's contacts across frames. One instance per device, used only by the Touch thread.
public struct ContactLog {
    struct Track: BitwiseCopyable {
        var id: Int32 = -1
        var inUse = false
        var firstX: Float = 0, firstY: Float = 0
        var lastX: Float = 0, lastY: Float = 0
        var downAt = 0.0
        var travel: Float = 0
        var seenGen: UInt32 = 0
    }

    private var tracks = InlineArray<16, Track>(repeating: Track())
    private var gen: UInt32 = 0
    private var lift: PadLift = .empty
    private var hasLift = false
    public let device: Int32

    public init(device: Int32) { self.device = device }

    /// Forgets everything (wake reset): contacts already on the pad then count as new.
    public mutating func reset() {
        for i in 0..<16 { tracks[i] = Track() }
        gen = 0
        hasLift = false
        lift = .empty
    }

    /// Applies one frame. `resting` answers the S5 §4 rule for a contact id (the recogniser's tracker, already
    /// updated with this frame). `onLift` is called once per contact that lifted in this frame (not escaping, so
    /// no allocation). Returns the state to publish.
    public mutating func update(_ frame: Frame, arrival: Double, resting: (Int32) -> Bool,
                                onLift: (PadLift) -> Void) -> PadFrameState {
        gen &+= 1
        var out = PadFrameState(arrival: arrival, device: device)
        if frame.overflow { out.overflow = true }
        for i in 0..<frame.count {
            let c = frame[i]
            guard c.down else { continue }
            var k = index(of: c.id)
            if k < 0 {
                k = free()
                if k < 0 {
                    out.overflow = true   // untracked contact: the frame is unreadable
                    continue
                }
                tracks[k] = Track(id: c.id, inUse: true, firstX: c.xMM, firstY: c.yMM, lastX: c.xMM, lastY: c.yMM,
                                  downAt: arrival, travel: 0, seenGen: gen)
            }
            var t = tracks[k]
            t.lastX = c.xMM
            t.lastY = c.yMM
            let dx = c.xMM - t.firstX, dy = c.yMM - t.firstY
            t.travel = max(t.travel, (dx * dx + dy * dy).squareRoot())
            t.seenGen = gen
            tracks[k] = t
            out.append(PadContact(id: t.id, xMM: t.lastX, yMM: t.lastY, downAt: t.downAt, travelMM: t.travel,
                                  resting: resting(t.id)))
        }
        // A track not down in this frame has lifted, at this frame's arrival. If several lift together, the one
        // that touched down last is "the most recently lifted" (deterministic tie-break).
        for k in 0..<16 where tracks[k].inUse && tracks[k].seenGen != gen {
            let t = tracks[k]
            let l = PadLift(device: device, id: t.id, xMM: t.lastX, yMM: t.lastY, downAt: t.downAt, liftedAt: arrival,
                            travelMM: t.travel)
            onLift(l)
            if !hasLift || l.liftedAt > lift.liftedAt || (l.liftedAt == lift.liftedAt && l.downAt >= lift.downAt) {
                lift = l
                hasLift = true
            }
            tracks[k] = Track()
        }
        out.hasLift = hasLift
        out.lastLift = lift
        return out
    }

    private func index(of id: Int32) -> Int {
        for k in 0..<16 where tracks[k].inUse && tracks[k].id == id { return k }
        return -1
    }

    private func free() -> Int {
        for k in 0..<16 where !tracks[k].inUse { return k }
        return -1
    }
}

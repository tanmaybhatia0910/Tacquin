// TapCore — the three-finger-tap recogniser (spec §4) and its §5 variants.
// State machine: IDLE -> GATHER -> HELD -> LIFTING -> FIRED (refractory) -> IDLE; any broken rule -> IDLE.
// Pure and allocation-free per frame: fixed-capacity storage only, time comes in through frames.

// MARK: - Events

public enum RejectReason: String, Sendable, CaseIterable {
    /// A contact beyond `peakContacts` became active while the candidate was open.
    case tooManyContacts
    /// The frame carried more contacts than `Frame.capacity`.
    case overflow
    /// The peak contacts were not all down within `onsetWindow` of the first.
    case onsetTimeout
    /// A candidate contact lifted before all peak contacts were down.
    case liftBeforePeak
    /// A candidate contact lifted and came down again with the same identifier.
    case reland
    case spreadTooSmall
    case spreadTooLarge
    /// One contact moved more than `maxTravel` from its own first position.
    case travel
    case centroidTravel
    /// First down to last lift exceeded `maxDuration`.
    case tooLong
    /// Fewer than `minDurationFrames` frames with all peak contacts down together.
    case tooShort
    /// First lift to last lift exceeded `liftWindow`.
    case liftWindow
    /// Hold variant only: a lift before `holdAt`.
    case liftBeforeHold
    /// Candidate older than `staleCandidate`.
    case stale
}

public enum TapEventKind: Sendable, Equatable {
    case fire
    case reject(RejectReason)
}

/// One recogniser decision with the candidate's measurements (near-misses are the tuning data, §4).
/// Values not reached yet are -1.
public struct TapEvent: Sendable, Equatable {
    public var kind: TapEventKind
    /// Timestamp of the deciding frame. For a tap fire this is t_lift, the frame where the last contact lifted.
    public var t: Double
    public var tFirstDown: Double
    /// Centroid of the candidate contacts' last down positions (mm).
    public var centroidX: Double
    public var centroidY: Double
    /// Distinct active contacts that joined the candidate.
    public var contacts: Int
    /// Last first-down minus first first-down (s).
    public var onset: Double
    /// t - tFirstDown (s).
    public var duration: Double
    /// Last lift minus first lift so far (s); -1 before any lift.
    public var liftSpread: Double
    /// Greatest per-contact travel (mm).
    public var travel: Double
    public var centroidTravel: Double
    public var spreadMin: Double
    public var spreadMax: Double
    /// Frames with all peak contacts down together.
    public var heldFrames: Int

    public init(kind: TapEventKind, t: Double, tFirstDown: Double, centroidX: Double, centroidY: Double, contacts: Int,
                onset: Double, duration: Double, liftSpread: Double, travel: Double, centroidTravel: Double,
                spreadMin: Double, spreadMax: Double, heldFrames: Int) {
        self.kind = kind
        self.t = t
        self.tFirstDown = tFirstDown
        self.centroidX = centroidX
        self.centroidY = centroidY
        self.contacts = contacts
        self.onset = onset
        self.duration = duration
        self.liftSpread = liftSpread
        self.travel = travel
        self.centroidTravel = centroidTravel
        self.spreadMin = spreadMin
        self.spreadMax = spreadMax
        self.heldFrames = heldFrames
    }

    public var isFire: Bool { kind == .fire }
    public var rejectReason: RejectReason? {
        if case .reject(let r) = kind { return r }
        return nil
    }
}

// MARK: - Contact tracker (the §4 resting rule)

/// Tracks contacts across frames to decide which are *resting* (spec §4): down at least `restMinDown`
/// and moved under `restMaxMove` in the last `restWindow`.
///
/// Reading chosen for "moved under 1 mm in the last 200 ms" (the spec does not define it further):
/// every position sampled in the last `restWindow`, plus the last sample at or before the window's start,
/// lies strictly within `restMaxMove` of the current position. If the stored history does not reach back
/// to the window's start, the contact is NOT resting (conservative: unknown counts as active).
public final class ContactTracker {
    public static let slotCount = 16
    static let historyLength = 64

    struct Slot {
        var id: Int32 = -1
        var inUse = false
        var firstDownT = 0.0
        var head = 0      // next write index in this slot's history
        var n = 0         // samples stored
        var seenGen: UInt32 = 0
        var resting = false
    }

    struct Sample {
        var t = 0.0
        var x: Float = 0
        var y: Float = 0
    }

    private var slots = InlineArray<16, Slot>(repeating: Slot())
    private var history = InlineArray<1024, Sample>(repeating: Sample())   // 16 slots x 64 samples
    private var gen: UInt32 = 0
    public let restMinDown: Double
    public let restWindow: Double
    public let restMaxMove: Double

    public init(restMinDown: Double, restWindow: Double, restMaxMove: Double) {
        self.restMinDown = restMinDown
        self.restWindow = restWindow
        self.restMaxMove = restMaxMove
    }

    public convenience init(params: Params) {
        self.init(restMinDown: params.restMinDown, restWindow: params.restWindow, restMaxMove: params.restMaxMove)
    }

    /// Forgets every contact. A contact already on the pad is then treated as new (down time restarts).
    public func reset() {
        for i in 0..<ContactTracker.slotCount { slots[i] = Slot() }
        gen = 0
    }

    public func update(_ frame: Frame) {
        gen &+= 1
        let t = frame.timestamp
        for i in 0..<frame.count {
            let c = frame[i]
            guard c.down else { continue }
            var s = slotIndex(of: c.id)
            if s < 0 {
                s = freeSlot()
                if s < 0 { continue }   // untracked: isResting returns false (treated as active)
                slots[s] = Slot(id: c.id, inUse: true, firstDownT: t, head: 0, n: 0, seenGen: 0, resting: false)
            }
            let base = s * ContactTracker.historyLength
            history[base + slots[s].head] = Sample(t: t, x: c.xMM, y: c.yMM)
            slots[s].head = (slots[s].head + 1) % ContactTracker.historyLength
            slots[s].n = min(slots[s].n + 1, ContactTracker.historyLength)
            slots[s].seenGen = gen
        }
        // A contact not down in this frame has lifted (or vanished): its life is over.
        for s in 0..<ContactTracker.slotCount where slots[s].inUse && slots[s].seenGen != gen {
            slots[s] = Slot()
        }
        for s in 0..<ContactTracker.slotCount where slots[s].inUse {
            slots[s].resting = computeResting(slot: s, now: t)
        }
    }

    public func isResting(_ id: Int32) -> Bool {
        let s = slotIndex(of: id)
        return s >= 0 ? slots[s].resting : false
    }

    public func firstDownTime(_ id: Int32) -> Double? {
        let s = slotIndex(of: id)
        return s >= 0 ? slots[s].firstDownT : nil
    }

    private func slotIndex(of id: Int32) -> Int {
        for s in 0..<ContactTracker.slotCount where slots[s].inUse && slots[s].id == id { return s }
        return -1
    }

    private func freeSlot() -> Int {
        for s in 0..<ContactTracker.slotCount where !slots[s].inUse { return s }
        return -1
    }

    private func computeResting(slot s: Int, now t: Double) -> Bool {
        let slot = slots[s]
        guard t - slot.firstDownT >= restMinDown, slot.n > 0 else { return false }
        let base = s * ContactTracker.historyLength
        let newest = (slot.head - 1 + ContactTracker.historyLength) % ContactTracker.historyLength
        let cur = history[base + newest]
        let windowStart = t - restWindow
        for k in 0..<slot.n {
            let idx = (newest - k + ContactTracker.historyLength) % ContactTracker.historyLength
            let sample = history[base + idx]
            let dx = Double(sample.x - cur.x), dy = Double(sample.y - cur.y)
            if (dx * dx + dy * dy).squareRoot() >= restMaxMove { return false }
            if sample.t <= windowStart { return true }   // history reaches the window start
        }
        return false   // history too short to cover the window: not resting
    }
}

// MARK: - Recogniser

/// One narrow recogniser. `feed` returns at most one event per frame (a fire or a rejection).
public final class TapRecognizer {
    public let params: Params
    public let tracker: ContactTracker

    enum Phase { case idle, gather, held, lifting, refractory }

    struct Candidate {
        var id: Int32 = -1
        var firstT = 0.0
        var fx = 0.0, fy = 0.0   // first position
        var lx = 0.0, ly = 0.0   // last down position
        var travel = 0.0
        var down = false
        var liftT = -1.0
    }

    private(set) var phase: Phase = .idle
    /// The previous frame had no active contacts. False at start and after `reset()`: until a frame with
    /// no active contacts is seen we cannot know the pad was empty, so no candidate may start.
    private var prevActiveZero = false
    private var refractoryUntil = 0.0

    private var cand = InlineArray<8, Candidate>(repeating: Candidate())
    private var nCand = 0
    private var startT = 0.0
    private var firstLiftT = -1.0
    private var heldFrames = 0
    private var onsetV = 0.0
    private var travelV = 0.0
    private var centroidTravelV = 0.0
    private var spreadMinV = -1.0
    private var spreadMaxV = -1.0

    public init(params: Params) {
        precondition(params.peakContacts >= 1 && params.peakContacts <= 7, "peakContacts must be 1...7")
        self.params = params
        self.tracker = ContactTracker(params: params)
    }

    /// Forces IDLE (spec §4 Reset, used after wake): forgets the candidate and all contact history.
    public func reset() {
        phase = .idle
        prevActiveZero = false
        refractoryUntil = 0
        nCand = 0
        tracker.reset()
    }

    public var isIdle: Bool { phase == .idle }

    public func feed(_ frame: Frame) -> TapEvent? {
        tracker.update(frame)
        let t = frame.timestamp

        var activeCount = 0
        for i in 0..<frame.count {
            let c = frame[i]
            if c.down && !tracker.isResting(c.id) { activeCount += 1 }
        }
        if frame.overflow { activeCount += 1 }   // unseen contacts count as active (conservative)

        var event: TapEvent? = nil
        if phase == .refractory && t >= refractoryUntil { phase = .idle }

        switch phase {
        case .idle:
            if prevActiveZero && activeCount > 0 && (!params.requireOption || frame.optionDown) {
                event = start(frame, t)
            }
        case .gather, .held, .lifting:
            event = step(frame, t)
        case .refractory:
            break
        }

        prevActiveZero = (activeCount == 0)
        return event
    }

    // MARK: Candidate lifecycle

    private func start(_ frame: Frame, _ t: Double) -> TapEvent? {
        nCand = 0
        startT = t
        firstLiftT = -1
        heldFrames = 0
        onsetV = 0
        travelV = 0
        centroidTravelV = 0
        spreadMinV = -1
        spreadMaxV = -1
        phase = .gather
        return step(frame, t)
    }

    private func step(_ frame: Frame, _ t: Double) -> TapEvent? {
        if t - startT > params.staleCandidate { return reject(.stale, t) }
        if frame.overflow { return reject(.overflow, t) }

        // New active contacts join the candidate; one more than peak rejects.
        for i in 0..<frame.count {
            let c = frame[i]
            guard c.down, !tracker.isResting(c.id) else { continue }
            if let k = candidateIndex(c.id) {
                if !cand[k].down { return reject(.reland, t) }
            } else {
                if nCand >= params.peakContacts { return reject(.tooManyContacts, t) }
                let x = Double(c.xMM), y = Double(c.yMM)
                cand[nCand] = Candidate(id: c.id, firstT: t, fx: x, fy: y, lx: x, ly: y, travel: 0, down: true, liftT: -1)
                nCand += 1
            }
        }

        // Update candidate contacts: position and travel while down, lift time when they leave.
        var downCount = 0
        for k in 0..<nCand where cand[k].down {
            if let c = downContact(frame, cand[k].id) {
                let x = Double(c.xMM), y = Double(c.yMM)
                cand[k].lx = x
                cand[k].ly = y
                let dx = x - cand[k].fx, dy = y - cand[k].fy
                cand[k].travel = max(cand[k].travel, (dx * dx + dy * dy).squareRoot())
                travelV = max(travelV, cand[k].travel)
                downCount += 1
            } else {
                cand[k].down = false
                cand[k].liftT = t
            }
        }
        if travelV > params.maxTravel { return reject(.travel, t) }

        switch phase {
        case .gather:
            if downCount < nCand { return reject(.liftBeforePeak, t) }
            var lastFirst = startT
            for k in 0..<nCand { lastFirst = max(lastFirst, cand[k].firstT) }
            onsetV = lastFirst - startT
            if nCand == params.peakContacts {
                if onsetV > params.onsetWindow { return reject(.onsetTimeout, t) }
                computeSpread()
                if spreadMinV >= 0 && spreadMinV < params.spreadMin { return reject(.spreadTooSmall, t) }
                if spreadMaxV > params.spreadMax { return reject(.spreadTooLarge, t) }
                phase = .held
                heldFrames = 1
            } else if t - startT > params.onsetWindow {
                return reject(.onsetTimeout, t)
            }
        case .held:
            if downCount == nCand {
                heldFrames += 1
            } else {
                if params.holdAt != nil { return reject(.liftBeforeHold, t) }
                firstLiftT = t
                phase = .lifting
            }
        case .lifting, .idle, .refractory:
            break
        }

        // Centroid travel is measured over the full set, so only once all peak contacts have landed.
        if phase == .held || phase == .lifting {
            var sx = 0.0, sy = 0.0
            for k in 0..<nCand {
                sx += cand[k].lx - cand[k].fx
                sy += cand[k].ly - cand[k].fy
            }
            let n = Double(nCand)
            centroidTravelV = ((sx / n) * (sx / n) + (sy / n) * (sy / n)).squareRoot()
            if centroidTravelV > params.maxCentroidTravel { return reject(.centroidTravel, t) }
        }

        if let holdAt = params.holdAt {
            // Hold variant: fires while down; maxDuration does not apply (it is "first down to last lift").
            if phase == .held && t - startT >= holdAt { return fire(t) }
            return nil
        }

        if phase == .lifting && downCount == 0 {
            // Fire moment: the frame where the last tap contact lifts (spec §4).
            if t - firstLiftT > params.liftWindow { return reject(.liftWindow, t) }
            if t - startT > params.maxDuration { return reject(.tooLong, t) }
            if heldFrames < params.minDurationFrames { return reject(.tooShort, t) }
            return fire(t)
        }
        if t - startT > params.maxDuration { return reject(.tooLong, t) }
        if phase == .lifting && t - firstLiftT > params.liftWindow { return reject(.liftWindow, t) }
        return nil
    }

    private func computeSpread() {
        var lo = Double.infinity, hi = 0.0
        for a in 0..<nCand {
            for b in (a + 1)..<nCand {
                let dx = cand[a].lx - cand[b].lx, dy = cand[a].ly - cand[b].ly
                let d = (dx * dx + dy * dy).squareRoot()
                lo = min(lo, d)
                hi = max(hi, d)
            }
        }
        spreadMinV = lo.isFinite ? lo : -1
        spreadMaxV = nCand > 1 ? hi : -1
    }

    private func candidateIndex(_ id: Int32) -> Int? {
        for k in 0..<nCand where cand[k].id == id { return k }
        return nil
    }

    private func downContact(_ frame: Frame, _ id: Int32) -> Contact? {
        for i in 0..<frame.count {
            let c = frame[i]
            if c.id == id && c.down { return c }
        }
        return nil
    }

    private func makeEvent(_ kind: TapEventKind, _ t: Double) -> TapEvent {
        var cx = 0.0, cy = 0.0
        for k in 0..<nCand {
            cx += cand[k].lx
            cy += cand[k].ly
        }
        if nCand > 0 {
            cx /= Double(nCand)
            cy /= Double(nCand)
        }
        var lastLift = -1.0
        for k in 0..<nCand where cand[k].liftT >= 0 { lastLift = max(lastLift, cand[k].liftT) }
        return TapEvent(
            kind: kind, t: t, tFirstDown: startT, centroidX: cx, centroidY: cy, contacts: nCand,
            onset: onsetV, duration: t - startT,
            liftSpread: firstLiftT >= 0 && lastLift >= 0 ? lastLift - firstLiftT : -1,
            travel: travelV, centroidTravel: centroidTravelV, spreadMin: spreadMinV, spreadMax: spreadMaxV,
            heldFrames: heldFrames)
    }

    private func reject(_ reason: RejectReason, _ t: Double) -> TapEvent {
        let e = makeEvent(.reject(reason), t)
        phase = .idle
        nCand = 0
        return e
    }

    private func fire(_ t: Double) -> TapEvent {
        let e = makeEvent(.fire, t)
        phase = .refractory
        refractoryUntil = t + params.refractory
        nCand = 0
        return e
    }
}

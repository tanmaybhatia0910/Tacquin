// InputCore — reading the pad for a mouse-down (11 §3.3), as the reducer's PadSnapshot and as the R16 probe the
// slice 2 canary logs (S7 F3, docs/16 §4 change 3). PURE.
import ShellCore
import TapCore

public enum PadRead {
    /// The PadSnapshot contract of ShellCore: `active` = down and not resting; `lifted` = the most recently lifted
    /// contact (the reducer applies the 500 ms window and eligibility). An overflowing frame is unreadable: no
    /// contacts at all, so the click is inert and nothing holds idleClose (conservative). `openedAt`: the open HUD's
    /// open time (nil: none), for the stationary-finger rule of `isActive`.
    public static func snapshot(_ s: PadFrameState, openedAt: Double? = nil) -> PadSnapshot {
        if s.overflow { return PadSnapshot(touching: s.count, active: []) }
        var active: [ActiveContact] = []
        for i in 0..<s.count where isActive(s[i], openedAt: openedAt) {
            let c = s[i]
            active.append(ActiveContact(id: c.id, xMM: Double(c.xMM), yMM: Double(c.yMM), downAt: c.downAt))
        }
        let l = s.hasLift ? s.lastLift : nil
        return PadSnapshot(touching: s.count, active: active,
                           lifted: l.map { LiftedContact(id: $0.id, xMM: Double($0.xMM), yMM: Double($0.yMM),
                                                         downAt: $0.downAt, liftedAt: $0.liftedAt) })
    }

    /// 11 §3.4 (owner ruling 2026-11-16): a contact that touched down at or after the open (the F3 eligibility rule) is
    /// never resting, however still; contacts down before it (the opening tap's fingers, palms, thumbs) keep S5 §4.
    // shortcut: a palm or thumb landing after the open stays active too (its clicks go ambiguous, it blocks release by
    // 11 §3.3 and pauses idleClose to the 10 s cap); tell it apart (size, travel) if the owner's logs show one.
    public static func isActive(_ c: PadContact, openedAt: Double?) -> Bool {
        !c.resting || openedAt.map { c.downAt >= $0 - Timing.epsilon } == true
    }

    /// SystemChange.systemSwipe: per-contact travel (mm, the measure TapCore's `maxTravel` uses) above which three
    /// contacts are a system swipe. Above the 4 mm a recognised three-finger tap may travel, below the 9 mm the owner's
    /// slowest logged three-finger slide reached (run-20261117-073806, gen 49).
    public static let systemSwipeMM: Float = 6

    /// True while the HUD is open when at least three contacts that touched down at or after the open (`openedAt`) have
    /// each travelled `systemSwipeMM`. An overflowing frame counts the contacts it holds (closing is the safe side).
    public static func systemSwipe(_ s: PadFrameState, openedAt: Double) -> Bool {
        var n = 0
        for i in 0..<s.count where s[i].downAt >= openedAt - Timing.epsilon && s[i].travelMM >= systemSwipeMM { n += 1 }
        return n >= 3
    }
}

/// What one mouse-down found on the pad. Logged per swallowed mouse-down (R16) and per ordinary left mouse-down
/// in `--observe` (F2). Carries no screen position, no app data and no key data.
public struct ClickProbe: Sendable, Equatable {
    public enum Contact: String, Sendable {
        /// The single active contact was down at the mouse-down (a press).
        case down
        /// No active contact; the last lifted one lifted within the window (a tap to click).
        case lifted
        /// No contact at all (or the frame was unreadable).
        case none
        /// Two or more active contacts.
        case ambiguous
    }
    public var contact: Contact
    /// The contact touched down at or after the gate opened (11 §3.3 eligibility). nil when no gate time applies
    /// (observe mode) or there is no single contact.
    public var eligible: Bool?
    /// down: mouse-down arrival minus touch-down; lifted: lift minus touch-down. Seconds.
    public var touchDuration: Double?
    public var travelMM: Double?
    /// Pad sector 0...7 of the contact; nil in the dead zone or with no contact.
    public var sector: Int?
    public var deadZone: Bool
    /// Mouse-down arrival minus the arrival of the frame read for it (seconds). nil with no frame.
    public var frameGap: Double?
    /// Identity of the contact (device, id, downAt), to match lifts that produced no click. Not a position.
    public var device: Int32?
    public var contactID: Int32?
    public var contactDownAt: Double?

    public static func probe(_ s: PadFrameState?, eventArrival: Double, gateOpenedAt: Double?, map: PadMap,
                             liftWindow: Double = Timing.m1.clickContactLiftWindow) -> ClickProbe {
        var p = ClickProbe(contact: .none, eligible: nil, touchDuration: nil, travelMM: nil, sector: nil, deadZone: false,
                           frameGap: nil, device: nil, contactID: nil, contactDownAt: nil)
        guard let s else { return p }
        p.frameGap = eventArrival - s.arrival
        if s.overflow { return p }
        var activeIdx: [Int] = []
        for i in 0..<s.count where PadRead.isActive(s[i], openedAt: gateOpenedAt) { activeIdx.append(i) }
        let x: Float, y: Float
        if activeIdx.count >= 2 {
            p.contact = .ambiguous
            return p
        } else if activeIdx.count == 1 {
            let c = s[activeIdx[0]]
            p.contact = .down
            p.touchDuration = eventArrival - c.downAt
            p.travelMM = Double(c.travelMM)
            p.contactID = c.id
            p.contactDownAt = c.downAt
            (x, y) = (c.xMM, c.yMM)
        } else if s.hasLift, eventArrival - s.lastLift.liftedAt >= -1e-6,
                  eventArrival - s.lastLift.liftedAt <= liftWindow + 1e-6 {
            let l = s.lastLift
            p.contact = .lifted
            p.touchDuration = l.duration
            p.travelMM = Double(l.travelMM)
            p.contactID = l.id
            p.contactDownAt = l.downAt
            (x, y) = (l.xMM, l.yMM)
        } else {
            return p
        }
        p.device = s.device
        if let g = gateOpenedAt, let d = p.contactDownAt { p.eligible = d >= g - 1e-6 }
        if let sec = map.sector(xMM: Double(x), yMM: Double(y)) { p.sector = sec } else { p.deadZone = true }
        return p
    }

    /// One JSON-ready line (Foundation-free values only).
    public var fields: [String: Any] {
        var d: [String: Any] = ["contact": contact.rawValue, "dead_zone": deadZone]
        if let eligible { d["eligible"] = eligible }
        if let touchDuration { d["touch_ms"] = touchDuration * 1000 }
        if let travelMM { d["travel_mm"] = travelMM }
        if let sector { d["sector"] = PadMap.sectorNames[sector] }
        if let frameGap { d["frame_gap_ms"] = frameGap * 1000 }
        return d
    }
}

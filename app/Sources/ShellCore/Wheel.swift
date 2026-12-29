// ShellCore — the menu dial (docs/11 §15; owner ruling 2026-12-27, which replaced the wheel that turned the ring's own nodes):
// two eligible fingers circling together, as one finger would, open an inner circle of 2-6 menus, each a whole ring of its own;
// going on round steps over them, and the release of both fingers opens the one reached. PURE: no Foundation, no clock. The
// reducer keeps a `Wheel` outside the coded state (`OpenHUD.wheel`) and switches the menu (`ShellReducer.followWheel`).
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Every wheel threshold, in one place.
public enum WheelParams {
    /// A pair engages (docs/11 §15 ruling 2) once it has turned this much (degrees, either way) ...
    // shortcut: tuned only from 1 recording (orbit-cw) and the logged gap/path numbers, retune from the `wheel` log records
    public static let engageDegrees = 25.0
    /// ... and its centroid has gone this far (mm) ...
    // shortcut: tuned only from 1 recording and the logged gap/path numbers, retune from the `wheel` log's path_mm
    public static let engageMM = 8.0
    /// ... and has turned at least this much per mm of that path (a circle of radius r turns 57/r): a scroll that bends 45° over
    /// 40 mm turns 1.1, the recorded orbit 3.6. A straight run before the circle counts too, so it delays engaging.
    // shortcut: tuned only from 1 recording and simulated scrolls and circles, retune from the `wheel` log's deg and path_mm
    public static let engageDegreesPerMM = 2.5
    /// ... and the shorter of the two fingers' paths is at least this share of the longer (a parked thumb's is about 0). The
    /// two paths add up to at least twice the centroid's, so with `engageMM` each finger has then moved over 5 mm.
    // shortcut: tuned only from 1 recording (its fingers' share is 0.92), retune from the `wheel` log records
    public static let engageShare = 0.5
    /// The centroid's path is read in steps of at least this (mm): finger jitter has no heading. Shorter steps read a corner in
    /// pieces that each pass for circling; longer ones make a 5 mm circle's own steps corners.
    // shortcut: tuned only from 1 recording and simulated scrolls and circles, retune from the `wheel` log records
    public static let stepMM = 2.5
    /// A change of heading above this (degrees) from one step to the next is a corner or a reversal, not circling: no turn.
    // shortcut: tuned only from simulated scrolls and circles; a circle under about 4 mm in radius is all corners
    public static let cornerDegrees = 45.0
    /// The pair's first step, which sets the heading the turn counts from, is longer (mm): fingers settle up to about 1 mm as
    /// they land, and a shorter first step pointing that way can make a straight scroll a 25° turn.
    // shortcut: tuned only from simulated landings of up to 1 mm, retune from the `wheel` log records
    public static let firstStepMM = 3.0
    /// A contact this far (mm) from the pad's corner is a broken reading: no pad is this large.
    public static let brokenMM = 300.0
    /// Another menu is reached only once the turn passes a half-step boundary by this much (point mode's 3°, 11 §3.4).
    // shortcut: tuned only from 1 recording and the logged gap/path numbers, retune from the `wheel` log records
    public static let hysteresisDegrees = 3.0
    /// One menu per this many degrees, counted from where the dial opened, however many there are (with 2 menus 360/N would be
    /// 180°).
    // shortcut: untuned guess (no recording or log of a dial turn), retune from use
    public static let stepDegrees = 45.0
    /// Owner ruling 2026-12-27: the dial offers 2-6 menus.
    public static let menus = 2...6
}

public struct Wheel: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// No pair followed.
        case idle
        /// Both touches of `pair` are down; each reading turns the wheel.
        case turning
        /// An engaged pair's first finger lifted: the menu is frozen until the other one lifts.
        case lifting
    }

    /// Why a reading ended the pair the wheel followed (App's `wheel` log record; codes only).
    public enum End: String, Sendable {
        /// Proven by its lifts, a menu named: the reducer opens it.
        case released
        /// The pair never engaged (it ended at its first lift, or by any other reading).
        case unengaged
        /// Another pair took its place (a finger lifted as a new one landed).
        case restart
        /// A contact beside the pair: a third one down, or one of the pair left with one from before the open.
        case contacts
        /// An overflowing frame (no contacts and no lift record).
        case unreadable
        /// A finger left the reading without its own lift record.
        case unproven
        /// A NaN or runaway position (off any pad).
        case broken
    }

    /// The menus the dial offers (`Wheel.menus`): how many, and the open's own among them. Under 2 it never opens.
    public let count: Int
    public let current: Int
    public private(set) var phase = Phase.idle
    /// The two touches followed, in feed order (a to b); empty while idle.
    public private(set) var pair: [ContactKey] = []
    /// The dial is open.
    public private(set) var engaged = false
    /// Steps turned since the dial opened, clockwise positive; 0 is the open's own menu.
    public private(set) var step = 0
    /// The turn at which it opened: steps count from there, so it always opens on the open's own menu.
    var base = 0.0
    /// Set by the reading that ended the followed pair; nil otherwise.
    public private(set) var end: End? = nil
    /// How far round the pair's centroid has gone since its first step, degrees clockwise (the ring's own convention),
    /// unlimited (`turn`).
    public private(set) var degrees = 0.0
    /// The centroid's path so far, mm.
    public private(set) var pathMM = 0.0
    /// Log only (nothing decides on them): the gap at the first reading (mm) and the signed peak of `degrees`.
    public private(set) var gapMM = 0.0
    public private(set) var peakDegrees = 0.0
    /// The pair's touch still down while `lifting`.
    var last: ContactKey? = nil
    /// The two fingers (a, b) where the last step ended, each one's path since the first (mm), and that step's heading.
    var from: [Point] = []
    var fingerMM = [0.0, 0.0]
    var heading: Double? = nil

    public init(count: Int, current: Int = 0) {
        self.count = count
        self.current = current
    }

    /// The menu an engaged pair's release opens, counted from the open's own and wrapping (an index of `Wheel.menus`); nil
    /// until engaged.
    public var index: Int? {
        guard engaged, count > 0 else { return nil }
        return ((current + step) % count + count) % count
    }

    func member(_ k: ContactKey) -> Bool { pair.contains { $0.same(k) } }

    /// Forgets the pair, noting why it ended if one was followed.
    mutating func reset(_ why: End? = nil) {
        let followed = phase == .turning || phase == .lifting
        self = Wheel(count: count, current: current)
        end = followed ? why : nil
    }

    /// One pad reading; `openedAt` is the open's time (S7 F3: only a pair whose contacts both landed at or after it turns the
    /// dial). Returns the menu an engaged pair's release names; nil otherwise. Only
    /// a reading of the pair's two contacts and no other turns the wheel: when one lifts the centroid jumps, and nothing
    /// reads it. A release is proven by lifts: the first finger's lift record with the other still down, then the other's
    /// lift record with nothing down (or one record with nothing down when both lift in one reading). Any other reading ends
    /// the pair with nothing opened: a new pair restarts, and a third contact, an overflowing frame (no contacts, no lift) or
    /// a broken position cancels. `end` says why.
    public mutating func feed(_ pad: PadSnapshot, openedAt: Double) -> Int? {
        func key(_ c: ActiveContact) -> ContactKey { ContactKey(id: c.id, downAt: c.downAt) }
        end = nil
        let keys = pad.active.map(key)
        let lift = pad.lifted.map { ContactKey(id: $0.id, downAt: $0.downAt) }
        if WheelParams.menus.contains(count), keys.count == 2, pad.active.allSatisfy({ $0.downAt >= openedAt - Timing.epsilon }) {
            // Checked before anything is measured: a NaN is never "a step long enough", so it would pass unseen.
            guard pad.active.allSatisfy({ abs($0.xMM) < WheelParams.brokenMM && abs($0.yMM) < WheelParams.brokenMM }) else {
                reset(.broken)
                return nil
            }
            if phase != .turning || !keys.allSatisfy(member) {
                reset(.restart)
                pair = keys
                phase = .turning
                gapMM = hypot(pad.active[0].xMM - pad.active[1].xMM, pad.active[0].yMM - pad.active[1].yMM)
            }
            let a = pad.active.first { pair[0].same(key($0)) } ?? pad.active[0]
            let b = pad.active.first { pair[1].same(key($0)) } ?? pad.active[1]
            turn([Point(x: a.xMM, y: a.yMM), Point(x: b.xMM, y: b.yMM)])
            return nil
        }
        switch phase {
        case .idle:
            return nil
        case .turning where engaged && keys.count == 1 && member(keys[0]) && lift.map { member($0) && !$0.same(keys[0]) } == true:
            phase = .lifting
            last = keys[0]
            return nil
        case .lifting where keys.count == 1 && last.map { $0.same(keys[0]) } == true:
            return nil
        case .turning where engaged && keys.isEmpty && lift.map(member) == true,
             .lifting where keys.isEmpty && lift.map { k in last.map { $0.same(k) } == true } == true:
            let i = index
            reset(.released)
            return i
        default:
            reset(keys.count > 1 ? .contacts : keys.isEmpty && lift == nil ? .unreadable : engaged ? .unproven : .unengaged)
            return nil
        }
    }

    /// Ruling 1 (owner, 2026-11-26): the turn is the change in the direction the pair's centroid travels, read a step at a time
    /// and added up. A change above `cornerDegrees` adds nothing and the new direction is the reference: a hook or a corner is no
    /// circling, and going back along the path (a reversal, about 180°) unwinds the turn.
    mutating func turn(_ to: [Point]) {
        guard from.count == 2 else { from = to; return }
        let moved = (0...1).map { Point(x: to[$0].x - from[$0].x, y: to[$0].y - from[$0].y) }
        let dx = (moved[0].x + moved[1].x) / 2, dy = (moved[0].y + moved[1].y) / 2, mm = hypot(dx, dy)
        guard mm >= (heading == nil ? WheelParams.firstStepMM : WheelParams.stepMM) else { return }
        from = to
        pathMM += mm
        for i in 0...1 { fingerMM[i] += hypot(moved[i].x, moved[i].y) }
        let h = atan2(dy, dx) * 180 / .pi
        if let l = heading {
            let d = (l - h).remainder(dividingBy: 360)   // y up: a clockwise turn lowers the heading
            if abs(d) <= WheelParams.cornerDegrees { degrees += d }
        }
        heading = h
        if abs(degrees) > abs(peakDegrees) { peakDegrees = degrees }
        if abs(degrees) >= WheelParams.engageDegrees, pathMM >= WheelParams.engageMM, abs(degrees) >= WheelParams.engageDegreesPerMM * pathMM,
           fingerMM[0] >= WheelParams.engageShare * fingerMM[1], fingerMM[1] >= WheelParams.engageShare * fingerMM[0], !engaged {
            engaged = true
            base = degrees
        }
        guard engaged else { return }
        let s = WheelParams.stepDegrees, turned = degrees - base, target = Int((turned / s).rounded())
        if target != step, abs(turned - Double(step) * s) >= s / 2 + WheelParams.hysteresisDegrees { step = target }
    }

    /// The menus the dial offers, clockwise from the top: `default`, then the rest by name, so each keeps its place whichever is
    /// open. Of more than 6 the first 6, the open's own in the last place if it is not among them.
    /// `app`: the open app has an adaptive menu, which comes second.
    /// A file that names its own (`MenuSet.dial`): those, in that order, without any that is not there now. The open's own, if it is
    /// not one of them, is added last, or takes the last place of 6: `Wheel` counts from it.
    public static func menus(_ set: MenuSet, current: String, app: Bool = false) -> [String] {
        let most = WheelParams.menus.upperBound
        if let dial = set.dial?.filter({ $0 == MenuSet.appKey ? app : set.menus[$0] != nil }) {
            return dial.contains(current) ? dial : dial.prefix(most - 1) + [current]
        }
        let all = ["default"] + (app ? [MenuSet.appKey] : []) + set.menus.keys.filter { $0 != "default" }.sorted()
        return all.count <= most ? all : all.prefix(most).contains(current) ? Array(all.prefix(most)) : all.prefix(most - 1) + [current]
    }
}

/// docs/11 §15: what the last pad reading did to the dial, for App's `wheel` log record. `event` is "" (none), "engage", or how
/// the pair ended: switched, kept, pending, or a `Wheel.End` code. Codes and numbers only, never a menu name. Not coded; set by
/// the reducer each step. Equal to every other note, so state comparisons never see it (a log record, not state).
public struct WheelNote: Sendable {
    public var event = ""
    public var engaged = false
    /// The menus offered, and the one the turn reached (nil until engaged).
    public var items = 0
    public var index: Int? = nil
    public var degrees = 0.0, peakDegrees = 0.0, pathMM = 0.0, gapMM = 0.0

    public init() {}

    public init(_ event: String, _ w: Wheel) {
        self.event = event
        engaged = w.engaged
        items = w.count
        index = w.index
        degrees = w.degrees
        peakDegrees = w.peakDegrees
        pathMM = w.pathMM
        gapMM = w.gapMM
    }
}

extension WheelNote: Equatable {
    public static func == (_: WheelNote, _: WheelNote) -> Bool { true }
}

extension ShellState {
    /// The ring now shown takes the dial: wheel mode on. Every ring, a snap ring and one with a single menu too: two circling
    /// fingers must never close it by their scroll. Owner ruling A (2026-11-26): Main publishes it after every step for the
    /// Input thread's scroll rule (InputCore.ScrollOwnership): while it holds, trackpad scrolls are dropped and the ring stays.
    public var wheelRing: Bool { wheelMode && hud != nil }
}

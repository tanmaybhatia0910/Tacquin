// ShellCore — the menu dial (docs/11 §15; owner ruling 2026-12-29): with the ring open, two eligible fingers swiping together open an
// inner circle of 2-8 menus, each a whole ring of its own, and point at one: the menu that lies the way they went from where they
// landed. The release of both fingers opens it. PURE: no Foundation, no clock. The reducer keeps a `Wheel` outside the coded
// state (`OpenHUD.wheel`) and switches the menu (`ShellReducer.followWheel`).
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Every threshold of the dial, in one place.
// shortcut: all but `menus` are from simulated swipes (WheelTests: 1 mm of settling as the fingers land, 1 mm of rolling as they lift),
// no recording of a real one; retune from the `wheel` log records
public enum WheelParams {
    /// How many menus the dial offers (owner, 2026-12-29: one of up to 8 directions).
    public static let menus = 2...8
    /// The pair picks a menu once its middle has gone this far (mm). Sooner, the settling alone can turn a swipe 15° off its
    /// menu into the one beside it (of 8, each is 45° wide), which the hysteresis then keeps.
    public static let swipeMM = 8.0
    /// To open the dial each finger must have gone at least this share of it, the pair's own way: no pinch, no parked or dragged thumb.
    public static let swipeShare = 0.6
    /// Less than this from the start is the middle again: the open menu (less than `swipeMM` once the start has followed, `reachMM`).
    /// Leaving it takes `swipeMM` once more.
    public static let backMM = 4.0
    /// The start follows a pair that has gone further than this, so a change of mind takes a short way after a long swipe too.
    /// Shorter, a swipe that bends picks where it ends, not where it went.
    public static let reachMM = 12.0
    /// Another menu is reached only this far past the middle between two (point mode's 3°, 11 §3.4).
    public static let hysteresisDegrees = 3.0
    /// A contact this far (mm) from the pad's corner is a broken reading: no pad is this large.
    public static let brokenMM = 300.0
}

public struct Wheel: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// No pair followed.
        case idle
        /// Both touches of `pair` are down; each reading aims.
        case moving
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
    /// The menu the pair points at; nil at the start, which is the open's own menu.
    var picked: Int? = nil
    /// Set by the reading that ended the followed pair; nil otherwise.
    public private(set) var end: End? = nil
    /// Log only (nothing decides on them): the way of the last pick (degrees clockwise from up), the furthest the pair has been from
    /// where it landed, and the gap between its fingers there (mm).
    public private(set) var degrees = 0.0, farMM = 0.0, gapMM = 0.0
    /// The pair's touch still down while `lifting`.
    var last: ContactKey? = nil
    /// Where the two fingers (a, b) landed, and the point between them that the swipe is measured from now (`WheelParams.reachMM`).
    var landed: [Point] = []
    var from = Point(x: 0, y: 0)

    public init(count: Int, current: Int = 0) {
        self.count = count
        self.current = current
    }

    /// The menu an engaged pair's release opens (an index of `Wheel.menus`); nil until engaged.
    public var index: Int? { engaged ? picked ?? current : nil }

    func member(_ k: ContactKey) -> Bool { pair.contains { $0.same(k) } }

    /// Forgets the pair, noting why it ended if one was followed.
    mutating func reset(_ why: End? = nil) {
        let followed = phase != .idle
        self = Wheel(count: count, current: current)
        end = followed ? why : nil
    }

    /// One pad reading; `openedAt` is the open's time (S7 F3: only a pair whose contacts both landed at or after it opens
    /// the dial). Returns the menu an engaged pair's release names; nil otherwise. Only a reading of the pair's two contacts and
    /// no other aims: when one lifts the point between them jumps, and nothing reads it. A release is proven by lifts: the first
    /// finger's lift record with the other still down, then the other's lift record with nothing down (or one record with nothing
    /// down when both lift in one reading). Any other reading ends the pair with nothing opened: a new pair restarts, and a third
    /// contact, an overflowing frame (no contacts, no lift) or a broken position cancels. `end` says why.
    public mutating func feed(_ pad: PadSnapshot, openedAt: Double) -> Int? {
        func key(_ c: ActiveContact) -> ContactKey { ContactKey(id: c.id, downAt: c.downAt) }
        end = nil
        let keys = pad.active.map(key)
        let lift = pad.lifted.map { ContactKey(id: $0.id, downAt: $0.downAt) }
        if WheelParams.menus.contains(count), keys.count == 2, pad.active.allSatisfy({ $0.downAt >= openedAt - Timing.epsilon }) {
            // Checked before anything is measured: a NaN is never "far enough", so it would pass unseen.
            guard pad.active.allSatisfy({ abs($0.xMM) < WheelParams.brokenMM && abs($0.yMM) < WheelParams.brokenMM }) else {
                reset(.broken)
                return nil
            }
            if phase != .moving || !keys.allSatisfy(member) {
                reset(.restart)
                pair = keys
                phase = .moving
                gapMM = hypot(pad.active[0].xMM - pad.active[1].xMM, pad.active[0].yMM - pad.active[1].yMM)
            }
            let a = pad.active.first { pair[0].same(key($0)) } ?? pad.active[0]
            let b = pad.active.first { pair[1].same(key($0)) } ?? pad.active[1]
            aim([Point(x: a.xMM, y: a.yMM), Point(x: b.xMM, y: b.yMM)])
            return nil
        }
        switch phase {
        case .idle:
            return nil
        case .moving where engaged && keys.count == 1 && member(keys[0]) && lift.map { member($0) && !$0.same(keys[0]) } == true:
            phase = .lifting
            last = keys[0]
            return nil
        case .lifting where keys.count == 1 && last.map { $0.same(keys[0]) } == true:
            return nil
        case .moving where engaged && keys.isEmpty && lift.map(member) == true,
             .lifting where keys.isEmpty && lift.map { k in last.map { $0.same(k) } == true } == true:
            let i = index
            reset(.released)
            return i
        default:
            reset(keys.count > 1 ? .contacts : keys.isEmpty && lift == nil ? .unreadable : engaged ? .unproven : .unengaged)
            return nil
        }
    }

    /// Menu k lies k * 360 / n degrees clockwise from straight up, as the dial draws it. `to`: the two fingers now.
    mutating func aim(_ to: [Point]) {
        func middle(_ p: [Point]) -> Point { Point(x: (p[0].x + p[1].x) / 2, y: (p[0].y + p[1].y) / 2) }
        let at = middle(to)
        if landed.isEmpty { (landed, from) = (to, at) }
        let home = middle(landed), far = hypot(at.x - home.x, at.y - home.y)
        farMM = max(farMM, far)
        // `from` may have followed the pair. Coming back then counts from a wider spot, or stopping a little short would be a swipe the other way.
        if from != home, far < WheelParams.swipeMM { (from, picked) = (home, nil) }
        let dx = at.x - from.x, dy = at.y - from.y, mm = hypot(dx, dy)
        if mm < WheelParams.backMM { picked = nil }
        guard mm >= WheelParams.swipeMM else { return }
        if !engaged {
            guard zip(to, landed).allSatisfy({ (($0.x - $1.x) * dx + ($0.y - $1.y) * dy) / mm >= WheelParams.swipeShare * mm }) else { return }
            engaged = true
        }
        degrees = RingGeometry.normalise(atan2(dx, dy) * 180 / .pi)
        let each = 360 / Double(count)
        // The one reached keeps a little more than its share, as a lit sector does.
        if picked.map({ abs((degrees - Double($0) * each).remainder(dividingBy: 360)) > each / 2 + WheelParams.hysteresisDegrees }) ?? true {
            picked = Int((degrees / each).rounded()) % count
        }
        if mm > WheelParams.reachMM { from = Point(x: at.x - dx * WheelParams.reachMM / mm, y: at.y - dy * WheelParams.reachMM / mm) }
    }

    /// The menus the dial offers, clockwise from the top: `default`, then the rest by name, so each keeps its place whichever is
    /// open. Of more than 8 the first 8, the open's own in the last place if it is not among them.
    /// `app`: the open app has an adaptive menu, which comes second.
    /// A file that names its own (`MenuSet.dial`): those, in that order, without any that is not there now. The open's own, if it is
    /// not one of them, is added last, or takes the last place of 8: a pair back at its start means it.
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
    /// The menus offered, and the one pointed at (nil until engaged).
    public var items = 0
    public var index: Int? = nil
    public var degrees = 0.0, farMM = 0.0, gapMM = 0.0

    public init() {}

    public init(_ event: String, _ w: Wheel) {
        self.event = event
        engaged = w.engaged
        items = w.count
        index = w.index
        degrees = w.degrees
        farMM = w.farMM
        gapMM = w.gapMM
    }
}

extension WheelNote: Equatable {
    public static func == (_: WheelNote, _: WheelNote) -> Bool { true }
}

extension ShellState {
    /// The ring now shown takes the dial: wheel mode on. Every ring, a snap ring and one with a single menu too: two
    /// swiping fingers must never close it by their scroll. Owner ruling A (2026-11-26): Main publishes it after every step for the
    /// Input thread's scroll rule (InputCore.ScrollOwnership): while it holds, trackpad scrolls are dropped and the ring stays.
    public var wheelRing: Bool { wheelMode && hud != nil }
}

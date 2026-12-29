// InputCore — edge sliders (owner, 2026-12-27): one finger that lands on the left or right edge of the pad and slides along it,
// or left or right along the bottom one, with the ring closed. Runs on the Touch thread, once per frame: PURE, no allocation, no clock of its own. It only says how
// many steps to take; App decides what a step does, and nothing here holds a click or the pointer.
import TapCore

public struct EdgeSlide: Equatable, Sendable {
    public enum Edge: Equatable, Sendable { case left, right, bottom }

    public struct Steps: Equatable, Sendable {
        public let edge: Edge
        /// Up the pad (or to the right, on the bottom edge) is positive; never 0.
        public let count: Int
    }

    // shortcut: every threshold here is untuned (no recording of an edge slide), retune from use
    /// The finger lands this close to the edge (mm). Narrow: a finger pointing near the edge lands further in.
    public static let stripMM: Float = 6
    /// It counts as a slide once it has gone this far along the edge ...
    public static let engageMM: Float = 5
    /// ... within this long of landing (a resting thumb or palm creeps for longer) ...
    public static let engageSeconds = 0.5
    /// ... and never this far in from where it landed (before or after): that is pointing.
    public static let strayMM: Float = 8
    /// One step per this much travel after that; a 75 mm pad gives the 16 steps of the volume keys in one slide.
    public static let stepMM: Float = 4
    /// On the bottom edge a step is a whole tab, so it takes more. The first comes 3 mm after engaging, 8 from where the finger landed
    /// (12 a step, the first at 17, was too long a slide: owner, 2026-12-29).
    public static let bottomStepMM: Float = 7, bottomFirstMM: Float = 3

    private enum Phase: Equatable { case idle, watching, sliding, spent }   // spent: waits for an empty pad
    private var phase = Phase.idle
    private var id: Int32 = -1
    private var edge = Edge.left
    private var x: Float = 0, y: Float = 0, since = 0.0

    public init() {}

    /// The finger is sliding (engaged).
    public var sliding: Bool { phase == .sliding }

    /// One frame. `armed`: the ring is closed and the sides' tools are on; `bottom`: the same for the bottom edge. Neither drops the slide
    /// until every finger has lifted. In a corner the side wins.
    public mutating func feed(_ f: Frame, width: Float, armed: Bool, bottom: Bool = false) -> Steps? {
        var down = 0, at = -1
        for i in 0..<f.count where f[i].down { down += 1; at = i }
        guard down > 0, !f.overflow else { phase = down == 0 && !f.overflow ? .idle : .spent; return nil }
        guard armed || bottom, down == 1 else { phase = .spent; return nil }
        let c = f[at]
        guard c.xMM.isFinite, c.yMM.isFinite else { phase = .spent; return nil }
        switch phase {
        case .spent:
            return nil
        case .idle:
            if armed, c.xMM <= Self.stripMM { edge = .left } else if armed, c.xMM >= width - Self.stripMM { edge = .right }
            else if bottom, c.yMM <= Self.stripMM { edge = .bottom } else { phase = .spent; return nil }
            (phase, id, x, y, since) = (.watching, c.id, c.xMM, c.yMM, f.timestamp)
            return nil
        case .watching, .sliding:
            let flat = edge == .bottom, along = flat ? c.xMM - x : c.yMM - y, across = flat ? c.yMM - y : c.xMM - x
            guard c.id == id, abs(across) <= Self.strayMM, flat ? bottom : armed else { phase = .spent; return nil }
            if phase == .watching {
                if abs(along) >= Self.engageMM {
                    guard abs(along) >= 2 * abs(across) else { phase = .spent; return nil }   // pointing off at a slant
                    phase = .sliding
                    // Steps count from here: engaging changes nothing yet.
                    if flat { x = c.xMM - (along > 0 ? 1 : -1) * (Self.bottomStepMM - Self.bottomFirstMM) } else { y = c.yMM }
                } else if f.timestamp - since > Self.engageSeconds { phase = .spent }
                return nil
            }
            let step = flat ? Self.bottomStepMM : Self.stepMM, n = (along / step).rounded(.towardZero)
            guard n != 0, abs(n) < 100 else { return nil }
            if flat { x += n * step } else { y += n * step }
            return Steps(edge: edge, count: Int(n))
        }
    }
}

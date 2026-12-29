// ShellCore — the two-finger orbit as `tacquin record-orbits` measures it: the angle of the line between two contacts,
// unwrapped across frames so turns add up without limit, and the pair's centroid. The wheel does not turn by this angle but
// by the centroid's path (docs/11 §15 ruling 1, `Wheel.turn`). PURE: no Foundation, no clock.
// Frame: mm, pad origin bottom-left, y up; counter-clockwise turning is positive (as Stroke.swift).
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct OrbitAngle: Equatable, Sendable {
    /// Radians turned since the first pair was fed; unlimited (720° is two turns, not 0).
    public private(set) var turned = 0.0
    private var last: Double?

    public init() {}

    /// The caller feeds the same two contacts in the same order (a to b) each frame; after a pair change it calls
    /// `restart()` (a new pair's line has an unrelated angle). Between two feeds the line must turn less than 180°.
    @discardableResult
    public mutating func feed(ax: Double, ay: Double, bx: Double, by: Double) -> Double {
        let a = atan2(by - ay, bx - ax)
        if let l = last {
            var d = a - l
            if d > .pi { d -= 2 * .pi } else if d < -.pi { d += 2 * .pi }
            turned += d
        }
        last = a
        return turned
    }

    /// Keeps `turned`; the next feed starts a new line.
    public mutating func restart() { last = nil }

    public static func centroid(ax: Double, ay: Double, bx: Double, by: Double) -> (x: Double, y: Double) {
        ((ax + bx) / 2, (ay + by) / 2)
    }
}

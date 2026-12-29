// ShellCore — input geometry of one ring of N nodes (docs/18 §4): boundaries, sector pick, degrees outside a sector
// and each sector's centre, for N = 2...8. Node 0 straight up, the rest clockwise, N equal sectors of 360/N degrees;
// the same dead zone and 3° hysteresis for every N. N = 8 delegates to TapCore's PadMap (map A or B as configured),
// so the default 8-way map does not change by one bit. Angles: degrees clockwise from north, in [0, 360).
import TapCore

public struct RingLayout: Sendable {
    /// Node count, 2...8.
    public let count: Int
    /// `boundaries[i]` is the clockwise edge of sector i; sector i runs from `boundaries[i - 1]` (wrapping) to it.
    public let boundaries: [Double]
    public let deadZoneMM: Double
    public let hysteresisDegrees: Double
    /// The pad's polar frame (radius, angle); at N = 8 also the sector rule.
    public let map: PadMap

    /// The one constructor (docs/18 §4 "one source"). A count outside 2...8 is clamped so every lookup stays total
    /// (docs/18 §3 point 4); the validator never lets one through.
    public init(count: Int, _ c: ShellConfig) {
        let n = min(max(count, 2), 8)
        self.count = n
        map = c.padMap
        boundaries = n == 8 ? map.boundaries : (0..<n).map { (Double($0) + 0.5) * 360 / Double(n) }
        deadZoneMM = map.deadZoneMM
        hysteresisDegrees = c.timing.hysteresisDegrees
    }

    /// Sector for an angle. A point exactly on a boundary belongs to the sector clockwise of it (PadMap's tie rule).
    public func sector(angle theta: Double) -> Int {
        if count == 8 { return map.sector(angle: theta) }
        let b = boundaries
        if theta < b[0] || theta >= b[count - 1] { return 0 }
        for i in 1..<count where theta < b[i] { return i }
        return 0
    }

    /// Sector index, or nil inside the dead zone (pad mm, TapCore's frame).
    public func sector(xMM: Double, yMM: Double) -> Int? {
        if map.radius(xMM: xMM, yMM: yMM) < deadZoneMM { return nil }
        return sector(angle: map.angle(xMM: xMM, yMM: yMM))
    }

    /// Sector i's counter-clockwise edge and its width in degrees. The index wraps, so this never traps.
    public func span(_ i: Int) -> (start: Double, width: Double) {
        let k = (i % count + count) % count
        let start = boundaries[(k + count - 1) % count]
        return (start, RingGeometry.normalise(boundaries[k] - start))
    }

    /// Degrees by which `theta` lies outside sector `i` (0 if inside). A sector not in this ring is infinitely far,
    /// so hysteresis never holds it.
    public func degreesOutside(_ theta: Double, sector i: Int) -> Double {
        guard i >= 0 && i < count else { return .infinity }
        let (start, width) = span(i)
        if RingGeometry.normalise(theta - start) < width { return 0 }
        return min(RingGeometry.normalise(theta - boundaries[i]), RingGeometry.normalise(start - theta))
    }

    /// Sector i's centre: i x 360/N for equal sectors. SPEC NOTE: at N = 8 it is the angular midpoint of the active
    /// map's sector (RingGeometry's `axisDegrees`), so map B's centres are its own axes, not i x 45°.
    public func centre(_ i: Int) -> Double {
        guard count == 8 else { return Double((i % count + count) % count) * 360 / Double(count) }
        let (start, width) = span(i)
        return RingGeometry.normalise(start + width / 2)
    }
}

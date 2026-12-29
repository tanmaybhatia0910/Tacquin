// ShellCore — where the finger dot sits on the circular ink HUD (design notes). The HUD draws the sectors as
// equal wedges round a disc; the pad is a rectangle cut by the ring's own boundaries (`RingLayout`: the pad map's at
// N = 8, equal sectors otherwise). This maps a pad position to the disc so the drawn wedge under the dot is always the
// sector the reducer picks for that ring, and the hub is exactly the dead zone:
// the angle is stretched linearly within each sector, the radius piecewise (dead zone → hub, the rest → the ring).
// Pure; display only. It never decides what fires (the reducer does).
import Foundation
import TapCore

public enum InkDisc {
    /// The drawn hub radius in ring radii: the dead zone maps exactly onto it.
    public static let hub = 0.12

    /// `f`: the finger as fractions of the pad (RingModel.dotOnPad). `ring`: the shown ring's layout (its own count).
    /// `hub`: the drawn hub radius, in ring radii. Returns r in ring radii (0...1, below `hub` exactly when inside the
    /// dead zone) and θ in degrees clockwise from north, inside drawn wedge k = [k·w − w/2, k·w + w/2), w = 360/N,
    /// when `ring` puts the finger in sector k.
    public static func place(fraction f: Point, _ ring: RingLayout, hub: Double) -> (r: Double, theta: Double) {
        let map = ring.map
        let x = f.x * map.widthMM, y = f.y * map.heightMM
        let d = map.radius(xMM: x, yMM: y)
        let b = ring.boundaries, n = ring.count, w = 360 / Double(n)
        let a = map.angle(xMM: x, yMM: y)
        let k = ring.sector(angle: a)
        let lo = k == 0 ? b[n - 1] - 360 : b[k - 1], hi = b[k]
        let a0 = a >= lo + 360 ? a - 360 : a           // sector 0 straddles north
        var theta = Double(k) * w - w / 2 + w * (a0 - lo) / (hi - lo)
        if theta < 0 { theta += 360 }
        guard d >= ring.deadZoneMM else { return (hub * d / ring.deadZoneMM, theta) }
        // Distance from the centre to the pad's edge along this ray.
        let ux = abs(x - map.centreX) / d, uy = abs(y - map.centreY) / d
        let edge = min(ux > 1e-9 ? map.widthMM / 2 / ux : .infinity, uy > 1e-9 ? map.heightMM / 2 / uy : .infinity)
        let t = min(max((d - ring.deadZoneMM) / max(edge - ring.deadZoneMM, 1e-9), 0), 1)
        return (hub + (1 - hub) * t, theta)
    }
}

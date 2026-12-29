// ShellCore — the pad mirror (owner ruling 2026-11-15, docs/11 §7): the HUD drawn as a literal map of the pad.
// A card with the pad's own aspect ratio; each sector's true region (its wedge of the pad map, clipped to the card,
// outside the dead-zone hub); and a 3x3 arrangement of tiles, one per sector, each tile inscribed in its own region
// with a margin of at least `marginDegrees` (>= the 3° preview hysteresis), so a finger dot over a tile always lights
// that tile's sector. Pure layout from the ring's boundary angles (`RingLayout`, docs/18 §4): it changes no geometry,
// map or hit-test. The 3x3 arrangement is the 8-node design; any other N gets the square fallback below. Not drawn at
// runtime (the ink HUD replaced the mirror); its checks prove the boundaries for every N.
// Frames: pad offsets in mm from the pad centre (x right, y up), and card points (origin bottom-left, y up).
import TapCore

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public enum PadMirror {
    /// Card width in points; the height follows the pad's aspect (121.94 x 74.08 mm: 340 x 206.5 pt). About the
    /// area of the 256 pt compass it replaces (11 §7).
    public static let cardWidth: Double = 340
    /// Tiles keep this far from the card edge (mm).
    public static let edgeInsetMM: Double = 1.8
    /// Every tile corner lies at least this far (degrees) inside its sector, so the 3° hysteresis can never keep a
    /// neighbour lit while the dot is over the tile.
    public static let marginDegrees: Double = 4.0
    /// Depth of the N and S tiles (mm, from the card edge inwards) and of the E and W tiles.
    public static let northSouthDepthMM: Double = 9.0
    public static let eastWestDepthMM: Double = 15.0

    public struct Layout: Equatable, Sendable {
        public let cardWidth: Double
        public let cardHeight: Double
        /// Points per mm.
        public let scale: Double
        /// The dead zone drawn to scale (pt).
        public let hubRadius: Double
        /// Tile per sector (card points).
        public let tiles: [Rect]
        /// The sector's true region as a polygon (card points): the hub centre, the boundary hits and card corners.
        public let regions: [[Point]]
        /// Where each boundary ray leaves the card (card points), boundary k between sector k and k+1.
        public let boundaryEnds: [Point]
        /// The same tiles in pad offsets (mm), for checking against the pad map.
        public let tilesMM: [Rect]

        public var centre: Point { Point(x: cardWidth / 2, y: cardHeight / 2) }
    }

    public static func layout(_ ring: RingLayout) -> Layout {
        let map = ring.map, hw = map.widthMM / 2, hh = map.heightMM / 2
        let scale = cardWidth / map.widthMM
        let b = ring.boundaries
        // The 3x3 arrangement is a design for 8 sectors (a rule for N, like InkForms' lobes and cells).
        let tilesMM = (0..<ring.count).map {
            ring.count == 8 ? tile(sector: $0, boundaries: b, hw: hw, hh: hh) : square(sector: $0, ring, hw: hw, hh: hh)
        }
        func toCard(_ p: Point) -> Point { Point(x: (p.x + hw) * scale, y: (p.y + hh) * scale) }
        let tiles = tilesMM.map { r in
            Rect(x: (r.x + hw) * scale, y: (r.y + hh) * scale, width: r.width * scale, height: r.height * scale)
        }
        let regions = (0..<ring.count).map { i in region(sector: i, boundaries: b, hw: hw, hh: hh).map(toCard) }
        let ends = b.map { toCard(hit($0, hw: hw, hh: hh)) }
        return Layout(cardWidth: cardWidth, cardHeight: map.heightMM * scale, scale: scale, hubRadius: ring.deadZoneMM * scale,
                      tiles: tiles, regions: regions, boundaryEnds: ends, tilesMM: tilesMM)
    }

    /// A pad position (mm, TapCore's frame: origin bottom-left) as fractions of the pad, to card points.
    public static func cardPoint(fraction f: Point, _ l: Layout) -> Point {
        Point(x: f.x * l.cardWidth, y: f.y * l.cardHeight)
    }

    // MARK: Geometry (pure)

    static func rad(_ d: Double) -> Double { d * Double.pi / 180 }

    /// Where the ray at `theta` (clockwise from north) from the centre leaves the pad rectangle (mm offsets).
    static func hit(_ theta: Double, hw: Double, hh: Double) -> Point {
        let dx = sin(rad(theta)), dy = cos(rad(theta))
        var t = Double.greatestFiniteMagnitude
        if abs(dx) > 1e-12 { t = min(t, hw / abs(dx)) }
        if abs(dy) > 1e-12 { t = min(t, hh / abs(dy)) }
        return Point(x: t * dx, y: t * dy)
    }

    /// Sector `i`'s region: the wedge between its boundaries, clipped to the pad (mm offsets).
    static func region(sector i: Int, boundaries b: [Double], hw: Double, hh: Double) -> [Point] {
        let a0 = b[(i + b.count - 1) % b.count], a1 = b[i]
        let width = RingGeometry.normalise(a1 - a0)
        let corners = [Point(x: hw, y: hh), Point(x: hw, y: -hh), Point(x: -hw, y: -hh), Point(x: -hw, y: hh)]
        func angle(_ p: Point) -> Double { RingGeometry.normalise(atan2(p.x, p.y) * 180 / Double.pi) }
        let inside = corners.filter { RingGeometry.normalise(angle($0) - a0) < width }
            .sorted { RingGeometry.normalise(angle($0) - a0) < RingGeometry.normalise(angle($1) - a0) }
        return [Point(x: 0, y: 0), hit(a0, hw: hw, hh: hh)] + inside + [hit(a1, hw: hw, hh: hh)]
    }

    /// The tile for sector `i` (mm offsets), built in a canonical frame and mirrored into place:
    /// corners in the NE frame, N and S in the N frame, E and W in the E frame. Every corner of the rectangle lies
    /// at least `marginDegrees` inside the sector, and inside the card by `edgeInsetMM`.
    static func tile(sector i: Int, boundaries b: [Double], hw: Double, hh: Double) -> Rect {
        let m = marginDegrees, ix = hw - edgeInsetMM, iy = hh - edgeInsetMM
        switch i {
        case 1, 3, 5, 7:
            // Canonical NE: theta' in [lo, hi], 0 < lo < hi < 90. (sx, sy) mirror back.
            let (lo, hi, sx, sy): (Double, Double, Double, Double)
            switch i {
            case 1: (lo, hi, sx, sy) = (b[0], b[1], 1, 1)
            case 3: (lo, hi, sx, sy) = (180 - b[3], 180 - b[2], 1, -1)
            case 5: (lo, hi, sx, sy) = (b[4] - 180, b[5] - 180, -1, -1)
            default: (lo, hi, sx, sy) = (360 - b[7], 360 - b[6], -1, 1)
            }
            let ta = tan(rad(lo + m)), tb = tan(rad(hi - m))
            let y1 = iy
            // x1 maximises the area (x1 - y1·ta)(y1 - x1/tb), clamped to the card.
            let x1 = min(ix, y1 * (ta + tb) / 2)
            let x0 = y1 * ta, y0 = x1 / tb
            return mirror(Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), sx, sy)
        case 0, 4:
            // Canonical N: theta' in [lo, hi] around 0 (lo < 0 < hi).
            let (lo, hi, sy): (Double, Double, Double) = i == 0 ? (b[7] - 360, b[0], 1) : (180 - b[4], 180 - b[3], -1)
            let y1 = iy, y0 = iy - northSouthDepthMM
            let x0 = y0 * tan(rad(lo + m)), x1 = y0 * tan(rad(hi - m))
            return mirror(Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), 1, sy)
        default:
            // Canonical E: theta' in [lo, hi] around 90.
            let (lo, hi, sx): (Double, Double, Double) = i == 2 ? (b[1], b[2], 1) : (360 - b[6], 360 - b[5], -1)
            let x1 = ix, x0 = ix - eastWestDepthMM
            let y1 = min(iy, x0 / tan(rad(lo + m))), y0 = max(-iy, -x0 / tan(rad(180 - hi + m)))
            return mirror(Rect(x: x0, y: y0, width: x1 - x0, height: y1 - y0), sx, 1)
        }
    }

    /// The tile for sector `i` of a ring of N != 8 (mm offsets): the largest square centred on the sector's axis whose
    /// corners lie `marginDegrees` inside the sector and inside the card by `edgeInsetMM`, and whose every point is at
    /// least 4 mm outside the dead zone (as the 3x3 tiles). Each constraint is linear in the half-side h for a centre at
    /// distance d on the axis; d is scanned in 0.25 mm steps.
    /// shortcut: a plain square per sector, not a tuned arrangement; upgrade only if a pad-mirror HUD is drawn for N != 8.
    static func square(sector i: Int, _ ring: RingLayout, hw: Double, hh: Double) -> Rect {
        let (start, width) = ring.span(i), axis = rad(ring.centre(i))
        let lo = rad(start + marginDegrees), hi = rad(start + width - marginDegrees)
        // Inward normals of the two shrunk edges: p is inside the wedge when both dot products are >= 0 (width < 180°).
        let n1 = (x: cos(lo), y: -sin(lo)), n2 = (x: -cos(hi), y: sin(hi))
        let ix = hw - edgeInsetMM, iy = hh - edgeInsetMM, clear = ring.deadZoneMM + 4
        var best = Rect(x: 0, y: 0, width: 0, height: 0)
        for k in 1...Int((hw * hw + hh * hh).squareRoot() / 0.25) {
            let d = Double(k) * 0.25, cx = d * sin(axis), cy = d * cos(axis)
            let h = min(ix - abs(cx), iy - abs(cy), (d - clear) / 2.0.squareRoot(),
                        (n1.x * cx + n1.y * cy) / (abs(n1.x) + abs(n1.y)), (n2.x * cx + n2.y * cy) / (abs(n2.x) + abs(n2.y)))
            if 2 * h > best.width { best = Rect(x: cx - h, y: cy - h, width: 2 * h, height: 2 * h) }
        }
        return best
    }

    static func mirror(_ r: Rect, _ sx: Double, _ sy: Double) -> Rect {
        let xs = [r.x * sx, (r.x + r.width) * sx], ys = [r.y * sy, (r.y + r.height) * sy]
        return Rect(x: xs.min()!, y: ys.min()!, width: abs(r.width), height: abs(r.height))
    }
}

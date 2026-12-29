// ShellCore — screen geometry of the ring (docs/11-interaction.md §7), in points, centred on the hub.
// Sector boundaries are drawn at the SAME angles as the ring's input layout (11 §3.2, §7; docs/18 §4 `RingLayout`), so
// the picture and the pad agree for every N, and at N = 8 for map A and map B. Angles: degrees clockwise from north.
// Local frame: x right, y up (an unflipped AppKit view); a flipped view negates y.
import TapCore

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct SectorShape: Equatable, Sendable {
    public let index: Int
    /// Counter-clockwise edge (degrees clockwise from north, 0..<360).
    public let startDegrees: Double
    /// Clockwise edge. May be smaller than `startDegrees` when the sector wraps through north.
    public let endDegrees: Double
    public let innerRadius: Double
    public let outerRadius: Double

    /// Angular width in degrees.
    public var widthDegrees: Double { RingGeometry.normalise(endDegrees - startDegrees) }
    /// The sector's axis (angular midpoint): icons sit on it, its card is centred on it.
    public var axisDegrees: Double { RingGeometry.normalise(startDegrees + widthDegrees / 2) }

    public func contains(degrees theta: Double) -> Bool {
        RingGeometry.normalise(theta - startDegrees) < widthDegrees
    }

    /// Outline as a polygon (outer arc clockwise, inner arc back), `steps` segments per arc. For drawing only.
    public func outline(steps: Int = 16) -> [Point] {
        let n = max(steps, 1)
        var pts: [Point] = []
        for i in 0...n { pts.append(RingGeometry.point(degrees: startDegrees + widthDegrees * Double(i) / Double(n), radius: outerRadius)) }
        for i in stride(from: n, through: 0, by: -1) {
            pts.append(RingGeometry.point(degrees: startDegrees + widthDegrees * Double(i) / Double(n), radius: innerRadius))
        }
        return pts
    }
}

public enum RingGeometry {
    // 11 §7 table.
    /// Hub: 0–44 pt. 28 pt icon, one 10 pt caption line, 12 characters then truncation.
    public static let hubRadius: Double = 44
    /// Gap 44–56; compass 56–128.
    public static let compassInner: Double = 56
    public static let compassOuter: Double = 128
    /// Per slot: 24 pt icon and a 10 pt label at mid-radius (arc width there is about 72 pt for 45°).
    public static var compassMid: Double { (compassInner + compassOuter) / 2 }
    public static let slotIconSize: Double = 24
    public static let hubIconSize: Double = 28
    public static let labelPointSize: Double = 10
    public static let hubCaptionLimit = 12
    /// Card band starts here.
    public static let cardBandInner: Double = 140
    public static let cardWidth: Double = 112
    public static let cardHeight: Double = 128
    /// Dimmed slots: 30% opacity, no colour change (11 §7).
    public static let dimmedOpacity: Double = 0.30

    static func normalise(_ d: Double) -> Double {
        var x = d.truncatingRemainder(dividingBy: 360)
        if x < 0 { x += 360 }
        return x
    }

    /// A point at an angle (clockwise from north) and radius, in the y-up local frame.
    public static func point(degrees: Double, radius: Double) -> Point {
        let rad = degrees * Double.pi / 180
        return Point(x: radius * sin(rad), y: radius * cos(rad))
    }

    /// One shape per sector of `ring`, at its own boundary angles (docs/18 §4: sector i runs from boundary i-1 to i;
    /// sector 0 wraps through north).
    public static func sectors(_ ring: RingLayout) -> [SectorShape] {
        (0..<ring.count).map { i in
            SectorShape(index: i, startDegrees: ring.span(i).start, endDegrees: ring.boundaries[i], innerRadius: compassInner,
                        outerRadius: compassOuter)
        }
    }

    /// The pad map's own eight sectors for `kind` (the built-in 8-node ring; the cards and the test fixtures use it).
    public static func sectors(_ kind: MapKind) -> [SectorShape] {
        sectors(RingLayout(count: PadMap.sectorNames.count, ShellConfig(mapKind: kind)))
    }

    /// Where a slot's icon sits: on its sector's axis at the compass mid-radius.
    public static func iconCentre(sector: Int, kind: MapKind) -> Point {
        point(degrees: sectors(kind)[sector].axisDegrees, radius: compassMid)
    }

    // SPEC NOTE: 11 §7 says cards are "centred on their owner sector's axis" in a band "from 140" but does not say
    // how far out. Reading used: the card centre lies on the axis, as close to the hub as it can be while every
    // point of the card stays at least 140 pt out (the card touches the line at 140 pt perpendicular to the axis).
    // This puts the N card's top edge at 268 pt, exactly half of the 536 pt bloomed box (11 §8).
    /// Card rectangle for an owner sector, in the hub-centred y-up frame.
    public static func cardRect(sector: Int, kind: MapKind) -> Rect {
        let axis = sectors(kind)[sector].axisDegrees * Double.pi / 180
        let ux = sin(axis), uy = cos(axis)
        let support = cardWidth / 2 * abs(ux) + cardHeight / 2 * abs(uy)
        let d = cardBandInner + support
        let cx = d * ux, cy = d * uy
        return Rect(x: cx - cardWidth / 2, y: cy - cardHeight / 2, width: cardWidth, height: cardHeight)
    }

    /// Compass state: 256 pt across (11 §7).
    public static var compassDiameter: Double { compassOuter * 2 }
}

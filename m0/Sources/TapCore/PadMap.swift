// TapCore — pad map (spec §7.3): a point in millimetres -> sector index, or the dead zone.
// Sectors: 0 N, 1 NE, 2 E, 3 SE, 4 S, 5 SW, 6 W, 7 NW. Vector from the pad centre in mm; angle θ clockwise
// from north (north = +y, since the pad origin is bottom-left with y up).
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct PadMap: Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        /// Equal: every 45°, starting at 22.5°. The gate map.
        case A
        /// Landmark: the boundaries listed in spec §7.3.
        case B
    }

    public static let sectorNames = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]

    public static let boundariesA: [Double] = [22.5, 67.5, 112.5, 157.5, 202.5, 247.5, 292.5, 337.5]

    // SPEC NOTE (reported): §7.3 calls these "diagonal sectors centred on the pad's corners". They are not:
    // on a 121.94 x 74.08 mm pad the NE corner sits at θ = 58.72°, while the NE sector [29.36, 74.36) is
    // centred at 51.86°. The listed numbers are the angular midpoints between each cardinal direction and the
    // nearest corner direction (29.36 = 58.72 / 2, 74.36 = (58.72 + 90) / 2), and they match the stated widths
    // (N/S 58.7°, diagonals 45°, E/W 31.3°). Conservative choice: use the explicit numbers unchanged.
    public static let boundariesB: [Double] = [29.36, 74.36, 105.64, 150.64, 209.36, 254.36, 285.64, 330.64]

    public let kind: Kind
    public let widthMM: Double
    public let heightMM: Double
    /// A point strictly inside this radius selects nothing (spec §7.3: 8 mm, an assumption).
    public let deadZoneMM: Double

    public init(kind: Kind, widthMM: Double, heightMM: Double, deadZoneMM: Double = 8) {
        self.kind = kind
        self.widthMM = widthMM
        self.heightMM = heightMM
        self.deadZoneMM = deadZoneMM
    }

    public var centreX: Double { widthMM / 2 }
    public var centreY: Double { heightMM / 2 }

    public var boundaries: [Double] { kind == .A ? PadMap.boundariesA : PadMap.boundariesB }

    /// θ in degrees, clockwise from north, in [0, 360).
    public func angle(xMM: Double, yMM: Double) -> Double {
        let dx = xMM - centreX, dy = yMM - centreY
        var deg = atan2(dx, dy) * 180 / Double.pi
        if deg < 0 { deg += 360 }
        if deg >= 360 { deg -= 360 }
        return deg
    }

    public func radius(xMM: Double, yMM: Double) -> Double {
        let dx = xMM - centreX, dy = yMM - centreY
        return (dx * dx + dy * dy).squareRoot()
    }

    /// Sector for an angle. A point exactly on a boundary belongs to the sector clockwise of it.
    public func sector(angle theta: Double) -> Int {
        let b = boundaries
        if theta < b[0] || theta >= b[7] { return 0 }
        for i in 1..<8 where theta < b[i] { return i }
        return 0
    }

    /// Sector index 0...7, or nil inside the dead zone.
    public func sector(xMM: Double, yMM: Double) -> Int? {
        if radius(xMM: xMM, yMM: yMM) < deadZoneMM { return nil }
        return sector(angle: angle(xMM: xMM, yMM: yMM))
    }

    /// The angle of the NE corner, θ clockwise from north, from the pad's own dimensions.
    public var cornerAngle: Double { atan2(widthMM / 2, heightMM / 2) * 180 / Double.pi }
}

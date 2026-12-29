// ShellCore — HUD placement (docs/11-interaction.md §8). Positioned once, at open; never moves or scales afterwards.
// Pure geometry in points. Works in any one consistent screen space (the cursor and the visible frame must be in
// the same space; AppKit's y-up space is what the HUD draws in, 12 §2 step 2).

public struct Point: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

public struct Rect: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }

    /// Whether `other` lies wholly inside this rect (edges may touch).
    public func contains(_ other: Rect, tolerance: Double = 1e-9) -> Bool {
        other.minX >= minX - tolerance && other.maxX <= maxX + tolerance
            && other.minY >= minY - tolerance && other.maxY <= maxY + tolerance
    }
}

/// A 1 pt line from the hub edge to the true cursor point, drawn only when the centre was moved (11 §8 rule 3).
public struct Hairline: Codable, Equatable, Sendable {
    public var from: Point
    public var to: Point
}

public struct Placement: Codable, Equatable, Sendable {
    /// HUD (hub) centre.
    public var centre: Point
    /// The true cursor point at open.
    public var cursor: Point
    /// The bloomed box reserved at open, centred on the hub.
    public var box: Rect
    /// nil when the centre equals the cursor.
    public var hairline: Hairline?

    /// 11 §8 rule 1: bloomed bounding box, centred on the hub.
    public static let bloomedWidth: Double = 520
    public static let bloomedHeight: Double = 536

    /// 11 §8: centre = cursor, clamped so the whole bloomed box lies inside `visibleFrame` of the screen holding the
    /// cursor. If the centre moved, a hairline runs from the hub edge (RingGeometry.hubRadius) to the cursor.
    public static func place(cursor: Point, visibleFrame vf: Rect) -> Placement {
        let hw = bloomedWidth / 2, hh = bloomedHeight / 2
        // SPEC NOTE: 11 §8 assumes the box fits the screen. If a visible frame is smaller than 520 x 536 pt on an
        // axis, no clamp can satisfy rule 2; the box is centred on the visible frame on that axis instead.
        func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { lo > hi ? (lo + hi) / 2 : min(max(v, lo), hi) }
        let c = Point(x: clamp(cursor.x, vf.minX + hw, vf.maxX - hw), y: clamp(cursor.y, vf.minY + hh, vf.maxY - hh))
        let box = Rect(x: c.x - hw, y: c.y - hh, width: bloomedWidth, height: bloomedHeight)
        var line: Hairline? = nil
        let dx = cursor.x - c.x, dy = cursor.y - c.y
        let d = (dx * dx + dy * dy).squareRoot()
        if d > 1e-9 {
            let r = RingGeometry.hubRadius
            // SPEC NOTE: 11 §8 does not cover a move of under 44 pt (cursor inside the hub disc). The hairline is still
            // reported (the centre did move) but has zero length: it starts at the cursor.
            let from = d > r ? Point(x: c.x + dx / d * r, y: c.y + dy / d * r) : cursor
            line = Hairline(from: from, to: cursor)
        }
        return Placement(centre: c, cursor: cursor, box: box, hairline: line)
    }
}

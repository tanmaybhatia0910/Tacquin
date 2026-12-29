// ShellCore — the "C" stroke (docs/19 §1, §5 row C1). One touch's positions become a `StrokeTrack`, which says as it
// goes whether the touch is pointing or drawing; a lift while drawing is classified against the shape table.
// PURE: no Foundation, no AppKit, no clock (times arrive with the samples). Since C2 the reducer feeds it
// (`ShellReducer.followStroke`: which contact is tracked, a second contact or overflow dropping the track, the spent touch).
// Frame: mm, pad origin bottom-left, y up; counter-clockwise turning is positive.
// Every threshold is in `StrokeParams.v1`. Each is a docs/19 [assumption] checked against the owner's 30 recorded Cs
// (2026-11-15; one of them is a 26 mm straight slide, not a C) at the recorded rate (8 ms) and at 1/2, 1/3 and 1/4 of
// it, every phase. The note on each value gives the measured range and the margin.
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// One position of the touch: t in seconds (any increasing clock), x and y in mm.
public struct StrokeSample: Equatable, Sendable {
    public var t: Double
    public var x: Double
    public var y: Double
    public init(t: Double, x: Double, y: Double) { self.t = t; self.x = x; self.y = y }
}

public enum StrokeShape: String, Codable, Equatable, Sendable { case c }

/// Why a drawn stroke matched no row: the first bound of the row that it failed, in table order.
public enum StrokeMiss: String, Equatable, Sendable { case path, box, turning, against, gap, opening, duration }

/// What a lift means for the touch.
public enum StrokeLift: Equatable, Sendable {
    /// Never drawing, or pointing again after standing still: the lift commits as today.
    case pointing
    /// Drawn and matched: that shape's action runs.
    case recognised(StrokeShape)
    /// Drawn, no row matched: nothing fires.
    case unrecognised(StrokeMiss)
}

/// One row of the shape table (docs/19 §1): bounds on `StrokeFeatures`.
public struct StrokeRow: Codable, Equatable, Sendable {
    public var shape: StrokeShape
    public var pathMM: ClosedRange<Double>
    public var minHeightMM: Double
    public var minWidthMM: Double
    /// Signed net turning.
    public var turnDegrees: ClosedRange<Double>
    /// Turning against the main direction, as a share of all turning.
    public var maxAgainst: Double
    /// Start-to-end distance over the larger box side.
    public var minGap: Double
    /// Direction from the centroid to the midpoint of start and end (0 = right, counter-clockwise), and the tolerance.
    public var openingDegrees: Double
    public var openingToleranceDegrees: Double
    /// true: the start must lie above the end.
    public var startAboveEnd: Bool
    public var seconds: ClosedRange<Double>

    /// "Real" below is the 29 recorded Cs (trace 28, the straight slide, excluded) over every rate and phase tested.
    public static let c = StrokeRow(
        shape: .c,
        // Lower bound lowered from the spec's 35 to the drawing path: a 15 mm synthetic C (270°) has 35.3 mm. Real 43-92.
        pathMM: 25...220,
        // Spec. Real height >= 17.2, width >= 15.0.
        minHeightMM: 12, minWidthMM: 8,
        // Spec lower bound (real >= 179, 200 at the recorded rate). Upper raised from 330: real trace 15 turns 349° (its
        // end curls up). An O is rejected by the gap instead.
        turnDegrees: 150...400,
        // Spec. Real <= 0.10.
        maxAgainst: 0.15,
        // Lowered from 0.30: the lowest real C (trace 5) is 0.301, on the spec's bound; 0.20 keeps a third below it.
        minGap: 0.20,
        // Tightened from the spec's "midpoint right of the centroid" (±90°): real -16..+27°; a U opens at 90°, an arch
        // at -90°, a J hook at about 65°. Start above end: spec.
        openingDegrees: 0, openingToleranceDegrees: 45, startAboveEnd: true,
        // Spec. Real 0.26-0.60 s.
        seconds: 0.12...1.5)
}

/// The recogniser's numbers, frozen as `.v1` (docs/19 §1 "Tuning"). Codable so a config can carry them later (C2).
public struct StrokeParams: Codable, Equatable, Sendable {
    /// The track keeps a point each time the finger has moved this far, at most `maxPoints` (the newest).
    public var stepMM: Double
    public var maxPoints: Int
    /// Turning is measured on the path resampled at this spacing, so jitter cancels.
    public var turnStepMM: Double
    /// Pointing becomes drawing when, since the finger last stood still: the path is at least `drawPathMM`, the net
    /// turning at least `drawTurnDegrees` either way, and the last `drawPathMM` took at most `drawWindowSeconds`.
    public var drawPathMM: Double
    public var drawTurnDegrees: Double
    public var drawWindowSeconds: Double
    /// A finger within `stillMM` for `stillSeconds` stood still: pointing again, and the next stroke starts there.
    public var stillMM: Double
    public var stillSeconds: Double
    public var table: [StrokeRow]

    public static let v1 = StrokeParams(
        stepMM: 1, maxPoints: 256, turnStepMM: 2,
        // Spec values, kept: each has about 2x margin on the real Cs. Every real C would still enter drawing with a
        // 48 mm path (window scaled with it), with 200° of turning, or with 0.17 s for the window (its fastest 25 mm
        // >= 147 mm/s against the 80 mm/s here). Real entry comes 32-69% of the way through the stroke.
        drawPathMM: 25, drawTurnDegrees: 90, drawWindowSeconds: 0.31,
        // Spec, untuned: no recorded trace stands still.
        stillMM: 2, stillSeconds: 0.35,
        table: [.c])
}

/// What the classifier reads from a path, computed once (docs/19 §1).
public struct StrokeFeatures: Equatable, Sendable {
    public var pathMM: Double
    public var widthMM: Double
    public var heightMM: Double
    public var turnDegrees: Double
    public var against: Double
    public var gap: Double
    public var openingDegrees: Double
    /// Start y minus end y.
    public var startAboveEndMM: Double
    public var seconds: Double
}

public enum StrokeRecognizer {
    public static func features(_ pts: [StrokeSample], turnStepMM: Double) -> StrokeFeatures {
        guard let s = pts.first, let e = pts.last else {
            return StrokeFeatures(pathMM: 0, widthMM: 0, heightMM: 0, turnDegrees: 0, against: 0, gap: 0,
                                  openingDegrees: 0, startAboveEndMM: 0, seconds: 0)
        }
        let r = resample(pts, turnStepMM)
        let turns = turning(r)
        let net = turns.reduce(0, +)
        let pos = turns.filter { $0 > 0 }.reduce(0, +), neg = -turns.filter { $0 < 0 }.reduce(0, +)
        let w = pts.map(\.x).max()! - pts.map(\.x).min()!, h = pts.map(\.y).max()! - pts.map(\.y).min()!
        let side = max(w, h)
        // The centroid of the evenly spaced resample, so slow parts (more samples) do not pull it.
        let cx = r.map(\.x).reduce(0, +) / Double(r.count), cy = r.map(\.y).reduce(0, +) / Double(r.count)
        return StrokeFeatures(
            pathMM: length(pts), widthMM: w, heightMM: h, turnDegrees: net,
            against: pos + neg > 0 ? (net >= 0 ? neg : pos) / (pos + neg) : 0,
            gap: side > 0 ? distance(s, e) / side : 0,
            openingDegrees: atan2((s.y + e.y) / 2 - cy, (s.x + e.x) / 2 - cx) * 180 / .pi,
            startAboveEndMM: s.y - e.y, seconds: e.t - s.t)
    }

    /// nil when the features fit every bound of the row.
    public static func miss(_ f: StrokeFeatures, _ row: StrokeRow) -> StrokeMiss? {
        if !row.pathMM.contains(f.pathMM) { return .path }
        if f.heightMM < row.minHeightMM || f.widthMM < row.minWidthMM { return .box }
        if !row.turnDegrees.contains(f.turnDegrees) { return .turning }
        if f.against > row.maxAgainst { return .against }
        if f.gap < row.minGap { return .gap }
        var off = (f.openingDegrees - row.openingDegrees).truncatingRemainder(dividingBy: 360)
        if off > 180 { off -= 360 } else if off < -180 { off += 360 }
        if abs(off) > row.openingToleranceDegrees || (row.startAboveEnd && f.startAboveEndMM <= 0) { return .opening }
        if !row.seconds.contains(f.seconds) { return .duration }
        return nil
    }

    /// The first row that fits. shortcut: with no match the reason is the first row's; report one per row once a
    /// second row exists.
    public static func classify(_ f: StrokeFeatures, _ table: [StrokeRow]) -> StrokeLift {
        if let row = table.first(where: { miss(f, $0) == nil }) { return .recognised(row.shape) }
        return .unrecognised(table.first.flatMap { miss(f, $0) } ?? .path)
    }

    static func distance(_ a: StrokeSample, _ b: StrokeSample) -> Double {
        ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
    }

    static func length(_ pts: [StrokeSample]) -> Double {
        zip(pts, pts.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }
    }

    /// Points every `step` mm along the polyline, from its first point (times interpolated).
    static func resample(_ pts: [StrokeSample], _ step: Double) -> [StrokeSample] {
        guard let first = pts.first else { return [] }
        var out = [first], carried = 0.0
        for (a, b) in zip(pts, pts.dropFirst()) {
            let seg = distance(a, b)
            var at = step - carried
            while at <= seg {
                let f = at / seg
                out.append(StrokeSample(t: a.t + f * (b.t - a.t), x: a.x + f * (b.x - a.x), y: a.y + f * (b.y - a.y)))
                at += step
            }
            carried = seg - (at - step)
        }
        return out
    }

    /// The signed turn at each inner point, in degrees (counter-clockwise positive).
    static func turning(_ r: [StrokeSample]) -> [Double] {
        guard r.count >= 3 else { return [] }
        return (1..<(r.count - 1)).map { i in
            let ux = r[i].x - r[i - 1].x, uy = r[i].y - r[i - 1].y, vx = r[i + 1].x - r[i].x, vy = r[i + 1].y - r[i].y
            return atan2(ux * vy - uy * vx, ux * vx + uy * vy) * 180 / .pi
        }
    }

    /// How long the last `mm` of the path took (infinity when the path is shorter).
    static func windowSeconds(_ pts: [StrokeSample], _ mm: Double) -> Double {
        guard let last = pts.last else { return .infinity }
        var acc = 0.0
        for i in stride(from: pts.count - 1, to: 0, by: -1) {
            let seg = distance(pts[i - 1], pts[i])
            if acc + seg >= mm {
                let f = (mm - acc) / seg
                return last.t - (pts[i].t - f * (pts[i].t - pts[i - 1].t))
            }
            acc += seg
        }
        return .infinity
    }
}

/// The positions of ONE touch, fed as they arrive. Main gets coalesced updates, so the track resamples by distance: a
/// skipped update only coarsens the line.
public struct StrokeTrack: Equatable, Sendable {
    /// At least `stepMM` apart, since the touch went down or last stood still.
    public private(set) var points: [StrokeSample] = []
    public private(set) var drawing = false
    /// Drawing at any time on this track, even if pointing again since (docs/19 §1 "Irreversible nodes").
    public private(set) var everDrew = false
    /// Where the finger has stayed within `stillMM` since.
    private var anchor: StrokeSample?
    /// The newest sample fed, kept as a point or not: where the finger was last seen.
    public private(set) var latest: StrokeSample?

    public init() {}

    /// When the finger last moved beyond `stillMM`: it has stood still once `stillSince + stillSeconds` is reached.
    public var stillSince: Double? { anchor?.t }

    /// Standing still is seen only on arriving samples, so the reducer calls this on its tick (C2): no update by `t`
    /// means the finger is still where it was last seen.
    public mutating func hold(at t: Double, _ p: StrokeParams) {
        guard let l = latest, t > l.t else { return }
        add(StrokeSample(t: t, x: l.x, y: l.y), p)
    }

    public mutating func add(_ s: StrokeSample, _ p: StrokeParams) {
        latest = s
        if let a = anchor, StrokeRecognizer.distance(a, s) <= p.stillMM {
            if s.t - a.t >= p.stillSeconds {
                drawing = false
                points = [s]
                return
            }
        } else {
            anchor = s
        }
        guard let last = points.last else { points = [s]; return }
        guard StrokeRecognizer.distance(last, s) >= p.stepMM else { return }
        points.append(s)
        if points.count > p.maxPoints { points.removeFirst(points.count - p.maxPoints) }
        if !drawing && StrokeRecognizer.length(points) >= p.drawPathMM
            && StrokeRecognizer.windowSeconds(points, p.drawPathMM) <= p.drawWindowSeconds
            && abs(StrokeRecognizer.turning(StrokeRecognizer.resample(points, p.turnStepMM)).reduce(0, +))
                >= p.drawTurnDegrees {
            drawing = true
            everDrew = true
        }
    }

    /// The touch lifted. A still tail adds no point, so it is not timed (docs/19 §1 "minus any still tail").
    public func lift(_ p: StrokeParams) -> StrokeLift {
        guard drawing else { return .pointing }
        return StrokeRecognizer.classify(StrokeRecognizer.features(points, turnStepMM: p.turnStepMM), p.table)
    }
}

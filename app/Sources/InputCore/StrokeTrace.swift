// InputCore — recorded stroke traces (docs/19 §1 and §5 row C0): the file format of `tacquin record-strokes`, the
// cutting of one sample out of the pad frames, and the summary of `tacquin check strokes`. PURE: no clock reads, no
// OS calls, no I/O (the callers read and write the files). Foundation only for JSON and String(format:).
//
// Format, version 1: JSON lines, one touch per line, each line self-contained:
//   {"contact":3,"dead_zone_mm":8,"label":"C","map":"A","pad_mm":[121.94,74.08],"points":[[0,80.1,60.2],...],"v":1}
// `points` are [t, x, y]: t in seconds since the contact touched down (the arrival of its first frame), x and y in mm,
// pad origin bottom-left, y up (TapCore's frame). PRIVACY: finger positions only. No screen content, no app names,
// no key data, no wall-clock time (the file name carries the session's start); safe to commit as fixtures.
import Foundation
import ShellCore

/// One position of the recorded contact. Stored to 0.1 ms and 0.01 mm, so a trace equals itself after a round trip.
public struct StrokePoint: Equatable, Sendable {
    public var t: Double
    public var x: Double
    public var y: Double
    public init(t: Double, x: Double, y: Double) {
        self.t = (t * 10_000).rounded() / 10_000
        self.x = (x * 100).rounded() / 100
        self.y = (y * 100).rounded() / 100
    }
}

public enum StrokeTraceError: Error, Equatable, Sendable, CustomStringConvertible {
    case notATrace
    case unsupportedVersion(Int)
    case invalid(String)

    public var description: String {
        switch self {
        case .notATrace: return "not a stroke trace (no JSON object with a version \"v\")"
        case .unsupportedVersion(let v): return "unsupported trace version \(v) (this build reads \(StrokeTrace.version))"
        case .invalid(let why): return "invalid trace: \(why)"
        }
    }
}

public struct StrokeTrace: Equatable, Sendable {
    public static let version = 1
    /// About 33 s at 125 frames per second. Longer touches are not saved, and lines with more are rejected.
    public static let maxPoints = 4096

    /// Given at record time ("C", "pick"): 1 to 32 of A-Z a-z 0-9 _ -. It becomes a file name prefix.
    public var label: String
    public var padWidthMM: Double
    public var padHeightMM: Double
    public var mapKind: MapKind
    public var deadZoneMM: Double
    /// The framework's contact id (not a position, not a person).
    public var contact: Int32
    public var points: [StrokePoint]

    public init(label: String, padWidthMM: Double, padHeightMM: Double, mapKind: MapKind, deadZoneMM: Double,
                contact: Int32, points: [StrokePoint]) {
        self.label = label; self.padWidthMM = padWidthMM; self.padHeightMM = padHeightMM; self.mapKind = mapKind
        self.deadZoneMM = deadZoneMM; self.contact = contact; self.points = points
    }

    public static func isValidLabel(_ s: String) -> Bool {
        (1...32).contains(s.utf8.count) && s.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A) || b == 0x5F || b == 0x2D
        }
    }

    /// Seconds from the first point to the last.
    public var duration: Double { (points.last?.t ?? 0) - (points.first?.t ?? 0) }

    /// Length of the polyline through the points, in mm.
    public var pathMM: Double {
        zip(points, points.dropFirst()).reduce(0) { sum, p in
            let dx = p.1.x - p.0.x, dy = p.1.y - p.0.y
            return sum + (dx * dx + dy * dy).squareRoot()
        }
    }

    /// The trace as one JSON line, keys sorted, no newline. JSONEncoder writes each number in its shortest form
    /// (74.08, not JSONSerialization's 74.079999999999998), which keeps files a third of the size.
    public var line: Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        let w = Wire(v: StrokeTrace.version, label: label, pad_mm: [padWidthMM, padHeightMM], map: mapKind.rawValue,
                     dead_zone_mm: deadZoneMM, contact: contact, points: points.map { [$0.t, $0.x, $0.y] })
        return (try? e.encode(w)) ?? Data()
    }

    private struct Head: Decodable { let v: Int }
    private struct Wire: Codable {
        let v: Int
        let label: String
        let pad_mm: [Double]
        let map: String
        let dead_zone_mm: Double
        let contact: Int32
        let points: [[Double]]
    }

    /// One line back into a trace. Never traps: anything malformed, of another version or out of range is an error.
    public static func decode(_ line: Data) -> Result<StrokeTrace, StrokeTraceError> {
        let d = JSONDecoder()
        guard let head = try? d.decode(Head.self, from: line) else { return .failure(.notATrace) }
        guard head.v == version else { return .failure(.unsupportedVersion(head.v)) }
        let w: Wire
        do { w = try d.decode(Wire.self, from: line) } catch { return .failure(.invalid("missing or mistyped field")) }
        guard isValidLabel(w.label) else { return .failure(.invalid("label must be 1-32 of A-Z a-z 0-9 _ -")) }
        guard w.pad_mm.count == 2, w.pad_mm.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 1000 }) else {
            return .failure(.invalid("pad_mm must be [width, height], each in (0, 1000]"))
        }
        guard let kind = MapKind(rawValue: w.map) else { return .failure(.invalid("map must be A or B")) }
        guard w.dead_zone_mm.isFinite, w.dead_zone_mm >= 0, w.dead_zone_mm <= 100 else {
            return .failure(.invalid("dead_zone_mm must be in [0, 100]"))
        }
        guard (1...maxPoints).contains(w.points.count) else {
            return .failure(.invalid("points must hold 1 to \(maxPoints) entries"))
        }
        var pts: [StrokePoint] = []
        pts.reserveCapacity(w.points.count)
        for (i, p) in w.points.enumerated() {
            guard p.count == 3, p.allSatisfy({ $0.isFinite }), p[0] >= 0, abs(p[1]) <= 1000, abs(p[2]) <= 1000 else {
                return .failure(.invalid("point \(i) must be [t >= 0, x, y] in seconds and mm"))
            }
            let q = StrokePoint(t: p[0], x: p[1], y: p[2])
            if let last = pts.last, q.t < last.t { return .failure(.invalid("point \(i) goes back in time")) }
            pts.append(q)
        }
        return .success(StrokeTrace(label: w.label, padWidthMM: w.pad_mm[0], padHeightMM: w.pad_mm[1], mapKind: kind,
                                    deadZoneMM: w.dead_zone_mm, contact: w.contact, points: pts))
    }
}

/// Cuts one sample out of the pad frames for the recorder. Idle until `arm`; then the first active contact that
/// touches down at or after the arming time is followed until it lifts (saved) or the sample is spoiled (rejected).
/// Either way it is idle again. Frames of other devices are ignored.
/// SPEC NOTE (docs/19 §1 "Any second active contact ... drops the track"): a sample during which any other active
/// (not resting) contact is on the pad, or a frame is unreadable, is rejected rather than saved, so every saved trace
/// is a touch the C2 track would follow. A finger resting elsewhere (a thumb) is allowed.
public struct StrokeCapture {
    public enum Outcome: Equatable, Sendable {
        case saved(StrokeTrace)
        case rejected(String)
    }

    public let label: String
    public let config: ShellConfig
    public let device: Int32
    public private(set) var armedAt: Double?
    private var id: Int32?
    private var downAt = 0.0
    private var points: [StrokePoint] = []

    public init(label: String, config: ShellConfig, device: Int32) {
        self.label = label
        self.config = config
        self.device = device
    }

    public var isIdle: Bool { armedAt == nil }
    public var isFollowing: Bool { id != nil }

    /// Only a touch that starts at or after `t` (the frames' arrival clock) becomes the sample.
    public mutating func arm(at t: Double) {
        armedAt = t
        id = nil
        points = []
    }

    public mutating func feed(_ s: PadFrameState) -> Outcome? {
        guard let armed = armedAt, s.device == device else { return nil }
        if s.overflow { return id == nil ? nil : end(.rejected("too many contacts on the pad")) }
        if id == nil {
            guard let i = (0..<s.count).first(where: { !s[$0].resting && s[$0].downAt >= armed - 1e-9 }) else { return nil }
            id = s[i].id
            downAt = s[i].downAt
        }
        var mine: PadContact?
        for i in 0..<s.count where s[i].id == id && s[i].downAt == downAt { mine = s[i] }
        guard let c = mine else {
            let trace = StrokeTrace(label: label, padWidthMM: config.padWidthMM, padHeightMM: config.padHeightMM,
                                    mapKind: config.mapKind, deadZoneMM: config.deadZoneMM, contact: id ?? -1,
                                    points: points)
            return end(.saved(trace))
        }
        for i in 0..<s.count where !s[i].resting && !(s[i].id == c.id && s[i].downAt == c.downAt) {
            return end(.rejected("a second finger was on the pad"))
        }
        guard points.count < StrokeTrace.maxPoints else {
            return end(.rejected("longer than \(StrokeTrace.maxPoints) frames"))
        }
        points.append(StrokePoint(t: s.arrival - downAt, x: Double(c.xMM), y: Double(c.yMM)))
        return nil
    }

    private mutating func end(_ o: Outcome) -> Outcome {
        armedAt = nil
        id = nil
        points = []
        return o
    }
}

/// `tacquin check strokes <folder>`: traces per label with duration and path-length ranges, and every line or file
/// that does not read back. The caller lists the folder's .jsonl files and reads them (nil: could not be read).
public struct StrokeCheck: Sendable {
    public struct Ranges: Equatable, Sendable {
        public var count = 0
        public var duration: ClosedRange<Double> = 0...0
        public var pathMM: ClosedRange<Double> = 0...0
    }

    public private(set) var files = 0
    public private(set) var traces = 0
    public private(set) var labels: [String: Ranges] = [:]
    /// "<file> line <n>: <reason>" or "<file>: <reason>".
    public private(set) var broken: [String] = []

    public init(files input: [(name: String, text: String?)]) {
        for f in input {
            files += 1
            guard let text = f.text else {
                broken.append("\(f.name): unreadable (not a regular UTF-8 file of at most 16 MB)")
                continue
            }
            for (i, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() where !line.isEmpty {
                switch StrokeTrace.decode(Data(line.utf8)) {
                case .failure(let e): broken.append("\(f.name) line \(i + 1): \(e)")
                case .success(let tr): add(tr)
                }
            }
        }
    }

    private mutating func add(_ tr: StrokeTrace) {
        traces += 1
        let d = tr.duration, p = tr.pathMM
        guard var r = labels[tr.label] else {
            labels[tr.label] = Ranges(count: 1, duration: d...d, pathMM: p...p)
            return
        }
        r.count += 1
        r.duration = min(r.duration.lowerBound, d)...max(r.duration.upperBound, d)
        r.pathMM = min(r.pathMM.lowerBound, p)...max(r.pathMM.upperBound, p)
        labels[tr.label] = r
    }

    public var report: [String] {
        var out = ["files: \(files), traces: \(traces), broken: \(broken.count)"]
        for (label, r) in labels.sorted(by: { $0.key < $1.key }) {
            out.append("  \(label): \(r.count) traces, " + String(format: "duration %.2f-%.2f s, path %.1f-%.1f mm",
                       r.duration.lowerBound, r.duration.upperBound, r.pathMM.lowerBound, r.pathMM.upperBound))
        }
        for b in broken.prefix(50) { out.append("  BROKEN \(b)") }
        if broken.count > 50 { out.append("  ... and \(broken.count - 50) more") }
        return out
    }
}

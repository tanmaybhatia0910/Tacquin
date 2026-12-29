// InputCore — recorded two-finger takes (design notes, the wheel's recording step): the file format of
// `tacquin record-orbits`, the cutting of one take out of the pad frames, and the summary the recorder prints per take.
// PURE: no clock reads, no OS calls, no I/O (the recorder writes the file). Foundation only for JSON.
//
// Format, version 1: JSON lines, one take per line, each line self-contained:
//   {"frames":[[0,0,40.1,30.2,1,60.5,31],...],"label":"orbit-cw","pad_mm":[121.94,74.08],"v":1}
// Each frame is [t, k, x, y, k, x, y, ...]: t in seconds since the take's first frame, then every contact on the pad
// (1 to 3; a thumb resting from before the take included) as k, x, y. k is a take-local key, 0, 1, 2 ... in order of
// first appearance, one per touch (the framework reuses ids, so a finger that lands again gets a new key). x and y in
// mm, pad origin bottom-left, y up, as StrokeTrace (normalised x = x / pad_mm[0]). PRIVACY: finger positions and the
// label only: no screen content, no app names, no key data, no wall-clock time (the file name carries the start).
import Foundation
import ShellCore

/// One contact in one frame. Stored to 0.01 mm, so a trace equals itself after a round trip.
public struct OrbitContact: Equatable, Sendable {
    public var key: Int
    public var x: Double
    public var y: Double
    public init(key: Int, x: Double, y: Double) {
        self.key = key
        self.x = (x * 100).rounded() / 100
        self.y = (y * 100).rounded() / 100
    }
}

/// One pad frame of the take. t stored to 0.1 ms.
public struct OrbitFrame: Equatable, Sendable {
    public var t: Double
    public var contacts: [OrbitContact]
    public init(t: Double, contacts: [OrbitContact]) {
        self.t = (t * 10_000).rounded() / 10_000
        self.contacts = contacts
    }
}

public enum OrbitTraceError: Error, Equatable, Sendable {
    case notATrace
    case unsupportedVersion(Int)
    case invalid(String)
}

public struct OrbitTrace: Equatable, Sendable {
    public static let version = 1
    /// About 33 s at 125 frames per second, as StrokeTrace.
    public static let maxFrames = StrokeTrace.maxPoints
    public static let maxContacts = 3
    /// The owner's take kinds, one per run (`--label`). A fixed list, so a typo never starts a separate dataset.
    public static let labels = ["orbit-cw", "orbit-ccw", "scroll", "pinch", "rest", "thumb-finger", "other"]

    public var label: String
    public var padWidthMM: Double
    public var padHeightMM: Double
    public var frames: [OrbitFrame]

    public init(label: String, padWidthMM: Double, padHeightMM: Double, frames: [OrbitFrame]) {
        self.label = label; self.padWidthMM = padWidthMM; self.padHeightMM = padHeightMM; self.frames = frames
    }

    public var duration: Double { (frames.last?.t ?? 0) - (frames.first?.t ?? 0) }

    /// What the recorder prints after a take: the degrees the two-finger line turned (counter-clockwise positive),
    /// over the frames with exactly two contacts, summed across pair changes (a new pair restarts the line); and the
    /// farthest the pair's centroid moved from where that pair started, in mm.
    public var summary: (pairFrames: Int, turnedDegrees: Double, peakDriftMM: Double) {
        var angle = OrbitAngle()
        var pair: [Int] = [], origin = (x: 0.0, y: 0.0)
        var n = 0, drift = 0.0
        for f in frames where f.contacts.count == 2 {
            let (a, b) = f.contacts[0].key < f.contacts[1].key ? (f.contacts[0], f.contacts[1]) : (f.contacts[1], f.contacts[0])
            let c = OrbitAngle.centroid(ax: a.x, ay: a.y, bx: b.x, by: b.y)
            if pair != [a.key, b.key] {
                pair = [a.key, b.key]
                angle.restart()
                origin = c
            }
            angle.feed(ax: a.x, ay: a.y, bx: b.x, by: b.y)
            n += 1
            drift = max(drift, hypot(c.x - origin.x, c.y - origin.y))
        }
        return (n, angle.turned * 180 / .pi, drift)
    }

    /// The take as one JSON line, keys sorted, no newline (JSONEncoder: numbers in their shortest form).
    public var line: Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        let w = Wire(v: OrbitTrace.version, label: label, pad_mm: [padWidthMM, padHeightMM],
                     frames: frames.map { f in [f.t] + f.contacts.flatMap { [Double($0.key), $0.x, $0.y] } })
        return (try? e.encode(w)) ?? Data()
    }

    private struct Head: Decodable { let v: Int }
    private struct Wire: Codable {
        let v: Int
        let label: String
        let pad_mm: [Double]
        let frames: [[Double]]
    }

    /// One line back into a take. Never traps: anything malformed, of another version or out of range is an error.
    public static func decode(_ line: Data) -> Result<OrbitTrace, OrbitTraceError> {
        let d = JSONDecoder()
        guard let head = try? d.decode(Head.self, from: line) else { return .failure(.notATrace) }
        guard head.v == version else { return .failure(.unsupportedVersion(head.v)) }
        let w: Wire
        do { w = try d.decode(Wire.self, from: line) } catch { return .failure(.invalid("missing or mistyped field")) }
        guard labels.contains(w.label) else { return .failure(.invalid("label must be one of \(labels)")) }
        guard w.pad_mm.count == 2, w.pad_mm.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 1000 }) else {
            return .failure(.invalid("pad_mm must be [width, height], each in (0, 1000]"))
        }
        guard (1...maxFrames).contains(w.frames.count) else {
            return .failure(.invalid("frames must hold 1 to \(maxFrames) entries"))
        }
        var frames: [OrbitFrame] = []
        frames.reserveCapacity(w.frames.count)
        for (i, f) in w.frames.enumerated() {
            let n = (f.count - 1) / 3
            guard (f.count - 1) % 3 == 0, (1...maxContacts).contains(n), f.allSatisfy({ $0.isFinite }), f[0] >= 0 else {
                return .failure(.invalid("frame \(i) must be [t >= 0, then 1 to \(maxContacts) of key, x, y]"))
            }
            var cs: [OrbitContact] = []
            for j in 0..<n {
                let k = f[1 + 3 * j], x = f[2 + 3 * j], y = f[3 + 3 * j]
                guard k >= 0, k < Double(maxFrames * maxContacts), k.rounded() == k, abs(x) <= 1000, abs(y) <= 1000,
                      !cs.contains(where: { $0.key == Int(k) }) else {
                    return .failure(.invalid("frame \(i) contact \(j) must be a new key >= 0 and x, y in mm"))
                }
                cs.append(OrbitContact(key: Int(k), x: x, y: y))
            }
            let fr = OrbitFrame(t: f[0], contacts: cs)
            if let last = frames.last, fr.t < last.t { return .failure(.invalid("frame \(i) goes back in time")) }
            frames.append(fr)
        }
        return .success(OrbitTrace(label: w.label, padWidthMM: w.pad_mm[0], padHeightMM: w.pad_mm[1], frames: frames))
    }
}

/// Cuts one take out of the pad frames. Idle until `arm`; the take starts at the first frame holding a contact that
/// touched down at or after the arming time and ends at the first frame holding none (so a thumb resting from before
/// is recorded but does not hold the take open). Saved if two contacts were ever down together; rejected for an
/// unreadable frame, more than `maxContacts` contacts, or more than `maxFrames` frames. Either way it is idle again.
/// Frames of other devices are ignored.
public struct OrbitCapture {
    public enum Outcome: Equatable, Sendable {
        case saved(OrbitTrace)
        case rejected(String)
    }

    public let label: String
    public let padWidthMM: Double
    public let padHeightMM: Double
    public let device: Int32
    public private(set) var armedAt: Double?
    private var startedAt: Double?
    /// Index = the take-local key of that touch.
    private var touches: [(id: Int32, downAt: Double)] = []
    private var frames: [OrbitFrame] = []
    private var most = 0

    public init(label: String, padWidthMM: Double, padHeightMM: Double, device: Int32) {
        self.label = label
        self.padWidthMM = padWidthMM
        self.padHeightMM = padHeightMM
        self.device = device
    }

    public var isIdle: Bool { armedAt == nil }
    public var isFollowing: Bool { startedAt != nil }

    public mutating func arm(at t: Double) {
        armedAt = t
        startedAt = nil
        touches = []
        frames = []
        most = 0
    }

    public mutating func feed(_ s: PadFrameState) -> Outcome? {
        guard let armed = armedAt, s.device == device else { return nil }
        if s.overflow { return startedAt == nil ? nil : end(.rejected("too many contacts on the pad")) }
        let fresh = (0..<s.count).contains { s[$0].downAt >= armed - 1e-9 }
        guard let start = startedAt ?? (fresh ? s.arrival : nil) else { return nil }
        startedAt = start
        guard fresh else {
            guard most >= 2 else { return end(.rejected("never two fingers on the pad at once")) }
            return end(.saved(OrbitTrace(label: label, padWidthMM: padWidthMM, padHeightMM: padHeightMM, frames: frames)))
        }
        guard s.count <= OrbitTrace.maxContacts else {
            return end(.rejected("more than \(OrbitTrace.maxContacts) fingers on the pad"))
        }
        guard frames.count < OrbitTrace.maxFrames else {
            return end(.rejected("longer than \(OrbitTrace.maxFrames) frames"))
        }
        var cs: [OrbitContact] = []
        for i in 0..<s.count {
            let c = s[i]
            let k = touches.firstIndex { $0.id == c.id && $0.downAt == c.downAt } ?? touches.count
            if k == touches.count { touches.append((c.id, c.downAt)) }
            cs.append(OrbitContact(key: k, x: Double(c.xMM), y: Double(c.yMM)))
        }
        most = max(most, s.count)
        frames.append(OrbitFrame(t: s.arrival - start, contacts: cs))
        return nil
    }

    private mutating func end(_ o: Outcome) -> Outcome {
        armedAt = nil
        startedAt = nil
        touches = []
        frames = []
        return o
    }
}

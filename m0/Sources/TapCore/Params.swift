// TapCore — every threshold in spec §4 and §5, with the defaults given there.
// Internal units: seconds and millimetres. The text interface (`value(of:)`, `set(_:_:)`) uses the spec's
// units: milliseconds for times, millimetres for distances, frames for minDuration, a count for peakContacts.

public struct Params: Sendable, Equatable {
    // §4 table
    /// All peak contacts down within this of the first (s).
    public var onsetWindow: Double = 0.080
    /// Exactly this many active contacts; one more at any time rejects.
    public var peakContacts: Int = 3
    /// First down to last lift (s). Not applied to the hold variant (it fires while still down).
    public var maxDuration: Double = 0.250
    /// Rejects single-frame noise: frames during which all peak contacts were down together.
    public var minDurationFrames: Int = 2
    /// Each contact: greatest distance from its own first position (mm).
    public var maxTravel: Double = 2.0
    /// Centroid of the candidate contacts minus the centroid of their first positions (mm).
    public var maxCentroidTravel: Double = 1.5
    /// First lift to last lift (s).
    public var liftWindow: Double = 0.080
    /// Smallest pairwise distance between peak contacts (mm); rejects a palm blob.
    public var spreadMin: Double = 8
    /// Largest pairwise distance between peak contacts (mm).
    public var spreadMax: Double = 90
    /// No new candidate this long after a fire (s).
    public var refractory: Double = 0.150
    /// Any candidate older than this is discarded (s).
    public var staleCandidate: Double = 1.0

    // §4 resting rule: a contact is resting, and ignored, if it has been down at least `restMinDown`
    // and moved under `restMaxMove` in the last `restWindow` (a parked thumb).
    public var restMinDown: Double = 0.500
    public var restWindow: Double = 0.200
    public var restMaxMove: Double = 1.0

    // §5 variants
    /// Three-finger hold: §4 through HELD, then fire while down this long after first down (s). nil = tap.
    public var holdAt: Double? = nil
    /// Modifier + tap: Option must be held at first down, or no candidate starts.
    public var requireOption: Bool = false

    public init() {}

    // MARK: Presets (spec §4, §5)

    /// §4 defaults: the three-finger tap.
    public static let tap3 = Params()

    /// The M1 trigger, frozen by the owner (docs/03-decisions.md D11, 2026-11-13): §4 defaults except
    /// onsetWindow = 50 ms, maxTravel = 4 mm, maxCentroidTravel = 3 mm. The app uses this; `tap3` stays the
    /// spec default because the m0 fixtures are written against it.
    public static let frozenM1: Params = {
        var p = Params()
        p.onsetWindow = 0.050
        p.maxTravel = 4.0
        p.maxCentroidTravel = 3.0
        return p
    }()

    /// The comparison triggers of §5 are "§4 with ...": they inherit the base set, then override.
    public static func fourFingerTap(base: Params) -> Params {
        var p = base
        p.peakContacts = 4
        p.spreadMax = 110
        return p
    }

    public static func threeFingerHold(base: Params) -> Params {
        var p = base
        p.holdAt = 0.300
        return p
    }

    public static func modifierTap(base: Params) -> Params {
        var p = base
        p.requireOption = true
        p.maxDuration = 0.400
        p.maxTravel = 4.0
        return p
    }

    // MARK: Text interface in spec units

    /// Tunable names, in spec units. `holdAt` and `requireOption` define a variant and are not tunable.
    public static let tunableNames: [String] = [
        "onsetWindow", "peakContacts", "maxDuration", "minDuration", "maxTravel", "maxCentroidTravel",
        "liftWindow", "spreadMin", "spreadMax", "refractory", "staleCandidate",
        "restMinDown", "restWindow", "restMaxMove",
    ]

    public static func unit(of name: String) -> String {
        switch name {
        case "peakContacts": return "count"
        case "minDuration": return "frames"
        case "maxTravel", "maxCentroidTravel", "spreadMin", "spreadMax", "restMaxMove": return "mm"
        default: return "ms"
        }
    }

    public func value(of name: String) -> Double? {
        switch name {
        case "onsetWindow": return onsetWindow * 1000
        case "peakContacts": return Double(peakContacts)
        case "maxDuration": return maxDuration * 1000
        case "minDuration": return Double(minDurationFrames)
        case "maxTravel": return maxTravel
        case "maxCentroidTravel": return maxCentroidTravel
        case "liftWindow": return liftWindow * 1000
        case "spreadMin": return spreadMin
        case "spreadMax": return spreadMax
        case "refractory": return refractory * 1000
        case "staleCandidate": return staleCandidate * 1000
        case "restMinDown": return restMinDown * 1000
        case "restWindow": return restWindow * 1000
        case "restMaxMove": return restMaxMove
        case "holdAt": return holdAt.map { $0 * 1000 }
        default: return nil
        }
    }

    /// Sets one tunable in spec units. Returns false for an unknown name or an out-of-range value.
    public mutating func set(_ name: String, _ v: Double) -> Bool {
        guard v.isFinite, v >= 0 else { return false }
        switch name {
        case "onsetWindow": onsetWindow = v / 1000
        case "peakContacts":
            guard v >= 1, v <= 7, v == v.rounded() else { return false }
            peakContacts = Int(v)
        case "maxDuration": maxDuration = v / 1000
        case "minDuration":
            guard v == v.rounded() else { return false }
            minDurationFrames = Int(v)
        case "maxTravel": maxTravel = v
        case "maxCentroidTravel": maxCentroidTravel = v
        case "liftWindow": liftWindow = v / 1000
        case "spreadMin": spreadMin = v
        case "spreadMax": spreadMax = v
        case "refractory": refractory = v / 1000
        case "staleCandidate": staleCandidate = v / 1000
        case "restMinDown": restMinDown = v / 1000
        case "restWindow": restWindow = v / 1000
        case "restMaxMove": restMaxMove = v
        default: return false
        }
        return true
    }
}

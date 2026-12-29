// ShellCore — the drop ring (owner, 2026-12-29; docs/19 "Tools beside the ring"): while files are dragged, a ring of places to
// let them go. PURE: which places, when it opens and goes, what a drop does and is called. Platform/Act/FileDrop does the work,
// HUD/DropPanel draws it, App/DropRing joins them. It is no part of the menu ring: no gate, no freeze, no reducer.

/// What a drag's source allows, and what a drop answers. NSDragOperation's raw values, so they pass through unread.
public struct DropOps: OptionSet, Equatable, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let copy = DropOps(rawValue: 1), link = DropOps(rawValue: 2), generic = DropOps(rawValue: 4), move = DropOps(rawValue: 16)
}

public struct DropPlace: Equatable, Sendable {
    public let name: String, path: String, symbol: String
    /// Every dragged file is on this folder's volume (else a drop copies).
    public let sameVolume: Bool
    /// Every dragged file is in it already: not offered.
    public let holdsAll: Bool
    public init(name: String, path: String, symbol: String, sameVolume: Bool, holdsAll: Bool) {
        self.name = name; self.path = path; self.symbol = symbol; self.sameVolume = sameVolume; self.holdsAll = holdsAll
    }
}

public struct DropApp: Equatable, Sendable {
    /// Its bundle id: two copies of an app are one place.
    public let id: String
    public let name: String, path: String
    public init(id: String, name: String, path: String) { self.id = id; self.name = name; self.path = path }
}

public enum DropTarget: Equatable, Sendable {
    case shelf, airDrop, folder(DropPlace), app(DropApp)

    public var title: String {
        switch self {
        case .shelf: return "Shelf"
        case .airDrop: return "AirDrop"
        case .folder(let p): return p.name
        case .app(let a): return a.name
        }
    }

    /// For the log: never a name.
    public var kind: String {
        switch self {
        case .shelf: return "shelf"
        case .airDrop: return "airdrop"
        case .folder: return "folder"
        case .app: return "app"
        }
    }

    /// What letting go here does, for the ring's caption.
    public func caption(_ answer: DropOps) -> String {
        switch self {
        case .shelf: return "Put on the shelf"
        case .airDrop: return "Send with AirDrop"
        case .folder(let p): return (answer == .copy ? "Copy to " : "Move to ") + p.name
        case .app(let a): return "Open in " + a.name
        }
    }
}

public enum DropRules {
    public static let maxApps = 3

    /// AirDrop at the top, then the folders in the order given, then up to three apps that open every file, a default app first.
    /// `opening`: the apps for each kind of file dragged; `defaults`: the default app of each kind.
    public static func targets(airDrop: Bool, folders: [DropPlace], opening: [[DropApp]], defaults: [DropApp], own: String?) -> [DropTarget] {
        var apps: [DropApp] = []
        for a in defaults + (opening.first ?? []) where a.id != own && !apps.contains(where: { $0.id == a.id })
            && opening.allSatisfy({ $0.contains { $0.id == a.id } }) { apps.append(a) }
        return (airDrop ? [.airDrop] : []) + folders.filter { !$0.holdsAll }.map { .folder($0) } + apps.prefix(maxApps).map { .app($0) }
    }

    /// The shelf is always there and always first: straight up is the one place that stays where it is however many there are.
    public static func withShelf(_ others: [DropTarget]) -> [DropTarget] { [.shelf] + others }

    /// Whether the ring may open now. That files are really being dragged is `DragWatch`'s part. `out`: they are being taken off the shelf.
    public static func opens(on: Bool, dry: Bool, armed: Bool, ringOpen: Bool, up: Bool, out: Bool = false) -> Bool {
        on && !dry && armed && !ringOpen && !up && !out
    }

    /// The answer to a drag over `target`; empty refuses the drop. Moves on one volume, as Finder does; copies to another one, with
    /// Option, or when the source offers a copy and no move. `.generic` before `.move`: it promises the source nothing, so no source clears up after a move that may still fail.
    public static func answer(_ target: DropTarget, _ allowed: DropOps, option: Bool) -> DropOps {
        let first = { (ops: [DropOps]) in ops.first { allowed.contains($0) } ?? [] }
        guard case .folder(let p) = target else { return first([.generic, .copy, .link]) }
        return first(option || !p.sameVolume || allowed.contains(.copy) && !allowed.contains(.move) ? [.copy] : [.generic, .move, .copy])
    }

    /// The place under a point, both from the ring's centre; nil in the middle and outside.
    public static func hit(_ at: Point, centres: [Point], radius: Double) -> Int? {
        func d2(_ k: Int) -> Double { (at.x - centres[k].x) * (at.x - centres[k].x) + (at.y - centres[k].y) * (at.y - centres[k].y) }
        return centres.indices.filter { d2($0) <= radius * radius }.min { d2($0) < d2($1) }
    }
}

/// Whether files are being dragged: the drag pasteboard changed since the last drag ended, and holds file URLs. Its count is all that
/// is read until then. Never the clipboard.
public struct DragWatch: Equatable, Sendable {
    private var idle: Int
    public init(idle: Int) { self.idle = idle }
    public mutating func ended(count: Int) { idle = count }
    public func isFileDrag(button: Bool, count: Int, types: @autoclosure () -> [String]) -> Bool {
        button && count != idle && types().contains("public.file-url")
    }
}

/// Shaking the dragged file sideways: three turns within `seconds`, each after `leg` points back the other way.
public struct ShakeTracker: Equatable, Sendable {
    // shortcut: untuned (no recording of a shake), retune from use
    public static let leg = 40.0, seconds = 0.7, turns = 3
    private var far: Point?          // the farthest point of the leg under way
    private var way = 0.0            // 1 right, -1 left, 0 before the first leg
    private var times: [Double] = []
    public init() {}

    public mutating func feed(x: Double, y: Double, at t: Double) -> Bool {
        guard let f = far else { far = Point(x: x, y: y); return false }
        let leg = x - f.x
        if way != 0, leg * way >= 0 { far = Point(x: x, y: y); return false }
        guard abs(leg) >= Self.leg else { return false }
        guard abs(y - f.y) <= abs(leg) else { self = ShakeTracker(); return false }   // up and down, or a curve
        if way != 0 { times = times.suffix(Self.turns - 1) + [t] }
        way = leg > 0 ? 1 : -1
        far = Point(x: x, y: y)
        guard times.count == Self.turns, t - times[0] <= Self.seconds else { return false }
        self = ShakeTracker()
        return true
    }
}

/// The ring while it is up: what is lit, when it goes, and whether its panel may take the mouse at all (only while it is up).
public struct DropSession: Equatable, Sendable {
    /// Seconds with no place under the file, and between the button's release and the drop macOS then delivers.
    public static let idle = 15.0, grace = 0.5
    public private(set) var isUp = false
    public private(set) var lit: Int?
    /// The place that opened under the pointer (a ring moved in from a screen edge): it counts only once the file has left it.
    private var blocked: Int?
    private var seen = 0.0, released: Double?
    public init() {}

    public var takesMouse: Bool { isUp }

    public mutating func open(at now: Double, under: Int?) {
        self = DropSession()
        (isUp, blocked, seen) = (true, under, now)
    }

    /// The file is over place `k` (nil: over none); `takes`: a drop there would be accepted.
    public mutating func hover(_ k: Int?, takes: Bool, now: Double) {
        if k != blocked { blocked = nil }
        lit = isUp && takes && k != blocked ? k : nil
        if lit != nil { seen = now }
    }

    /// Why the ring goes now; nil while it stays.
    public mutating func tick(now: Double, button: Bool, escape: Bool) -> String? {
        guard isUp else { return nil }
        if !button, released == nil { released = now }
        let why = escape ? "escape" : released.map { lit == nil || now - $0 > Self.grace } == true ? "released"
            : now - seen > Self.idle ? "idle" : nil
        if why != nil { self = DropSession() }
        return why
    }

    /// The drop itself: the lit place, once.
    public mutating func take() -> Int? {
        defer { self = DropSession() }
        return lit
    }
}

public enum DropName {
    /// How many names are tried before a file counts as failed.
    public static let tries = 999

    /// "a.txt", then "a 2.txt", "a 3.txt". `folder`: a plain folder, whose name has no extension.
    public static func numbered(_ name: String, _ n: Int, folder: Bool) -> String {
        guard n > 1 else { return name }
        var cut = name.endIndex
        if !folder, let dot = name.lastIndex(of: "."), name.index(after: dot) != name.endIndex, name[..<dot].contains(where: { $0 != "." }) {
            cut = dot
            if name[..<dot].lowercased().hasSuffix(".tar"), name[..<dot].count > 4 { cut = name.index(dot, offsetBy: -4) }
        }
        return "\(name[..<cut]) \(n)\(name[cut...])"
    }
}

/// How a drop on a folder went, counts only.
public struct DropTally: Equatable, Sendable {
    public var moved = 0, copied = 0, already = 0, failed = 0
    /// macOS refused at least one of the failed.
    public var denied = false
    public init(moved: Int = 0, copied: Int = 0, already: Int = 0, failed: Int = 0, denied: Bool = false) {
        self.moved = moved; self.copied = copied; self.already = already; self.failed = failed; self.denied = denied
    }

    public var code: String { failed == 0 ? "done" : moved + copied + already == 0 ? "failed" : "partial" }

    /// The ring's last words.
    public func line(_ place: String, move: Bool) -> String {
        if failed > 0 {
            let all = moved + copied + already + failed
            return "Couldn't \(move ? "move" : "copy") \(all > failed ? "\(failed) of \(all) files" : failed == 1 ? "1 file" : "\(failed) files")"
        }
        if moved > 0 { return (copied > 0 ? "Moved and copied to " : "Moved to ") + place }
        return (copied > 0 ? "Copied to " : "Already in ") + place
    }
}

extension RingModel {
    /// The drop ring as a ring the HUD draws: place k at slot k, an app's icon by pin number (the HUD's `icons`), else its symbol.
    public static func drop(_ targets: [DropTarget], lit: Int?, caption: String) -> RingModel {
        let slots = targets.enumerated().map { k, t -> SlotView in
            var pin: Int?
            if case .app = t { pin = k + 1 }
            return SlotView(sector: k, slot: pin.map { .pin($0) } ?? .file, title: t.title, liveness: .live, lit: k == lit, armed: false, pin: pin, running: false)
        }
        let faces = targets.map { t -> SlotFace in
            switch t {
            case .shelf: return SlotFace(recent: nil, labelled: true, icon: MenuAction.shelf.symbol)
            case .airDrop: return SlotFace(recent: nil, labelled: true, icon: airDropSymbol)
            case .folder(let p): return SlotFace(recent: nil, labelled: true, icon: p.symbol)
            case .app: return SlotFace(recent: nil, labelled: true)
            }
        }
        return RingModel(level: .one, slots: slots, faces: faces, caption: caption, dotDegrees: nil, dotOnPad: nil, ink: nil, dial: nil)
    }

    /// macOS has no public symbol of AirDrop's own.
    static let airDropSymbol = "dot.radiowaves.left.and.right"
}

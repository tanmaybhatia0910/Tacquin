// selftest harness: a pass/fail counter, a recording session around the reducer, and fixtures.
import Foundation
import InputCore
import ShellCore
import TapCore

final class Checker {
    private(set) var passes = 0
    private(set) var failures = 0

    func section(_ title: String) { print("\n[\(title)]") }

    func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        if ok { passes += 1 } else { failures += 1 }
        let d = ok ? "" : detail()
        print("  \(ok ? "PASS" : "FAIL") \(name)\(d.isEmpty ? "" : "  — \(d)")")
    }
}

/// Drives the reducer and records every event with its time (the replay log).
struct Session {
    var s: ShellState
    var records: [ShellRecord] = []
    /// Effects of the last step.
    var fx: [Effect] = []

    init(_ s: ShellState) { self.s = s }

    @discardableResult
    mutating func send(_ e: ShellEvent, at t: Double) -> [Effect] {
        records.append(ShellRecord(t: t, event: e))
        let (n, fx) = ShellReducer.reduce(s, e, now: t)
        Trace.step(before: s, e, at: t, after: n, fx)
        s = n
        self.fx = fx
        return fx
    }

    var phase: Phase { s.phase }
    var hud: OpenHUD? { s.hud }
}

/// M3 oracle (docs/18 §5): every scripted step of the suite (state, effects, ring model, pick) folded into one FNV-1a
/// hash, so the menu-reading reducer is held to the pre-change one step for step. The golden value was taken from the
/// reducer before M3; `MenuWiringTests` compares it once the pre-existing groups have run.
enum Trace {
    nonisolated(unsafe) static var hash: UInt64 = 0xcbf29ce484222325
    nonisolated(unsafe) static var steps = 0
    /// docs/19 C2: steps that leave a touch drawing. Not hashed. Every fixture written before the stroke was wired must
    /// have none (StrokeWiringTests reads it before its own steps).
    nonisolated(unsafe) static var drawingSteps = 0
    static let names: [String?] = (1...12).map { "App\($0)" }

    static func add(_ text: String) {
        for b in text.utf8 { hash = (hash ^ UInt64(b)) &* 0x100000001b3 }
    }

    /// The state as JSON with each `level` written as its path (`[]` root, `[2]` E ▸), so the encoding of `Level`
    /// does not enter the hash, only its value.
    static func canonical(_ s: ShellState) -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        // The golden was taken with the pre-M3 enum ({"one":{}}, {"two":{"_0":"apps"}}), written the same way.
        let json = String(decoding: (try? e.encode(s)) ?? Data(), as: UTF8.self)
        return json.replacingOccurrences(of: #"\{"path":(\[[0-9,]*\])\}"#, with: "$1", options: .regularExpression)
    }

    static func step(before: ShellState, _ e: ShellEvent, at t: Double, after: ShellState, _ fx: [Effect]) {
        steps += 1
        if after.hud?.stroke?.drawing == true { drawingSteps += 1 }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let effects = String(decoding: (try? enc.encode(fx)) ?? Data(), as: UTF8.self)
        let ring = RingModel.make(after, pinNames: names).map {
            "\($0.slots)|\($0.caption)|\(String(describing: $0.dotDegrees))|\(String(describing: $0.dotOnPad))"
        } ?? "closed"
        var via = Pick.Via.click
        if case .pad = e { via = .release }
        let pick = Pick.from(before: before, effects: fx, eventTime: t, via: via).map {
            "\($0.sector) \($0.slot) \(String(describing: $0.pin)) \($0.action) \($0.lit) \($0.via) \($0.level.number) "
                + "\($0.openedAt) \($0.eventTime) \($0.fields["level"] as? Int ?? -1) \($0.fields["slot"] as? String ?? "")"
        } ?? "-"
        add("\(canonical(after))\n\(effects)\n\(ring)\n\(pick)\n")
    }
}

enum F {
    static let config = ShellConfig()
    static let screen = Rect(x: 0, y: 0, width: 1512, height: 944)
    static let cursor = Point(x: 700, y: 500)

    static func ctx(_ g: UInt64, cursor: Point = cursor, screen: Rect = screen) -> TapContext {
        TapContext(generation: g, cursor: cursor, visibleFrame: screen)
    }

    static let bundleIDs = ["com.apple.finder", "com.apple.Safari", "com.apple.Notes", "com.apple.TextEdit", "com.apple.mail",
                            "com.apple.Music", "com.apple.Photos", "com.apple.iCal", "com.apple.Maps", "com.apple.Preview",
                            "com.apple.Terminal", "com.apple.systempreferences", "com.apple.Podcasts", "com.apple.TV"]

    static func pins(_ n: Int = 12) -> Pins {
        .list((0..<n).map { PinEntry(bundleID: bundleIDs[$0], installed: true, running: $0 % 2 == 0) })
    }

    static func app(pid: Int32 = 501, bundle: String = "com.apple.TextEdit", launch: Double = 1000, name: String = "TextEdit",
                    url: String? = "/System/Applications/TextEdit.app", regular: Bool = true, own: Bool = false) -> AppRef {
        AppRef(identity: AppIdentity(pid: pid, bundleID: bundle, launchDate: launch), name: name, bundleURL: url,
               isRegular: regular, isOwnProcess: own)
    }

    static func win(_ id: UInt32?, _ title: String, x: Double = 100) -> WindowRef {
        WindowRef(id: id, title: title, frame: Rect(x: x, y: 100, width: 600, height: 400), minimised: false)
    }

    static let windows = [win(11, "One", x: 100), win(12, "Two", x: 140), win(13, "Three", x: 180)]

    static func object(_ app: AppRef = app(), windows: [WindowRef] = windows) -> ObjectSnapshot {
        ObjectSnapshot(noun: .window, app: app, window: windows.first, windows: windows)
    }

    static let finderObject = ObjectSnapshot(noun: .window, app: app(pid: 300, bundle: "com.apple.finder", launch: 1, name: "Finder",
                                                                       url: "/System/Library/CoreServices/Finder.app"),
                                             window: win(5, "Desktop"), windows: [win(5, "Desktop")])

    /// Map-A sector axes (degrees clockwise from north).
    static func axis(_ sector: Int, _ kind: MapKind = .A) -> Double {
        RingGeometry.sectors(kind)[sector].axisDegrees
    }

    /// A pad position at angle θ (clockwise from north) and radius r mm from the pad centre.
    static func pos(_ theta: Double, _ r: Double, _ c: ShellConfig = config) -> (Double, Double) {
        let rad = theta * Double.pi / 180
        return (c.padWidthMM / 2 + r * sin(rad), c.padHeightMM / 2 + r * cos(rad))
    }

    static func contact(_ theta: Double, _ r: Double = 20, id: Int32 = 1, downAt: Double, _ c: ShellConfig = config) -> ActiveContact {
        let (x, y) = pos(theta, r, c)
        return ActiveContact(id: id, xMM: x, yMM: y, downAt: downAt)
    }

    /// One active contact (plus `resting` parked contacts counted in `touching`).
    static func one(_ theta: Double, _ r: Double = 20, id: Int32 = 1, downAt: Double, resting: Int = 0,
                    _ c: ShellConfig = config) -> PadSnapshot {
        PadSnapshot(touching: 1 + resting, active: [contact(theta, r, id: id, downAt: downAt, c)])
    }

    static let liftedPad = PadSnapshot.empty
}

extension Session {
    /// Granted, pins set, opened at t0, and (if `object` is given) resolved 20 ms later.
    static func open(at t0: Double = 10, pins: Pins = F.pins(), object: ObjectSnapshot? = F.object(), generation: UInt64 = 1,
                     config: ShellConfig = F.config) -> Session {
        var x = Session(ShellState(config: config))
        x.send(.accessibilityChanged(granted: true), at: t0 - 2)
        x.send(.pinsChanged(pins), at: t0 - 1)
        x.send(.threeFingerTap(F.ctx(generation)), at: t0)
        if let o = object { x.send(.objectResolved(generation: generation, o), at: t0 + 0.02) }
        return x
    }

    /// A click whose contact landed 10 ms earlier (no preview yet, so raw geometry decides).
    @discardableResult
    mutating func click(sector: Int, at t: Double, r: Double = 20, kind: MapKind = .A, id: Int32 = 1) -> [Effect] {
        send(.leftMouseDown(F.one(F.axis(sector, kind), r, id: id, downAt: t - 0.010, s.config)), at: t)
    }

    /// The last pending commit id, if any.
    var pendingID: Int? { s.hud?.pending?.id }

    /// Answers the pending re-resolve with `fresh` 10 ms later.
    @discardableResult
    mutating func answer(_ fresh: ObjectSnapshot, at t: Double) -> [Effect] {
        guard let id = pendingID, let g = s.hud?.generation else { return [] }
        return send(.reResolved(generation: g, commit: id, fresh), at: t)
    }
}

// MARK: Effect queries

func fired(_ fx: [Effect]) -> Action? {
    for e in fx { if case .fire(let a) = e { return a } }
    return nil
}

func hidden(_ fx: [Effect]) -> CloseReason? {
    for e in fx { if case .hideHUD(let r, _) = e { return r } }
    return nil
}

func afterimage(_ fx: [Effect]) -> Int? {
    for e in fx { if case .hideHUD(_, let s) = e { return s } }
    return nil
}

func started(_ fx: [Effect], _ id: TimerID) -> Double? {
    for e in fx { if case .startTimer(let i, let d) = e, i == id { return d } }
    return nil
}

func index(_ fx: [Effect], _ p: (Effect) -> Bool) -> Int { fx.firstIndex(where: p) ?? -1 }

func near(_ a: Double?, _ b: Double, _ tol: Double = 1e-9) -> Bool {
    guard let a else { return false }
    return abs(a - b) <= tol
}

func fmt(_ v: Double, _ digits: Int = 3) -> String { String(format: "%.\(digits)f", v) }

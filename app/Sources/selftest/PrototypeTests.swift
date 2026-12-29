// Slices 3 and 4 self-tests, all pure: the ring as RingModel shows it (lit = fires), Dock pins from persistent-apps
// (ObjectModel), and the pick record. SAFETY: nothing here reads the real Dock, activates or launches anything.
import Foundation
import InputCore
import ObjectModel
import ShellCore
import TapCore

enum PrototypeTests {
    static func run(_ t: Checker) {
        dockParse(t)
        pinBuild(t)
        ringModel(t)
        litIsFired(t)
        picks(t)
    }

    // MARK: Fixtures shaped like `defaults read com.apple.dock persistent-apps`

    static func tile(_ bundle: String?, _ url: String?, label: String? = nil, type: String = "file-tile",
                     urlType: Int = 15) -> [String: Any] {
        var fd: [String: Any] = ["_CFURLStringType": urlType]
        if let url { fd["_CFURLString"] = url }
        var td: [String: Any] = ["file-data": fd, "file-type": 41]
        if let bundle { td["bundle-identifier"] = bundle }
        if let label { td["file-label"] = label }
        return ["tile-type": type, "tile-data": td, "GUID": 1234]
    }

    static func spacer(_ type: String = "spacer-tile") -> [String: Any] { ["tile-type": type, "tile-data": [String: Any]()] }

    static var safari: [String: Any] { tile("com.apple.Safari", "file:///Applications/Safari.app/", label: "Safari") }
    static var notes: [String: Any] { tile("com.apple.Notes", "file:///System/Applications/Notes.app/", label: "Notes") }
    static var code: [String: Any] { tile("com.microsoft.VSCode", "file:///Applications/Visual%20Studio%20Code.app/") }
    static var mail: [String: Any] { tile("com.apple.mail", "file:///System/Applications/Mail.app/", label: "Mail") }
    static var music: [String: Any] { tile("com.apple.Music", "file:///System/Applications/Music.app/", label: "Music") }

    /// Platform's resolve, faked: everything installed, nothing running, except the named exceptions.
    static func resolve(missing: Set<String> = [], running: Set<String> = [], unknown: Set<String> = []) -> (DockTile) -> PinInfo? {
        { t in
            guard let b = t.bundleID, !unknown.contains(b) else { return nil }
            return PinInfo(bundleID: b, path: t.path, name: t.displayName, installed: !missing.contains(b), running: running.contains(b))
        }
    }

    static func tiles(_ l: DockList) -> [DockTile?] {
        if case .tiles(let x) = l { return x }
        return []
    }

    static func dockParse(_ t: Checker) {
        t.section("Dock persistent-apps (12 §5, 15 §3): parse")
        let l = DockParse.parse([safari, notes, code] as [Any])
        let x = tiles(l)
        t.check(x.count == 3 && x[0]?.bundleID == "com.apple.Safari" && x[0]?.path == "/Applications/Safari.app"
                && x[0]?.label == "Safari", "a file tile gives bundle id, POSIX path (from the file URL) and label")
        t.check(x[2]?.path == "/Applications/Visual Studio Code.app" && x[2]?.displayName == "Visual Studio Code",
                "a percent-encoded URL is decoded; with no label the name is the bundle's file name without .app")
        let sp = tiles(DockParse.parse([safari, spacer(), notes, spacer("small-spacer-tile"), spacer("flex-spacer"), code] as [Any]))
        t.check(sp.map { $0?.bundleID } == ["com.apple.Safari", "com.apple.Notes", "com.microsoft.VSCode"],
                "spacer tiles (spacer, small-spacer, flex-spacer) are skipped")
        let gap = tiles(DockParse.parse([safari, ["tile-type": "file-tile"] as [String: Any], "junk", notes] as [Any]))
        t.check(gap.count == 4 && gap[1] == nil && gap[2] == nil && gap[3]?.bundleID == "com.apple.Notes",
                "an unreadable tile stays in place as a gap: later pins do not shift")
        let other = tiles(DockParse.parse([safari, tile("com.x.y", "file:///Applications/Y.app/", type: "url-tile"), notes] as [Any]))
        t.check(other.count == 3 && other[1] == nil, "a tile type other than file-tile is a gap, never guessed")
        let posix = tiles(DockParse.parse([tile("com.x.p", "/Applications/P.app", urlType: 0)] as [Any]))
        t.check(posix.first??.path == "/Applications/P.app", "_CFURLStringType 0 is a POSIX path")
        let noBundle = tiles(DockParse.parse([tile(nil, "file:///Applications/Z.app/")] as [Any]))
        t.check(noBundle.first??.bundleID == nil && noBundle.first??.path == "/Applications/Z.app",
                "a tile with a path but no bundle id is kept (Platform reads the id from the bundle)")
        let bad: [(Any?, String)] = [(nil, "missing"), ("text", "not a list"), ([] as [Any], "empty list"),
                                     ([spacer(), spacer()] as [Any], "only spacers"), ([["x": 1]] as [Any], "no readable tile")]
        t.check(bad.allSatisfy { if case .unreadable = DockParse.parse($0.0) { return true } else { return false } },
                "missing, not a list, empty, only spacers or nothing readable: the Dock list is unreadable")
    }

    static func pinBuild(_ t: Checker) {
        t.section("pins 1-12: Finder first, gaps kept, at most 12 (12 §5)")
        let set = PinBuilder.build(DockParse.parse([safari, notes, code, mail, music] as [Any]), resolve: resolve(running: ["com.apple.Notes"]))
        t.check(set.infos.count == 6 && set.infos[0]?.bundleID == "com.apple.finder" && set.infos[0]?.name == "Finder"
                && set.infos[1]?.bundleID == "com.apple.Safari" && set.infos[5]?.bundleID == "com.apple.Music",
                "Finder is pin 1, then the Dock's order (corner 1 = the first icon the owner sees)")
        t.check(set.pins.entry(3)?.running == true && set.pins.entry(2)?.running == false && set.unreadableReason == nil,
                "PinEntry carries installed and running for the reducer")
        let dup = PinBuilder.build(DockParse.parse([safari, tile("com.apple.finder", "file:///System/Library/CoreServices/Finder.app/"), notes] as [Any]),
                                   resolve: resolve())
        t.check(dup.infos.map { $0?.bundleID } == ["com.apple.finder", "com.apple.Safari", "com.apple.Notes"],
                "a Finder tile inside persistent-apps is dropped: Finder appears once, first")
        let many = (0..<14).map { tile("com.x.app\($0)", "file:///Applications/A\($0).app/") as Any }
        let big = PinBuilder.build(DockParse.parse(many), resolve: resolve())
        t.check(big.infos.count == 12 && big.infos[11]?.bundleID == "com.x.app10", "only the first 12 count (Finder + 11)")
        let gaps = PinBuilder.build(DockParse.parse([safari, ["tile-type": "file-tile"] as [String: Any], notes, code] as [Any]),
                                    resolve: resolve(missing: ["com.apple.Notes"], unknown: ["com.microsoft.VSCode"]))
        t.check(gaps.infos.count == 5 && gaps.infos[2] == nil && gaps.infos[3]?.installed == false && gaps.infos[4] == nil,
                "an unreadable tile and an unidentifiable app are gaps; an uninstalled app is kept, not installed")
        let s = ShellState(pins: gaps.pins)
        t.check(SlotMap.liveness(SlotMap.slot(sector: 1, level: .one), pins: s.pins, resolution: .resolving) == .live
                && SlotMap.liveness(SlotMap.slot(sector: 5, level: .one), pins: s.pins, resolution: .resolving) == .dimmed
                && SlotMap.liveness(SlotMap.slot(sector: 7, level: .one), pins: s.pins, resolution: .resolving) == .dimmed
                && SlotMap.liveness(SlotMap.slot(sector: 3, level: .one), pins: s.pins, resolution: .resolving) == .live,
                "gaps and uninstalled pins dim their corner in place; the others stay live")
        let un = PinBuilder.build(DockParse.parse(nil), resolve: resolve())
        t.check(un.pins == .unreadable && un.infos.isEmpty && un.unreadableReason != nil,
                "an unreadable Dock list: Pins.unreadable, no Finder either (15 §3: every pin slot dimmed)")
        let run = set.withRunning { $0 == "com.apple.Safari" }
        t.check(run.infos.map { $0?.bundleID } == set.infos.map { $0?.bundleID } && run.pins.entry(2)?.running == true
                && run.pins.entry(3)?.running == false, "RunningApps refresh changes running flags only, never order")
        t.check(PinBuilder.build(DockParse.parse([safari] as [Any]), resolve: resolve()).infos.count == 2,
                "Finder plus one Dock app: 2 pins (E ▸ dimmed, 15 §3)")
    }

    static func names(_ n: Int = 12) -> [String?] { (0..<n).map { "App\($0 + 1)" } }

    static func ringModel(_ t: Checker) {
        t.section("ring model (slices 3-4): titles, liveness, lit, hub caption")
        t.check(RingModel.make(ShellState(), pinNames: names()) == nil, "closed: nothing to draw")
        var x = Session.open(pins: F.pins(6), object: nil)
        guard let m = RingModel.make(x.s, pinNames: names(6)) else { t.check(false, "open: a model"); return }
        t.check(m.slots.count == 8 && m.slots[1].title == "App1" && m.slots[3].title == "App2" && m.slots[5].title == "App3"
                && m.slots[7].title == "App4", "corners name pins 1 NE, 2 SE, 3 SW, 4 NW (design notes order)")
        t.check(m.slots[1].pin == 1 && m.slots[7].pin == 4 && m.slots[0].pin == nil, "corner slots carry their pin number (icon)")
        t.check(m.slots[2].title == "Apps ▸" && m.slots[2].liveness == .live, "E ▸ is live with pins 5-6")
        t.check([0, 4, 6].allSatisfy { m.slots[$0].liveness == .resolving }, "N, S, W dim while resolving (no resolver yet)")
        t.check(m.slots[1].running == true && m.slots[3].running == false, "running dot follows PinEntry.running (15 §4)")
        t.check(m.litSector == nil && m.dotDegrees == nil && m.caption == "", "no preview: nothing lit, no dot, empty hub")
        x.send(.timerFired(.resolve), at: 10.15)
        let after = RingModel.make(x.s, pinNames: names(6))
        // CHANGED in slice 5: the hub used to stay blank here because there was no resolver; 15 §3 and 11 §4.4 have it
        // read "unreadable" once the 150 ms deadline passes.
        t.check([0, 4, 6].allSatisfy { after?.slots[$0].liveness == .dimmed } && after?.caption == "unreadable",
                "resolution timed out: N, S, W dimmed; the hub reads 'unreadable' (15 §3, 11 §4.4)")
        // A finger on NE for 40 ms: lit.
        x.send(.pad(F.one(F.axis(1), 25, downAt: 10.2)), at: 10.24)
        let lit = RingModel.make(x.s, pinNames: names(6))
        t.check(lit?.litSector == 1 && lit?.slots[1].lit == true && lit?.caption == "App1" && lit.map { abs(($0.dotDegrees ?? -1) - F.axis(1)) < 1e-9 } == true,
                "a 40 ms finger on NE lights NE, puts the dot at its angle and names App1 in the hub")
        // A finger on N (dimmed): dot, no accent.
        var y = Session.open(pins: F.pins(6), object: nil)
        y.send(.pad(F.one(F.axis(0), 25, downAt: 10.2)), at: 10.24)
        let dim = RingModel.make(y.s, pinNames: names(6))
        t.check(dim?.litSector == nil && dim?.dotDegrees != nil && y.s.hud?.preview?.sector == 0,
                "a finger on a dimmed sector shows the dot but no accent (SPEC NOTE)")
        // Level 2 (E ▸): pins 5-12 clockwise from N.
        var z = Session.open(pins: F.pins(12), object: nil)
        z.click(sector: 2, at: 10.3)
        let l2 = RingModel.make(z.s, pinNames: names(12))
        t.check(z.phase == .l2Ring(.apps) && l2?.slots.map(\.title) == (5...12).map { "App\($0)" } && l2?.caption == "Apps"
                && l2?.slots.allSatisfy { $0.liveness == .live } == true, "E ▸ shows pins 5-12 clockwise from N; hub 'Apps'")
        let few = Session.open(pins: F.pins(4), object: nil)
        t.check(RingModel.make(few.s, pinNames: names(4))?.slots[2].liveness == .dimmed, "4 pins or fewer: E dimmed in place")
        var u = Session(ShellState())
        u.send(.accessibilityChanged(granted: true), at: 8)
        u.send(.threeFingerTap(F.ctx(1)), at: 10)
        let um = RingModel.make(u.s, pinNames: [])
        t.check(um?.caption == "Dock unreadable" && [1, 2, 3, 5, 7].allSatisfy { um?.slots[$0].liveness == .dimmed },
                "Dock unreadable: every pin slot and E dimmed, the hub says so (15 §3)")
        t.check(RingModel.truncate("System Settings", 12) == "System Sett…" && RingModel.truncate("Safari", 12) == "Safari",
                "hub caption: 12 characters, then truncation (11 §7)")
    }

    /// 11 §3.4 as the owner sees it: the sector the ring lights is the one the click fires, from every corner and E,
    /// even when the pressing finger skews into the next sector at the down.
    static func litIsFired(_ t: Checker) {
        t.section("what is lit is what fires (11 §3.4), ring model against reducer")
        var all = true
        for sector in [1, 3, 5, 7, 2] {
            var x = Session.open(pins: F.pins(12), object: nil)
            x.send(.pad(F.one(F.axis(sector), 25, downAt: 10.2)), at: 10.24)
            let shown = RingModel.make(x.s, pinNames: names())?.litSector
            // The press skews the finger 30° clockwise (into the next sector) in the click's own frame.
            let fx = x.send(.leftMouseDown(F.one(F.axis(sector) + 30, 25, downAt: 10.2)), at: 10.30)
            let firedSector = afterimage(fx) ?? (x.phase == .l2Ring(.apps) ? 2 : nil)
            if shown != sector || firedSector != sector { all = false }
        }
        t.check(all, "NE, SE, SW, NW and E: the lit sector fires (or descends), not the skewed one")
        var d = Session.open(pins: F.pins(12), object: nil)
        d.click(sector: 2, at: 10.3)
        d.send(.pad(F.one(F.axis(4), 25, id: 2, downAt: 10.4)), at: 10.44)
        let shown = RingModel.make(d.s, pinNames: names())
        let fx = d.send(.leftMouseDown(F.one(F.axis(4), 25, id: 2, downAt: 10.4)), at: 10.5)
        t.check(shown?.litSector == 4 && shown?.slots[4].title == "App9" && fired(fx) == .openPin(bundleID: F.bundleIDs[8]),
                "level 2: S lit shows App9 and fires pin 9")
    }

    static func picks(_ t: Checker) {
        t.section("pick record (log per pick; no app names)")
        var x = Session.open(pins: F.pins(12), object: nil)
        let before = x.s
        let fx = x.click(sector: 1, at: 10.4)
        let p = Pick.from(before: before, effects: fx, eventTime: 10.4)
        t.check(p?.sector == 1 && p?.level == .one && p?.slot == .pin(1) && p?.pin == 1
                && p?.action == .openPin(bundleID: "com.apple.finder") && p?.lit == false && p?.sectorName == "NE",
                "a NE click: sector NE, level 1, pin 1, openPin, not lit (raw geometry)")
        t.check(p.map { abs(($0.fields["open_to_pick_ms"] as? Double ?? -1) - 400) < 1e-6 } == true,
                "open_to_pick_ms counts from the open (the tap) to the click")
        let values = p.map { $0.fields.values.map { "\($0)" } } ?? []
        t.check(!values.contains { v in F.bundleIDs.contains { v.contains($0) } } && p?.fields["type"] as? String == "pick",
                "the log fields hold no bundle id or app name (13 §9)")
        var y = Session.open(pins: F.pins(12), object: nil)
        let b0 = y.s
        let d = y.click(sector: 2, at: 10.3)
        t.check(Pick.from(before: b0, effects: d, eventTime: 10.3) == nil, "a descent (E ▸) is not a pick")
        y.send(.pad(F.one(F.axis(6), 25, id: 2, downAt: 10.4)), at: 10.44)
        let b1 = y.s
        let f = y.send(.leftMouseDown(F.one(F.axis(6), 25, id: 2, downAt: 10.4)), at: 10.5)
        let q = Pick.from(before: b1, effects: f, eventTime: 10.5)
        t.check(q?.level == .two(.apps) && q?.slot == .pin(11) && q?.pin == 11 && q?.lit == true && q?.fields["level"] as? Int == 2,
                "E ▸ then W: level 2, pin 11, lit")
        var z = Session.open(pins: F.pins(12), object: nil)
        let b2 = z.s
        let inert = z.click(sector: 4, at: 10.4)
        t.check(Pick.from(before: b2, effects: inert, eventTime: 10.4) == nil && inert.contains(.pulseHub),
                "a click on dimmed S (no resolver) is inert, not a pick")
        t.check(Pick.from(before: ShellState(), effects: fx, eventTime: 1) == nil, "no open HUD before: no pick")
    }
}

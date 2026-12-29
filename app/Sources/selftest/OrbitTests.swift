// design notes: the two-finger recorder. The unwrapped angle and centroid (ShellCore.OrbitAngle), the
// take format (round trip, version, malformed lines), the cutting of one take out of pad frames, and the per-take
// summary. PURE: synthetic frames and in-memory lines; nothing reads the pad. No reducer steps (not in the M3 trace).
import Foundation
import InputCore
import ShellCore

enum OrbitTests {
    static func run(_ t: Checker) {
        angle(t)
        format(t)
        malformed(t)
        capture(t)
        summary(t)
    }

    static let rad = Double.pi / 180

    /// Two contacts on opposite sides of `c` (both move), the line from a to b at each angle, keys 0 and 1.
    static func orbit(_ degrees: [Double], c: (x: Double, y: Double) = (50, 35), r: Double = 15) -> [OrbitFrame] {
        degrees.enumerated().map { i, d in
            let dx = r * cos((d + 180) * rad), dy = r * sin((d + 180) * rad)
            return OrbitFrame(t: Double(i) * 0.008, contacts: [OrbitContact(key: 0, x: c.x + dx, y: c.y + dy),
                                                                OrbitContact(key: 1, x: c.x - dx, y: c.y - dy)])
        }
    }

    static func take(_ frames: [OrbitFrame], _ label: String = "orbit-cw") -> OrbitTrace {
        OrbitTrace(label: label, padWidthMM: 121.94, padHeightMM: 74.08, frames: frames)
    }

    static func angle(_ t: Checker) {
        t.section("orbit angle (wheel): unwrapped across frames, unlimited, and the centroid")
        func turned(_ degrees: [Double]) -> Double {
            var a = OrbitAngle()
            for d in degrees { a.feed(ax: 50, ay: 35, bx: 50 + 15 * cos(d * rad), by: 35 + 15 * sin(d * rad)) }
            return a.turned / rad
        }
        let ccw3 = turned(stride(from: 0.0, through: 1080, by: 10).map { $0 })
        t.check(abs(ccw3 - 1080) < 1e-6, "three counter-clockwise turns add up to +1080 degrees (no wrap at 180)", "\(ccw3)")
        let cw = turned(stride(from: 0.0, through: -720, by: -15).map { $0 })
        t.check(abs(cw + 720) < 1e-6, "two clockwise turns: -720 degrees", "\(cw)")
        let across = turned([170, 190])
        t.check(abs(across - 20) < 1e-6, "170 to 190 degrees crosses the atan2 seam: +20, not -340", "\(across)")
        let back = turned([-170, -190])
        t.check(abs(back + 20) < 1e-6, "-170 to -190 degrees: -20, not +340", "\(back)")
        t.check(turned([30]) == 0 && turned([30, 30, 30]) == 0, "one feed, or a still line, turns nothing")
        var a = OrbitAngle()
        a.feed(ax: 0, ay: 0, bx: 10, by: 0)
        a.feed(ax: 0, ay: 0, bx: 0, by: 10)
        a.restart()
        a.feed(ax: 0, ay: 0, bx: -10, by: 0)
        t.check(abs(a.turned / rad - 90) < 1e-9, "restart keeps the turn so far; the next line adds nothing by itself", "\(a.turned / rad)")
        let c = OrbitAngle.centroid(ax: 10, ay: 20, bx: 30, by: 60)
        t.check(c.x == 20 && c.y == 40, "the centroid is the midpoint", "\(c)")
    }

    static func format(_ t: Checker) {
        t.section("orbit take format: round trip and version")
        let tr = take([OrbitFrame(t: 0, contacts: [OrbitContact(key: 0, x: 10, y: 5), OrbitContact(key: 1, x: 40, y: 40)]),
                       OrbitFrame(t: 0.008, contacts: [OrbitContact(key: 1, x: 40.5, y: 40)])])
        t.check(OrbitTrace.decode(tr.line) == .success(tr), "a take round-trips through its JSON line")
        let raw = take([OrbitFrame(t: 0.0083331, contacts: [OrbitContact(key: 2, x: 60.123456, y: 37.0049),
                                                            OrbitContact(key: 0, x: -1.987, y: 36.5),
                                                            OrbitContact(key: 5, x: 3, y: 4)])], "thumb-finger")
        t.check(OrbitTrace.decode(raw.line) == .success(raw), "unrounded readings and three contacts round-trip")
        t.check(raw.frames[0].t == 0.0083 && raw.frames[0].contacts[0].x == 60.12 && raw.frames[0].contacts[0].y == 37,
                "kept to 0.1 ms and 0.01 mm", "\(raw.frames)")
        let s = String(decoding: tr.line, as: UTF8.self)
        t.check(s == "{\"frames\":[[0,0,10,5,1,40,40],[0.008,1,40.5,40]],\"label\":\"orbit-cw\",\"pad_mm\":[121.94,74.08],\"v\":1}",
                "one line, keys sorted, each frame [t, key, x, y, ...]", s)
        t.check(abs(tr.duration - 0.008) < 1e-12, "duration", "\(tr.duration)")
        var f = ((try? JSONSerialization.jsonObject(with: tr.line)) as? [String: Any]) ?? [:]
        f["v"] = 2
        t.check(OrbitTrace.decode(StrokeTraceTests.line(f)) == .failure(.unsupportedVersion(2)), "version 2 is refused by name")
        f.removeValue(forKey: "v")
        t.check(OrbitTrace.decode(StrokeTraceTests.line(f)) == .failure(.notATrace), "no version: not a take")
        f["v"] = 1
        f["extra"] = "ignored"
        t.check(OrbitTrace.decode(StrokeTraceTests.line(f)) == .success(tr), "an unknown extra key is ignored")
        t.check(OrbitTrace.decode(StrokeTraceTests.sample().line) == .failure(.invalid("missing or mistyped field")),
                "a stroke trace is not a take")
        t.check(OrbitTrace.labels.allSatisfy { l in OrbitTrace.decode(take(tr.frames, l).line) == .success(take(tr.frames, l)) }
                && OrbitTrace.labels.allSatisfy(StrokeTrace.isValidLabel) && OrbitTrace.labels.count == 7,
                "the seven labels read back and are safe file-name prefixes")
    }

    static func malformed(_ t: Checker) {
        t.section("orbit take format: malformed lines are rejected, never trapped on")
        let tr = take(orbit([0, 10, 20]))
        let full = tr.line
        var prefixesRejected = true
        for n in 0..<full.count {
            if case .success = OrbitTrace.decode(full.prefix(n)) { prefixesRejected = false }
        }
        t.check(prefixesRejected, "every truncation of a valid line is rejected (\(full.count) cuts)")
        func with(_ key: String, _ value: Any?) -> Data {
            var f = ((try? JSONSerialization.jsonObject(with: full)) as? [String: Any]) ?? [:]
            f[key] = value
            return StrokeTraceTests.line(f)
        }
        let cases: [(String, Data)] = [
            ("empty", Data()),
            ("not JSON", Data("hello".utf8)),
            ("LogWriter's cap marker", Data("{\"type\":\"capped\",\"bytes\":5242880}".utf8)),
            ("no label", with("label", nil)),
            ("a label off the list", with("label", "C")),
            ("a path as label", with("label", "../orbit-cw")),
            ("one pad side", with("pad_mm", [121.94])),
            ("a zero pad side", with("pad_mm", [0, 74.08])),
            ("no frames", with("frames", [] as [[Double]])),
            ("a frame with no contact", with("frames", [[0]])),
            ("a frame of three numbers", with("frames", [[0, 1, 2]])),
            ("a contact missing y", with("frames", [[0, 0, 1, 2, 1, 3]])),
            ("four contacts", with("frames", [[0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4]])),
            ("a string", with("frames", [[0, 0, 1, "y"]] as [[Any]])),
            ("a negative time", with("frames", [[-0.1, 0, 1, 2]])),
            ("time going back", with("frames", [[0, 0, 1, 2], [0.2, 0, 1, 2], [0.1, 0, 1, 2]])),
            ("a fractional key", with("frames", [[0, 0.5, 1, 2]])),
            ("a negative key", with("frames", [[0, -1, 1, 2]])),
            ("a huge key", with("frames", [[0, 1e300, 1, 2]])),
            ("one key twice in a frame", with("frames", [[0, 0, 1, 2, 0, 3, 4]])),
            ("a position 2 m away", with("frames", [[0, 0, 2000, 2]])),
            ("too many frames", with("frames", Array(repeating: [0, 0, 1, 2], count: OrbitTrace.maxFrames + 1))),
        ]
        for (name, data) in cases {
            let r = OrbitTrace.decode(data)
            var ok = false
            if case .failure = r { ok = true }
            t.check(ok, "rejected: \(name)", "\(r)")
        }
        var capOK = false
        if case .success = OrbitTrace.decode(with("frames", Array(repeating: [0, 0, 1, 2], count: OrbitTrace.maxFrames))) {
            capOK = true
        }
        t.check(capOK, "exactly maxFrames frames still reads")
    }

    static func capture(_ t: Checker) {
        t.section("orbit recorder: one armed take, every contact on the pad, until the new fingers lift")
        let f = StrokeTraceTests.frame
        typealias C = OrbitContact
        do {
            var c = OrbitCapture(label: "orbit-cw", padWidthMM: 100, padHeightMM: 70, device: 0)
            let before = c.feed(f(1.0, 0, [(id: 1, x: 50, y: 40, down: 1.0, resting: false)]))
            t.check(before == nil && c.isIdle && !c.isFollowing, "not armed: frames are ignored")
            c.arm(at: 2.0)
            let thumb = (id: Int32(4), x: Float(10), y: Float(5), down: 0.5, resting: true)
            var out: [OrbitCapture.Outcome?] = []
            out.append(c.feed(f(2.01, 0, [thumb])))                                                    // down before arming
            out.append(c.feed(f(2.05, 1, [(id: 9, x: 1, y: 1, down: 2.05, resting: false)])))         // another device
            let waiting = !c.isFollowing && !c.isIdle
            out.append(c.feed(f(2.20, 0, [thumb, (id: 2, x: 40, y: 40, down: 2.20, resting: false)])))
            out.append(c.feed(f(2.208, 0, [thumb, (id: 2, x: 40.5, y: 40, down: 2.20, resting: false),
                                           (id: 3, x: 60, y: 40, down: 2.208, resting: false)])))
            out.append(c.feed(f(2.216, 0, [(id: 3, x: 60, y: 41.25, down: 2.208, resting: false),
                                           (id: 2, x: 41, y: 39, down: 2.20, resting: false)])))
            // id 2 lifted and the framework gave the same id to a new touch: a new key
            out.append(c.feed(f(2.224, 0, [(id: 3, x: 60, y: 42, down: 2.208, resting: false),
                                           (id: 2, x: 70, y: 20, down: 2.224, resting: false)])))
            t.check(out.allSatisfy { $0 == nil } && waiting && c.isFollowing,
                    "a touch from before arming and another device start nothing; the take runs while new fingers are down")
            let end = c.feed(f(2.232, 0, [thumb]))
            let want = OrbitTrace(label: "orbit-cw", padWidthMM: 100, padHeightMM: 70, frames: [
                OrbitFrame(t: 0, contacts: [C(key: 0, x: 10, y: 5), C(key: 1, x: 40, y: 40)]),
                OrbitFrame(t: 0.008, contacts: [C(key: 0, x: 10, y: 5), C(key: 1, x: 40.5, y: 40), C(key: 2, x: 60, y: 40)]),
                OrbitFrame(t: 0.016, contacts: [C(key: 2, x: 60, y: 41.25), C(key: 1, x: 41, y: 39)]),
                OrbitFrame(t: 0.024, contacts: [C(key: 2, x: 60, y: 42), C(key: 3, x: 70, y: 20)]),
            ])
            t.check(end == .saved(want),
                    "saved when only the older thumb is left: every contact per frame (the thumb too), keys per touch, times from the take's start",
                    "\(String(describing: end))")
            t.check(c.isIdle && c.feed(f(2.3, 0, [(id: 8, x: 1, y: 1, down: 2.3, resting: false)])) == nil,
                    "after a save it is idle until armed again")
        }
        do {
            var c = OrbitCapture(label: "scroll", padWidthMM: 100, padHeightMM: 70, device: 0)
            c.arm(at: 5)
            _ = c.feed(f(5.1, 0, [(id: 3, x: 50, y: 40, down: 5.1, resting: false)]))
            let one = c.feed(f(5.2, 0, []))
            t.check(one == .rejected("never two fingers on the pad at once") && c.isIdle, "one finger only: not saved")
            c.arm(at: 6)
            let four = c.feed(f(6.1, 0, [(id: 5, x: 40, y: 40, down: 6.1, resting: false), (id: 6, x: 50, y: 40, down: 6.1, resting: false),
                                         (id: 7, x: 60, y: 40, down: 6.1, resting: false), (id: 1, x: 10, y: 5, down: 0.5, resting: true)]))
            t.check(four == .rejected("more than 3 fingers on the pad") && c.isIdle, "four contacts (a resting one counts): not saved")
            c.arm(at: 7)
            var over = f(7.05, 0, [])
            over.overflow = true
            let early = c.feed(over)
            _ = c.feed(f(7.1, 0, [(id: 8, x: 50, y: 40, down: 7.1, resting: false)]))
            t.check(early == nil && c.isFollowing, "an unreadable frame before the take starts is passed over")
            t.check(c.feed(over) == .rejected("too many contacts on the pad"), "an unreadable frame during the take: not saved")
            c.arm(at: 9)
            var long: OrbitCapture.Outcome? = nil
            for k in 0...OrbitTrace.maxFrames where long == nil {
                long = c.feed(f(9 + Double(k) * 0.008, 0, [(id: 10, x: 50, y: 40, down: 9, resting: false),
                                                            (id: 11, x: 60, y: 40, down: 9, resting: false)]))
            }
            t.check(long == .rejected("longer than \(OrbitTrace.maxFrames) frames"), "a take longer than maxFrames frames: not saved")
        }
    }

    static func summary(_ t: Checker) {
        t.section("orbit summary: degrees turned over two-finger frames, centroid drift")
        let cw = take(orbit(stride(from: 0.0, through: -360, by: -10).map { $0 })).summary
        t.check(abs(cw.turnedDegrees + 360) < 0.5 && cw.peakDriftMM < 0.05 && cw.pairFrames == 37,
                "a clockwise orbit around a still centre: -360 degrees, no drift", "\(cw)")
        let ccw = take(orbit(stride(from: 0.0, through: 720, by: 12).map { $0 })).summary
        t.check(abs(ccw.turnedDegrees - 720) < 0.5, "two counter-clockwise turns: +720 degrees", "\(ccw)")
        let scroll = take((0...30).map { i in
            OrbitFrame(t: Double(i) * 0.008, contacts: [OrbitContact(key: 0, x: 40, y: 20 + Double(i)),
                                                         OrbitContact(key: 1, x: 60, y: 20 + Double(i))])
        }).summary
        t.check(abs(scroll.turnedDegrees) < 1e-9 && abs(scroll.peakDriftMM - 30) < 1e-9, "a scroll: no turn, 30 mm of drift", "\(scroll)")
        var flipped = orbit([0, 10, 20])
        flipped[1].contacts.reverse()
        let fl = take(flipped).summary
        t.check(abs(fl.turnedDegrees - 20) < 0.5, "the same pair listed in the other order is the same line (from the lower key)",
                "\(fl)")
        // Pair (0, 1), then pair (1, 2) whose line points the other way, then pair (3, 4), upright, 30 mm to the right.
        let swapped = take([OrbitFrame(t: 0, contacts: [OrbitContact(key: 0, x: 35, y: 35), OrbitContact(key: 1, x: 65, y: 35)]),
                            OrbitFrame(t: 0.008, contacts: [OrbitContact(key: 1, x: 65, y: 35), OrbitContact(key: 2, x: 35, y: 35)]),
                            OrbitFrame(t: 0.016, contacts: [OrbitContact(key: 3, x: 80, y: 20), OrbitContact(key: 4, x: 80, y: 50)])]).summary
        t.check(abs(swapped.turnedDegrees) < 1e-9 && swapped.peakDriftMM < 1e-9 && swapped.pairFrames == 3,
                "a new pair restarts the line and the drift origin: no half or quarter turn, no jump", "\(swapped)")
        var mixed = orbit([0, 10])
        mixed.insert(OrbitFrame(t: 0.004, contacts: [OrbitContact(key: 0, x: 1, y: 1), OrbitContact(key: 1, x: 2, y: 2),
                                                     OrbitContact(key: 2, x: 90, y: 3)]), at: 1)
        mixed.insert(OrbitFrame(t: 0.006, contacts: [OrbitContact(key: 1, x: 80, y: 60)]), at: 2)
        let m = take(mixed).summary
        t.check(abs(m.turnedDegrees - 10) < 0.5 && m.pairFrames == 2, "one- and three-finger frames are passed over", "\(m)")
    }
}

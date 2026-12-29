// docs/19 §5 row C0: the stroke trace format (round trip, version, malformed lines), the cutting of one sample out of
// pad frames, and the `check strokes` summary. PURE: synthetic frames and in-memory files; nothing reads the pad.
import Foundation
import InputCore
import ShellCore

enum StrokeTraceTests {
    static func run(_ t: Checker) {
        format(t)
        malformed(t)
        capture(t)
        check(t)
    }

    static func sample(_ label: String = "C", _ pts: [(Double, Double, Double)] = [(0, 0, 0), (0.1, 3, 4), (0.25, 3, 10)])
        -> StrokeTrace {
        StrokeTrace(label: label, padWidthMM: 121.94, padHeightMM: 74.08, mapKind: .A, deadZoneMM: 8, contact: 7,
                    points: pts.map { StrokePoint(t: $0.0, x: $0.1, y: $0.2) })
    }

    /// A hand-edited line: the trace's own line as a dictionary, changed, written back.
    static func fields(_ tr: StrokeTrace) -> [String: Any] {
        ((try? JSONSerialization.jsonObject(with: tr.line)) as? [String: Any]) ?? [:]
    }

    static func line(_ f: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: f, options: [.sortedKeys])) ?? Data()
    }

    static func text(_ traces: [StrokeTrace]) -> String {
        traces.map { String(decoding: $0.line, as: UTF8.self) + "\n" }.joined()
    }

    static func format(_ t: Checker) {
        t.section("stroke trace format (docs/19 C0): round trip and version")
        let tr = sample()
        t.check(StrokeTrace.decode(tr.line) == .success(tr), "a trace round-trips through its JSON line")
        let raw = StrokeTrace(label: "pick", padWidthMM: 121.94, padHeightMM: 74.08, mapKind: .B, deadZoneMM: 8, contact: -3,
                              points: [StrokePoint(t: 0, x: 60.123456, y: 37.0049), StrokePoint(t: 0.0083331, x: 61.987, y: 36.5)])
        t.check(StrokeTrace.decode(raw.line) == .success(raw), "unrounded readings round-trip (stored to 0.1 ms, 0.01 mm)")
        t.check(raw.points[0].x == 60.12 && raw.points[0].y == 37 && raw.points[1].t == 0.0083,
                "points are kept to 0.01 mm and 0.1 ms", "\(raw.points)")
        t.check(abs(tr.pathMM - 11) < 1e-9 && abs(tr.duration - 0.25) < 1e-9, "path length and duration",
                "\(tr.pathMM) \(tr.duration)")
        let s = String(decoding: tr.line, as: UTF8.self)
        t.check(s.hasPrefix("{\"contact\":7,\"dead_zone_mm\":8,\"label\":\"C\",\"map\":\"A\",\"pad_mm\":[121.94,74.08],\"points\":[[0,0,0],")
                && s.hasSuffix(",\"v\":1}") && !s.contains("\n"), "one line, keys sorted, version last", s)
        t.check(StrokeTrace.version == 1, "the format is version 1")
        var f = fields(tr)
        f["v"] = 2
        t.check(StrokeTrace.decode(line(f)) == .failure(.unsupportedVersion(2)), "version 2 is refused by name")
        f["v"] = 0
        t.check(StrokeTrace.decode(line(f)) == .failure(.unsupportedVersion(0)), "version 0 is refused")
        f.removeValue(forKey: "v")
        t.check(StrokeTrace.decode(line(f)) == .failure(.notATrace), "no version: not a trace")
        f["v"] = "1"
        t.check(StrokeTrace.decode(line(f)) == .failure(.notATrace), "a string version: not a trace")
        f["v"] = 1
        f["extra"] = "ignored"
        t.check(StrokeTrace.decode(line(f)) == .success(tr), "an unknown extra key is ignored")

        let good = ["C", "pick", "c_2-x", String(repeating: "a", count: 32)]
        let bad = ["", "../C", "C/D", "a b", "C.jsonl", "é", String(repeating: "a", count: 33), "C\n"]
        t.check(good.allSatisfy(StrokeTrace.isValidLabel) && !bad.contains(where: StrokeTrace.isValidLabel),
                "labels: A-Z a-z 0-9 _ -, 1 to 32 (no path, no dot, no space)")
    }

    static func malformed(_ t: Checker) {
        t.section("stroke trace format (docs/19 C0): malformed lines are rejected, never trapped on")
        let tr = sample()
        let full = tr.line
        var prefixesRejected = true
        for n in 0..<full.count {
            if case .success = StrokeTrace.decode(full.prefix(n)) { prefixesRejected = false }
        }
        t.check(prefixesRejected, "every truncation of a valid line is rejected (\(full.count) cuts)")
        func with(_ key: String, _ value: Any?) -> Data {
            var f = fields(tr)
            f[key] = value
            return line(f)
        }
        let cases: [(String, Data)] = [
            ("empty", Data()),
            ("not JSON", Data("hello".utf8)),
            ("an array", Data("[1,2,3]".utf8)),
            ("LogWriter's cap marker", Data("{\"type\":\"capped\",\"bytes\":5242880}".utf8)),
            ("no label", with("label", nil)),
            ("a path as label", with("label", "../x")),
            ("one pad side", with("pad_mm", [121.94])),
            ("a zero pad side", with("pad_mm", [0, 74.08])),
            ("an unknown map", with("map", "C")),
            ("a negative dead zone", with("dead_zone_mm", -1)),
            ("a contact id beyond Int32", with("contact", 1 << 40)),
            ("no points", with("points", [] as [[Double]])),
            ("a point of two numbers", with("points", [[0, 1]])),
            ("a point with a string", with("points", [[0, 1, "y"]] as [[Any]])),
            ("a negative time", with("points", [[-0.1, 1, 2]])),
            ("time going back", with("points", [[0, 1, 2], [0.2, 1, 2], [0.1, 1, 2]])),
            ("a position 2 m away", with("points", [[0, 2000, 2]])),
            ("too many points", with("points", Array(repeating: [0, 1, 2], count: StrokeTrace.maxPoints + 1))),
        ]
        for (name, data) in cases {
            let r = StrokeTrace.decode(data)
            var ok = false
            if case .failure = r { ok = true }
            t.check(ok, "rejected: \(name)", "\(r)")
        }
        let atCap = with("points", Array(repeating: [0, 1, 2], count: StrokeTrace.maxPoints))
        var capOK = false
        if case .success = StrokeTrace.decode(atCap) { capOK = true }
        t.check(capOK, "exactly maxPoints points still reads")
    }

    static func frame(_ at: Double, device: Int32 = 0, _ cs: [(id: Int32, x: Float, y: Float, down: Double, resting: Bool)])
        -> PadFrameState {
        var s = PadFrameState(arrival: at, device: device)
        for c in cs { s.append(PadContact(id: c.id, xMM: c.x, yMM: c.y, downAt: c.down, travelMM: 0, resting: c.resting)) }
        return s
    }

    static func capture(_ t: Checker) {
        t.section("stroke recorder (docs/19 C0): one armed, one-finger touch per sample")
        let config = ShellConfig(padWidthMM: 100, padHeightMM: 70)
        do {
            var c = StrokeCapture(label: "C", config: config, device: 0)
            let before = c.feed(frame(1.0, [(id: 1, x: 50, y: 40, down: 1.0, resting: false)]))
            t.check(before == nil && c.isIdle && !c.isFollowing, "not armed: frames are ignored")
            c.arm(at: 2.0)
            var out: [StrokeCapture.Outcome?] = []
            out.append(c.feed(frame(2.01, [(id: 1, x: 50, y: 40, down: 1.0, resting: false)])))   // down before arming
            out.append(c.feed(frame(2.02, [])))
            out.append(c.feed(frame(2.10, device: 1, [(id: 9, x: 1, y: 1, down: 2.10, resting: false)])))  // other device
            let thumb = (id: Int32(4), x: Float(10), y: Float(5), down: 0.5, resting: true)
            out.append(c.feed(frame(2.20, [(id: 2, x: 60, y: 50, down: 2.20, resting: false), thumb])))
            out.append(c.feed(frame(2.208, [(id: 2, x: 58.004, y: 51, down: 2.20, resting: false), thumb])))
            out.append(c.feed(frame(2.216, [(id: 2, x: 55, y: 53, down: 2.20, resting: false)])))
            t.check(out.allSatisfy { $0 == nil } && c.isFollowing, "a touch from before arming, another device and a resting thumb are passed over")
            let lift = c.feed(frame(2.224, [(id: 7, x: 1, y: 1, down: 2.224, resting: false)]))
            let want = StrokeTrace(label: "C", padWidthMM: 100, padHeightMM: 70, mapKind: .A, deadZoneMM: 8, contact: 2,
                                   points: [StrokePoint(t: 0, x: 60, y: 50), StrokePoint(t: 0.008, x: 58, y: 51),
                                            StrokePoint(t: 0.016, x: 55, y: 53)])
            t.check(lift == .saved(want), "the lift saves the touch: times from its touch-down, pad size and map", "\(String(describing: lift))")
            let idle = c.isIdle
            let after = c.feed(frame(2.3, [(id: 8, x: 1, y: 1, down: 2.3, resting: false)]))
            t.check(idle && after == nil, "after a save it is idle until armed again")
        }
        do {
            var c = StrokeCapture(label: "pick", config: config, device: 0)
            c.arm(at: 5)
            _ = c.feed(frame(5.1, [(id: 3, x: 50, y: 40, down: 5.1, resting: false)]))
            let r = c.feed(frame(5.2, [(id: 3, x: 51, y: 40, down: 5.1, resting: false), (id: 4, x: 20, y: 20, down: 5.2, resting: false)]))
            t.check(r == .rejected("a second finger was on the pad") && c.isIdle, "a second active finger: not saved")
            c.arm(at: 6)
            let three = c.feed(frame(6.1, [(id: 5, x: 40, y: 40, down: 6.1, resting: false), (id: 6, x: 50, y: 40, down: 6.1, resting: false),
                                           (id: 7, x: 60, y: 40, down: 6.1, resting: false)]))
            t.check(three == .rejected("a second finger was on the pad"), "a three-finger tap: not saved")
            c.arm(at: 7)
            _ = c.feed(frame(7.1, [(id: 8, x: 50, y: 40, down: 7.1, resting: false)]))
            var over = frame(7.2, [])
            over.overflow = true
            t.check(c.feed(over) == .rejected("too many contacts on the pad"), "an unreadable frame: not saved")
            c.arm(at: 8)
            _ = c.feed(frame(8.1, [(id: 9, x: 50, y: 40, down: 8.1, resting: false)]))
            let reused = c.feed(frame(8.2, [(id: 9, x: 52, y: 41, down: 8.2, resting: false)]))
            if case .saved(let tr) = reused {
                t.check(tr.points.count == 1, "the same id with a new touch-down time is a new touch: the old one lifted")
            } else {
                t.check(false, "the same id with a new touch-down time is a new touch: the old one lifted", "\(String(describing: reused))")
            }
            c.arm(at: 9)
            var long: StrokeCapture.Outcome? = nil
            for k in 0...StrokeTrace.maxPoints where long == nil {
                long = c.feed(frame(9 + Double(k) * 0.008, [(id: 10, x: 50, y: 40, down: 9, resting: false)]))
            }
            t.check(long == .rejected("longer than \(StrokeTrace.maxPoints) frames"), "a touch longer than maxPoints frames: not saved")
        }
    }

    static func check(_ t: Checker) {
        t.section("check strokes (docs/19 C0): counts, ranges, broken lines")
        let c1 = sample("C", [(0, 10, 60), (0.4, 40, 60)])                // 30 mm, 0.4 s
        let c2 = sample("C", [(0, 10, 60), (0.2, 10, 70), (0.9, 30, 70)]) // 30 mm, 0.9 s
        let p1 = sample("pick", [(0, 50, 37)])                             // a tap: 0 mm, 0 s
        let p2 = sample("pick", [(0, 50, 37), (0.3, 50, 52)])              // 15 mm, 0.3 s
        var v2 = fields(c1)
        v2["v"] = 2
        let brokenText = text([p1]) + String(decoding: line(v2), as: UTF8.self) + "\n{\"type\":\"capped\",\"bytes\":1}\n"
        let r = StrokeCheck(files: [("C-20261115-100000.jsonl", text([c1, c2])), ("pick-20261115-101000.jsonl", text([p2])),
                                    ("pick-20261115-102000.jsonl", brokenText), ("empty.jsonl", ""), ("binary.jsonl", nil)])
        t.check(r.files == 5 && r.traces == 4, "files and traces counted", "\(r.files) \(r.traces)")
        let rc = r.labels["C"], rp = r.labels["pick"]
        t.check(r.labels.count == 2 && rc?.count == 2 && rc?.duration == 0.4...0.9 && rc?.pathMM == 30...30
                && rp?.count == 2 && rp?.duration == 0...0.3 && rp?.pathMM == 0...15,
                "per label: count, duration range, path-length range", "\(r.labels)")
        t.check(r.broken == ["pick-20261115-102000.jsonl line 2: unsupported trace version 2 (this build reads 1)",
                             "pick-20261115-102000.jsonl line 3: not a stroke trace (no JSON object with a version \"v\")",
                             "binary.jsonl: unreadable (not a regular UTF-8 file of at most 16 MB)"],
                "broken lines and unreadable files are flagged by file and line; good lines beside them still count", "\(r.broken)")
        t.check(r.report == ["files: 5, traces: 4, broken: 3",
                             "  C: 2 traces, duration 0.40-0.90 s, path 30.0-30.0 mm",
                             "  pick: 2 traces, duration 0.00-0.30 s, path 0.0-15.0 mm",
                             "  BROKEN pick-20261115-102000.jsonl line 2: unsupported trace version 2 (this build reads 1)",
                             "  BROKEN pick-20261115-102000.jsonl line 3: not a stroke trace (no JSON object with a version \"v\")",
                             "  BROKEN binary.jsonl: unreadable (not a regular UTF-8 file of at most 16 MB)"],
                "the printed report", r.report.joined(separator: "\n"))
        let clean = StrokeCheck(files: [("C.jsonl", text([c1]))])
        t.check(clean.broken.isEmpty && clean.traces == 1, "a clean folder has nothing broken")
        let none = StrokeCheck(files: [])
        t.check(none.report == ["files: 0, traces: 0, broken: 0"], "an empty folder reports zeros")
        let many = StrokeCheck(files: [("junk.jsonl", String(repeating: "x\n", count: 60))])
        t.check(many.broken.count == 60 && many.report.count == 1 + 50 + 1 && many.report.last == "  ... and 10 more",
                "a junk file lists at most 50 broken lines")
    }
}

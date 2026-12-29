// docs/19 §5 row C1: the stroke recogniser. Synthetic shapes at the recorded rate (8 ms) and at 1/2 and 1/4 of it;
// standing still; the owner's recorded traces in app/Fixtures/strokes (found from the source path or the working
// directory, skipped with a note when absent). PURE: nothing reads the pad, nothing is written.
import Foundation
import InputCore
import ShellCore

enum StrokeTests {
    static let p = StrokeParams.v1
    static let dt = 0.008

    static func run(_ t: Checker) {
        synthetic(t)
        rejected(t)
        still(t)
        recorded(t)
    }

    // MARK: Helpers

    /// Feeds the samples to a fresh track and lifts.
    static func feed(_ s: [StrokeSample]) -> StrokeTrack {
        var tr = StrokeTrack()
        for x in s { tr.add(x, p) }
        return tr
    }

    static func lift(_ s: [StrokeSample]) -> StrokeLift { feed(s).lift(p) }

    /// Keeps one sample in `k`, starting at `phase`: coalesced updates on Main.
    static func every(_ s: [StrokeSample], _ k: Int, _ phase: Int = 0) -> [StrokeSample] {
        s.enumerated().filter { $0.offset % k == phase }.map(\.element)
    }

    static func verdict(_ l: StrokeLift) -> String {
        switch l {
        case .pointing: return "pointing"
        case .recognised(let s): return "recognised \(s.rawValue)"
        case .unrecognised(let m): return "unrecognised (\(m.rawValue))"
        }
    }

    static func describe(_ tr: StrokeTrack) -> String {
        let f = StrokeRecognizer.features(tr.points, turnStepMM: p.turnStepMM)
        return String(format: "path %.1f mm, box %.1fx%.1f mm, turning %.0f°, against %.2f, gap %.2f, opening %.0f°, %.2f s",
                      f.pathMM, f.widthMM, f.heightMM, f.turnDegrees, f.against, f.gap, f.openingDegrees, f.seconds)
    }

    /// A pen path: from (x, y) at `heading` degrees, legs of (mm, degrees turned evenly along them), sampled every 8 ms
    /// over `seconds` with eased speed (half the mean at both ends, 1.5x in the middle) and a ±0.05 mm wobble (the real
    /// traces are smoother still: their Cs turn at most 0.10 against).
    static func pen(_ x0: Double, _ y0: Double, heading: Double, _ legs: [(mm: Double, turn: Double)], _ seconds: Double,
                    t0: Double = 0) -> [StrokeSample] {
        var line = [(x0, y0)], x = x0, y = y0, h = heading * .pi / 180
        for leg in legs {
            let n = max(1, Int(leg.mm / 0.05)), dh = leg.turn * .pi / 180 / Double(n), ds = leg.mm / Double(n)
            for _ in 0..<n {
                h += dh / 2; x += ds * cos(h); y += ds * sin(h); h += dh / 2
                line.append((x, y))
            }
        }
        let n = max(1, Int((seconds / dt).rounded()))
        return (0...n).map { i in
            let v = Double(i) / Double(n), u = v - 0.5 * sin(2 * .pi * v) / (2 * .pi)
            let q = line[min(line.count - 1, Int((u * Double(line.count - 1)).rounded()))]
            return StrokeSample(t: t0 + Double(i) * dt, x: q.0 + 0.05 * sin(Double(i) * 1.7), y: q.1 + 0.05 * cos(Double(i) * 2.3))
        }
    }

    /// An arc round (61, 37) of radius `r` from `angle` (degrees), turning `sweep` (counter-clockwise positive).
    static func arc(_ r: Double, from angle: Double, sweep: Double, _ seconds: Double, t0: Double = 0) -> [StrokeSample] {
        let a = angle * .pi / 180
        return pen(61 + r * cos(a), 37 + r * sin(a), heading: angle + (sweep >= 0 ? 90 : -90),
                   [(r * abs(sweep) * .pi / 180, sweep)], seconds, t0: t0)
    }

    /// The C: 270° counter-clockwise, `size` mm high, opening at `tilt` degrees from right.
    static func c(_ size: Double, tilt: Double, _ seconds: Double, t0: Double = 0) -> [StrokeSample] {
        arc(size / 2, from: tilt + 45, sweep: 270, seconds, t0: t0)
    }

    static func hold(_ at: StrokeSample, _ seconds: Double) -> [StrokeSample] {
        (1...Int((seconds / dt).rounded())).map { i in
            StrokeSample(t: at.t + Double(i) * dt, x: at.x + 0.1 * sin(Double(i) * 1.3), y: at.y + 0.1 * cos(Double(i) * 0.7))
        }
    }

    // MARK: Synthetic Cs

    static func synthetic(_ t: Checker) {
        t.section("stroke recogniser (docs/19 C1): synthetic Cs, 15-45 mm, tilted ±25°, 150-900 ms, at 1/1, 1/2 and 1/4")
        // SPEC NOTE: C1's grid is read as ranges, not every corner: a 15 mm C over 900 ms moves at 39 mm/s, slower
        // than the drawing speed (§1: "sliding slowly round the rim ... is the same arc as a C"), so it stays pointing
        // (checked below). The owner's slowest real C averages 132 mm/s.
        var cases: [(String, [StrokeSample])] = []
        for size in [15.0, 25, 35, 45] {
            for tilt in [-25.0, 0, 25] {
                for secs in [0.15, 0.4, 0.9] where !(size == 15 && secs == 0.9) {
                    cases.append((String(format: "%.0f mm %+.0f° %.0f ms", size, tilt, secs * 1000), c(size, tilt: tilt, secs)))
                }
            }
        }
        for k in [1, 2, 4] {
            let missed = cases.filter { lift(every($0.1, k)) != .recognised(.c) }
            t.check(missed.isEmpty, "all \(cases.count) synthetic Cs recognised at 1/\(k) of the rate",
                    missed.map { "\($0.0): \(verdict(lift(every($0.1, k)))) — \(describe(feed(every($0.1, k))))" }.joined(separator: "; "))
        }
        let slow = feed(c(15, tilt: 0, 0.9))
        t.check(slow.lift(p) == .pointing && !slow.everDrew, "a 15 mm C over 900 ms (39 mm/s) stays pointing: too slow to draw")
        var tr = StrokeTrack(), entered: Int?
        let one = c(30, tilt: 0, 0.4)
        for (i, s) in one.enumerated() {
            tr.add(s, p)
            if tr.drawing && entered == nil { entered = i }
        }
        t.check(entered.map { $0 > 0 && $0 < one.count - 1 } == true && tr.drawing,
                "a C becomes drawing part way through and stays drawing to the lift", "entered at \(String(describing: entered)) of \(one.count)")
        let enc = (try? JSONEncoder().encode(StrokeParams.v1)) ?? Data()
        t.check((try? JSONDecoder().decode(StrokeParams.self, from: enc)) == .v1, "StrokeParams.v1 round-trips through JSON")
    }

    // MARK: Shapes that are not a C

    static func rejected(_ t: Checker) {
        t.section("stroke recogniser (docs/19 C1): lines, hooks, slow rim arcs, O, U, arch, S, mirrored and clockwise C")
        var lines: [(String, [StrokeSample])] = []
        for heading in stride(from: 0.0, to: 360, by: 45) {
            for mm in [15.0, 40, 80] {
                for secs in [0.1, 0.4] { lines.append(("\(Int(heading))° \(Int(mm)) mm \(Int(secs * 1000)) ms", pen(61, 37, heading: heading, [(mm, 0)], secs))) }
            }
        }
        for k in [1, 2, 4] {
            let bad = lines.filter { let tr = feed(every($0.1, k)); return tr.everDrew || tr.lift(p) != .pointing }
            t.check(bad.isEmpty, "\(lines.count) straight slides (8 headings, 15-80 mm, 100-400 ms) never draw at 1/\(k): a lift commits",
                    bad.map(\.0).joined(separator: ", "))
        }

        // None may read as a C at any rate. `want`: the exact verdict at the recorded rate; nil (hooks) is any but a C,
        // since which bound stops a hook is incidental (pointing, box or turning).
        let shapes: [(String, [StrokeSample], StrokeLift?)] = [
            ("hook: 25 mm then a 90° curl left", pen(40, 37, heading: 0, [(25, 0), (8, 90)], 0.3), nil),
            ("hook: 25 mm then a 120° curl right", pen(61, 60, heading: -90, [(25, 0), (10, -120)], 0.3), nil),
            ("hook: 30 mm then a 120° curl left", pen(80, 20, heading: 135, [(30, 0), (10, 120)], 0.3), nil),
            ("J hook: 25 mm down then a 180° curl up", pen(50, 60, heading: -90, [(25, 0), (15.7, 180)], 0.35), .unrecognised(.opening)),
            ("slow rim arc: C-shaped, r 30 mm, 40 mm/s", arc(30, from: 45, sweep: 270, 3.5), .pointing),
            ("slow rim arc: clockwise, r 30 mm, 40 mm/s", arc(30, from: 160, sweep: -200, 2.6), .pointing),
            ("slow C: 25 mm over 2 s", c(25, tilt: 0, 2), .pointing),
            ("O: 360°", arc(12.5, from: 45, sweep: 360, 0.45), .unrecognised(.gap)),
            ("O: 340°, almost closed", arc(12.5, from: 45, sweep: 340, 0.45), .unrecognised(.gap)),
            ("O: 390°, overlapping (its end is past its start)", arc(12.5, from: 45, sweep: 390, 0.5), .unrecognised(.opening)),
            ("U: arms 10 mm, 180°", pen(50, 50, heading: -90, [(10, 0), (31.4, 180), (10, 0)], 0.4), .unrecognised(.opening)),
            ("U: a C opening up", c(25, tilt: 90, 0.4), .unrecognised(.opening)),
            ("arch: drawn up, over, down (counter-clockwise)", pen(70, 25, heading: 90, [(10, 0), (31.4, 180), (10, 0)], 0.4), .unrecognised(.opening)),
            ("arch: drawn left to right (clockwise)", pen(50, 25, heading: 90, [(10, 0), (31.4, -180), (10, 0)], 0.4), .unrecognised(.turning)),
            ("S: from the top right (its first half draws)", pen(70, 55, heading: 180, [(28, 180), (28, -180)], 0.45), .unrecognised(.turning)),
            ("mirrored C: from the top left, clockwise", arc(12.5, from: 135, sweep: -270, 0.4), .unrecognised(.turning)),
            ("mirrored C: from the bottom left, counter-clockwise", arc(12.5, from: 225, sweep: 270, 0.4), .unrecognised(.opening)),
            ("clockwise C: from the bottom right", arc(12.5, from: 315, sweep: -270, 0.4), .unrecognised(.turning)),
        ]
        for (name, s, want) in shapes {
            let got = lift(s)
            let decimated = [2, 4].map { lift(every(s, $0)) }
            t.check((want.map { got == $0 } ?? (got != .recognised(.c))) && !decimated.contains(.recognised(.c)),
                    "\(name): \(want.map(verdict) ?? "not a C (\(verdict(got)))"), and not a C at 1/2 or 1/4",
                    "got \(verdict(got)), \(decimated.map(verdict)) — \(describe(feed(s)))")
        }
    }

    // MARK: Standing still

    static func still(_ t: Checker) {
        t.section("stroke recogniser (docs/19 C1): standing still")
        let shape = c(30, tilt: 0, 0.4, t0: 0)
        let first = shape[0]
        let waitThenC = [StrokeSample(t: 0, x: first.x, y: first.y)] + hold(StrokeSample(t: 0, x: first.x, y: first.y), 0.5) + c(30, tilt: 0, 0.4, t0: 0.5 + dt)
        let w = feed(waitThenC)
        t.check(w.lift(p) == .recognised(.c) && (w.points.first?.t ?? 0) >= 0.5,
                "a finger still for 500 ms, then a C: recognised, and the stroke starts where the finger left", describe(w))
        let cThenStill = feed(shape + hold(shape.last!, 0.4))
        t.check(cThenStill.lift(p) == .pointing && cThenStill.everDrew && !cThenStill.drawing,
                "a C, then still for 400 ms: pointing again (the lift commits), but it drew")
        let cThenPause = feed(shape + hold(shape.last!, 0.2))
        t.check(cThenPause.lift(p) == .recognised(.c), "a C, then still for 200 ms: recognised (the still tail is not timed)")
        let long = feed(pen(10, 37, heading: 0, [(100, 0), (60, 180), (100, 0), (60, 180), (100, 0)], 20))
        t.check(long.points.count == p.maxPoints && long.lift(p) == .pointing,
                "a 420 mm slow wander keeps the newest \(p.maxPoints) points and stays pointing", "\(long.points.count) points")
    }

    // MARK: The owner's recorded traces

    static func folder() -> String? {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let cwd = FileManager.default.currentDirectoryPath
        for path in [app.appendingPathComponent("Fixtures/strokes").path, cwd + "/Fixtures/strokes", cwd + "/app/Fixtures/strokes"] {
            var dir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &dir), dir.boolValue { return path }
        }
        return nil
    }

    static func recorded(_ t: Checker) {
        t.section("stroke recogniser (docs/19 §1 targets): the owner's recorded traces, full rate and decimated")
        guard let dir = folder() else {
            print("  SKIP app/Fixtures/strokes not found from the source path or the working directory")
            return
        }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.hasSuffix(".jsonl") }.sorted()
        var traces: [(name: String, trace: StrokeTrace)] = [], broken: [String] = []
        for name in names {
            let text = (try? String(contentsOfFile: dir + "/" + name, encoding: .utf8)) ?? ""
            for (i, line) in text.split(separator: "\n").enumerated() {
                switch StrokeTrace.decode(Data(line.utf8)) {
                case .success(let tr): traces.append(("\(name) line \(i + 1)", tr))
                case .failure(let e): broken.append("\(name) line \(i + 1): \(e)")
                }
            }
        }
        t.check(broken.isEmpty, "every line in Fixtures/strokes decodes (\(traces.count) traces, \(names.count) files)",
                broken.joined(separator: "; "))
        let samples = { (tr: StrokeTrace) in tr.points.map { StrokeSample(t: $0.t, x: $0.x, y: $0.y) } }
        let cs = traces.filter { $0.trace.label == "C" }, picks = traces.filter { $0.trace.label.hasPrefix("pick") }
        let rates = [(1, 0), (2, 0), (2, 1), (4, 0), (4, 1), (4, 2), (4, 3)]

        if cs.isEmpty {
            print("  SKIP no C traces in \(dir)")
        } else {
            let need = (cs.count * 9 + 9) / 10  // 27 of 30
            for (k, phase) in rates {
                let misses = cs.filter { lift(every(samples($0.trace), k, phase)) != .recognised(.c) }
                let why = misses.map { m -> String in
                    let tr = feed(every(samples(m.trace), k, phase))
                    return "\(m.name): \(verdict(tr.lift(p))) (\(describe(tr)))"
                }
                t.check(cs.count - misses.count >= need,
                        "recorded Cs at 1/\(k) phase \(phase): \(cs.count - misses.count) of \(cs.count) recognised (target \(need))",
                        why.joined(separator: "; "))
                if !misses.isEmpty && k == 1 { for w in why { print("    miss \(w)") } }
            }
        }

        // Same verdicts with two of every three samples removed, on at least 90% of all traces (C and picks).
        let all = cs + picks
        if !all.isEmpty {
            for phase in 0..<3 {
                let same = all.filter { lift(samples($0.trace)) == lift(every(samples($0.trace), 3, phase)) }.count
                t.check(same * 10 >= all.count * 9, "same verdict at 1/3 phase \(phase) on \(same) of \(all.count) traces (target 90%)")
            }
        }

        guard !picks.isEmpty else {
            print("  SKIP no pick traces in \(dir) yet: the 0-of-N false C and the 2% drawing checks start when the owner records them")
            return
        }
        for (k, phase) in rates + [(3, 0), (3, 1), (3, 2)] {
            let asC = picks.filter { lift(every(samples($0.trace), k, phase)) == .recognised(.c) }
            t.check(asC.isEmpty, "recorded picks at 1/\(k) phase \(phase): 0 of \(picks.count) read as a C",
                    asC.map(\.name).joined(separator: ", "))
        }
        let drew = picks.filter { feed(samples($0.trace)).everDrew }
        t.check(drew.count * 100 <= picks.count * 2, "recorded picks entering drawing: \(drew.count) of \(picks.count) (target at most 2%)",
                drew.map(\.name).joined(separator: ", "))
    }
}

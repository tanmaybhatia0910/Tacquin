// Edge sliders (2026-12-27): the recogniser alone. SAFETY: pure values; no pad, no sound, nothing registered.
import InputCore
import Platform
import TapCore

enum EdgeTests {
    static let width: Float = 125

    static func frame(_ t: Double, _ pts: [(Int32, Float, Float)], overflow: Bool = false) -> Frame {
        var f = Frame(timestamp: t)
        for p in pts { f.append(Contact(id: p.0, down: true, xMM: p.1, yMM: p.2, size: 1)) }
        if overflow { for i in 0..<20 { f.append(Contact(id: Int32(50 + i), down: true, xMM: 1, yMM: 1, size: 1)) } }
        return f
    }

    /// One finger from (x, from) to (x + drift, to) at 100 frames a second over `seconds`, then lifted. Returns the summed steps and edge.
    static func slide(_ e: inout EdgeSlide, x: Float, from: Float, to: Float, drift: Float = 0, seconds: Double = 0.3, armed: Bool = true) -> (Int, EdgeSlide.Edge?) {
        var sum = 0, edge: EdgeSlide.Edge? = nil
        let n = max(Int(seconds * 100), 1)
        for k in 0...n {
            let u = Float(k) / Float(n)
            if let s = e.feed(frame(Double(k) / 100, [(1, x + drift * u, from + (to - from) * u)]), width: width, armed: armed) { sum += s.count; edge = s.edge }
        }
        _ = e.feed(frame(seconds + 0.01, []), width: width, armed: armed)
        return (sum, edge)
    }

    static func run(_ t: Checker) {
        t.section("edge sliders: one finger landing on an edge and sliding along it steps; everything else does nothing")
        var e = EdgeSlide()
        let up = slide(&e, x: 122, from: 10, to: 70), down = slide(&e, x: 3, from: 70, to: 10)
        t.check(up.1 == .right && (12...14).contains(up.0) && down.1 == .left && down.0 == -up.0, "60 mm up the right edge and down the left: as many steps each way", "\(up) \(down)")
        t.check(slide(&e, x: 122, from: 30, to: 34).0 == 0 && slide(&e, x: 122, from: 30, to: 35.5).0 == 0, "a tap or a 5 mm nudge changes nothing")
        t.check(slide(&e, x: 100, from: 10, to: 70).0 == 0 && slide(&e, x: 122, from: 10, to: 70, drift: -40).0 < up.0 / 2,
                "a finger landing further in never slides; one that turns inwards stops")
        t.check(slide(&e, x: 122, from: 30, to: 45, seconds: 3).0 == 0, "a thumb creeping 15 mm in 3 s does not engage")
        t.check(slide(&e, x: 122, from: 10, to: 70, armed: false).0 == 0, "not armed (the ring is open, or the tool is off): nothing")
        var sum = 0
        for k in 0...30 { sum += e.feed(frame(Double(k) / 100, [(1, 122, 10 + Float(k)), (2, 60, 30)]), width: width, armed: true)?.count ?? 0 }
        for k in 31...60 { sum += e.feed(frame(Double(k) / 100, [(1, 122, 10 + Float(k))]), width: width, armed: true)?.count ?? 0 }
        t.check(sum == 0 && !e.sliding, "two fingers never slide, nor the one left when the other lifts")
        _ = e.feed(frame(0.7, []), width: width, armed: true)
        for k in 0...30 { sum += e.feed(frame(Double(k) / 100, [(1, 122, 10 + Float(k) * 2)], overflow: k == 10), width: width, armed: true)?.count ?? 0 }
        t.check(sum <= 3 && !e.sliding, "an overflowing frame ends it until the pad is empty")
        _ = e.feed(frame(0.8, []), width: width, armed: true)
        _ = e.feed(frame(0.9, [(1, 122, 10)]), width: width, armed: true)
        let nan = e.feed(frame(0.91, [(1, 122, .nan)]), width: width, armed: true), far = e.feed(frame(0.92, [(1, 122, 1e30)]), width: width, armed: true)
        t.check(nan == nil && far == nil && !e.sliding, "a broken position ends it, without a trap")
        _ = e.feed(frame(1, []), width: width, armed: true)
        t.check(slide(&e, x: 122, from: 10, to: 70).0 == up.0, "and the next slide works as ever")
        let v = [EdgeVolume.next(0.5, by: 1), EdgeVolume.next(0.52, by: -1), EdgeVolume.next(1, by: 3), EdgeVolume.next(0.02, by: -5), EdgeVolume.next(0, by: Int.max)]
        t.check(v == [0.5625, 0.4375, 1, 0, 1] && [.nan, -1, 2].allSatisfy { EdgeVolume.next($0, by: 1) == nil },
                "a step is a 16th on the volume keys' grid, held between silent and full; a nonsense reading changes nothing", "\(v)")
        t.check(BrightnessKeys.data(up: true, pressed: true) == 0x20A00 && BrightnessKeys.data(up: false, pressed: false) == 0x30B00, "the left edge's keys are brightness up and down, and no other")

        t.section("the bottom edge: one finger along it steps right or left; the sides win the corners; each has its own switch")
        func along(from: Float, to: Float, y: Float = 3, drift: Float = 0, sides: Bool = true, bottom: Bool = true) -> [EdgeSlide.Edge: Int] {
            var b = EdgeSlide(), got: [EdgeSlide.Edge: Int] = [:]
            for k in 0...30 {
                let u = Float(k) / 30
                if let s = b.feed(frame(Double(k) / 100, [(1, from + (to - from) * u, y + drift * u)]), width: width, armed: sides, bottom: bottom) { got[s.edge, default: 0] += s.count }
            }
            return got
        }
        t.check(along(from: 30, to: 90) == [.bottom: 8] && along(from: 90, to: 30) == [.bottom: -8] && along(from: 30, to: 40) == [.bottom: 1] && along(from: 40, to: 30) == [.bottom: -1]
                && along(from: 30, to: 37).isEmpty, "10 mm is one step, 60 mm eight, either way; 7 mm none", "\(along(from: 30, to: 90))")
        t.check(along(from: 30, to: 90, y: 15).isEmpty && along(from: 30, to: 90, bottom: false).isEmpty && along(from: 30, to: 50, drift: 30).isEmpty && along(from: 3, to: 90).isEmpty,
                "landing further up, switched off, turning up the pad, or from a corner: nothing")
        t.check(along(from: 30, to: 90, sides: false) == [.bottom: 8], "with the sides switched off it works alone")
        var side = EdgeSlide(), sum2 = 0
        for k in 0...30 { sum2 += side.feed(frame(Double(k) / 100, [(1, 3, 10 + Float(k) * 2)]), width: width, armed: false, bottom: true)?.count ?? 0 }
        t.check(sum2 == 0, "and the sides do nothing then")
    }
}

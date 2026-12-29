// docs/19 §5 row C2: the C stroke wired into the reducer. A drawing touch lights nothing and its lift never commits; a
// recognised C opens the built-in clipboard ring (8 empty slots) from any ring and a three-finger tap steps back; a
// finger that stands still points again; a straight slide, a press and a C ending on Quit behave as the row says; two
// fingers drop the track. Runs last: its steps are not in the M3 trace, and it first checks that no earlier step drew.
// SAFETY: pure; nothing here touches the OS.
import Foundation
import InputCore
import ShellCore

enum StrokeWiringTests {
    static let p = StrokeParams.v1

    static func run(_ t: Checker) {
        noDrawingBefore(t)
        clipboardRing(t)
        whileDrawing(t)
        standingStill(t)
        slidePressQuit(t)
        twoFingers(t)
        everyLevelAndRate(t)
        recorded(t)
    }

    // MARK: Helpers

    static func at(_ s: StrokeSample, id: Int32 = 1, downAt: Double) -> PadSnapshot {
        PadSnapshot(touching: 1, active: [ActiveContact(id: id, xMM: s.x, yMM: s.y, downAt: downAt)])
    }

    static func lifted(_ s: StrokeSample, id: Int32 = 1, downAt: Double, at t: Double) -> PadSnapshot {
        PadSnapshot(touching: 0, active: [], lifted: LiftedContact(id: id, xMM: s.x, yMM: s.y, downAt: downAt, liftedAt: t))
    }

    /// One pad update per sample of `path` (times from the touch-down at `downAt`). Returns every step's effects.
    @discardableResult
    static func draw(_ x: inout Session, _ path: [StrokeSample], id: Int32 = 1, downAt: Double) -> [Effect] {
        path.flatMap { x.send(.pad(at($0, id: id, downAt: downAt)), at: downAt + $0.t) }
    }

    /// `draw`, then the lift 8 ms after the last sample. Returns the lift's effects.
    @discardableResult
    static func stroke(_ x: inout Session, _ path: [StrokeSample], id: Int32 = 1, downAt: Double) -> [Effect] {
        draw(&x, path, id: id, downAt: downAt)
        let end = downAt + path.last!.t + 0.008
        return x.send(.pad(lifted(path.last!, id: id, downAt: downAt, at: end)), at: end)
    }

    /// StrokeTests' 30 mm C round the pad centre (start upper right, end lower right, in SE), 400 ms.
    static let c = StrokeTests.c(30, tilt: 0, 0.4)

    /// The same C moved so that it ends 20 mm south of the pad centre (the S sector: Quit on W ▸).
    static let cToSouth: [StrokeSample] = {
        let end = c.last!, (x, y) = F.pos(F.axis(4), 20)
        return c.map { StrokeSample(t: $0.t, x: $0.x + x - end.x, y: $0.y + y - end.y) }
    }()

    static func drawing(_ x: Session) -> Bool { x.hud?.stroke?.drawing == true }
    static func ticks(_ fx: [Effect]) -> [Double] { fx.compactMap { if case .strokeTick(let d) = $0 { d } else { nil } } }
    static func model(_ x: Session) -> RingModel? { RingModel.make(x.s, pinNames: Trace.names) }

    /// Opened at 10, then the ring at `path` opened by clicks (a re-resolve answered where one is asked).
    static func opened(at path: [Int] = []) -> Session {
        var x = Session.open()
        for (i, sector) in path.enumerated() {
            x.click(sector: sector, at: 10.1 + Double(i) * 0.05)
            if x.pendingID != nil { x.answer(F.object(), at: 10.11 + Double(i) * 0.05) }
        }
        return x
    }

    // MARK: The fixtures before C2

    static func noDrawingBefore(_ t: Checker) {
        t.section("C stroke wiring (docs/19 C2): every earlier fixture has zero drawing transitions")
        t.check(Trace.drawingSteps == 0, "no step of the \(Trace.steps) scripted so far left a touch drawing",
                "\(Trace.drawingSteps) did")
        let replay = ShellReducer.run(ShellState(), ReplayTests.session().records)
        t.check(!replay.contains { $0.state.hud?.stroke?.drawing == true || !ticks($0.effects).isEmpty },
                "the replay fixture: no state drawing and no stand-still tick asked for (\(replay.count) steps)")
    }

    // MARK: The clipboard ring

    static func clipboardRing(_ t: Checker) {
        t.section("C stroke wiring (docs/19 C2): a C opens the clipboard ring, 8 empty slots; a tap steps back")
        var x = opened()
        let fx = stroke(&x, c, downAt: 10.2)
        let m = model(x)
        t.check(x.hud?.level == .clipboard && x.hud?.strokeReturn == .one && fired(fx) == nil && fx.contains(.render)
                && hidden(fx) == nil && x.phase == .l2Ring(Branch(-1)),
                "a C at the root: the clipboard ring opens, nothing fires, the HUD stays", "\(fx)")
        t.check(m?.slots.count == 8 && m?.slots.allSatisfy { $0.liveness == .dimmed && $0.title.isEmpty && $0.slot == .empty } == true
                && m?.caption == "Clipboard" && m?.level == .one && m?.litSector == nil && m?.ink == nil
                && x.s.slotLiveness == Array(repeating: .dimmed, count: 8),
                "the clipboard ring: 8 empty, dimmed slots, caption Clipboard, read as level one by the HUD shim")
        t.check(x.hud?.committed?.same(ContactKey(id: 1, downAt: 10.2)) == true, "the touch that drew the C is spent")
        let tap = x.send(.leftMouseDown(PadSnapshot(touching: 0, active: [], lifted: LiftedContact(
            id: 1, xMM: c.last!.x, yMM: c.last!.y, downAt: 10.2, liftedAt: 10.608))), at: 10.65)
        t.check(fired(tap) == nil && tap.contains(.pulseHub) && x.hud?.level == .clipboard,
                "a tap-click by the spent touch is inert", "\(tap)")
        let press = x.send(.leftMouseDown(F.one(F.axis(3), id: 2, downAt: 10.7)), at: 10.72)
        let held = HoldReleaseTests.holdRelease(&x, F.axis(1), id: 3, downAt: 10.8, liftAt: 11.2)
        t.check(fired(press) == nil && press.contains(.pulseHub) && fired(held) == nil && x.hud?.level == .clipboard,
                "in the clipboard ring a press and a held lift fire nothing: every slot is inert")
        let back = x.send(.threeFingerTap(F.ctx(1)), at: 11.5)
        t.check(x.hud?.level == .one && x.hud?.strokeReturn == nil && hidden(back) == nil && started(back, .dwell) != nil,
                "a three-finger tap in the clipboard ring steps back to the root (dwell restarts); the HUD stays", "\(back)")
        let close = x.send(.threeFingerTap(F.ctx(1)), at: 11.8)
        t.check(hidden(close) == .threeFingerTap, "and a tap at the root closes, as before")
        let stale = x.send(.strokeTick, at: 12)
        t.check(stale.isEmpty && x.hud == nil, "a stand-still tick after the close does nothing")
    }

    // MARK: While drawing

    static func whileDrawing(_ t: Checker) {
        t.section("C stroke wiring (docs/19 C2): while drawing nothing is lit, the cue is off, the ink shows")
        var x = opened()
        var entered: Int?, litBefore = false, darkAfter = true, inked = true, all: [Effect] = []
        for (i, s) in c.enumerated() {
            let fx = x.send(.pad(at(s, downAt: 10.2)), at: 10.2 + s.t)
            all += fx
            if drawing(x) && entered == nil {
                entered = i
                inked = fx.contains(.render)
            }
            if entered == nil {
                litBefore = litBefore || x.hud?.preview != nil
            } else {
                let m = model(x)
                darkAfter = darkAfter && x.hud?.preview == nil && m?.litSector == nil && m?.slots.contains { $0.armed } == false
                inked = inked && (m?.ink?.count ?? 0) >= 2 && m?.ink == x.hud?.stroke?.points.map { Point(x: $0.x / 121.94, y: $0.y / 74.08) }
            }
        }
        t.check(entered.map { $0 > 0 } == true && litBefore,
                "the C points first (a sector lit) and turns to drawing part way", "entered at \(String(describing: entered))")
        t.check(darkAfter && inked, "from then on: no lit sector, no cue, and the ink trail is the track's points on the pad")
        t.check(ticks(all).count == 1 && x.hud?.drew?.same(ContactKey(id: 1, downAt: 10.2)) == true,
                "one stand-still tick is asked for, when drawing begins", "\(ticks(all))")
        var y = opened()
        y.send(.pad(F.one(F.axis(5), downAt: 10.2)), at: 10.3)
        let pointing = y.send(.strokeTick, at: 10.4)
        t.check(pointing.isEmpty && y.hud?.preview != nil, "a stand-still tick for a pointing touch does nothing")
    }

    // MARK: Standing still

    static func standingStill(_ t: Checker) {
        t.section("C stroke wiring (docs/19 C2): a finger that stands still for 350 ms gets its pick back")
        var x = opened()
        draw(&x, c, downAt: 10.2)
        let end = 10.2 + c.last!.t
        let early = x.send(.strokeTick, at: end + 0.1)
        t.check(drawing(x) && ticks(early).count == 1 && (ticks(early).first ?? 0) > end + 0.1,
                "a tick before 350 ms of stillness keeps drawing and asks again", "\(early)")
        let still = x.send(.strokeTick, at: (x.hud?.stroke?.stillSince ?? end) + 0.351)
        let m = model(x)
        t.check(!drawing(x) && x.hud?.preview?.sector == 3 && x.hud?.preview?.held == true && m?.ink == nil
                && m?.slots[3].armed == true && still == [.render],
                "on the tick: pointing again, SE lit with the fires-on-release cue, the ink cleared", "\(still)")
        let lift = x.send(.pad(lifted(c.last!, downAt: 10.2, at: end + 0.4)), at: end + 0.4)
        t.check(fired(lift) == .openPin(bundleID: "com.apple.Safari"), "the lift commits SE (Dock app 2) as a held release",
                "\(lift)")

        // The same without the tick: RunMode re-feeds a still finger's repeated frame while nothing is lit.
        var y = opened()
        draw(&y, c, downAt: 10.2)
        for k in 1...50 { y.send(.pad(at(c.last!, downAt: 10.2)), at: end + Double(k) * 0.008) }
        let yl = y.send(.pad(lifted(c.last!, downAt: 10.2, at: end + 0.41)), at: end + 0.41)
        t.check(fired(yl) == .openPin(bundleID: "com.apple.Safari"), "repeated still frames do the same: the lift commits SE")

        // A still pause shorter than 350 ms: still drawing, so the lift classifies (the still tail is not timed).
        var z = opened()
        draw(&z, c, downAt: 10.2)
        for k in 1...25 { z.send(.pad(at(c.last!, downAt: 10.2)), at: end + Double(k) * 0.008) }
        let zl = z.send(.pad(lifted(c.last!, downAt: 10.2, at: end + 0.21)), at: end + 0.21)
        t.check(fired(zl) == nil && z.hud?.level == .clipboard, "a 200 ms pause, then the lift: the C still opens the clipboard ring")
    }

    // MARK: A straight slide, a press, Quit

    static func slidePressQuit(_ t: Checker) {
        t.section("C stroke wiring (docs/19 C2): a straight slide commits as before; a press wins; a C never fires Quit")
        // A slide from the centre out to NE (Dock app 1) over 300 ms, held 100 ms, lifted.
        var x = opened()
        let (ex, ey) = F.pos(F.axis(1), 30), (cx, cy) = F.pos(0, 0)
        let slide = (0...50).map { i -> StrokeSample in
            let f = min(Double(i) / 37.5, 1)
            return StrokeSample(t: Double(i) * 0.008, x: cx + f * (ex - cx), y: cy + f * (ey - cy))
        }
        draw(&x, slide, downAt: 10.2)
        let neverDrew = x.hud?.drew == nil && x.hud?.preview?.sector == 1 && x.hud?.preview?.held == true
        let lift = x.send(.pad(lifted(slide.last!, downAt: 10.2, at: 10.608)), at: 10.608)
        t.check(neverDrew && fired(lift) == .openPin(bundleID: "com.apple.finder") && hidden(lift) == .fired,
                "a straight 30 mm slide, held and lifted: the track never drew, NE (Dock app 1) commits on release", "\(lift)")

        // A press while drawing commits by raw geometry, as a press always does.
        var y = opened()
        draw(&y, c, downAt: 10.2)
        let wasDrawing = drawing(y)
        let press = y.send(.leftMouseDown(at(c.last!, downAt: 10.2)), at: 10.61)
        t.check(wasDrawing && fired(press) == .openPin(bundleID: "com.apple.Safari") && y.hud == nil,
                "a press with the drawing finger down: the stroke is cancelled and SE (under the finger) fires", "\(press)")

        // W ▸ More: Quit at S. A C that ends on Quit opens the clipboard ring and fires nothing.
        let quitAt = RingLayout(count: 8, F.config).sector(xMM: cToSouth.last!.x, yMM: cToSouth.last!.y)
        var q = opened(at: [6])
        let ql = stroke(&q, cToSouth, id: 2, downAt: 10.3)
        t.check(quitAt == 4 && fired(ql) == nil && q.hud?.pending == nil && q.hud?.level == .clipboard
                && q.hud?.strokeReturn == Level.two(.more),
                "a C drawn on W ▸ ending on Quit: nothing fires, nothing re-resolves, the clipboard ring opens", "\(ql)")

        // A C that stands still on Quit points again (Quit lit, the cue on), but its lift never fires Quit.
        var r = opened(at: [6])
        draw(&r, cToSouth, id: 2, downAt: 10.3)
        r.send(.strokeTick, at: (r.hud?.stroke?.stillSince ?? 10.7) + 0.351)
        let lit = r.hud?.preview?.sector == 4 && r.hud?.preview?.held == true && model(r)?.slots[4].armed == true
        let rl = r.send(.pad(lifted(cToSouth.last!, id: 2, downAt: 10.3, at: 11.2)), at: 11.2)
        t.check(lit && fired(rl) == nil && r.hud?.pending == nil && r.hud?.level == Level.two(.more) && !rl.contains(.pulseHub),
                "a touch that drew, then stood still on Quit: lit and cued, but the lift is inert (silent); the ring stays",
                "\(rl)")
        // A click still can.
        var k = opened(at: [6])
        draw(&k, cToSouth, id: 2, downAt: 10.3)
        k.send(.strokeTick, at: (k.hud?.stroke?.stillSince ?? 10.7) + 0.351)
        k.send(.leftMouseDown(at(cToSouth.last!, id: 2, downAt: 10.3)), at: 11.2)
        let kf = k.answer(F.object(), at: 11.21)
        t.check(fired(kf) == .quit(F.app().identity), "the same touch pressing on the lit Quit fires it: a click is never lost",
                "\(kf)")
    }

    // MARK: Two fingers

    static func twoFingers(_ t: Checker) {
        t.section("C stroke wiring (docs/19 C2): a second finger drops the track")
        var x = opened()
        draw(&x, c, downAt: 10.2)
        let was = drawing(x)
        let s = c.last!, (ox, oy) = F.pos(F.axis(7), 20)
        let two = x.send(.pad(PadSnapshot(touching: 2, active: [
            ActiveContact(id: 1, xMM: s.x, yMM: s.y, downAt: 10.2), ActiveContact(id: 2, xMM: ox, yMM: oy, downAt: 10.6)])), at: 10.61)
        t.check(was && x.hud?.stroke == nil && model(x)?.ink == nil && two.contains(.render),
                "drawing, then a second finger lands: the track is dropped and the ink cleared")
        let lift = x.send(.pad(lifted(s, downAt: 10.2, at: 10.7)), at: 10.7)
        t.check(fired(lift) == nil && x.hud?.level == .one && x.hud?.committed == nil,
                "both lift: nothing fires, no clipboard ring, nothing is spent", "\(lift)")
    }

    // MARK: Every level, every rate

    static func everyLevelAndRate(_ t: Checker) {
        t.section("C stroke wiring (docs/19 C2): a C on every ring and at 1/2, 1/3 and 1/4 of the update rate")
        var bad: [String] = []
        for path in [[], [0], [2], [6]] {
            var x = opened(at: path)
            let level = Level(path: path)
            let fx = stroke(&x, c, id: 2, downAt: 10.4)
            if x.hud?.level != .clipboard || x.hud?.strokeReturn != level || fired(fx) != nil { bad.append("\(path): did not open") }
            stroke(&x, c, id: 3, downAt: 11.0)
            if x.hud?.level != .clipboard || x.hud?.strokeReturn != level { bad.append("\(path): a C inside the clipboard ring acted") }
            x.send(.threeFingerTap(F.ctx(1)), at: 11.6)
            if x.hud?.level != level { bad.append("\(path): stepped back to \(String(describing: x.hud?.level))") }
        }
        t.check(bad.isEmpty, "on the root, N ▸, E ▸ and W ▸: the C opens the clipboard ring, a C there does nothing, a tap steps back",
                bad.joined(separator: "; "))
        var slow: [String] = []
        for (k, phase) in [(2, 0), (2, 1), (3, 0), (3, 2), (4, 0), (4, 3)] {
            var x = opened()
            stroke(&x, StrokeTests.every(c, k, phase), downAt: 10.2)
            if x.hud?.level != .clipboard { slow.append("1/\(k) phase \(phase)") }
        }
        t.check(slow.isEmpty, "decimated updates (1/2, 1/3, 1/4, two phases each): the C still opens the clipboard ring",
                slow.joined(separator: ", "))
        var o = opened()
        stroke(&o, StrokeTests.arc(12.5, from: 45, sweep: 360, 0.45), downAt: 10.2)
        let tap = o.send(.leftMouseDown(PadSnapshot(touching: 0, active: [], lifted: LiftedContact(
            id: 1, xMM: 60, yMM: 50, downAt: 10.2, liftedAt: 10.66))), at: 10.7)
        t.check(o.hud?.level == .one && fired(tap) == nil && tap.contains(.pulseHub),
                "a drawn O (not a C): nothing happens, the ring stays, and the spent touch's tap-click is inert")
    }

    // MARK: The owner's recorded Cs through the reducer

    static func recorded(_ t: Checker) {
        t.section("C stroke wiring (docs/19 C2): the owner's recorded Cs, replayed through the reducer")
        guard let dir = StrokeTests.folder() else {
            print("  SKIP app/Fixtures/strokes not found from the source path or the working directory")
            return
        }
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
            .filter { $0.hasPrefix("C-") && $0.hasSuffix(".jsonl") }.sorted()
        var cs: [[StrokeSample]] = []
        for name in names {
            let text = (try? String(contentsOfFile: dir + "/" + name, encoding: .utf8)) ?? ""
            for line in text.split(separator: "\n") {
                if case .success(let tr) = StrokeTrace.decode(Data(line.utf8)), tr.label == "C", !tr.points.isEmpty {
                    cs.append(tr.points.map { StrokeSample(t: $0.t - tr.points[0].t, x: $0.x, y: $0.y) })
                }
            }
        }
        guard !cs.isEmpty else {
            print("  SKIP no C traces in \(dir)")
            return
        }
        var inRing = 0, fires = 0, drew = 0
        for path in cs {
            var x = opened()
            draw(&x, path, downAt: 10.2)
            if drawing(x) { drew += 1 }
            let end = 10.2 + path.last!.t + 0.008
            let fx = x.send(.pad(lifted(path.last!, downAt: 10.2, at: end)), at: end)
            if x.hud?.level == .clipboard { inRing += 1 }
            if fired(fx) != nil { fires += 1 }
        }
        let alone = cs.filter { StrokeTests.lift($0) == .recognised(.c) }.count
        let need = (cs.count * 9 + 9) / 10
        t.check(inRing >= need && inRing == alone,
                "\(inRing) of \(cs.count) recorded Cs open the clipboard ring through the reducer (target \(need); the recogniser alone: \(alone))")
        print("    \(drew) of \(cs.count) were drawing at the lift; \(fires) fired something")
    }
}

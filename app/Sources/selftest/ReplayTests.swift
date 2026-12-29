// Replay: record a session to JSONL, read it back, feed it through the reducer again, and require identical output.
// The file goes to the process's temporary directory and is removed afterwards.
import Foundation
import ShellCore

enum ReplayTests {
    static func session() -> Session {
        var x = Session(ShellState())
        x.send(.accessibilityChanged(granted: true), at: 1)
        x.send(.pinsChanged(F.pins(9)), at: 2)
        // Open 1: preview, hysteresis holds NE, fires NE, stray up after close.
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.03)
        x.send(.cardResult(generation: 1, .windows, .ready(["One", "Two", "Three"])), at: 10.05)
        x.send(.pad(F.one(45, downAt: 10.2)), at: 10.25)
        x.send(.pad(F.one(70.4, downAt: 10.2)), at: 10.3)
        x.send(.leftMouseDown(F.one(70.4, downAt: 10.2)), at: 10.31)
        x.send(.mouseUp, at: 10.39)
        // Open 2: resolution times out, bloom, an inert N click, Escape.
        x.send(.threeFingerTap(F.ctx(2)), at: 20)
        x.send(.timerFired(.resolve), at: 20.15)
        x.send(.objectResolved(generation: 2, F.object()), at: 20.2)
        x.send(.timerFired(.dwell), at: 20.6)
        x.send(.cardResult(generation: 2, .more, .failed), at: 20.7)
        x.send(.leftMouseDown(F.one(0, downAt: 20.9)), at: 21)
        x.send(.mouseDragged, at: 21.05)
        x.send(.escapeKey, at: 21.2)
        // Open 3: W, re-resolve, S = Quit after one mismatch-free answer.
        x.send(.threeFingerTap(F.ctx(3)), at: 30)
        x.send(.objectResolved(generation: 3, F.object()), at: 30.02)
        x.click(sector: 6, at: 30.4)
        x.answer(F.object(), at: 30.41)
        x.send(.pad(F.liftedPad), at: 30.45)
        x.click(sector: 4, at: 30.7)
        x.answer(F.object(), at: 30.72)
        // Open 4: idleClose with a pause, early timer re-armed.
        x.send(.threeFingerTap(F.ctx(4)), at: 40)
        x.send(.pad(F.one(200, downAt: 42)), at: 42)
        x.send(.pad(F.liftedPad), at: 43)
        x.send(.timerFired(.idleClose), at: 44)
        x.send(.timerFired(.idleClose), at: 47)
        // Open 5: N ▸ window raise by id; then permission revoked; a tap that must not open.
        x.send(.threeFingerTap(F.ctx(5)), at: 50)
        x.send(.objectResolved(generation: 5, F.object()), at: 50.02)
        x.click(sector: 0, at: 50.3)
        x.answer(F.object(), at: 50.31)
        x.click(sector: 2, at: 50.6)
        x.answer(F.object(windows: [F.windows[2]]), at: 50.61)
        x.send(.threeFingerTap(F.ctx(6)), at: 60)
        x.send(.accessibilityChanged(granted: false), at: 60.5)
        x.send(.threeFingerTap(F.ctx(7)), at: 61)
        x.send(.system(.wake), at: 70)
        return x
    }

    static func run(_ t: Checker) {
        t.section("replay: JSONL round trip")
        let x = session()
        let initial = ShellState()
        let first = ShellReducer.run(initial, x.records)
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let dec = JSONDecoder()

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("shellcore-replay-\(ProcessInfo.processInfo.processIdentifier).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let lines = try x.records.map { String(decoding: try enc.encode($0), as: UTF8.self) }
            try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
            let text = try String(contentsOf: url, encoding: .utf8)
            let back = try text.split(separator: "\n").map { try dec.decode(ShellRecord.self, from: Data($0.utf8)) }
            t.check(back == x.records && lines.count == x.records.count && lines.allSatisfy { !$0.contains("\n") },
                    "\(x.records.count) events written one per line and read back unchanged")
            let second = ShellReducer.run(initial, back)
            let sameStates = zip(first, second).allSatisfy { $0.state == $1.state }
            let sameEffects = zip(first, second).allSatisfy { $0.effects == $1.effects }
            let e1 = try first.map { String(decoding: try enc.encode($0.effects), as: UTF8.self) }
            let e2 = try second.map { String(decoding: try enc.encode($0.effects), as: UTF8.self) }
            t.check(first.count == second.count && sameStates && sameEffects && e1 == e2,
                    "replayed output is identical: every state and every effect, step by step (\(first.map(\.effects.count).reduce(0, +)) effects)")
            t.check(first.last?.state == x.s, "batch replay matches the live session")
            let s1 = try enc.encode(x.s)
            t.check(try dec.decode(ShellState.self, from: s1) == x.s, "state round-trips through JSON")
            let kinds = Set(x.records.map { "\($0.event)".prefix(while: { $0 != "(" }) })
            t.check(kinds.count >= 12, "the replayed session covers \(kinds.count) event kinds")
            let fires = first.compactMap { fired($0.effects) }
            t.check(fires.count == 3 && fires[0] == .openPin(bundleID: "com.apple.finder") && fires[1] == .quit(F.app().identity)
                    && fires[2] == .raiseWindow(app: F.app().identity, window: F.windows[2]),
                    "the session fired NE, then Quit, then window 3 by id", "\(fires)")
        } catch {
            t.check(false, "replay round trip", "\(error)")
        }
    }
}

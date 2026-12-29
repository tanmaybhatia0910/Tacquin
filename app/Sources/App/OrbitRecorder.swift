// `tacquin record-orbits --label L --count N` (design notes): the owner records two-finger takes (orbits,
// scroll, pinch, rest, thumb + finger) for tuning the wheel offline. LISTEN-ONLY, exactly as `record-strokes`
// (ObserveMode.swift): the touch engine runs in observe mode (no gate object, so it never opens anything); there is NO
// event tap of any kind; nothing is frozen, hidden or shown; no app is activated; no click or key is synthesised. Keys
// come only from this terminal's stdin (KeyReader: Enter or space arm one take; Escape or q stop), none is stored.
// Each saved line holds finger positions and the label only (InputCore.OrbitTrace), in
// ./Fixtures/orbits/<label>-<yyyyMMdd-HHmmss>.jsonl (folder 0700, file 0600, through LogWriter).
// shortcut: no wake or unlock reset of the touch engine, as record-strokes; if the Mac sleeps mid-session, run it again.
import AppKit
import Foundation
import InputCore
import Platform

@MainActor
final class OrbitRecorder {
    static var current: OrbitRecorder?

    let engine = TouchEngine.shared
    let keys = KeyReader()
    let out: LogWriter
    let count: Int
    let hint: String
    var capture: OrbitCapture
    var saved = 0
    var lastArrival = 0.0
    var timer: DispatchSourceTimer?
    var finished = false

    init(out: LogWriter, capture: OrbitCapture, count: Int) {
        self.out = out
        self.capture = capture
        self.count = count
        switch capture.label {
        case "orbit-cw": hint = "two fingers down, circle them CLOCKWISE around their midpoint (both move), any number of turns, lift"
        case "orbit-ccw": hint = "two fingers down, circle them COUNTER-clockwise around their midpoint (both move), any number of turns, lift"
        case "scroll": hint = "scroll with two fingers as you normally do, then lift"
        case "pinch": hint = "pinch in or out with two fingers as you normally do, then lift"
        case "rest": hint = "rest two fingers on the pad without moving for a second or two, then lift"
        case "thumb-finger": hint = "thumb resting on the pad, move the pointer with your pointing finger (no click), then lift both"
        default: hint = "any two-finger touch you want kept, then lift"
        }
    }

    static func run(label: String, count: Int) -> Never {
        guard isatty(STDIN_FILENO) != 0 else {
            print("tacquin: record-orbits reads Enter, space and Escape from a terminal; run it in one.")
            exit(1)
        }
        // As record-strokes: only from app/ (its Fixtures folder must exist here); LogWriter makes Fixtures/orbits.
        let fixtures = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Fixtures", isDirectory: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fixtures.path, isDirectory: &isDir), isDir.boolValue else {
            print("tacquin: no Fixtures folder here (\(FileManager.default.currentDirectoryPath)). Run it from app/.")
            exit(1)
        }
        let dir = fixtures.appendingPathComponent("orbits", isDirectory: true)
        let (loaded, _) = MTLoader.load()
        guard case .success(let syms) = loaded else {
            print("tacquin: could not load MultitouchSupport. Run `tacquin check`.")
            exit(1)
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)       // no window, no Dock icon, never activates
        let engine = TouchEngine.shared
        // Fires (a three-finger tap) are drained and ignored: nothing opens.
        engine.configure(symbols: syms, mode: .observe, gate: nil,
                         onFires: { TouchEngine.shared.fires.drain { _ in } }, onPad: nil)
        let devs = engine.start()
        guard !devs.isEmpty else {
            engine.stop()
            print("tacquin: no multitouch device.")
            exit(1)
        }
        let primary = devs.first { $0.index == engine.primaryDevice.load(ordering: .acquiring) } ?? devs[0]
        let out: LogWriter
        do { out = try LogWriter(command: label, directory: dir) } catch {
            engine.stop()
            print("tacquin: cannot create a take file in \(dir.path): \(error)")
            exit(1)
        }
        let r = OrbitRecorder(out: out, capture: OrbitCapture(label: label, padWidthMM: primary.widthMM,
                                                              padHeightMM: primary.heightMM, device: Int32(primary.index)),
                              count: count)
        current = r
        r.launch()
    }

    func launch() -> Never {
        // Nothing to restore here (no tap, no freeze), but a signal still restores the terminal and closes the file.
        Safety.installTerminationHandlers { _ in MainActor.assumeIsolated { OrbitRecorder.current?.finish("signal") } }
        // shortcut: the 16-slot FrameRing is polled every 4 ms, as record-strokes (the engine signals Main only while
        // a gate is open, and the Touch thread is not changed here). Upgrade: a pad signal in observe mode.
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        t.setEventHandler { MainActor.assumeIsolated { OrbitRecorder.current?.poll() } }
        t.activate()
        timer = t
        keys.onKey = { [weak self] _ in self?.finish("terminal key") }
        keys.onNext = { [weak self] in self?.arm() }
        keys.start()
        print("""
            tacquin record-orbits: \(count) '\(capture.label)' takes. Listen-only: nothing is swallowed, frozen,
            hidden or shown, no app is touched, and only Enter, space, Escape and q are read, from this terminal.
            Pad \(String(format: "%.2f x %.2f mm", capture.padWidthMM, capture.padHeightMM)). Each take: \(hint).
            Keep the pointer over this terminal and do not click (macOS still scrolls, zooms and moves the pointer).
            A take ends when every finger that landed after Enter has lifted. One finger only, four fingers, or a
            take over \(OrbitTrace.maxFrames) frames is not saved. Escape, q or Ctrl-C stops; saved takes stay.
            file: \(out.url.path)
            """)
        prompt()
        NSApp.run()
        finish("run loop ended")
    }

    func prompt() {
        print("[\(saved + 1)/\(count)] Enter or space when ready.")
    }

    func arm() {
        guard !finished, capture.isIdle else { return }
        capture.arm(at: MachClock.now())
        print("  go: \(hint)")
    }

    /// Every frame since the last poll, oldest first.
    func poll() {
        var fresh: [PadFrameState] = []
        var before: Double? = nil
        while fresh.count < FrameRing.slotCount, let s = engine.ring.read(atOrBefore: before), s.arrival > lastArrival {
            fresh.append(s)
            before = s.arrival.nextDown
        }
        for s in fresh.reversed() {
            lastArrival = s.arrival
            guard !finished, let outcome = capture.feed(s) else { continue }
            switch outcome {
            case .saved(let trace):
                out.write(json: trace.line)
                saved += 1
                let m = trace.summary
                let way = m.turnedDegrees > 0 ? " (counter-clockwise)" : m.turnedDegrees < 0 ? " (clockwise)" : ""
                print(String(format: "  saved %d/%d: %.2f s, %d frames (%d with two fingers), turned %+.0f deg",
                             saved, count, trace.duration, trace.frames.count, m.pairFrames, m.turnedDegrees)
                      + way + String(format: ", centroid drift %.1f mm", m.peakDriftMM))
                if saved >= count { finish("all \(count) saved") }
                prompt()
            case .rejected(let why):
                print("  not saved: \(why). Try again.")
                prompt()
            }
        }
    }

    func finish(_ why: String) -> Never {
        if !finished {
            finished = true
            timer?.cancel()
            engine.stop()
            keys.stop()
            out.close()
            print("""

                tacquin record-orbits ended (\(why)): \(saved) of \(count) '\(capture.label)' takes saved\
                \(capture.isFollowing ? " (the take in progress was not saved)" : "").
                  file: \(out.url.path)
                """)
        }
        exit(0)
    }
}

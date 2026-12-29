// `tacquin observe` / `--observe` (S7 F2, docs/16 §3 change 3): D11's "daily use is the test", started early.
// Recogniser armed; the gate is NEVER opened (there is no gate object in this mode); nothing is swallowed (the only
// tap is listen-only, on left mouse-down); nothing is frozen; no window. Logs per event, with no key data and no
// app names: each recogniser fire; the pad sector of each ordinary left mouse-down; each app activation and whether
// a mouse-down came within 1 s before it. Counts fires per hour and prints them every hour and at the end.
import AppKit
import Foundation
import InputCore
import Platform
import ShellCore
import TapCore

@MainActor
final class ObserveMode {
    static var current: ObserveMode?

    let engine = TouchEngine.shared
    let log: LogWriter
    let start = MachClock.now()
    var counter: HourlyCounter
    var matcher = ActivationMatcher()
    var map = PadMap(kind: .A, widthMM: 121.94, heightMM: 74.08)
    var tap: ObserveTap?
    var downs = 0
    var bySector: [String: Int] = [:]
    var activations = 0, activationsAfterClick = 0
    var lastHourPrinted = -1
    var finished = false
    let keys = KeyReader()
    var observers: [NSObjectProtocol] = []

    init(log: LogWriter) {
        self.log = log
        counter = HourlyCounter(start: start)
    }

    static func run(minutes: Double?) -> Never {
        let (loaded, _) = MTLoader.load()
        guard case .success(let syms) = loaded else {
            print("tacquin: could not load MultitouchSupport. Run `tacquin check`.")
            exit(1)
        }
        let log: LogWriter
        do { log = try LogWriter(command: "observe") } catch {
            print("tacquin: cannot create the log in \(LogWriter.directory.path): \(error)")
            exit(1)
        }
        let m = ObserveMode(log: log)
        current = m
        m.launch(symbols: syms, minutes: minutes)
    }

    func launch(symbols: MTSymbols, minutes: Double?) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)       // no window, no Dock icon, never activates
        // Nothing to restore here (no active tap, no freeze), but a signal still flushes the log and the summary.
        Safety.installTerminationHandlers { _ in MainActor.assumeIsolated { ObserveMode.current?.finish("signal") } }

        engine.configure(symbols: symbols, mode: .observe, gate: nil,
                         onFires: { MainActor.assumeIsolated { ObserveMode.current?.drainFires() } }, onPad: nil)
        let devs = engine.start()
        guard !devs.isEmpty else { finish("no multitouch device") }
        let primary = devs.first { $0.index == engine.primaryDevice.load(ordering: .acquiring) } ?? devs[0]
        map = PadMap(kind: .A, widthMM: primary.widthMM, heightMM: primary.heightMM)

        let t = ObserveTap(ring: engine.ring) { arrival, pad in
            DispatchQueue.main.async { MainActor.assumeIsolated { ObserveMode.current?.mouseDown(arrival, pad) } }
        }
        let tapOK = t.start()
        tap = tapOK ? t : nil
        if !tapOK { print("  note: macOS refused the listen-only mouse tap; ordinary click sectors will not be logged.") }

        let ws = NSWorkspace.shared.notificationCenter
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ObserveMode.current?.activation() }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ObserveMode.current?.restartTouch("wake") }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { ObserveMode.current?.restartTouch("unlock") }
        })
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { ObserveMode.current?.minuteTick() }
        }
        if let minutes {
            DispatchQueue.main.asyncAfter(deadline: .now() + minutes * 60) {
                MainActor.assumeIsolated { ObserveMode.current?.finish("--minutes elapsed") }
            }
        }
        keys.onKey = { [weak self] _ in self?.finish("terminal key") }
        keys.start()
        log.log(["type": "header", "command": "observe", "pad_mm": [primary.widthMM, primary.heightMM],
                 "devices": devs.count, "click_tap": tapOK])
        print("""
            tacquin observe — passive (S7 F2). Nothing is swallowed, frozen or shown; no key is read.
            Work normally. Every fire is counted (fires per hour printed hourly); Ctrl-C, Escape or q here stops it.
            log: \(log.url.path)
            """)
        NSApp.run()
        finish("run loop ended")
    }

    func drainFires() {
        engine.fires.drain { f in
            counter.record(at: f.arrival)
            let secure = SecureInput.refresh()
            log.log(["type": "fire", "t_s": f.arrival - start, "hour": Int((f.arrival - start) / 3600),
                     "secure_input": secure])
            print("  fire #\(counter.total) at \(String(format: "%.1f", (f.arrival - start) / 60)) min"
                  + String(format: " (%.2f per hour so far)", counter.rate(now: MachClock.now())))
        }
    }

    func mouseDown(_ arrival: Double, _ pad: PadFrameState?) {
        downs += 1
        matcher.mouseDown(at: arrival)
        let primary = Int32(engine.primaryDevice.load(ordering: .acquiring))
        let usable = pad.flatMap { $0.device == primary ? $0 : nil }
        let p = ClickProbe.probe(usable, eventArrival: arrival, gateOpenedAt: nil, map: map)
        let key = p.sector.map { PadMap.sectorNames[$0] } ?? (p.deadZone ? "dead_zone" : p.contact.rawValue)
        bySector[key, default: 0] += 1
        var rec = p.fields
        rec["type"] = "left_down"
        rec["t_s"] = arrival - start
        log.log(rec)
    }

    func activation() {
        activations += 1
        let (within, gap) = matcher.activation(at: MachClock.now())
        if within { activationsAfterClick += 1 }
        log.log(["type": "app_activation", "t_s": MachClock.now() - start, "mouse_down_within_1s": within,
                 "gap_ms": gap.map { $0 * 1000 as Any } ?? NSNull()])
    }

    func restartTouch(_ why: String) {
        engine.reset()
        log.log(["type": "touch_reset", "after": why])
    }

    func minuteTick() {
        let h = Int((MachClock.now() - start) / 3600)
        guard h > lastHourPrinted, h >= 1 else { return }
        lastHourPrinted = h
        print("  hour \(h): \(counter.buckets.count >= h ? counter.buckets[h - 1] : 0) fires; total \(counter.total); "
              + counter.stopRule(now: MachClock.now()))
        log.log(["type": "hourly", "hour": h - 1, "fires_per_hour": counter.buckets])
    }

    func finish(_ why: String) -> Never {
        if !finished {
            finished = true
            tap?.stop()
            engine.stop()
            Safety.restoreTerminal()
            let now = MachClock.now()
            log.log(["type": "summary", "ended_by": why, "hours": (now - start) / 3600, "fires": counter.total,
                     "fires_per_hour": counter.buckets, "rate_per_hour": counter.rate(now: now),
                     "stop_rule": counter.stopRule(now: now), "left_downs": downs, "left_downs_by_sector": bySector,
                     "app_activations": activations, "activations_within_1s_of_click": activationsAfterClick,
                     "fire_ring_dropped": Int(engine.fires.dropped.load(ordering: .relaxed))])
            log.close()
            print("""

                tacquin observe ended (\(why)) after \(String(format: "%.2f", (now - start) / 3600)) h.
                  fires: \(counter.total) (\(String(format: "%.2f", counter.rate(now: now))) per hour); per hour: \(counter.buckets)
                  \(counter.stopRule(now: now))
                  left clicks: \(downs) by pad sector \(bySector.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))
                  app activations: \(activations), \(activationsAfterClick) within 1 s of a click
                  log: \(log.url.path)
                """)
        }
        exit(0)
    }
}

// `tacquin record-strokes --label L --count N` (docs/19 §5 row C0): the owner records real traces for tuning the C
// stroke offline. LISTEN-ONLY, like observe but less: the touch engine runs in observe mode (no gate object, so it
// never opens anything); there is NO event tap of any kind (not even the listen-only mouse tap); nothing is frozen,
// hidden or shown; no app is activated. Keys come only from this terminal's own stdin (KeyReader: Enter or space arm
// one sample; Escape or q stop), never from an event tap, and none is stored. Each saved line holds finger positions
// only (InputCore.StrokeTrace), in ./Fixtures/strokes/<label>-<yyyyMMdd-HHmmss>.jsonl (0600, through LogWriter).
// shortcut: no wake or unlock reset of the touch engine (observe has one); a session lasts minutes. If the Mac sleeps
// mid-session, stop and run it again (saved traces are kept). Upgrade: observe's two workspace observers.
@MainActor
final class StrokeRecorder {
    static var current: StrokeRecorder?

    let engine = TouchEngine.shared
    let keys = KeyReader()
    let out: LogWriter
    let count: Int
    let hint: String
    var capture: StrokeCapture
    var saved = 0
    var lastArrival = 0.0
    var timer: DispatchSourceTimer?
    var finished = false

    init(out: LogWriter, capture: StrokeCapture, count: Int) {
        self.out = out
        self.capture = capture
        self.count = count
        switch capture.label {
        case "C": hint = "draw a C top-down, counter-clockwise, opening to the right, as you would after the ring opens"
        case "pick": hint = "click or hold-and-lift an ordinary sector as you normally would"
        default: hint = "make one '\(capture.label)' touch with one finger"
        }
    }

    static func run(label: String, count: Int) -> Never {
        guard isatty(STDIN_FILENO) != 0 else {
            print("tacquin: record-strokes reads Enter, space and Escape from a terminal; run it in one.")
            exit(1)
        }
        // SPEC NOTE (docs/19 §5 C0: "saved under app/Fixtures/strokes/"): the folder is taken relative to the current
        // directory and must already exist (it is in the repo), so a run from anywhere but app/ writes nothing.
        let dir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Fixtures/strokes", isDirectory: true)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            print("tacquin: no Fixtures/strokes folder here (\(FileManager.default.currentDirectoryPath)). Run it from app/.")
            exit(1)
        }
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
        let config = ShellConfig(padWidthMM: primary.widthMM, padHeightMM: primary.heightMM)
        let out: LogWriter
        do { out = try LogWriter(command: label, directory: dir) } catch {
            engine.stop()
            print("tacquin: cannot create a trace file in \(dir.path): \(error)")
            exit(1)
        }
        let r = StrokeRecorder(out: out, capture: StrokeCapture(label: label, config: config, device: Int32(primary.index)),
                               count: count)
        current = r
        r.launch(padMM: (primary.widthMM, primary.heightMM))
    }

    func launch(padMM: (Double, Double)) -> Never {
        // Nothing to restore here (no tap, no freeze), but a signal still restores the terminal and closes the file.
        Safety.installTerminationHandlers { _ in MainActor.assumeIsolated { StrokeRecorder.current?.finish("signal") } }
        // shortcut: frames are read by polling the 16-slot FrameRing every 4 ms (the engine signals Main only while a
        // gate is open, and the Touch thread is not changed for C0); over 15 frames between two polls (Main stalled
        // about 120 ms) lose the oldest, which only coarsens the line. Upgrade: a pad signal in observe mode, if a
        // recorded trace ever shows such a gap.
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: .milliseconds(4), leeway: .milliseconds(1))
        t.setEventHandler { MainActor.assumeIsolated { StrokeRecorder.current?.poll() } }
        t.activate()
        timer = t
        keys.onKey = { [weak self] _ in self?.finish("terminal key") }
        keys.onNext = { [weak self] in self?.arm() }
        keys.start()
        print("""
            tacquin record-strokes: \(count) '\(capture.label)' traces. Listen-only: nothing is swallowed, frozen,
            hidden or shown, no app is touched, and only Enter, space, Escape and q are read, from this terminal.
            Pad \(String(format: "%.2f x %.2f mm", padMM.0, padMM.1)). Each sample: \(hint).
            Keep the pointer over this terminal (nothing is frozen, so the pointer moves and a click lands here).
            One finger; a second finger or a three-finger tap is not saved. Escape, q or Ctrl-C stops; saved traces stay.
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
                print(String(format: "  saved %d/%d: %.2f s, %.0f mm, %d points", saved, count, trace.duration,
                             trace.pathMM, trace.points.count))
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

                tacquin record-strokes ended (\(why)): \(saved) of \(count) '\(capture.label)' traces saved\
                \(capture.isFollowing ? " (the touch in progress was not saved)" : "").
                  file: \(out.url.path)
                  check: tacquin check strokes Fixtures/strokes
                """)
        }
        exit(0)
    }
}

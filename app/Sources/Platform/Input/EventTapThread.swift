// Platform — the Input thread of 13 §3: its own run loop at user-interactive QoS, running
//   (1) the ACTIVE tap: mouse down, up and dragged for every button. Nothing else (S7 F1, docs/16 §2 change 1).
//       It decides swallow or pass from the Gate alone (InputCore.TapRouter); a swallowed down owns its button until
//       its up, so an up is swallowed only if its down was (design notes, 11 §2 C12).
//   (2) a LISTEN-ONLY tap for scroll, created once at launch DISABLED, enabled by Main when it acknowledges an open and
//       disabled at close. On a scroll it closes the gate; the event has already passed through.
//   (3) the watchdog (Watchdog.swift), on a timer and inline on every mouse event, and with it the key check (`keyCheck`).
//   (4) the MOVE tap (2026-11-21, docs/14 §7.5's warp-back fallback): an active tap on mouse-moved only, created once at
//       launch DISABLED and switched with the listen tap, so it is on only while the HUD is open. While the gate is open and
//       the pointer frozen (InputCore.PointerHold) it drops every move, and each dropped move or swallowed drag warps the
//       hidden cursor back to where the open froze it: the dissociation alone acts only for the foreground app. While
//       closed this process receives no move events; refused or missing, moves pass as before it existed.
//       Wheel slice 3a (2026-11-22, docs/11 §15; owner ruling A 2026-11-26): it takes scroll too and decides it
//       (InputCore.ScrollOwnership): a trackpad scroll is dropped while a wheel ring is open (Main publishes `wheelRing`),
//       else passed and closing as (2) did. While it is on, (2) leaves scrolls to it; refused, missing or disabled by macOS,
//       (2) closes on every scroll as before.
// Key privacy (13 §4): no tap asks for key events, so this process never receives one, and needs no Input Monitoring (owner,
// 2026-12-29). While the HUD is open it compares macOS's count of key presses with the count at the open: that a key was pressed is all
// it can know. Main receives only .otherKeyDown, and no time is recorded for it.
import AppKit
import CoreGraphics
import Foundation
import InputCore
import ShellCore
import Synchronization

public final class EventTapThread: @unchecked Sendable {
    /// What the Input thread tells Main. Called on the Input thread; implementations hop to Main themselves.
    public struct Posts: Sendable {
        /// A swallowed mouse-down: button number, arrival (s), the pad state read for it (left button only).
        public var mouseDown: @Sendable (Int, Double, PadFrameState?) -> Void
        /// .otherKeyDown from the key check, or .scroll from the listen-only tap or the move tap. No key data.
        public var listened: @Sendable (ShellEvent) -> Void
        /// The Input thread closed the gate itself (13 §5 rows 1–3, 9).
        public var forcedClose: @Sendable (GateForceReason) -> Void
        /// A drag with the left button ended: its up, or a new down if the up was missed.
        public var dragEnded: @Sendable () -> Void
        public init(mouseDown: @escaping @Sendable (Int, Double, PadFrameState?) -> Void,
                    listened: @escaping @Sendable (ShellEvent) -> Void,
                    forcedClose: @escaping @Sendable (GateForceReason) -> Void,
                    dragEnded: @escaping @Sendable () -> Void) {
            self.mouseDown = mouseDown; self.listened = listened; self.forcedClose = forcedClose; self.dragEnded = dragEnded
        }
    }

    let gate: Gate
    let ring: FrameRing
    let engine: TouchEngine
    let posts: Posts
    /// macOS's count of key-downs since the Mac started, autorepeat and the brightness and volume keys not among them (CGEventSource.h).
    /// Needs no permission (measured 2026-12-29) and costs under a microsecond.
    let keyDowns: @Sendable () -> UInt32
    /// That count when listening began.
    let keysAtOpen = Atomic<UInt32>(0)

    public let tapDisabledCount = Atomic<Int>(0)
    public let swallowedDowns = Atomic<Int>(0)
    public let swallowedEvents = Atomic<Int>(0)
    public let passedDownsWhileOpen = Atomic<Int>(0)
    public let listenCloses = Atomic<Int>(0)
    /// The last listened scroll, for Main's `scroll_close` record (codes only): scroll phase, momentum phase, any delta.
    public let lastScrollPhase = Atomic<Int>(0)
    public let lastScrollMomentum = Atomic<Int>(0)
    public let lastScrollMoved = Atomic<Bool>(false)
    public let watchdogCloses = Atomic<Int>(0)
    /// Pointer releases by the frozen-while-closed backstop (want 0: each one means Main was stuck after a close).
    public let backstopReleases = Atomic<Int>(0)
    /// Pointer moves the move tap dropped while the HUD was open, and warps back that macOS refused (want 0).
    public let movesDropped = Atomic<Int>(0)
    public let warpFailures = Atomic<Int>(0)
    /// Scrolls the move tap dropped on a wheel ring (codes only: a count).
    public let scrollsDropped = Atomic<Int>(0)
    /// Main: the ring shown takes the wheel (ShellState.wheelRing), stored after every reducer step (so before `.ackOpen`
    /// enables this tap); cleared when listening stops.
    public let wheelRing = Atomic<Bool>(false)
    let listening = Atomic<Bool>(false)

    // Input thread only:
    private(set) var activePort: CFMachPort?
    private(set) var listenPort: CFMachPort?
    private(set) var movePort: CFMachPort?
    var runLoop: CFRunLoop?
    private var thread: Thread?
    var owned = ButtonOwnership()
    var scrolls = ScrollOwnership()
    var frozenWhileClosed = FrozenWhileClosed()
    var timer: CFRunLoopTimer?
    /// Active-tap callback durations (13 §5 budget). Written on the Input thread; read for the report after stop.
    public private(set) var callbackTimes = LatencyHistogram()
    /// The move tap's callback durations (each may include a warp), apart so the click numbers keep their meaning.
    public private(set) var moveCallbackTimes = LatencyHistogram()

    /// `keyDowns`: made up by the selftest, which has no taps either.
    public init(gate: Gate, ring: FrameRing, engine: TouchEngine, posts: Posts,
                keyDowns: @escaping @Sendable () -> UInt32 = { CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown) }) {
        self.gate = gate
        self.ring = ring
        self.engine = engine
        self.posts = posts
        self.keyDowns = keyDowns
    }

    static let mouseTypes: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown,
                                            .otherMouseUp, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
    static func mask(_ types: [CGEventType]) -> CGEventMask {
        types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
    }

    /// Creates the taps on a new thread with its own run loop. False: macOS refused one (Accessibility), and nothing is installed. The
    /// listen tap is created first; without it the active tap never is (no swallowing mode without scroll close: conservative).
    public func start() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        let ok = Atomic<Bool>(false)
        let t = Thread { [self] in
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            guard let lp = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                             eventsOfInterest: EventTapThread.mask([.scrollWheel]),
                                             callback: listenTapCallback, userInfo: refcon) else {
                ready.signal()
                return
            }
            CGEvent.tapEnable(tap: lp, enable: false)      // disabled until Main acknowledges an open
            guard let ap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                             eventsOfInterest: EventTapThread.mask(EventTapThread.mouseTypes),
                                             callback: activeTapCallback, userInfo: refcon) else {
                CFMachPortInvalidate(lp)
                ready.signal()
                return
            }
            // (4): created disabled, like the listen tap; its grant is the active tap's (Accessibility), so it is refused
            // only with that one. Missing, moves pass.
            let mp = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                       eventsOfInterest: EventTapThread.mask([.mouseMoved, .scrollWheel]),
                                       callback: moveTapCallback, userInfo: refcon)
            if let mp { CGEvent.tapEnable(tap: mp, enable: false) }
            listenPort = lp
            activePort = ap
            movePort = mp
            safetyListenTap = lp
            safetyActiveTap = ap
            safetyMoveTap = mp
            let rl: CFRunLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(rl, CFMachPortCreateRunLoopSource(kCFAllocatorDefault, lp, 0), .commonModes)
            CFRunLoopAddSource(rl, CFMachPortCreateRunLoopSource(kCFAllocatorDefault, ap, 0), .commonModes)
            if let mp { CFRunLoopAddSource(rl, CFMachPortCreateRunLoopSource(kCFAllocatorDefault, mp, 0), .commonModes) }
            startWatchdogTimer(on: rl)
            CGEvent.tapEnable(tap: ap, enable: true)
            ok.store(true, ordering: .releasing)
            ready.signal()
            CFRunLoopRun()
        }
        t.name = "tacquin.input"
        t.qualityOfService = .userInteractive
        thread = t
        t.start()
        ready.wait()
        return ok.load(ordering: .acquiring)
    }

    /// Any thread. Starts or stops the key check, the listen-only scroll tap and the move tap (4) together, so every close that
    /// stops listening also stops dropping moves and scrolls (and forgets the wheel ring). Never starts after a safety restore.
    public func setListening(_ on: Bool) {
        let enable = on && !safetyTripped.load(ordering: .acquiring)
        if enable { keysAtOpen.store(keyDowns(), ordering: .relaxed) } else { wheelRing.store(false, ordering: .releasing) }
        listening.store(enable, ordering: .releasing)
        if let p = listenPort { CGEvent.tapEnable(tap: p, enable: enable) }
        if let p = movePort { CGEvent.tapEnable(tap: p, enable: enable) }
        // The timer may be up to 200 ms away (closed cadence). Set on its own thread, so that its handler cannot put the slow date back.
        if enable, let rl = runLoop, let t = timer {
            CFRunLoopPerformBlock(rl, CFRunLoopMode.commonModes.rawValue) { CFRunLoopTimerSetNextFireDate(t, CFAbsoluteTimeGetCurrent()) }
            CFRunLoopWakeUp(rl)
        }
    }

    /// Any thread. A key pressed since listening began closes the ring (11 §2); the key itself went to the app. Looked at every 25 ms, on
    /// every mouse event before it is routed (`watchdogCheck`), and by Main before a lift may pick (12 §8).
    public func keyCheck() {
        guard listening.load(ordering: .acquiring), ListenRouter.keyPressed(count: keyDowns(), atOpen: keysAtOpen.load(ordering: .relaxed)) else { return }
        listenClose(.keyDown)
    }

    /// Whether the move tap (4) exists (Main logs it with `taps_installed`).
    public var hasMoveTap: Bool { movePort != nil }

    public var isActiveTapEnabled: Bool {
        guard let p = activePort else { return false }
        return CGEvent.tapIsEnabled(tap: p)
    }

    /// Main thread (slice 8: after wake, and the 1 s poll). Re-enables the active tap if macOS left it off; returns
    /// whether it is on. Never after a safety restore; a tap that does not exist yet stays absent.
    public func reenableActiveTap() -> Bool {
        guard !safetyTripped.load(ordering: .acquiring), let p = activePort else { return false }
        CGEvent.tapEnable(tap: p, enable: true)
        return CGEvent.tapIsEnabled(tap: p)
    }

    public func stop() {
        setListening(false)
        for p in [activePort, listenPort, movePort].compactMap({ $0 }) {
            CGEvent.tapEnable(tap: p, enable: false)
            CFMachPortInvalidate(p)
        }
        if let t = timer { CFRunLoopTimerInvalidate(t) }
        safetyActiveTap = nil
        safetyListenTap = nil
        safetyMoveTap = nil
        if let rl = runLoop { CFRunLoopStop(rl) }
        activePort = nil
        listenPort = nil
        movePort = nil
        runLoop = nil
    }

    // MARK: Input thread: the active tap

    fileprivate func handleActive(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let t0 = mach_absolute_time()
        defer { callbackTimes.record(MachClock.seconds(mach_absolute_time() &- t0)) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            tapDisabled(type == .tapDisabledByTimeout ? "timeout" : "user_input")
            return Unmanaged.passUnretained(event)
        }
        let arrival = MachClock.seconds(t0)
        watchdogCheck(now: arrival)
        let kind: MouseKind, button: Int
        switch type {
        case .leftMouseDown: (kind, button) = (.down, 0)
        case .leftMouseUp: (kind, button) = (.up, 0)
        case .leftMouseDragged: (kind, button) = (.dragged, 0)
        case .rightMouseDown: (kind, button) = (.down, 1)
        case .rightMouseUp: (kind, button) = (.up, 1)
        case .rightMouseDragged: (kind, button) = (.dragged, 1)
        case .otherMouseDown: (kind, button) = (.down, Int(event.getIntegerValueField(.mouseEventButtonNumber)))
        case .otherMouseUp: (kind, button) = (.up, Int(event.getIntegerValueField(.mouseEventButtonNumber)))
        case .otherMouseDragged: (kind, button) = (.dragged, Int(event.getIntegerValueField(.mouseEventButtonNumber)))
        default: return Unmanaged.passUnretained(event)
        }
        let open = gate.isOpen && !safetyTripped.load(ordering: .acquiring)
        let swallow = TapRouter.route(kind, button: button, gateOpen: open, owned: &owned)
        if button == 0 {
            let now = TapRouter.dragging(kind, swallowed: swallow)
            if gate.dragging.exchange(now, ordering: .acquiringAndReleasing), !now { posts.dragEnded() }
        }
        if swallow { swallowedEvents.add(1, ordering: .relaxed) }
        if swallow, kind == .dragged { _ = holdPointer(event.location) }   // a press-and-slide moves the cursor too
        if kind == .down {
            if swallow {
                swallowedDowns.add(1, ordering: .relaxed)
                // 11 §3.3: position from the newest touch frame at or before the event (callback arrival times).
                posts.mouseDown(button, arrival, button == 0 ? ring.read(atOrBefore: arrival) : nil)
            } else if gate.isOpen {
                passedDownsWhileOpen.add(1, ordering: .relaxed)
            }
        }
        return swallow ? nil : Unmanaged.passUnretained(event)
    }

    /// 13 §5 row 3: close the gate, re-enable the tap, count it. The pointer is released here too (fail open), and
    /// ownership of any button no longer physically down is dropped (its up may have been missed while disabled).
    private func tapDisabled(_ why: String) {
        tapDisabledCount.add(1, ordering: .relaxed)
        if gate.close() {
            PointerFreeze.release()
            setListening(false)
            posts.forcedClose(.tapDisabled)
        }
        owned.forgetReleased { b in
            guard let mb = CGMouseButton(rawValue: UInt32(b)) else { return false }
            return CGEventSource.buttonState(.combinedSessionState, button: mb)
        }
        if !safetyTripped.load(ordering: .acquiring), let p = activePort { CGEvent.tapEnable(tap: p, enable: true) }
        // No print here: the Input thread never blocks on I/O. Main reports changes of tapDisabledCount.
        _ = why
    }

    // MARK: Input thread: the move tap (4)

    fileprivate func handleMove(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let t0 = mach_absolute_time()
        defer { moveCallbackTimes.record(MachClock.seconds(mach_absolute_time() &- t0)) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // 13 §5 row 3, as for the active tap. Off by our own hand (not listening): nothing to undo.
            if listening.load(ordering: .acquiring) { tapDisabled(type == .tapDisabledByTimeout ? "timeout" : "user_input") }
            return Unmanaged.passUnretained(event)
        }
        if type == .scrollWheel { return scroll(event) }
        guard type == .mouseMoved, holdPointer(event.location) else { return Unmanaged.passUnretained(event) }
        movesDropped.add(1, ordering: .relaxed)
        return nil
    }

    /// Owner ruling A: drop a trackpad scroll on a wheel ring (InputCore.ScrollOwnership); any other passes and closes, as (2) did.
    private func scroll(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        // Not listening (queued before the tap was disabled): read nothing, pass it.
        guard listening.load(ordering: .acquiring) else { return Unmanaged.passUnretained(event) }
        if scrolls.drops(phase: event.getIntegerValueField(.scrollWheelEventScrollPhase),
                         momentum: event.getIntegerValueField(.scrollWheelEventMomentumPhase),
                         wheelRing: wheelRing.load(ordering: .acquiring), gateOpen: gate.isOpen,
                         tripped: safetyTripped.load(ordering: .acquiring), generation: gate.generation) {
            scrollsDropped.add(1, ordering: .relaxed)
            return nil
        }
        scrollClose(event)
        return Unmanaged.passUnretained(event)
    }

    /// InputCore.PointerHold: with the gate open and the pointer frozen, put the hidden cursor back where the open froze it
    /// and return true (the caller drops the event); otherwise do nothing and return false. A warp generates no event
    /// (CGRemoteOperation.h), so it never feeds this tap. shortcut: one warp per held event, no rate limit; if
    /// `move_callback_p99_ms` passes the 0.5 ms budget (a high-rate mouse), warp at most every few ms and catch up on the
    /// 25 ms open timer.
    private func holdPointer(_ at: CGPoint) -> Bool {
        let bits = safetyFrozenAt.load(ordering: .acquiring)
        guard PointerHold.holds(gateOpen: gate.isOpen, frozenAt: bits, tripped: safetyTripped.load(ordering: .acquiring))
        else { return false }
        let p = PointerHold.unpack(bits)
        if at.x != p.x || at.y != p.y, CGWarpMouseCursorPosition(CGPoint(x: p.x, y: p.y)) != .success {
            warpFailures.add(1, ordering: .relaxed)
        }
        return true
    }

    // MARK: Input thread: the listen-only tap

    fileprivate func handleListen(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if listening.load(ordering: .acquiring), !safetyTripped.load(ordering: .acquiring), let p = listenPort {
                CGEvent.tapEnable(tap: p, enable: true)
            }
            return
        }
        // Not listening (an event queued before the tap was disabled): read nothing at all.
        guard listening.load(ordering: .acquiring) else { return }
        // (4) decides scrolls while it is on (it may drop one); refused, missing or disabled, every scroll closes here.
        if let mp = movePort, CGEvent.tapIsEnabled(tap: mp) { return }
        scrollClose(event)
    }

    /// A scroll closes the HUD and passes (11 §2), from (2) or (4).
    private func scrollClose(_ event: CGEvent) {
        // Read before the post to Main, which logs them; nothing here changes whether the scroll closes.
        lastScrollPhase.store(Int(event.getIntegerValueField(.scrollWheelEventScrollPhase)), ordering: .relaxed)
        lastScrollMomentum.store(Int(event.getIntegerValueField(.scrollWheelEventMomentumPhase)), ordering: .relaxed)
        lastScrollMoved.store(ListenRouter.scrollMoves(
            Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)),
            Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)),
            event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1),
            event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2),
            Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)),
            Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))), ordering: .relaxed)
        listenClose(.scroll)
    }

    private func listenClose(_ input: ListenInput) {
        // Stop listening first, then close the gate and free the pointer on the calling thread (Main may be stuck).
        // SPEC NOTE: 16 §2 change 1 says the listener closes the gate; releasing the pointer here as well extends
        // 13 §5's "from Input in rows 1–2" to key and scroll (fail open, idempotent; Main releases it again).
        setListening(false)
        if gate.close() { listenCloses.add(1, ordering: .relaxed) }
        PointerFreeze.release()
        posts.listened(ListenRouter.shellEvent(input))
    }
}

private let activeTapCallback: CGEventTapCallBack = { _, type, event, refcon in
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<EventTapThread>.fromOpaque(refcon).takeUnretainedValue().handleActive(type: type, event: event)
}

private let moveTapCallback: CGEventTapCallBack = { _, type, event, refcon in
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<EventTapThread>.fromOpaque(refcon).takeUnretainedValue().handleMove(type: type, event: event)
}

private let listenTapCallback: CGEventTapCallBack = { _, type, event, refcon in
    if let refcon {
        Unmanaged<EventTapThread>.fromOpaque(refcon).takeUnretainedValue().handleListen(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)   // listen-only: the event always passes
}

// MARK: - Observe mode: listen-only, left mouse-down only

/// `--observe` (S7 F2): the pad sector of each ordinary left mouse-down. A LISTEN-ONLY tap on left mouse-down: it
/// cannot swallow, delay or change anything. No key events, no drags, no positions.
public final class ObserveTap: @unchecked Sendable {
    let ring: FrameRing
    let onDown: @Sendable (Double, PadFrameState?) -> Void
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?

    public init(ring: FrameRing, onDown: @escaping @Sendable (Double, PadFrameState?) -> Void) {
        self.ring = ring
        self.onDown = onDown
    }

    public func start() -> Bool {
        let ready = DispatchSemaphore(value: 0)
        let ok = Atomic<Bool>(false)
        let t = Thread { [self] in
            let refcon = Unmanaged.passUnretained(self).toOpaque()
            guard let p = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
                                            eventsOfInterest: EventTapThread.mask([.leftMouseDown]),
                                            callback: observeTapCallback, userInfo: refcon) else {
                ready.signal()
                return
            }
            port = p
            let rl: CFRunLoop = CFRunLoopGetCurrent()
            runLoop = rl
            CFRunLoopAddSource(rl, CFMachPortCreateRunLoopSource(kCFAllocatorDefault, p, 0), .commonModes)
            CGEvent.tapEnable(tap: p, enable: true)
            ok.store(true, ordering: .releasing)
            ready.signal()
            CFRunLoopRun()
        }
        t.name = "tacquin.observe"
        t.qualityOfService = .userInteractive
        t.start()
        ready.wait()
        return ok.load(ordering: .acquiring)
    }

    public func stop() {
        if let p = port {
            CGEvent.tapEnable(tap: p, enable: false)
            CFMachPortInvalidate(p)
        }
        if let rl = runLoop { CFRunLoopStop(rl) }
        port = nil
        runLoop = nil
    }

    fileprivate func handle(type: CGEventType) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let p = port { CGEvent.tapEnable(tap: p, enable: true) }
            return
        }
        guard type == .leftMouseDown else { return }
        let arrival = MachClock.now()
        onDown(arrival, ring.read(atOrBefore: arrival))
    }
}

private let observeTapCallback: CGEventTapCallBack = { _, type, event, refcon in
    if let refcon { Unmanaged<ObserveTap>.fromOpaque(refcon).takeUnretainedValue().handle(type: type) }
    return Unmanaged.passUnretained(event)
}

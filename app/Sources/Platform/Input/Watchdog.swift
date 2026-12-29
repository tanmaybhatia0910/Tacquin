// Platform — the watchdog of 13 §5 rows 1–3 on the Input thread, plus the frozen-or-hidden-while-closed backstop
// (InputCore.FrozenWhileClosed; D13 adds the hidden cursor). Rows 1 and 2 are InputCore.WatchdogRules; this
// file applies them: on a timer (every 25 ms while the gate is open, 200 ms while closed, so row 1 fires by
// 275 ms at worst) and inline on every mouse event (so a click never waits on the timer). Row 3 is in
// EventTapThread.tapDisabled. A healthy Main always closes first (idleClose 4 s, cap 10 s); these fire only when
// Main is stuck or never drew. The key check goes with rows 1 and 2, and is no failure: it is how a key closes the ring.
import CoreGraphics
import Foundation
import InputCore
import Synchronization

extension EventTapThread {
    static let openCadence: CFTimeInterval = 0.025
    static let closedCadence: CFTimeInterval = 0.200

    /// On the run loop's own thread (the selftest runs it without taps).
    public func startWatchdogTimer(on rl: CFRunLoop) {
        runLoop = rl
        let t = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + EventTapThread.closedCadence,
                                                3600, 0, 0) { [unowned self] t in
            let now = MachClock.now()
            self.watchdogCheck(now: now)
            self.tapHealthCheck()
            // D13: a cursor hidden with the gate closed is undone the same way as a frozen pointer (release shows it).
            if self.frozenWhileClosed.check(frozen: PointerFreeze.isHeld, gateOpen: self.gate.isOpen, now: now) {
                PointerFreeze.release()
                self.backstopReleases.add(1, ordering: .relaxed)
            }
            let fast = self.gate.isOpen || PointerFreeze.isHeld
            let next = fast ? EventTapThread.openCadence : EventTapThread.closedCadence
            CFRunLoopTimerSetNextFireDate(t, CFAbsoluteTimeGetCurrent() + next)
        }
        timer = t
        CFRunLoopAddTimer(rl, t, .commonModes)
    }

    /// A key press, then rows 1–2. Input thread only.
    public func watchdogCheck(now: Double) {
        keyCheck()
        if safetyTripped.load(ordering: .acquiring) { return }
        let v = gate.view
        guard let reason = WatchdogRules.check(v, now: now).reason else { return }
        if gate.close(generation: v.generation) {
            watchdogCloses.add(1, ordering: .relaxed)
            PointerFreeze.release()
            setListening(false)
            posts.forcedClose(reason)
        }
    }

    /// 13 §4: "The recogniser is armed only while the tap is enabled. No tap, no HUD." If macOS left the active tap
    /// disabled and it cannot be re-enabled, disarm and close at once.
    func tapHealthCheck() {
        guard !safetyTripped.load(ordering: .acquiring), let p = activePort else { return }
        if CGEvent.tapIsEnabled(tap: p) { return }
        CGEvent.tapEnable(tap: p, enable: true)
        if CGEvent.tapIsEnabled(tap: p) { return }
        engine.armed.store(false, ordering: .releasing)
        if gate.close() {
            PointerFreeze.release()
            setListening(false)
            posts.forcedClose(.tapDisabled)
        }
    }
}

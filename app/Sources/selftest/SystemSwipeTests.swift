// System swipe (owner's bug report 2026-11-17: a three-finger swipe up while the ring was open left the pointer held, the
// cursor hidden and clicks swallowed under Mission Control). PadRead.systemSwipe reads the Touch frame; RunMode then closes
// through `system(.systemSwipe)`, the path every system change takes. Its steps are not in the M3 trace (registered after
// MenuWiringTests). SAFETY: pure; nothing here touches the OS.
import InputCore
import ShellCore

enum SystemSwipeTests {
    static func run(_ t: Checker) {
        predicate(t)
        closes(t)
    }

    static let openedAt = 10.0

    static func c(_ id: Int32, _ travel: Float, downAt: Double = 10.5, resting: Bool = false) -> PadContact {
        PadContact(id: id, xMM: 60, yMM: 30, downAt: downAt, travelMM: travel, resting: resting)
    }

    static func swipe(_ cs: [PadContact]) -> Bool { PadRead.systemSwipe(InputTests.state(10.6, cs), openedAt: openedAt) }

    static func predicate(_ t: Checker) {
        t.section("system swipe: three or more contacts sliding while open (Mission Control, App Exposé, Spaces)")
        let mm = PadRead.systemSwipeMM
        t.check(swipe([c(1, 20.3), c(2, 25.3), c(3, 22.8)]),
                "the owner's logged swipe (run-20261117-073806 gen 26: three contacts, 20-25 mm) is a system swipe")
        t.check(swipe([c(1, 9.6), c(2, 10.1), c(3, 9.2)]), "the owner's slow three-finger slide (gen 49: 9-10 mm) is one")
        t.check(swipe([c(1, mm), c(2, mm), c(3, mm)]), "three contacts at exactly the threshold are one")
        t.check(swipe([c(1, 9), c(2, 10), c(3, 9), c(4, 9)]), "four contacts (Spaces, Launchpad) are one")
        t.check(swipe([c(1, 9, resting: true), c(2, 9), c(3, 9)]), "the resting flag does not matter for contacts down after the open")
        t.check(!swipe([c(1, 4), c(2, 4), c(3, 4)]),
                "a three-finger tap at TapCore's 4 mm limit is not (it steps back or closes as before)")
        t.check(!swipe([c(1, 30), c(2, 30)]), "two contacts are not (a two-finger scroll closes by its own scroll event)")
        t.check(!swipe([c(1, 30), c(2, 30), c(3, 1)]), "three contacts with one of them still are not")
        t.check(!swipe([c(1, 30, downAt: 9.9), c(2, 30), c(3, 30)]),
                "a contact down before the open (palm, thumb) does not count toward the three")
        t.check(swipe([c(1, 30, downAt: openedAt), c(2, 30), c(3, 30)]), "a contact down at the open counts")
        t.check(!swipe([c(1, 30)]), "one sliding finger (preview, hold, the C stroke) is not")
        t.check(!swipe([]), "an empty pad is not")
        var over = InputTests.state(10.6, [c(1, 9), c(2, 9), c(3, 9)])
        for i in 4...17 { over.append(c(Int32(i), 0)) }
        t.check(over.overflow && PadRead.systemSwipe(over, openedAt: openedAt),
                "an overflowing frame still counts the sliding contacts it holds (closing is the safe side)")
        var stillOver = InputTests.state(10.6, [])
        for i in 1...17 { stillOver.append(c(Int32(i), 0)) }
        t.check(stillOver.overflow && !PadRead.systemSwipe(stillOver, openedAt: openedAt),
                "an overflowing frame of still contacts is not")
    }

    static func closes(_ t: Checker) {
        t.section("system swipe closes like a Space change (11 §2 SPEC NOTE)")
        var x = Session.open()
        let three = PadSnapshot(touching: 3, active: [F.contact(0, 20, id: 1, downAt: 10.4), F.contact(10, 20, id: 2, downAt: 10.4),
                                                      F.contact(20, 20, id: 3, downAt: 10.41)])
        x.send(.pad(three), at: 10.45)
        t.check(x.phase != .closed && hidden(x.fx) == nil,
                "three contacts on the pad are inert to the ring (the bug: nothing in the ring closes it)", "\(x.phase) \(x.fx)")
        x.send(.system(.systemSwipe), at: 10.5)
        t.check(ReducerTests.closedCleanly(x, .system(.systemSwipe)),
                "the system swipe closes: gate closed, pointer released (cursor shown), HUD hidden", "\(x.phase) \(x.fx)")
        t.check(x.fx.contains(.stopTimer(.maxOpenWithoutInput)),
                "it stops the open's hard cap (idleClose was already paused by the fingers on the pad)", "\(x.fx)")
        let after = x.click(sector: 1, at: 10.6)
        t.check(x.phase == .closed && fired(after) == nil && after.isEmpty,
                "a click after it (meant for Mission Control) fires nothing in the ring", "\(after)")
        t.check(x.send(.timerFired(.maxOpenWithoutInput), at: 20.5).isEmpty, "the closed open's hard cap is stale")
    }
}

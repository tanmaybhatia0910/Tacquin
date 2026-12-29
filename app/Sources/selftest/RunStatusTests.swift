// Slice 8 selftests: the permission front door (12 §7), the run conditions behind arming and the status item
// (13 §5 rows 5, 6, 8, 9), the missed-unlock backstop (R1) and the open tally (D11 metrics).
// SAFETY: pure. Nothing here reads a grant, opens a window or touches a tap.
import Foundation
import InputCore
import ShellCore

enum RunStatusTests {
    static func run(_ t: Checker) {
        t.section("slice 8: permission front door, arming and status, sleep and lock, open tally")
        permissions(t)
        arming(t)
        lifecycle(t)
        tally(t)
    }

    static func permissions(_ t: Checker) {
        let none = Grants(accessibility: false, inputMonitoring: false)
        t.check(none.missing == [.accessibility, .inputMonitoring]
                    && Grants(accessibility: true, inputMonitoring: false).missing == [.inputMonitoring]
                    && Grants(accessibility: false, inputMonitoring: true).missing == [.accessibility]
                    && Grants(accessibility: true, inputMonitoring: true).missing.isEmpty,
                "Grants: says which grant is missing, in a fixed order")
        t.check(Permission.accessibility.settingsURL == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                    && Permission.inputMonitoring.settingsURL == "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent"
                    && Permission.allCases.allSatisfy { URL(string: $0.settingsURL)?.scheme == "x-apple.systempreferences" },
                "deep links: the Accessibility and Input Monitoring panes, valid URLs (12 §7)")
        t.check(Permission.accessibility.sentence.hasPrefix("Tacquin needs Accessibility access")
                    && Permission.allCases.allSatisfy { $0.sentence.hasSuffix("until you allow it, nothing opens.") },
                "window sentence: 12 §7 wording, one sentence per grant")
    }

    static func arming(_ t: Checker) {
        var ok = RunConditions()
        t.check(!ok.armed && ok.status == .tapOff, "fresh conditions are off (no tap yet): fail closed, never armed by default")
        ok.tapEnabled = true
        t.check(ok.armed && ok.status == .armed, "tap on, grants in, nothing else: armed")
        let cases: [(String, (inout RunConditions) -> Void, RunStatus)] = [
            ("needs permission", { $0.missing = [.accessibility] }, .needsPermission([.accessibility])),
            ("paused", { $0.paused = true }, .paused),
            ("asleep", { $0.asleep = true }, .suspended),
            ("locked", { $0.locked = true }, .suspended),
            ("secure input", { $0.secureInput = true }, .secureInput),
            ("tap off", { $0.tapEnabled = false }, .tapOff),
            ("ending", { $0.ending = true }, .ending),
        ]
        var bad: [String] = []
        for (name, set, want) in cases {
            var c = ok
            set(&c)
            if c.armed || c.status != want { bad.append(name) }
        }
        t.check(bad.isEmpty, "each condition alone disarms and names itself in the status line", "wrong: \(bad)")
        var all = ok
        all.missing = [.inputMonitoring]; all.paused = true; all.asleep = true; all.secureInput = true
        let p1 = all.status
        all.ending = true
        t.check(p1 == .needsPermission([.inputMonitoring]) && all.status == .ending,
                "priority: ending, then needs permission (12 §7: status 'needs permission'), then paused")
        var paused = ok
        paused.paused = true
        t.check(paused.status.text == "Paused" && RunStatus.needsPermission([.accessibility, .inputMonitoring]).text
                    == "Needs permission: Accessibility, Input Monitoring",
                "status text: Paused; needs permission lists both grants")
    }

    static func lifecycle(_ t: Checker) {
        var c = RunConditions()
        c.tapEnabled = true
        c.apply(.sleep, at: 10)
        let asleep = c.armed
        c.apply(.screenLock, at: 11)
        c.apply(.wake, at: 12)
        let wokenLocked = c.armed
        c.apply(.unlock, at: 20)
        t.check(!asleep && !wokenLocked && c.armed,
                "sleep disarms; a wake on the lock screen stays off; the unlock re-arms (15 §6 test 14: 0 spontaneous opens)")
        var w = RunConditions()
        w.tapEnabled = true
        w.apply(.sleep, at: 0)
        w.apply(.wake, at: 30)
        let noLock = w.armed
        w.apply(.appSwitch, at: 31); w.apply(.spaceChange, at: 31); w.apply(.displayChange, at: 31)
        t.check(noLock && w.armed, "a wake with no lock re-arms; app, Space and display changes leave arming alone")

        var l = RunConditions()
        l.apply(.screenLock, at: 100)
        l.apply(.screenLock, at: 105)
        t.check(l.lockedAt == 100, "a repeated lock notification keeps the first lock time")
        t.check(!l.lockIsStale(now: 109.9, sessionLocked: false) && l.lockIsStale(now: 110, sessionLocked: false)
                    && !l.lockIsStale(now: 500, sessionLocked: true) && !l.lockIsStale(now: 500, sessionLocked: nil),
                "missed-unlock backstop: only after 10 s locked and the session reads unlocked; unreadable never clears")
        l.apply(.unlock, at: 120)
        t.check(!l.lockIsStale(now: 999, sessionLocked: false), "no backstop once unlocked")
    }

    static func tally(_ t: Checker) {
        var o = OpenTally(start: 0)
        o.opened(at: 10); o.opened(at: 20); o.opened(at: 3700)
        o.closed(.fired); o.closed(.escape); o.closed(.system(.sleep))
        t.check(o.opens == 3 && o.perHour.buckets == [2, 1] && o.noPick == 2,
                "opens per hour of the run; every close but a pick is a false-open candidate")
        let f = o.fields(now: 7200)
        t.check((f["opens_per_hour"] as? [Int]) == [2, 1] && (f["false_open_candidates"] as? Int) == 2
                    && (f["opens_rate_per_hour"] as? Double) == 1.5
                    && o.line(now: 7200) == "3 opens (1.5 per hour), 2 closed with no pick"
                    && JSONSerialization.isValidJSONObject(f),
                "summary fields and menu line: counts and rate only (no key data, no content)")
    }
}

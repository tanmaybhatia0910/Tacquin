// Platform — the windows of one app (docs/12-object-model.md §2 step 10; docs/13 §7 Apps/WindowList). Reading is
// READ-ONLY and runs on the Resolve thread. Order, filter and cap are ObjectModel.WindowOrder's.
//
// `raise` and `snap` are the only places in the app that change another app's window (12 §4 windows row: unminimise if
// needed, then `kAXRaiseAction`; docs/19 §9: set `kAXPositionAttribute` and `kAXSizeAttribute`). OWNER ONLY at run time:
// reached only from ActionExecutor.perform (raiseWindow, snapWindow), which is reached only from `tacquin run` without
// `--dry` and without debug flags (InputCore.EffectPolicy). Agents never call them.
import ApplicationServices
import Foundation
import ObjectModel
import ShellCore

public enum WindowList {
    /// The app's `kAXWindowsAttribute`, each window read as facts, paired with its element. nil = the list itself
    /// could not be read (12 §2 step 10: N stays dimmed). A window whose own read failed is left out.
    static func read(pid: Int32, _ r: AXReader) -> [(element: AXUIElement, facts: WindowFacts)]? {
        let app = AXUIElementCreateApplication(pid)
        guard let els = r.elements(app, kAXWindowsAttribute), !r.failed else { return nil }
        var out: [(AXUIElement, WindowFacts)] = []
        for el in els {
            let one = r.child()
            if let f = one.window(el), !one.failed { out.append((el, f)) }
            if one.expired { return nil }
        }
        return out
    }

    /// Facts only, for the resolver.
    static func facts(pid: Int32, _ r: AXReader) -> [WindowFacts]? { read(pid: pid, r)?.map(\.facts) }

    public enum RaiseResult: Equatable, Sendable {
        case raised
        /// The window list could not be read in time.
        case listUnreadable
        /// The target is not exactly one of the app's standard windows any more (gone or ambiguous, 12 §8).
        case windowGone
        /// Unminimising or raising returned this AX error.
        case axError(Int32)
    }

    /// 12 §4: re-find the window by id (title + frame fallback, exactly one), unminimise it if needed, raise it.
    /// Never "the nth window". Resolve thread only. OWNER ONLY (see the header).
    static func raise(pid: Int32, target: ShellCore.WindowRef, deadline: Double) -> RaiseResult {
        let r = AXReader(deadline: deadline)
        guard let all = read(pid: pid, r) else { return .listUnreadable }
        let standard = all.filter { $0.facts.isWindow && $0.facts.subrole == AXNames.standardWindow }
        guard let i = WindowOrder.refind(target, in: standard.map(\.facts.ref)) else { return .windowGone }
        let el = standard[i].element
        if standard[i].facts.minimised == true {
            guard r.arm(el) else { return .axError(AXError.cannotComplete.rawValue) }
            let e = AXUIElementSetAttributeValue(el, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
            guard e == .success else { return .axError(e.rawValue) }
        }
        guard r.arm(el) else { return .axError(AXError.cannotComplete.rawValue) }
        let e = AXUIElementPerformAction(el, kAXRaiseAction as CFString)
        return e == .success ? .raised : .axError(e.rawValue)
    }

    public enum SnapResult: Equatable, Sendable {
        /// Moved (and sized) from `before` to `after` (read back; the target if the read-back failed).
        case done(before: ShellCore.Rect, after: ShellCore.Rect)
        /// One of `SnapGeometry.refusals`; nothing was set.
        case refused(String)
        case listUnreadable
        case windowGone
        case axError(Int32)
    }

    /// docs/19 §9: re-find the window by id (as `raise`), refuse a dialog or panel, a minimised or full-screen window and
    /// one that cannot be moved, then set the frame `SnapGeometry.plan` gives: position, size, and the position once more
    /// if it did not hold. `screens` and `remembered` were read on Main. Resolve thread only. OWNER ONLY (see the header).
    static func snap(pid: Int32, target: ShellCore.WindowRef, place: SnapPlace, screens: [SnapGeometry.Screen],
                     remembered: ShellCore.Rect?, deadline: Double) -> SnapResult {
        let r = AXReader(deadline: deadline)
        guard let all = read(pid: pid, r) else { return .listUnreadable }
        let wins = all.filter { $0.facts.isWindow }
        guard let i = WindowOrder.refind(target, in: wins.map(\.facts.ref)) else { return .windowGone }
        let (el, f) = wins[i]
        guard f.subrole == AXNames.standardWindow else { return .refused("not_standard") }
        guard f.minimised != true else { return .refused("minimized") }
        guard let before = f.frame else { return .axError(AXError.cannotComplete.rawValue) }
        // "AXFullScreen" (no kAX constant): absent or unsupported reads as not full screen; any other error fails.
        let full = (r.copy(el, "AXFullScreen") as? NSNumber)?.boolValue == true
        guard !r.failed, !r.expired else { return .axError(r.expired ? AXError.cannotComplete.rawValue : r.lastError) }
        guard !full else { return .refused("full_screen") }
        guard let movable = settable(el, kAXPositionAttribute, r), let sizable = settable(el, kAXSizeAttribute, r) else {
            return .axError(r.expired ? AXError.cannotComplete.rawValue : r.lastError)
        }
        guard movable else { return .refused("not_movable") }
        let to: ShellCore.Rect
        switch SnapGeometry.plan(place, window: before, screens: screens, remembered: remembered, resizable: sizable) {
        case .refused(let why): return .refused(why)
        case .frame(let f): to = f
        }
        var p = CGPoint(x: to.x, y: to.y), s = CGSize(width: to.width, height: to.height)
        guard let pv = AXValueCreate(.cgPoint, &p), let sv = AXValueCreate(.cgSize, &s) else {
            return .axError(AXError.failure.rawValue)
        }
        if let e = set(el, kAXPositionAttribute, pv, r) { return .axError(e) }
        if sizable, let e = set(el, kAXSizeAttribute, sv, r) { return .axError(e) }
        var after = r.child().window(el)?.frame ?? to
        // shortcut: one retry. macOS keeping a window on its screen can leave the origin off, and an app that clamps the
        // size (a minimum larger than the target) would spill off the visible frame: set the settled origin once more and
        // keep what results (no loop).
        let settled = SnapGeometry.settle(to, actual: after, screens: screens)
        var sp = CGPoint(x: settled.x, y: settled.y)
        if abs(after.x - settled.x) > 1 || abs(after.y - settled.y) > 1, let spv = AXValueCreate(.cgPoint, &sp),
           set(el, kAXPositionAttribute, spv, r) == nil {
            after = r.child().window(el)?.frame ?? after
        }
        return .done(before: before, after: after)
    }

    /// Whether `name` can be set; false when the window has no such attribute, nil when the question failed.
    static func settable(_ el: AXUIElement, _ name: String, _ r: AXReader) -> Bool? {
        guard r.arm(el) else { return nil }
        var b = DarwinBoolean(false)
        let e = AXUIElementIsAttributeSettable(el, name as CFString, &b)
        r.note(e)
        if e == .attributeUnsupported || e == .noValue { return false }
        return e == .success ? b.boolValue : nil
    }

    /// nil = set; else the AX error (the deadline passing counts as `cannotComplete`).
    static func set(_ el: AXUIElement, _ name: String, _ v: AXValue, _ r: AXReader) -> Int32? {
        guard r.arm(el) else { return AXError.cannotComplete.rawValue }
        let e = AXUIElementSetAttributeValue(el, name as CFString, v)
        return e == .success ? nil : e.rawValue
    }
}

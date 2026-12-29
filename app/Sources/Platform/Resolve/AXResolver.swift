// Platform — Resolve/AXResolver (docs/13 §7): the object under the frozen cursor point, by Accessibility, under the
// 150 ms deadline (docs/12-object-model.md §2). READ-ONLY: hit-test, pid, attribute copies, the app's window list.
// Runs on the serial Resolve queue (13 §3); Main never calls AX. The decisions are ObjectModel.ObjectResolve's; this
// file makes the calls in 12 §2's order and stops at the deadline.
//
// Step 11: no partial objects. If the deadline passes while reading, the answer is `unreadable(timeout)`; if a read
// that decides the noun fails, `unreadable(axError)`. A late answer is also dropped by the reducer (generation and
// deadline), so either side alone keeps a stale object out.
import AppKit
import ApplicationServices
import Foundation
import InputCore
import ObjectModel
import ShellCore

public enum AXResolver {
    /// What a two-finger swipe at `point` could mean to the app (WindowSwipe.takes decides): the innermost row of tabs or thing that
    /// scrolls. Deeper than 12 levels counts as unread. Resolve queue only.
    public static func under(_ point: CGPoint, deadline: Double) -> WindowSwipe.Under {
        let r = AXReader(deadline: deadline), sys = AXUIElementCreateSystemWide()
        var hit: AXUIElement?
        guard r.arm(sys), AXUIElementCopyElementAtPosition(sys, Float(point.x), Float(point.y), &hit) == .success, var el = hit else { return .unread }
        for _ in 0..<12 {
            guard let role = r.string(el, kAXRoleAttribute) else { return .unread }
            if role == kAXWindowRole { return .nothing }
            if role == kAXTabGroupRole || role == kAXRadioButtonRole { return .tabs }
            if scrollRoles.contains(role) { return .scroller }
            guard let up = r.element(el, kAXParentAttribute) else { return .unread }
            el = up
        }
        return .unread
    }
    static let scrollRoles: Set<String> = [kAXScrollAreaRole, "AXWebArea", kAXTableRole, kAXOutlineRole, kAXListRole, kAXTextAreaRole,
                                           kAXTextFieldRole, kAXSliderRole, kAXScrollBarRole]

    /// 12 §2 steps 1–11, synchronously. Resolve queue only (never Main). `point` is in CG global space (origin
    /// top-left of the primary display, y down), the space AX takes; `capacity` is the number of slots on N's ring.
    public static func resolveNow(at point: CGPoint?, deadline: Double, capacity: Int = SlotMap.windowSlots) -> ObjectSnapshot {
        let own = getpid()
        guard let p = point else { return snapshot(ObjectResolve.early(.noPoint, app: nil, ownPID: own)) }
        let r = AXReader(deadline: deadline)
        let sys = AXUIElementCreateSystemWide()
        guard r.arm(sys) else { return .unreadable(.timeout) }
        var hitEl: AXUIElement?
        let err = AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &hitEl)
        let hit: Hit
        if err == .success, let el = hitEl {
            var pid: pid_t = 0
            hit = .element(pid: AXUIElementGetPid(el, &pid) == .success ? pid : nil)
        } else {
            hit = .failed(ObjectResolve.hitFailure(expired: r.spent))
        }
        var app: AppFacts? = nil
        if case .element(let pid?) = hit, pid != own { app = AppReader.facts(pid: pid) }

        switch ObjectResolve.early(hit, app: app, ownPID: own) {
        case .verdict(let o):
            return o
        case .dock:
            guard let el = hitEl else { return .unreadable(.axError) }
            let sub = r.string(el, kAXSubroleAttribute)
            var bid: String? = nil
            if sub == AXNames.applicationDockItem, let u = r.url(el, kAXURLAttribute) {
                bid = Bundle(url: u)?.bundleIdentifier
            }
            if r.expired { return .unreadable(.timeout) }
            if r.failed { return .unreadable(.axError) }
            let running = bid.map { NSRunningApplication.runningApplications(withBundleIdentifier: $0).map(AppReader.facts) } ?? []
            switch ObjectResolve.dock(subrole: sub, itemBundleID: bid, running: running, ownPID: own) {
            case .verdict(let o):
                return o
            case .app(let a):
                return finish(a, element: nil, fromDock: true, r, capacity: capacity, own: own)
            case .dock:
                return .unreadable(.axError)
            }
        case .app(let a):
            guard let el = hitEl else { return .unreadable(.axError) }
            // Role and the window attributes decide the noun (steps 7–9); the element's subrole decides nothing here,
            // so it is not read (one AX call less, and its failure cannot make the object unreadable).
            let role = r.string(el, kAXRoleAttribute)
            let wa = r.element(el, kAXWindowAttribute).flatMap(r.window)
            let top = wa == nil ? r.element(el, kAXTopLevelUIElementAttribute).flatMap(r.window) : nil
            let selfWin = wa == nil && top == nil && role == AXNames.windowRole ? r.window(el) : nil
            if r.expired { return .unreadable(.timeout) }
            if r.failed { return .unreadable(.axError) }
            let facts = ElementFacts(role: role, subrole: nil, windowAttribute: wa, topLevel: top, asWindow: selfWin)
            return finish(a, element: facts, fromDock: false, r, capacity: capacity, own: own)
        }
    }

    /// Step 10 (the window list), then ObjectResolve.finish. A list that fails to read leaves N dimmed (12 §2 step
    /// 10); a deadline that passes while reading it makes the whole object unreadable (step 11).
    static func finish(_ a: AppFacts, element: ElementFacts?, fromDock: Bool, _ r: AXReader, capacity: Int,
                       own: Int32) -> ObjectSnapshot {
        // The desktop needs no list (and must not wait for one).
        if !fromDock, let el = element, case .empty = ObjectResolve.finish(a, ownPID: own, element: el, fromDock: false,
                                                                            list: nil, capacity: capacity).noun {
            return ObjectSnapshot(noun: .empty, source: .desktop)
        }
        let lr = r.child()
        let list = WindowList.facts(pid: a.pid, lr)
        if lr.expired || r.spent { return .unreadable(.timeout) }
        return ObjectResolve.finish(a, ownPID: own, element: element, fromDock: fromDock, list: list, capacity: capacity)
    }

    static func snapshot(_ e: ObjectResolve.Early) -> ObjectSnapshot {
        if case .verdict(let o) = e { return o }
        return .unreadable(.axError)
    }
}

/// `NSRunningApplication` → AppFacts. Its properties are safe to read off Main (AppKit documents them as returned
/// atomically).
public enum AppReader {
    public static func facts(pid: Int32) -> AppFacts? {
        NSRunningApplication(processIdentifier: pid).map(facts)
    }

    public static func facts(_ app: NSRunningApplication) -> AppFacts {
        AppFacts(pid: app.processIdentifier, bundleID: app.bundleIdentifier,
                 name: app.localizedName ?? app.bundleIdentifier ?? "pid \(app.processIdentifier)",
                 bundlePath: app.bundleURL?.path, regular: app.activationPolicy == .regular,
                 launchDate: app.launchDate?.timeIntervalSinceReferenceDate, terminated: app.isTerminated)
    }
}

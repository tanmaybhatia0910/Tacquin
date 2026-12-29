// Platform — Accessibility reads under a deadline (docs/12-object-model.md §2: "each AX call sets
// AXUIElementSetMessagingTimeout to the time remaining, so the calls cannot sum past 150 ms"). READ-ONLY: copies
// attribute values; never sets an attribute or performs an action (the setters and the one action live in WindowList:
// raise of slice 5 and snap of docs/19 §9, reached only from ActionExecutor). Resolve thread only; Main never calls AX (13 §3).
//
// A read answers a value, "nothing" (`noValue`, `attributeUnsupported`: the element legitimately has no such
// attribute), or a failure (anything else: `cannotComplete` when the app is slow or the timeout hit, `apiDisabled`,
// an invalid element ...). A failure is recorded, so a caller never reads "failed" as "nothing": 12 §2 step 3, a wrong
// "empty" must never be possible.
import ApplicationServices
import CoreGraphics
import Foundation
import ObjectModel
import ShellCore

typealias AXGetWindowFn = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

/// `_AXUIElementGetWindow`, resolved once with dlsym, never linked (S7 F6 change 3, design notes). nil = the
/// symbol is absent: windows carry no id and the title + frame fallback applies (12 §1).
let axGetWindow: AXGetWindowFn? = {
    guard let h = dlopen(nil, RTLD_LAZY), let s = dlsym(h, "_AXUIElementGetWindow") else { return nil }
    return unsafeBitCast(s, to: AXGetWindowFn.self)
}()

public enum AXSymbols {
    /// Whether `_AXUIElementGetWindow` was found (for `check` and the probe).
    public static var hasGetWindow: Bool { axGetWindow != nil }
}

final class AXReader {
    let deadline: Double
    let now: () -> Double
    /// A read failed (not "nothing"): the answer of this scope cannot be trusted.
    private(set) var failed = false
    /// A read was skipped or cut short because the deadline had passed.
    private(set) var expired = false
    /// The last failure's AX error code, for the log.
    private(set) var lastError: Int32 = 0

    init(deadline: Double, now: @escaping () -> Double = MachClock.now) {
        self.deadline = deadline
        self.now = now
    }

    /// A reader for a sub-scope (the window list): same deadline, its own failure flag.
    func child() -> AXReader { AXReader(deadline: deadline, now: now) }

    var spent: Bool { ResolveBudget.remaining(deadline: deadline, now: now()) == nil }

    /// Sets the element's messaging timeout to the time remaining. false = no time left: do not call.
    func arm(_ el: AXUIElement) -> Bool {
        guard let r = ResolveBudget.remaining(deadline: deadline, now: now()) else {
            expired = true
            return false
        }
        AXUIElementSetMessagingTimeout(el, Float(r))
        return true
    }

    func note(_ err: AXError) {
        switch err {
        case .success, .noValue, .attributeUnsupported:
            return
        default:
            failed = true
            lastError = err.rawValue
            if spent { expired = true }
        }
    }

    func copy(_ el: AXUIElement, _ name: String) -> CFTypeRef? {
        guard arm(el) else { return nil }
        var v: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(el, name as CFString, &v)
        note(err)
        return err == .success ? v : nil
    }

    func string(_ el: AXUIElement, _ name: String) -> String? { copy(el, name) as? String }

    func element(_ el: AXUIElement, _ name: String) -> AXUIElement? {
        guard let v = copy(el, name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(v, to: AXUIElement.self)
    }

    func elements(_ el: AXUIElement, _ name: String) -> [AXUIElement]? {
        guard let v = copy(el, name) else { return nil }
        guard let arr = v as? [AnyObject] else { return nil }
        return arr.compactMap { o in
            CFGetTypeID(o) == AXUIElementGetTypeID() ? unsafeDowncast(o, to: AXUIElement.self) : nil
        }
    }

    func url(_ el: AXUIElement, _ name: String) -> URL? {
        guard let v = copy(el, name) else { return nil }
        if let u = v as? URL { return u }
        if let s = v as? String { return URL(string: s) }
        return nil
    }

    /// Role, subrole, title, minimised, position and size of a window element in one round trip
    /// (`AXUIElementCopyMultipleAttributeValues`), plus its `CGWindowID`.
    func window(_ el: AXUIElement) -> WindowFacts? {
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXMinimizedAttribute,
                     kAXPositionAttribute, kAXSizeAttribute] as [String]
        guard arm(el) else { return nil }
        var out: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(el, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &out)
        note(err)
        guard err == .success, let arr = out as? [AnyObject], arr.count == names.count else { return nil }
        func value(_ i: Int) -> AnyObject? {
            let v = arr[i]
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(unsafeDowncast(v, to: AXValue.self)) == .axError { return nil }
            return v
        }
        var frame: ShellCore.Rect? = nil
        if let p = value(4), let s = value(5), CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() {
            var pt = CGPoint.zero, sz = CGSize.zero
            if AXValueGetValue(unsafeDowncast(p, to: AXValue.self), .cgPoint, &pt),
               AXValueGetValue(unsafeDowncast(s, to: AXValue.self), .cgSize, &sz) {
                frame = ShellCore.Rect(x: Double(pt.x), y: Double(pt.y), width: Double(sz.width), height: Double(sz.height))
            }
        }
        var id: UInt32? = nil
        if let f = axGetWindow {
            var w: CGWindowID = 0
            if f(el, &w) == .success, w != 0 { id = w }
        }
        return WindowFacts(role: value(0) as? String, subrole: value(1) as? String, title: value(2) as? String,
                           minimised: (value(3) as? NSNumber)?.boolValue, frame: frame, windowID: id)
    }
}

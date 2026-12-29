// ObjectModel — the M1 resolution procedure of docs/12-object-model.md §2 (cursor point → ResolvedObject) as pure
// decisions over plain readings. PURE: no Accessibility, no AppKit, no clock. Platform/Resolve/AXResolver makes
// the AX calls in the order below, on the Resolve thread, and hands each stage's readings here; the selftest feeds
// the same functions fixtures.
//
// Stages (12 §2):
//   early   steps 3–7 up to the point that needs the element's attributes: hit-test failure, no pid, own panel,
//           no app record, the Dock (step 6), a non-regular process (step 7).
//   dock    step 6 for a Dock element: an app tile is that app, anything else is empty.
//   finish  step 7 (Finder desktop), 8 (window), 9 (window-less regular app), 10 (window list).
// "No partial objects" (step 11): every path returns a complete ObjectSnapshot.
import ShellCore

/// What `NSRunningApplication(processIdentifier:)` (or a Dock tile's running instance) says about a process.
public struct AppFacts: Equatable, Sendable {
    public var pid: Int32
    public var bundleID: String?
    public var name: String
    /// POSIX path of the bundle (`bundleURL.path`), nil if none.
    public var bundlePath: String?
    /// `activationPolicy == .regular`.
    public var regular: Bool
    /// `launchDate.timeIntervalSinceReferenceDate`; nil when the system has none.
    public var launchDate: Double?
    public var terminated: Bool

    public init(pid: Int32, bundleID: String?, name: String, bundlePath: String?, regular: Bool, launchDate: Double?,
                terminated: Bool = false) {
        self.pid = pid; self.bundleID = bundleID; self.name = name; self.bundlePath = bundlePath
        self.regular = regular; self.launchDate = launchDate; self.terminated = terminated
    }

    public var identity: AppIdentity { AppIdentity(pid: pid, bundleID: bundleID, launchDate: launchDate) }

    /// 12 §3 `app`. `isOwnProcess` is the step 5 backstop.
    public func ref(ownPID: Int32) -> AppRef {
        AppRef(identity: identity, name: name, bundleURL: bundlePath, isRegular: regular, isOwnProcess: pid == ownPID)
    }
}

/// One window element as read (12 §2 step 8). Every field may be missing; nothing is guessed.
public struct WindowFacts: Equatable, Sendable {
    public var role: String?
    public var subrole: String?
    public var title: String?
    public var minimised: Bool?
    public var frame: Rect?
    /// `CGWindowID` from `_AXUIElementGetWindow` (dlsym, never linked); nil if the symbol or the call failed.
    public var windowID: UInt32?

    public init(role: String?, subrole: String?, title: String?, minimised: Bool?, frame: Rect?, windowID: UInt32?) {
        self.role = role; self.subrole = subrole; self.title = title; self.minimised = minimised
        self.frame = frame; self.windowID = windowID
    }

    /// 12 §1: accepted as a window only if its role is `AXWindow`.
    public var isWindow: Bool { role == AXNames.windowRole }

    public var ref: WindowRef {
        WindowRef(id: windowID, title: title ?? "", frame: frame ?? Rect(x: 0, y: 0, width: 0, height: 0),
                  minimised: minimised ?? false)
    }
}

/// The hit-tested element's own attributes (12 §2 steps 6–8).
public struct ElementFacts: Equatable, Sendable {
    public var role: String?
    public var subrole: String?
    /// `kAXWindowAttribute` of the element, read as a window; nil = the attribute returned nothing.
    public var windowAttribute: WindowFacts?
    /// `kAXTopLevelUIElementAttribute`, read as a window; nil = nothing.
    public var topLevel: WindowFacts?
    /// The element itself read as a window (used only if its own role is `AXWindow`).
    public var asWindow: WindowFacts?

    public init(role: String?, subrole: String?, windowAttribute: WindowFacts? = nil, topLevel: WindowFacts? = nil,
                asWindow: WindowFacts? = nil) {
        self.role = role; self.subrole = subrole; self.windowAttribute = windowAttribute
        self.topLevel = topLevel; self.asWindow = asWindow
    }
}

/// `AXUIElementCopyElementAtPosition` and `AXUIElementGetPid`, as read.
public enum Hit: Equatable, Sendable {
    /// Step 1: no cursor point.
    case noPoint
    /// Step 3: an AX error, or the deadline passed during the call.
    case failed(UnreadableReason)
    /// Step 4: an element; `pid` nil if `AXUIElementGetPid` failed.
    case element(pid: Int32?)
}

/// Accessibility strings, spelled once. The values are the documented `kAX…` constants' values.
public enum AXNames {
    public static let windowRole = "AXWindow"
    public static let standardWindow = "AXStandardWindow"
    public static let menuBar = "AXMenuBar"
    public static let menuBarItem = "AXMenuBarItem"
    public static let applicationDockItem = "AXApplicationDockItem"
    public static let dockBundleID = "com.apple.dock"
    public static let finderBundleID = "com.apple.finder"
}

public enum ObjectResolve {
    public enum Early: Equatable, Sendable {
        /// Resolution is over: unreadable or empty.
        case verdict(ObjectSnapshot)
        /// Step 6: a Dock element. Read its role, subrole and URL, then call `dock`.
        case dock
        /// A regular app that is not this process: read the element, then call `finish`.
        case app(AppFacts)
    }

    /// 12 §2 steps 3–7 (first half). `app` is the record for the hit pid; nil = no record.
    public static func early(_ hit: Hit, app: AppFacts?, ownPID: Int32) -> Early {
        switch hit {
        case .noPoint:
            return .verdict(.unreadable(.axError))
        case .failed(let r):
            // Step 3: NoValue, CannotComplete, APIDisabled, a timeout: all unreadable. Never "empty".
            return .verdict(.unreadable(r))
        case .element(let pid):
            guard let pid else { return .verdict(.unreadable(.axError)) }            // step 4
            if pid == ownPID { return .verdict(.unreadable(.ownPanel)) }             // step 5 (backstop)
            guard let app, !app.terminated, app.pid == pid else { return .verdict(.unreadable(.axError)) }  // step 6: nil record
            if app.bundleID == AXNames.dockBundleID { return .dock }               // step 6 comes before step 7
            guard app.regular else { return .verdict(.unreadable(.notRegular)) }   // step 7
            return .app(app)
        }
    }

    /// 12 §2 step 6 for a Dock element. `itemBundleID` is the tile's `kAXURLAttribute` → `Bundle(url:)` bundle id;
    /// `running` are the running instances of that bundle id (RunningApps).
    /// SPEC NOTE: 12 §2 step 6 makes an app tile an app noun "running state from RunningApps" but says nothing of a
    /// tile whose app is not running, or runs twice. Conservative reading: not running = unreadable (`notRegular`:
    /// there is no process to hide or quit, so S, W and N stay dimmed); two or more instances = unreadable
    /// (`axError`: which one to act on is ambiguous). An app tile whose URL cannot be read is unreadable, not empty
    /// (a wrong "empty" must never be possible, step 3).
    public static func dock(subrole: String?, itemBundleID: String?, running: [AppFacts], ownPID: Int32) -> Early {
        guard subrole == AXNames.applicationDockItem else {
            // Background, divider, folder or Trash tile, minimised-window tile: empty.
            return .verdict(ObjectSnapshot(noun: .empty, source: .dockBackground))
        }
        guard let bid = itemBundleID, !bid.isEmpty else { return .verdict(.unreadable(.axError)) }
        let live = running.filter { !$0.terminated && $0.bundleID == bid }
        guard !live.isEmpty else { return .verdict(.unreadable(.notRegular)) }
        guard live.count == 1, let a = live.first else { return .verdict(.unreadable(.axError)) }
        if a.pid == ownPID { return .verdict(.unreadable(.ownPanel)) }
        guard a.regular else { return .verdict(.unreadable(.notRegular)) }
        return .app(a)
    }

    /// 12 §2 steps 7 (Finder desktop), 8, 9 and 10. `element` is nil for a Dock tile (no window under the cursor);
    /// `list` is the app's `kAXWindowsAttribute` read as windows, nil if the list could not be read; `capacity` is
    /// how many slots N's ring has.
    public static func finish(_ app: AppFacts, ownPID: Int32, element: ElementFacts?, fromDock: Bool,
                              list: [WindowFacts]?, capacity: Int) -> ObjectSnapshot {
        let ref = app.ref(ownPID: ownPID)
        let order = WindowOrder.order(list ?? [], capacity: capacity)
        if fromDock {
            return ObjectSnapshot(noun: .app, app: ref, windows: order.shown, windowTotal: order.total, source: .dockItem)
        }
        guard let el = element else { return .unreadable(.axError) }
        // Step 7: the desktop answers as a Finder element with no window that is not the menu bar.
        if app.bundleID == AXNames.finderBundleID, el.windowAttribute == nil,
           el.role != AXNames.menuBar, el.role != AXNames.menuBarItem {
            return ObjectSnapshot(noun: .empty, source: .desktop)
        }
        // Step 8: kAXWindowAttribute, else kAXTopLevelUIElementAttribute, else the element itself if it is a window.
        let candidate = el.windowAttribute ?? el.topLevel ?? (el.role == AXNames.windowRole ? el.asWindow : nil)
        if let w = candidate, w.isWindow {
            return ObjectSnapshot(noun: .window, app: ref, window: w.ref, windows: order.shown, windowTotal: order.total,
                                  source: .window)
        }
        // Step 9: no window but a regular app (its menu bar, a window-less area). Role also unreadable: unreadable.
        guard el.role != nil else { return .unreadable(.axError) }
        return ObjectSnapshot(noun: .app, app: ref, windows: order.shown, windowTotal: order.total, source: .menuBar)
    }

    /// 12 §2 step 3: an AX error during the hit test is a timeout if the deadline had passed by then.
    public static func hitFailure(expired: Bool) -> UnreadableReason { expired ? .timeout : .axError }
}

/// 12 §2: "each AX call sets AXUIElementSetMessagingTimeout to the time remaining, so the calls cannot sum past
/// 150 ms".
public enum ResolveBudget {
    /// Below this, no AX call is started: the deadline is treated as passed.
    public static let minimumCall: Double = 0.001

    /// Seconds left before `deadline`, or nil when (almost) spent.
    public static func remaining(deadline: Double, now: Double) -> Double? {
        let r = deadline - now
        return r.isFinite && r >= minimumCall ? r : nil
    }
}

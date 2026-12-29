// ShellCore — what the reducer asks the platform to do (docs/13-architecture.md §7: show, render, resolve, fire,
// close gate, freeze, start/stop timers). The reducer emits these and performs none. The platform executes them
// in the order given, within one Main-thread turn.

/// The reducer's timers. Each holds one deadline in the state; starting one replaces any earlier deadline.
public enum TimerID: String, Codable, Sendable, CaseIterable {
    /// No commit for `dwell` at level 1: bloom (11 §5).
    case dwell
    /// idleClose (11 §2).
    case idleClose
    /// Open-time resolution deadline, 150 ms (11 §4.4).
    case resolve
    /// Commit-time re-resolve deadline, 150 ms (12 §4).
    case reResolve
    /// The hard cap since the last state-changing input (Timing.maxOpenWithoutInput).
    case maxOpenWithoutInput
}

/// The executor verbs (12 §4 action column). ShellCore names the target; Platform/Act/ActionExecutor performs it.
public enum Action: Codable, Equatable, Sendable {
    /// Pinned app: activate if running, else launch with activates = true. Looked up by bundle id at commit.
    case openPin(bundleID: String)
    /// Unminimise if needed, AX raise, then activate (12 §4). The window is matched by id, never by index.
    case raiseWindow(app: AppIdentity, window: WindowRef)
    /// `NSRunningApplication.hide()`.
    case hide(AppIdentity)
    /// `NSRunningApplication.terminate()`: a request; the HUD does not wait for it.
    case quit(AppIdentity)
    /// `NSWorkspace.activateFileViewerSelecting([bundleURL])`.
    case revealInFinder(AppIdentity, bundleURL: String)
    /// docs/18 §2 (M5): open an http or https URL in its default app. The executor checks the scheme again.
    case openURL(String)
    /// docs/18 §2 (M5): open a document or folder in its default app. The executor runs the type test again, on the
    /// resolved target, and refuses every launcher type.
    case openFile(path: String)
    /// docs/19 §2 (C5): put clipboard item `id` back on the clipboard as plain text; the owner presses ⌘V. Carries the id
    /// only: the text never leaves ClipCapture, which looks the id up again at execution (gone: nothing is written).
    case copyClip(id: UInt64)
    /// docs/19 §4 (D3): open recent file `id` of the open's snapshot. Carries the id only: Platform's RecentFiles looks
    /// the path up again at execution (gone: nothing opens) and opens it through `openFile`'s type test.
    case openRecent(id: UInt64)
    /// docs/19 §9 (owner request 2026-11-21): put the window under the cursor at open at `to` on its screen. The window
    /// is re-found by id at execution (as `raiseWindow`); its frame and the screens are read then, never carried here.
    case snapWindow(app: AppIdentity, window: WindowRef, to: SnapPlace)
    /// docs/19 §9 (owner request 2026-11-21): open each item in order, through its single action's own path (openPin by
    /// bundle id, openURL, openFile), each checked again there. The validated items, as the menu gives them: they print as
    /// their kinds only (`SetItem`); the run log and the terminal get counts.
    case openSet(items: [SetItem])
    /// docs/19 §9 (owner request 2026-11-21): the owner draws a rectangle with the system's own selector and that area
    /// goes to `to`. Carries no path: Platform builds the file's path from fixed parts at execution.
    case screenshotArea(to: ScreenshotTo)
    /// docs/19 §9 (owner request 2026-11-21): back to the previous app, unhide the app Tacquin last hid, or reopen the app
    /// Tacquin last quit. Carries the kind only: the app comes from Platform's in-memory `BackMemory` at execution.
    case back(BackKind)
    /// The adaptive menu (AppMenu.swift): run command `id` of the app in front. Carries the id only: Platform's AppMenus finds the
    /// command again and checks its app, title and state.
    case appCommand(id: UInt64)
    /// docs/19 "Tools beside the ring": show the shelf beside the pointer. Carries no file: App's DropShelf holds them.
    case shelf
}

/// docs/19 §9: the three back leaves. The raw value is the leaf's JSON `type` and the `back` record's `kind`.
public enum BackKind: String, CaseIterable, Codable, Sendable {
    case backToApp, unhideLast, reopenLastQuit

    /// An unlabelled node's title (HUD and config app); at most 12 characters, the hub's caption limit.
    public var title: String {
        switch self {
        case .backToApp: return "Back"
        case .unhideLast: return "Unhide"
        case .reopenLastQuit: return "Reopen"
        }
    }

    /// The terminal's words for a pick: never an app's name, bundle id or path.
    public var words: String {
        switch self {
        case .backToApp: return "back to the previous app"
        case .unhideLast: return "unhide the app Tacquin last hid"
        case .reopenLastQuit: return "reopen the app Tacquin last quit"
        }
    }
}

/// docs/19 §9: where `screenshotArea` puts the image: the clipboard, or a PNG on the Desktop. A closed list.
public enum ScreenshotTo: String, CaseIterable, Codable, Sendable {
    case clipboard, file

    /// An unlabelled node's title (HUD and config app); at most 12 characters, the hub's caption limit.
    public var title: String { self == .clipboard ? "Shot to clip" : "Shot to file" }
}

/// Why the HUD closed (metrics outcome, 13 §9). Never carries key data.
public enum CloseReason: Codable, Equatable, Sendable {
    case fired
    case threeFingerTap
    case escape
    case otherKey
    case scroll
    case system(SystemChange)
    case idle
    case maxOpenWithoutInput
    case gateForced(GateForceReason)
    case accessibilityRevoked
}

public enum Effect: Codable, Equatable, Sendable {
    /// Order the HUD front at this placement (built at launch; nothing constructed here, 13 §8).
    case showHUD(Placement)
    /// Dissociate the pointer (idempotent).
    case freezePointer
    /// Main acknowledges the open (13 §4 `mainAcked`); without it Input closes the gate at 250 ms.
    case ackOpen(generation: UInt64)
    /// Start object resolution under the frozen cursor (Resolve thread, 150 ms deadline).
    case resolve(generation: UInt64)
    /// Start card fetches (Cards thread).
    case fetchCards(generation: UInt64)
    /// Commit-time re-resolve with the frozen point (R5).
    case reResolve(generation: UInt64, commit: Int)
    case startTimer(TimerID, deadline: Double)
    case stopTimer(TimerID)
    /// docs/19 §1 (C2): send `.strokeTick` at `deadline`; a newer one replaces it, and a stale one is harmless. A
    /// drawing finger that stands still may send no pad update, so its stand-still is checked on this tick.
    /// SPEC NOTE: not a `TimerID`: one more case there would add a step to the M3 trace, which fires every TimerID.
    case strokeTick(deadline: Double)
    /// The visible model changed (level, bloom, preview, liveness, cards, pins): the HUD re-reads the state.
    case render
    /// Inert click: hub outline to accent and back (11 §9).
    case pulseHub
    /// Close the gate (idempotent; Input may already have closed it).
    case closeGate
    /// Re-associate the pointer (idempotent).
    case releasePointer
    /// Hide the HUD: a close fade, or the fired sector's 90 ms afterimage (11 §9). Holds no state.
    case hideHUD(CloseReason, afterimageSector: Int?)
    /// Perform one verb. Always emitted after the gate is closed and the pointer released.
    case fire(Action)
    /// No Accessibility: the HUD does not open; the platform shows the one sentence and deep link, and the
    /// status item reads "needs permission" (11 §10, 12 §7).
    case permissionNeeded
}

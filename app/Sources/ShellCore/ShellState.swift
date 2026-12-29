// ShellCore — the states of docs/11-interaction.md §10 and the events that drive them.
// Everything that depends on the OS (pins, the object under the cursor, card data, touch positions, permission)
// arrives here as plain values inside events. ShellCore never fetches anything.
import TapCore

// MARK: - Configuration

/// TapCore's two maps, by name (11 §3.2: "No other map is permitted").
public enum MapKind: String, Codable, Sendable, CaseIterable {
    case A, B
    public var padKind: PadMap.Kind { self == .A ? .A : .B }
}

public struct ShellConfig: Codable, Equatable, Sendable {
    /// Which pad map won M0 §7.3. A by default (11 §3.2); B only if it wins.
    public var mapKind: MapKind
    /// Pad size in mm, from the device's own reported dimensions (11 §3.1).
    public var padWidthMM: Double
    public var padHeightMM: Double
    /// Dead zone radius `r0` (11 §3.2). *Provisional* 8 mm; the M0 rule clamps it to 6–12 mm.
    public var deadZoneMM: Double
    public var timing: Timing

    public init(mapKind: MapKind = .A, padWidthMM: Double = 121.94, padHeightMM: Double = 74.08,
                deadZoneMM: Double = 8, timing: Timing = .m1) {
        self.mapKind = mapKind
        self.padWidthMM = padWidthMM
        self.padHeightMM = padHeightMM
        // 11 §3.2: whatever M0 measures, r0 is clamped to 6–12 mm.
        self.deadZoneMM = min(max(deadZoneMM, 6), 12)
        self.timing = timing
    }

    public var padMap: PadMap {
        PadMap(kind: mapKind.padKind, widthMM: padWidthMM, heightMM: padHeightMM, deadZoneMM: deadZoneMM)
    }
}

// MARK: - Values supplied by the platform

/// One active (not resting) contact. Position in mm, pad origin bottom-left, y up (TapCore's frame).
public struct ActiveContact: Codable, Equatable, Sendable {
    public var id: Int32
    public var xMM: Double
    public var yMM: Double
    /// When this contact first touched down (seconds, same clock as `now`).
    public var downAt: Double
    public init(id: Int32, xMM: Double, yMM: Double, downAt: Double) {
        self.id = id; self.xMM = xMM; self.yMM = yMM; self.downAt = downAt
    }
}

/// A contact that has lifted: its last position while down, and when it lifted (same clock as `now`).
public struct LiftedContact: Codable, Equatable, Sendable {
    public var id: Int32
    public var xMM: Double
    public var yMM: Double
    public var downAt: Double
    public var liftedAt: Double
    public init(id: Int32, xMM: Double, yMM: Double, downAt: Double, liftedAt: Double) {
        self.id = id; self.xMM = xMM; self.yMM = yMM; self.downAt = downAt; self.liftedAt = liftedAt
    }
}

/// The pad as read from the newest touch frame at or before an event (11 §3.3). Resting contacts (S5 §4) are
/// already filtered out of `active` by the platform's ContactTracker; `touching` counts every contact on the pad.
///
/// Click contact (owner ruling 11 §13.2: tap to click commits). With each left mouse-down the platform supplies
/// the click contact: the single active contact if there is one (in `active`); otherwise the most recently lifted
/// contact in `lifted`, if it lifted no more than 500 ms (`Timing.clickContactLiftWindow`) before the mouse-down;
/// otherwise none. The reducer re-checks the 500 ms. Two or more active contacts are ambiguous whatever `lifted` says.
public struct PadSnapshot: Codable, Equatable, Sendable {
    public var touching: Int
    public var active: [ActiveContact]
    /// The most recently lifted contact; read only for a left mouse-down whose frame has no active contact.
    public var lifted: LiftedContact?
    public init(touching: Int, active: [ActiveContact], lifted: LiftedContact? = nil) {
        self.touching = touching
        self.active = active
        self.lifted = lifted
    }
    public static let empty = PadSnapshot(touching: 0, active: [])
    /// Every contact, resting or not. Since S7 F2 it no longer drives idleClose: only an eligible active contact
    /// pauses it (ShellReducer.eligibleOnPad).
    public var contactsOnPad: Int { max(touching, active.count) }
}

/// What the Touch thread knows at the moment it opened the gate (13 §4, §8).
public struct TapContext: Codable, Equatable, Sendable {
    /// The gate's generation for this open; tags resolution, cards and the ack.
    public var generation: UInt64
    /// Cursor at gate open, in the same space as `visibleFrame`.
    public var cursor: Point
    /// `visibleFrame` of the screen holding the cursor.
    public var visibleFrame: Rect
    public init(generation: UInt64, cursor: Point, visibleFrame: Rect) {
        self.generation = generation; self.cursor = cursor; self.visibleFrame = visibleFrame
    }
}

public struct PinEntry: Codable, Equatable, Sendable {
    public var bundleID: String
    /// URL exists and the workspace knows the bundle id (12 §5). Not installed = dimmed in place.
    public var installed: Bool
    /// Display only (15 §4 running dot); the executor decides activate vs launch at commit (12 §4).
    public var running: Bool
    public init(bundleID: String, installed: Bool, running: Bool) {
        self.bundleID = bundleID; self.installed = installed; self.running = running
    }
}

/// Pinned apps 1–12 in Dock order, Finder as pin 1 (12 §5). Gaps (nil) stay in place: later pins never shift.
public enum Pins: Codable, Equatable, Sendable {
    /// Dock list unreadable (15 §3): every pin slot dimmed, hub says "Dock unreadable".
    case unreadable
    case list([PinEntry?])

    /// Pin k, 1-based. Only the first 12 count (15 §3).
    public func entry(_ k: Int) -> PinEntry? {
        guard case .list(let l) = self, k >= 1, k <= 12, k <= l.count else { return nil }
        return l[k - 1]
    }
}

public enum Noun: String, Codable, Sendable {
    case app, window, empty, unreadable
}

/// 12 §3 `source` (diagnostics and the log only).
public enum ObjectSource: String, Codable, Sendable {
    case window, dockItem, menuBar, desktop, dockBackground
}

/// 12 §3 `unreadableReason` (metrics only).
public enum UnreadableReason: String, Codable, Sendable {
    case timeout, axError, ownPanel, notRegular
}

/// App identity for the commit compare (12 §1): a relaunched app is a different app.
public struct AppIdentity: Codable, Equatable, Hashable, Sendable {
    public var pid: Int32
    public var bundleID: String?
    public var launchDate: Double?
    public init(pid: Int32, bundleID: String?, launchDate: Double?) {
        self.pid = pid; self.bundleID = bundleID; self.launchDate = launchDate
    }
}

public struct AppRef: Codable, Equatable, Sendable {
    public var identity: AppIdentity
    public var name: String
    public var bundleURL: String?
    /// `NSRunningApplication.activationPolicy == .regular`.
    public var isRegular: Bool
    /// The pid is this process (the HUD's own panel, 12 §2 step 5).
    public var isOwnProcess: Bool
    public init(identity: AppIdentity, name: String, bundleURL: String?, isRegular: Bool, isOwnProcess: Bool) {
        self.identity = identity; self.name = name; self.bundleURL = bundleURL
        self.isRegular = isRegular; self.isOwnProcess = isOwnProcess
    }
    public var bundleID: String? { identity.bundleID }
}

public struct WindowRef: Codable, Equatable, Sendable {
    /// `CGWindowID` via `_AXUIElementGetWindow`; nil if that symbol failed (12 §1).
    public var id: UInt32?
    public var title: String
    public var frame: Rect
    public var minimised: Bool
    public init(id: UInt32?, title: String, frame: Rect, minimised: Bool) {
        self.id = id; self.title = title; self.frame = frame; self.minimised = minimised
    }

    /// 12 §4, §8: re-find a window by id; if either side has no id, title equal and frame within 2 pt.
    /// The caller requires exactly one match.
    public func matches(_ other: WindowRef) -> Bool {
        if let a = id, let b = other.id { return a == b }
        let f = frame, g = other.frame
        return title == other.title && abs(f.x - g.x) <= 2 && abs(f.y - g.y) <= 2
            && abs(f.width - g.width) <= 2 && abs(f.height - g.height) <= 2
    }
}

/// ShellCore's view of 12 §3 `ResolvedObject`: only what slot liveness, the hub and the commit compare need.
/// Filled by the platform resolver (slice 5); plain data, no AX handles.
public struct ObjectSnapshot: Codable, Equatable, Sendable {
    public var noun: Noun
    public var app: AppRef?
    /// The window under the cursor (window noun).
    public var window: WindowRef?
    /// The first windows of the app, creation order (12 §2 step 10), at most as many as N's ring has slots.
    public var windows: [WindowRef]
    /// Total window count, for the hub's "8 of n".
    public var windowTotal: Int
    public var unreadableReason: UnreadableReason?
    /// 12 §3 `source`: where the object came from. Diagnostics only (the log; no app data in it).
    public var source: ObjectSource?

    public init(noun: Noun, app: AppRef? = nil, window: WindowRef? = nil, windows: [WindowRef] = [], windowTotal: Int? = nil,
                unreadableReason: UnreadableReason? = nil, source: ObjectSource? = nil) {
        self.noun = noun
        self.app = app
        self.window = window
        self.windows = Array(windows.prefix(SlotMap.windowSlots))
        self.windowTotal = windowTotal ?? windows.count
        self.unreadableReason = unreadableReason
        self.source = source
    }

    public static let empty = ObjectSnapshot(noun: .empty)
    public static func unreadable(_ r: UnreadableReason) -> ObjectSnapshot { ObjectSnapshot(noun: .unreadable, unreadableReason: r) }
}

public enum Resolution: Codable, Equatable, Sendable {
    /// Up to 150 ms after open: N, S, W dimmed as resolving (11 §4.4).
    case resolving
    case resolved(ObjectSnapshot)
    /// The deadline passed or the resolver failed: N, S, W dimmed; hub "unreadable".
    case unreadable(UnreadableReason)
}

/// M1 preview cards (11 §6): N (window titles), E (apps 5–12), W (Quit, Reveal), plus hub detail.
public enum CardID: String, Codable, Sendable, CaseIterable {
    case windows, apps, more, hub
}

/// Card data is fetched asynchronously, started at open. It shares no data with the compass, preview or commit
/// paths (11 §6): the reducer stores it and never reads it to decide anything.
public enum CardContent: Codable, Equatable, Sendable {
    /// Not ready: at bloom the card shows its title and an empty state.
    case loading
    case ready([String])
    /// Source failed: title and empty state, same as loading.
    case failed
}

public struct Cards: Codable, Equatable, Sendable {
    public var windows: CardContent = .loading
    public var apps: CardContent = .loading
    public var more: CardContent = .loading
    public var hub: CardContent = .loading
    public init() {}

    public subscript(id: CardID) -> CardContent {
        get {
            switch id {
            case .windows: return windows
            case .apps: return apps
            case .more: return more
            case .hub: return hub
            }
        }
        set {
            switch id {
            case .windows: windows = newValue
            case .apps: apps = newValue
            case .more: more = newValue
            case .hub: hub = newValue
            }
        }
    }
}

/// 11 §2 row "App switch, Space change, sleep, screen lock", plus the rest of 13 §5 row 6.
/// SPEC NOTE `systemSwipe` (2026-11-17, owner's bug report): three or more fingers sliding while open is macOS's own
/// gesture (Mission Control, App Exposé, Spaces, Launchpad) taking the screen; it closes like the Space change it starts.
/// Mission Control and App Exposé post no notification Tacquin could observe, so the Touch frames are the only signal.
public enum SystemChange: String, Codable, Sendable, CaseIterable {
    case appSwitch, spaceChange, sleep, screenLock, wake, unlock, displayChange, systemSwipe
}

/// Why the platform closed the gate without the reducer asking (13 §5).
public enum GateForceReason: String, Codable, Sendable {
    /// Row 1: Main did not acknowledge the open within 250 ms.
    case openNotAcknowledged
    /// Row 2: gate open longer than 12 s.
    case openTooLong
    /// Row 3: tapDisabledByTimeout / tapDisabledByUserInput.
    case tapDisabled
    /// Row 4: a thrown error or failed precondition in the open path.
    case openPathError
    /// Row 8: the owner chose Pause in the status item.
    case paused
    /// Row 9 (S7 F1, docs/16 §2 change 3): Secure Event Input came on while open; the recogniser is disarmed, as Pause.
    case secureInput
}

/// docs/19 §2 (C5): one clipboard item as the ring shows it: its id and its display label, never the text. ClipCore made
/// the label (first non-blank line, cleaned, 24 characters plus "…"); ShellCore cannot name ClipCore, so this init
/// cleans it again: every control and bidirectional control character is dropped and any other whitespace becomes a
/// space, so a row never carries a newline, a control or an override character into the HUD whatever the source.
/// nil when nothing is left. Prints, mirrors and encodes as counts only (docs/19 R10: a replay record keeps the id and
/// the length, never the label; decoding gives a masked label of that length).
public struct ClipRow: Codable, Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let id: UInt64
    public let label: String

    /// 24 characters plus "…" (docs/19 §2).
    public static let maxCharacters = 25
    /// Bounds a combining-mark pile-up on the render path (as MenuValidate counts a label's scalars).
    static let maxScalars = 100

    public init?(id: UInt64, label: String) {
        var out = String.UnicodeScalarView()
        for u in label.unicodeScalars where out.count < ClipRow.maxScalars {
            if u.properties.isWhitespace { out.append(" "); continue }     // before the control test: a newline is both
            if u.properties.generalCategory == .control || u.properties.isBidiControl { continue }
            out.append(u)
        }
        let l = String(String(out).prefix(ClipRow.maxCharacters))
        guard l.contains(where: { $0 != " " }) else { return nil }
        self.id = id
        self.label = l
    }

    public var description: String { "<clip label \(label.count) chars>" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["id": id, "chars": label.count]) }

    private enum CodingKeys: String, CodingKey { case id, chars }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label.count, forKey: .chars)
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let n = try c.decode(Int.self, forKey: .chars)
        guard let r = ClipRow(id: try c.decode(UInt64.self, forKey: .id),
                              label: String(repeating: "•", count: min(max(n, 0), ClipRow.maxCharacters))) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "empty clipboard label"))
        }
        self = r
    }
}

/// docs/19 §2 (C5): clipboard history as the ring shows it. App builds it from ClipCapture on every change.
public struct ClipList: Codable, Equatable, Sendable {
    /// The status item's switch. Off: the ring reads "Clipboard history is off" and every slot is inert.
    public var on: Bool
    /// Newest first. Read only while `on`.
    public var rows: [ClipRow]
    public init(on: Bool, rows: [ClipRow] = []) { self.on = on; self.rows = rows }

    /// SPEC NOTE: docs/19 §2 puts items 1-7 on slots 0-6 and "Older ▸" (items 8-15) on slot 7; v1 builds the first page
    /// only (C5 brief), so slot 7 stays an empty, inert slot and nothing moves when "Older ▸" comes. Conservative reading
    /// of the brief's "up to 8": the eight slots, seven of them items. Showing 8 items instead is this constant.
    public static let shown = 7
}

// MARK: - Events

public enum ShellEvent: Codable, Equatable, Sendable {
    /// The recogniser fired; the Touch thread has already opened the gate (13 §4).
    case threeFingerTap(TapContext)
    /// Left mouse-down with the pad as read for it.
    /// Left mouse-down with the pad as read for it, including the click contact (see PadSnapshot).
    case leftMouseDown(PadSnapshot)
    /// Right or other button down.
    case otherMouseDown
    /// Any button up.
    case mouseUp
    /// Any drag.
    case mouseDragged
    /// A touch update with no click: drives preview and the idleClose pause.
    case pad(PadSnapshot)
    /// Escape key-down. Carries nothing else: no key code, character or timing is kept (13 §4 key privacy).
    case escapeKey
    /// Any other key-down. Carries nothing.
    case otherKeyDown
    /// Two-finger scroll.
    case scroll
    case system(SystemChange)
    /// A timer the reducer asked for (Effect.startTimer).
    case timerFired(TimerID)
    /// The stand-still tick a drawing touch asked for (Effect.strokeTick, docs/19 §1).
    case strokeTick
    /// Open-time object resolution, tagged with the open's generation.
    case objectResolved(generation: UInt64, ObjectSnapshot)
    /// Commit-time re-resolve answer (R5).
    case reResolved(generation: UInt64, commit: Int, ObjectSnapshot)
    case cardResult(generation: UInt64, CardID, CardContent)
    /// Dock pins re-read (launch and plist change only, never at open, 12 §5).
    case pinsChanged(Pins)
    /// The fixed apps the menu names, by bundle id: installed and running (docs/18 §5). Read with the pins.
    case appsChanged([String: PinEntry])
    /// A new menu, already validated off the Input and Touch threads (docs/18 §3). Applied at once while the HUD is
    /// closed; one that arrives while it is open waits for the close.
    case menuChanged(ValidatedMenu)
    /// docs/19 §3 (P2): another app came to the front (its bundle id only; nil when it has none). Held as
    /// `ShellState.frontApp`; an open picks its menu by it, once.
    case frontAppChanged(String?)
    /// The app in front's own menus, as Platform's AppMenus read them; empty: none.
    case appMenuChanged([AppMenuPart])
    /// docs/19 §2 (C5): clipboard history changed (switched on or off, an item added, moved, expired or cleared). Ids and
    /// cleaned labels only. Applied at once while closed; one that arrives while the HUD is open waits for the close, so
    /// the clipboard ring's list is the one the HUD opened with (like `menuChanged`).
    case clipsChanged(ClipList)
    /// docs/19 §4 (D1): the running regular apps by bundle id, launch order, oldest first, Tacquin excluded (read when an
    /// app launches or quits, never at open). Applied at once while closed; while open it waits for the close, like
    /// `menuChanged`, so the ring shows and fires the list it opened with.
    case runningChanged([String])
    /// docs/19 §4 (D3): the recent files as RecentFiles numbered them, most recent first: ids only, never a path or a
    /// name (the paths stay in Platform). Sent only while the D3 gate is on. Applied at once while closed; while open it
    /// waits for the close, like `runningChanged`.
    case recentChanged([UInt64])
    case accessibilityChanged(granted: Bool)
    /// The Input thread closed the gate on its own (13 §5): the HUD must close too.
    case gateForcedClosed(GateForceReason)

    /// 11 §2 last column, "Reaches the app behind?", while the gate is open. Decided on the Input thread from the
    /// Gate alone (13 §4); this is the same table as data so both sides can be checked against it.
    /// A swallowed down also swallows its matching up after close (11 §2, C12): that bookkeeping is the Input
    /// thread's, per button, and is not modelled here.
    /// S7 F1 (docs/16 §2, 2026-11-14): keys and scroll are read by a listen-only tap, so Escape passes through like
    /// any other key (it still closes the HUD). SPEC NOTE: docs/11 §2 and 13 §4 still show Escape swallowed.
    /// docs/11 §15 ruling 7: a trackpad scroll on a wheel ring is dropped by the Input thread (InputCore.ScrollOwnership) and
    /// never reaches the reducer; every `.scroll` that does has already closed the gate, so it always closes. Not modelled here.
    public var routingWhileOpen: Routing {
        switch self {
        case .leftMouseDown, .otherMouseDown, .mouseUp, .mouseDragged: return .swallow
        case .escapeKey, .otherKeyDown, .scroll: return .pass
        case .threeFingerTap, .pad: return .swallow   // touches never reach the app while open (pointer frozen)
        case .system, .timerFired, .strokeTick, .objectResolved, .reResolved, .cardResult, .pinsChanged, .appsChanged,
             .menuChanged, .frontAppChanged, .appMenuChanged, .clipsChanged, .runningChanged, .recentChanged, .accessibilityChanged, .gateForcedClosed:
            return .notAnInput
        }
    }
}

public enum Routing: String, Codable, Sendable {
    case swallow, pass, notAnInput
}

/// One line of a replay log: an event and the time it was handed to the reducer.
/// PRIVACY: events carry bundle ids, app names and window titles, and key events carry their time. 13 §9 bans the
/// first from metrics and 13 §4 bans storing key timing, so a recorder outside tests must redact both.
public struct ShellRecord: Codable, Equatable, Sendable {
    public var t: Double
    public var event: ShellEvent
    public init(t: Double, event: ShellEvent) { self.t = t; self.event = event }
}

// MARK: - State

/// 11 §10, as one value. FIRE is not a resting state: a fire emits its action and lands in CLOSED in the same step
/// (the 90 ms afterimage holds no state, 11 §9).
public enum Phase: Equatable, Sendable {
    case closed
    case l1Compass
    case l1Bloomed
    case l2Ring(Branch)
}

public struct Preview: Codable, Equatable, Sendable {
    public var contactID: Int32
    /// The lit sector. What is lit is what fires (11 §3.4).
    public var sector: Int
    /// The finger's angle, for the dot on the ring.
    public var angle: Double
    /// When the previewed contact touched down (with `contactID`, the touch's identity: ids can be reused).
    public var downAt: Double = 0
    /// Down at least `Timing.holdCommit`: lifting now commits the lit sector (hold and release, owner ruling
    /// 2026-11-15). The HUD shows the "fires on release" cue from this.
    public var held: Bool = false

    public init(contactID: Int32, sector: Int, angle: Double, downAt: Double = 0, held: Bool = false) {
        self.contactID = contactID; self.sector = sector; self.angle = angle; self.downAt = downAt; self.held = held
    }

    public var contact: ContactKey { ContactKey(id: contactID, downAt: downAt) }
}

/// One touch: a contact id and its touch-down time. Contact ids can be reused after a lift, the pair cannot.
public struct ContactKey: Codable, Equatable, Sendable {
    public var id: Int32
    public var downAt: Double
    public init(id: Int32, downAt: Double) { self.id = id; self.downAt = downAt }

    /// Same touch (times within Timing.epsilon).
    public func same(_ other: ContactKey) -> Bool { id == other.id && abs(downAt - other.downAt) <= Timing.epsilon }
}

/// How a commit attempt was made, as the click contact of 11 §3.3 reads it. Recorded for the pick and the R16 counts.
/// D13 (owner instruction 2026-11-14) superseded D12's press-only Quit: no slot's firing depends on it any more.
public enum CommitVia: String, Codable, Sendable {
    /// A left mouse-down with an eligible contact still down (the single active contact, touched down after the open).
    case press
    /// A left mouse-down whose contact had already lifted (tap to click), or with only the lit preview to go on.
    case tapClick
    /// The lift of a held, lit finger (hold and release, owner ruling 2026-11-15).
    case release
}

/// A commit waiting for its re-resolve (12 §4): mismatch or timeout makes it inert.
public struct PendingCommit: Codable, Equatable, Sendable {
    public var id: Int
    public var slot: SlotID
    public var level: Level
    public var sector: Int
    public var deadline: Double
    /// How the commit was made (for the pick record; it gates nothing since D13).
    public var via: CommitVia
    /// When the commit was made (the click's or the lift's time), for the pick record.
    public var at: Double

    public init(id: Int, slot: SlotID, level: Level, sector: Int, deadline: Double, via: CommitVia, at: Double) {
        self.id = id; self.slot = slot; self.level = level; self.sector = sector; self.deadline = deadline
        self.via = via; self.at = at
    }
}

public struct OpenHUD: Codable, Equatable, Sendable {
    public var generation: UInt64
    public var openedAt: Double
    public var placement: Placement
    public var level: Level
    /// L1 BLOOMED (cards visible). Only at level 1: level-2 rings do not bloom in M1 (11 §5).
    public var bloomed: Bool
    public var resolution: Resolution
    public var resolveDeadline: Double?
    public var cards: Cards
    public var preview: Preview?
    /// Start of the current no-contact stretch for idleClose; nil while an eligible contact is on the pad (S7 F2).
    public var idleSince: Double?
    public var dwellDeadline: Double?
    public var pending: PendingCommit?
    /// The last input that changed state (open, commit attempt, level change, step back): starts the
    /// `maxOpenWithoutInput` cap, which runs regardless of contacts.
    public var lastInputAt: Double
    /// The touch that made the last commit of this open, by click or by release (owner ruling 2026-11-15: the same
    /// touch never commits twice). A later click or release by it is inert. Also a touch that lifted while drawing
    /// (docs/19 §1: it is then spent, like a touch that committed).
    public var committed: ContactKey? = nil
    /// Where the previewing finger is on the pad (mm, TapCore's frame), for the HUD's dot. Set under the same rules
    /// as the preview (single eligible contact, 30 ms onset, not a touch that already committed) but also inside the
    /// dead zone, where nothing is lit. Display only: nothing decides on it.
    public var finger: Point? = nil
    /// docs/19 §1 (C2): the stroke of `strokeTouch`, the single eligible touch that has not committed; nil when no
    /// touch is followed. Neither is coded (like `ShellState.menu`): a replay rebuilds them from its `.pad` events, and
    /// the M3 trace keeps its encoding.
    public var stroke: StrokeTrack? = nil
    public var strokeTouch: ContactKey? = nil
    /// The last touch that was drawing in this open: it never release-commits an irreversible node, even after standing
    /// still (docs/19 §1). A click still can.
    public var drew: ContactKey? = nil
    /// The ring a C was drawn on, while the clipboard ring shows: where a three-finger tap steps back to.
    public var strokeReturn: Level? = nil
    /// docs/19 §3 (P2): the menu this open reads (a name of `ShellState.menuSet`), chosen at the open by the front app and
    /// fixed until the close. Not coded (like `ShellState.menu`): a replay rebuilds it from its events, and the M3 trace
    /// keeps its encoding.
    public var menuKey = "default"
    /// Touches seen in `active` together with another active contact in this open (advisor ruling 2026-11-16, 11 §3.3):
    /// they never show the "fires on release" cue and never release-commit. Clicks ignore it. Not coded (like `menuKey`):
    /// a replay rebuilds it from its pad readings, and the M3 trace keeps its encoding.
    public var accompanied: [ContactKey] = []
    /// docs/11 §15: the two-finger menu dial; nil while no pair is followed. Not coded (like
    /// `accompanied`): a replay rebuilds it from its pad readings, and the M3 trace keeps its encoding. Reset on every
    /// level change (docs/18 §4: an index is never carried across rings).
    public var wheel: Wheel? = nil
    /// docs/11 §15: the touches that opened the dial in this open. Spent for good, also after it closes: they light, draw, click
    /// and commit nothing. Not coded (like `accompanied`).
    public var dialed: [ContactKey] = []
    func dialed(_ k: ContactKey) -> Bool { dialed.contains { $0.same(k) } }

    private enum CodingKeys: String, CodingKey {
        case generation, openedAt, placement, level, bloomed, resolution, resolveDeadline, cards, preview, idleSince,
             dwellDeadline, pending, lastInputAt, committed, finger, drew, strokeReturn
    }

    /// The latest time this open has recorded. A timestamp earlier than this is treated as this (time never runs
    /// backwards inside one open), so out-of-order stamps cannot fire a timer early or move a deadline back.
    public var timeFloor: Double { max(openedAt, lastInputAt, idleSince ?? openedAt) }
}

public struct ShellState: Codable, Equatable, Sendable {
    public var config: ShellConfig
    /// Unknown counts as not granted: no grant, no HUD (S4 §4, 12 §7).
    public var accessibility: Bool
    /// Unknown counts as unreadable: every pin slot dimmed.
    public var pins: Pins
    /// nil = CLOSED.
    public var hud: OpenHUD?
    /// Commit ids for re-resolve. Monotonic across opens, never reset, so a stale answer from an earlier open can
    /// never match a later commit even if the generation number repeats.
    public var nextCommitID: Int = 1
    /// Every menu of the file (docs/19 §3, P2), `default` always there. Not coded with the state: menus enter only
    /// through the validator (`ValidatedMenu`), so a decoded state has the built-in one.
    public var menuSet: MenuSet = .builtin
    /// The menu every ring is read from (docs/18 §5): while open, the one the open chose (`OpenHUD.menuKey`); while
    /// closed, `default`. Setting it sets the default (how fixtures pick their menu). Not coded, like `menuSet`.
    public var menu: CompiledMenu {
        get { hud.flatMap { menuSet.menus[$0.menuKey] ?? ($0.menuKey == MenuSet.appKey ? appMenu : nil) } ?? menuSet.default }
        set { menuSet.menus["default"] = newValue }
    }
    /// docs/19 §3 (P2): the frontmost app's bundle id, as `frontAppChanged` last gave it; nil when unknown (the default
    /// menu). Not coded: a replay rebuilds it from its events.
    public var frontApp: String? = nil
    /// The adaptive menu of the app in front (AppMenu.swift); nil while there is none (not read yet, unreadable, switched off).
    /// Held while the HUD is open, like every list. Not coded.
    public var appMenu: CompiledMenu? = nil
    public var pendingAppMenu: [AppMenuPart]? = nil
    /// The fixed apps the menu names, by bundle id (docs/18 §5, `appsChanged`). Not coded with the state either: a
    /// replay rebuilds it from its `appsChanged` events (and the M3 trace keeps its encoding). Empty = every fixed app
    /// dimmed.
    public var apps: [String: PinEntry] = [:]
    /// A menu file that arrived while the HUD was open (docs/18 §3): it becomes `menuSet` at the close, so the ring never
    /// changes under the finger. Not coded, like `menuSet`.
    public var pendingMenuSet: MenuSet? = nil
    /// The waiting file's default menu; setting it sets that default (fixtures).
    public var pendingMenu: CompiledMenu? {
        get { pendingMenuSet?.default }
        set {
            guard let m = newValue else { pendingMenuSet = nil; return }
            var p = pendingMenuSet ?? menuSet
            p.menus["default"] = m
            pendingMenuSet = p
        }
    }
    /// docs/19 §2 (C5): what the clipboard ring shows. nil until App first reports (the ring is C2's then: caption
    /// "Clipboard", every slot empty and inert). Not coded, like `menu`: rows enter only through `ClipRow`'s cleaning init,
    /// and the M3 trace keeps its encoding.
    public var clips: ClipList? = nil
    /// A list that arrived while the HUD was open: it becomes `clips` at the close (frozen at open). Not coded.
    public var pendingClips: ClipList? = nil
    /// docs/19 §4 (D1): the `running` source, bundle ids in launch order, at most `CompiledMenu.maxRunning`. Not coded,
    /// like `apps` (a replay rebuilds it from its `runningChanged` events, and the M3 trace keeps its encoding).
    public var running: [String] = []
    /// A list that arrived while the HUD was open: it becomes `running` at the close (held while open). Not coded.
    public var pendingRunning: [String]? = nil
    /// docs/19 §4 (D3): the `recent` source, RecentFiles' ids, most recent first, at most `CompiledMenu.maxRecentItems`.
    /// Not coded, like `running`. Ids only: no path or file name ever enters ShellCore.
    public var recent: [UInt64] = []
    /// A list that arrived while the HUD was open: it becomes `recent` at the close (held while open). Not coded.
    public var pendingRecent: [UInt64]? = nil
    /// docs/11 §15 ruling 1: wheel mode, on by default; off, two fingers never open the menu dial. Not coded. App writes it from
    /// the status item's switch (preference `wheelMode`), only while the HUD is closed.
    public var wheelMode = true
    /// docs/11 §15 (2026-11-26): what this step's pad reading did to the wheel, for App's log; reset every step. Not coded,
    /// and never compared (WheelNote equals every note).
    public var wheelNote = WheelNote()

    private enum CodingKeys: String, CodingKey { case config, accessibility, pins, hud, nextCommitID }

    public init(config: ShellConfig = ShellConfig(), accessibility: Bool = false, pins: Pins = .unreadable) {
        self.config = config
        self.accessibility = accessibility
        self.pins = pins
        self.hud = nil
    }

    public var phase: Phase {
        guard let h = hud else { return .closed }
        // SPEC NOTE: 11 §10 has two levels; any ring below the root is L2 RING, named by its root branch.
        if let b = h.level.branch { return .l2Ring(b) }
        return h.bloomed ? .l1Bloomed : .l1Compass
    }

    /// Live, dimmed or resolving, for every sector of the current ring. Empty when closed.
    public var slotLiveness: [Liveness] {
        guard let h = hud else { return [] }
        return ring(h.level).map { SlotMap.liveness($0, pins: pins, resolution: h.resolution, apps: apps, running: running, clips: clipCount,
                                                    recent: recent.count) }
    }

    /// Item k (1-based) of `recent`; nil past its end (an empty, dimmed, inert slot).
    public func recentItem(_ k: Int) -> UInt64? { k >= 1 && k <= recent.count ? recent[k - 1] : nil }

    /// Item k (1-based) of `running`; nil past its end (an empty, dimmed, inert slot: slots never close up).
    public func runningApp(_ k: Int) -> String? { k >= 1 && k <= running.count ? running[k - 1] : nil }

    /// The slot at `sector` of the ring at `level`, as the reducer, the HUD and the pick record read it: the menu's
    /// (`SlotMap.slot`), except on the clipboard ring, where a sector with a row of `clips` is a live leaf titled by its
    /// label (docs/19 §2, C5). Its verb is `Action.copyClip` with the row's id (`ShellReducer`).
    /// docs/19 §4 (D2): a menu's `copyClip` k is that ring's slot for item k: the same live leaf titled by the item's
    /// label (never the node's), or with no item the same empty, dimmed slot. It keeps its action, which the reducer reads.
    public func slot(sector: Int, level: Level) -> Slot {
        let base = SlotMap.slot(sector: sector, level: level, menu: menu)
        if level == .clipboard {
            guard let row = clipRow(sector) else { return base }
            return Slot(id: .clip(sector + 1), kind: .leaf, level: level, sector: sector, compareScope: .none,
                        reversibility: .reversible, liveWhen: .always, nodeID: base.nodeID, label: row.label)
        }
        // docs/19 §4 (D3): a recent node with no item k is an empty, dimmed, inert slot (no title, no symbol), labelled or not.
        if case .openRecent(let k)? = base.action, recentItem(k) == nil {
            return Slot(id: .empty, kind: .empty, level: level, sector: sector, compareScope: .none, reversibility: .reversible,
                        liveWhen: .never, nodeID: base.nodeID)
        }
        guard case .copyClip(let k)? = base.action else { return base }
        guard let row = clipItem(k) else {
            return Slot(id: .empty, kind: .empty, level: level, sector: sector, compareScope: .none, reversibility: .reversible,
                        liveWhen: .never, nodeID: base.nodeID)
        }
        return Slot(id: .clip(k), kind: .leaf, level: level, sector: sector, compareScope: .none, reversibility: .reversible,
                    liveWhen: .always, nodeID: base.nodeID, label: row.label, action: base.action)
    }

    /// The ring at `level`, indexed by sector (`slot(sector:level:)` for each).
    public func ring(_ level: Level) -> [Slot] {
        menu.ring(level.path).indices.map { slot(sector: $0, level: level) }
    }

    /// The row on `sector` of the clipboard ring: nil while history is off or not reported, and past the first
    /// `ClipList.shown` rows.
    public func clipRow(_ sector: Int) -> ClipRow? { clipItem(sector &+ 1) }   // &+: a hostile sector never traps

    /// Item k (1-based, newest first) of `clips`, for the built-in ring and a menu's `copyClip` alike (docs/19 §4, D2):
    /// nil while history is off or not reported, and past `clipCount`.
    public func clipItem(_ k: Int) -> ClipRow? {
        guard let c = clips, k >= 1, k <= clipCount else { return nil }
        return c.rows[k - 1]
    }

    /// How many items a clipboard slot can show: 0 while history is off or not reported, else at most `ClipList.shown`
    /// (the built-in ring's first page; see the SPEC NOTE in MenuValidate). What `.clipIndex(k)` is judged against.
    public var clipCount: Int {
        guard let c = clips, c.on else { return 0 }
        return min(c.rows.count, ClipList.shown)
    }

    /// What the hub shows (15 §3). The HUD turns this into text.
    public var hub: HubContent {
        guard let h = hud else { return .none }
        switch h.resolution {
        case .resolving: return .resolving
        case .unreadable: return .unreadable
        case .resolved(let o):
            switch o.noun {
            case .empty: return .desktop
            case .unreadable: return .unreadable
            case .app, .window:
                guard let a = o.app, a.isRegular, !a.isOwnProcess else { return .unreadable }
                return .object(name: a.name, windowTotal: o.windowTotal)
            }
        }
    }

    /// 15 §3: hub caption when the Dock list cannot be read.
    public var dockUnreadable: Bool { pins == .unreadable }
}

public enum HubContent: Equatable, Sendable {
    case none
    case resolving
    case unreadable
    case desktop
    case object(name: String, windowTotal: Int)
}

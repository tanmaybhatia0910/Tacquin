// ShellCore — the M1 slot map (docs/11-interaction.md §4.3, decided 2026-11-12) as data: slot id, kind, level,
// owner. Live/dimmed rules are docs/12-object-model.md §4. Since docs/18 M3 a ring is read from the menu
// (`ShellState.menu`, `MenuTree.builtin` by default) by its path; the fixed tables stay as the reference. Sectors follow TapCore's PadMap: 0 N, 1 NE, 2 E, 3 SE,
// 4 S, 5 SW, 6 W, 7 NW. Slots never move, never compact, never disappear (D7); only live vs dimmed changes.

/// The root branch that owns a ring (docs/18 §5): its index on the root ring. The built-in menu's three branches are
/// the constants, so `.two(.apps)` still reads as before.
public struct Branch: Codable, Hashable, Sendable, CaseIterable {
    public let index: Int
    public init(_ index: Int) { self.index = index }

    /// N ▸: windows of the app under the cursor, creation order.
    public static let windows = Branch(0)
    /// E ▸: pinned apps 5–12.
    public static let apps = Branch(2)
    /// W ▸: S = Quit, N = Reveal in Finder, rest empty.
    public static let more = Branch(6)
    /// The built-in menu's three, in the old enum's order (the reference tables below).
    public static let allCases: [Branch] = [.apps, .windows, .more]

    /// The root sector that owns this ring.
    public var ownerSector: Int { index }
}

/// Where the HUD is in the menu (docs/18 §0 O1, depth is N levels): the sector of each branch opened from the root, in
/// order. The root ring is the empty path. Opening a branch appends its sector; stepping back removes the last one.
public struct Level: Codable, Equatable, Hashable, Sendable {
    public var path: [Int]
    public init(path: [Int] = []) { self.path = path }

    /// The root ring (11 §10 level 1).
    public static let one = Level()
    /// The ring of a root branch (11 §10 level 2).
    public static func two(_ b: Branch) -> Level { Level(path: [b.index]) }
    /// docs/19 §1 (C2): the built-in clipboard ring a recognised C opens, from any ring. A path no menu file can name
    /// (its sectors are 0 or more), so `CompiledMenu.ring` serves it and no node collides with it. Not a branch: a
    /// three-finger tap steps back to `OpenHUD.strokeReturn`, the ring the C was drawn on. Reads as `.one` to the HUD's
    /// `RingLevel` shim (no root node at sector -1) and as level 2 in the log.
    public static let clipboard = Level(path: [-1])

    /// 1 at the root, then one more per branch opened (the log's `level`: 1 and 2 for the built-in menu).
    public var number: Int { path.count + 1 }
    public var isRoot: Bool { path.isEmpty }
    /// The root branch this ring is under; nil at the root.
    public var branch: Branch? { path.first.map(Branch.init) }
}

/// 11 §4.1 rule 2.
public enum SlotKind: String, Codable, Sendable {
    /// Fires and closes.
    case leaf
    /// Opens a level-2 ring.
    case branch
    /// Never live.
    case empty
}

/// What the commit re-resolve compares (12 §3 `compareScope`, §4 last column).
public enum CompareScope: String, Codable, Sendable {
    /// No object needed: corners, E and pins 5–12 skip re-resolve (12 §4).
    case none
    /// App identity (pid + bundle id + launch date). A window title change must not block Hide.
    case app
    /// App identity, and the target window re-found by window id (title + frame fallback), exactly one match.
    case window
}

/// 11 §4.2: irreversible verbs live at level 2 only.
public enum Reversibility: String, Codable, Sendable {
    case reversible
    case irreversible
}

public enum SlotID: Codable, Hashable, Sendable {
    /// Pinned app 1–12 (Dock order). 1–4 on the corners, 5–12 on E's ring.
    case pin(Int)
    /// E ▸ Apps.
    case apps
    /// N ▸ Windows.
    case windows
    /// S Hide.
    case hide
    /// W ▸ More.
    case more
    /// Window 1–8 of N's ring, creation order.
    case window(Int)
    /// W ▸ S Quit.
    case quit
    /// W ▸ N Reveal in Finder.
    case reveal
    /// W ▸ the other six.
    case empty
    /// A fixed app (`openApp` by bundle id, docs/18 §5).
    case app
    /// `openURL`.
    case url
    /// `openFile`.
    case file
    /// docs/19 §2 (C5): item k (1-based, newest first) of the clipboard ring. Its title is the item's label.
    case clip(Int)
}

/// Named live rules (12 §3 `liveWhen`). Evaluated by `SlotMap.liveness`, never by a view (12 §8).
public enum LiveRule: Codable, Hashable, Sendable {
    /// The pin exists and its app is installed.
    case pin(Int)
    /// At least one of pins 5–12 is installed.
    case anyPinFrom5
    /// Object is an actionable app or window and its window list has at least one entry.
    case objectHasWindows
    /// Object is an app or window, process `.regular`, not this app.
    case objectActionable
    /// As `objectActionable`, and not Finder.
    case objectActionableNotFinder
    /// As `objectActionable`, and the app has a bundle URL.
    case objectHasBundleURL
    /// As `objectActionable`, and window k exists in the open-time list.
    case windowIndex(Int)
    /// As `objectActionable`, and the object is a window (`snapWindow`, docs/19 §9): an app noun has none to move.
    case objectWindow
    /// Always dimmed.
    case never
    /// The fixed app with this bundle id is installed (docs/18 §5; `ShellState.apps`, reported by `appsChanged`).
    case appInstalled(String)
    /// Always live (`openURL`, `openFile`: their target is checked at execution, docs/18 §2).
    case always
    /// docs/19 §4 (D1): item k (1-based, launch order) of the running-apps snapshot exists (`ShellState.running`).
    case runningIndex(Int)
    /// docs/19 §4 (D2): item k (1-based, newest first) of the clipboard list the ring can show exists
    /// (`ShellState.clipCount`: none while history is off or not reported).
    case clipIndex(Int)
    /// docs/19 §4 (D3): item k (1-based, most recent first) of the recent-files snapshot exists (`ShellState.recent`).
    case recentIndex(Int)
    /// A branch's gate (docs/18 §5): live when any of these is, else resolving when any is, else dimmed.
    case gate([LiveRule])
}

public struct Slot: Equatable, Sendable {
    public let id: SlotID
    public let kind: SlotKind
    public let level: Level
    public let sector: Int
    public let compareScope: CompareScope
    public let reversibility: Reversibility
    public let liveWhen: LiveRule
    /// The menu node this slot is (docs/18 §5); empty in the reference tables below.
    public var nodeID: String = ""
    public var label: String? = nil
    /// A leaf's action: what `ShellReducer.action(for:)` fires. nil for branch, empty and disabled nodes.
    public var action: MenuAction? = nil
    /// The node's own `icon` (docs/18 §1). Display only.
    public var icon: MenuIcon? = nil

    /// The root branch that owns this slot's ring (nil at the root).
    public var owner: Branch? { level.branch }

    /// The ring a branch slot opens (the reference tables; the reducer opens `level.path + [sector]`).
    public var opens: Branch? {
        switch id {
        case .apps: return .apps
        case .windows: return .windows
        case .more: return .more
        default: return nil
        }
    }
}

public enum Liveness: String, Codable, Sendable {
    case live
    case dimmed
    /// Dimmed because object resolution has not returned yet (11 §4.4). Inert, like dimmed.
    case resolving
}

public enum SlotMap {
    static let finderBundleID = "com.apple.finder"

    private static func leaf(_ id: SlotID, _ level: Level, _ sector: Int, _ scope: CompareScope, _ rule: LiveRule,
                             _ rev: Reversibility = .reversible) -> Slot {
        Slot(id: id, kind: .leaf, level: level, sector: sector, compareScope: scope, reversibility: rev, liveWhen: rule)
    }

    private static func branch(_ id: SlotID, _ sector: Int, _ scope: CompareScope, _ rule: LiveRule) -> Slot {
        Slot(id: id, kind: .branch, level: .one, sector: sector, compareScope: scope, reversibility: .reversible, liveWhen: rule)
    }

    // The reference tables: today's map as code. Nothing in the reducer reads them since docs/18 M3 (it reads
    // `ShellState.menu`); the selftest proves `MenuTree.builtin` compiles to them, slot for slot.
    // SPEC NOTE: 11 §4.3 lists "NE, SE, SW, NW | Pinned apps 1–4" without pairing them. Read in the listed order,
    // clockwise from NE: NE = pin 1, SE = pin 2, SW = pin 3, NW = pin 4.
    /// Level 1, indexed by sector.
    public static let level1: [Slot] = [
        branch(.windows, 0, .app, .objectHasWindows),
        leaf(.pin(1), .one, 1, .none, .pin(1)),
        branch(.apps, 2, .none, .anyPinFrom5),
        leaf(.pin(2), .one, 3, .none, .pin(2)),
        leaf(.hide, .one, 4, .app, .objectActionable),
        leaf(.pin(3), .one, 5, .none, .pin(3)),
        branch(.more, 6, .app, .objectActionable),
        leaf(.pin(4), .one, 7, .none, .pin(4)),
    ]

    /// A level-2 ring, indexed by sector. Same eight pad sectors and the same centre as level 1 (11 §4.1 rule 3).
    public static func level2(_ b: Branch) -> [Slot] {
        switch b {
        case .apps:
            // Pins 5–12, clockwise from N (12 §4).
            return (0..<8).map { leaf(.pin(5 + $0), .two(.apps), $0, .none, .pin(5 + $0)) }
        case .windows:
            // Windows 1–8, clockwise from N, creation order (12 §4).
            return (0..<8).map { leaf(.window($0 + 1), .two(.windows), $0, .window, .windowIndex($0 + 1)) }
        case .more:
            return (0..<8).map { s in
                switch s {
                case 0: return leaf(.reveal, .two(.more), 0, .app, .objectHasBundleURL)
                case 4: return leaf(.quit, .two(.more), 4, .app, .objectActionableNotFinder, .irreversible)
                default:
                    return Slot(id: .empty, kind: .empty, level: .two(.more), sector: s, compareScope: .none,
                                reversibility: .reversible, liveWhen: .never)
                }
            }
        default:
            // The built-in menu has no other branch.
            return []
        }
    }

    /// How many windows N's ring can show (12 §2 step 10 "first 8 kept"). Read from the ring, not written as 8, so a
    /// later configurable branch size (D12) changes one place.
    public static let windowSlots = level2(.windows).count

    /// The ring at `level` of `menu`, indexed by sector. Total: a level the menu does not have has no slots.
    public static func ring(_ level: Level, menu: CompiledMenu = .builtin) -> [Slot] {
        menu.ring(level.path).map { slot($0, level) }
    }

    /// Total: a sector outside the ring (or a level the menu does not have) is an empty slot that is never live.
    public static func slot(sector: Int, level: Level, menu: CompiledMenu = .builtin) -> Slot {
        let r = menu.ring(level.path)
        guard r.indices.contains(sector) else {
            return Slot(id: .empty, kind: .empty, level: level, sector: sector, compareScope: .none, reversibility: .reversible,
                        liveWhen: .never)
        }
        return slot(r[sector], level)
    }

    static func slot(_ n: CompiledNode, _ level: Level) -> Slot {
        Slot(id: slotID(n), kind: n.kind, level: level, sector: n.sector, compareScope: n.compareScope,
             reversibility: n.reversibility, liveWhen: n.live.count == 1 ? n.live[0] : .gate(n.live), nodeID: n.id,
             label: n.label, action: n.action, icon: n.icon)
    }

    /// The id the HUD and the log name a node by, read off its action (docs/18 §5). SPEC NOTE: a branch is named by the
    /// built-in id it carries ("windows", "apps"); any other branch is `.more`, the generic one. A disabled node is
    /// `.empty`. Display and log only: nothing decides on it.
    static func slotID(_ n: CompiledNode) -> SlotID {
        switch n.action {
        case .openApp(let k)?: return .pin(k)
        case .raiseWindow(let k)?: return .window(k)
        case .hide?: return .hide
        case .reveal?: return .reveal
        case .quit?: return .quit
        case .openFixedApp?, .openRunning?, .appCommand?: return .app
        case .copyClip(let k)?: return .clip(k)
        // docs/19 §9: shares the window id; its own symbol is `MenuAction.symbol` (so are the next three).
        case .snapWindow?: return .windows
        case .openSet?: return .apps
        case .screenshotArea?, .shelf?: return .file
        case .back?: return .app
        case .openURL?: return .url
        case .openFile?, .openRecent?: return .file   // D3: the HUD's generic document symbol (19 §4)
        case .unsupported?, nil:
            guard n.kind == .branch, n.disabled == nil else { return .empty }
            switch n.id {
            case "windows": return .windows
            case "apps": return .apps
            default: return .more
            }
        }
    }

    public static var all: [Slot] { level1 + Branch.allCases.flatMap(level2) }

    /// Structural checks, run at startup and by the selftest. Empty = valid. 12 §3: irreversible implies level 2.
    public static func validate() -> [String] {
        var problems: [String] = []
        for level in [Level.one] + Branch.allCases.map(Level.two) {
            let r = ring(level)
            if r.count != 8 { problems.append("\(level) has \(r.count) slots, not 8") }
            for (i, s) in r.enumerated() where s.sector != i || s.level != level {
                problems.append("\(s.id) sits at sector \(s.sector) level \(s.level), indexed \(i) at \(level)")
            }
        }
        for s in all {
            if s.reversibility == .irreversible && s.level == .one { problems.append("\(s.id) is irreversible at level 1") }
            if s.kind == .branch && (s.level != .one || s.opens == nil) { problems.append("\(s.id): branch off level 1") }
            if s.kind == .branch, let b = s.opens, b.ownerSector != s.sector { problems.append("\(s.id): owner sector mismatch") }
        }
        return problems
    }

    // MARK: Live or dimmed (12 §4)

    /// The object facts a slot needs, or nil when the object is not actionable (empty, unreadable, own panel,
    /// non-regular process). 12 §8: S, W and N dim when the pid is our own.
    public struct Actionable: Equatable, Sendable {
        public let app: AppRef
        public let object: ObjectSnapshot
    }

    public static func actionable(_ r: Resolution) -> Actionable? {
        guard case .resolved(let o) = r, o.noun == .app || o.noun == .window, let app = o.app,
              app.isRegular, !app.isOwnProcess else { return nil }
        return Actionable(app: app, object: o)
    }

    /// `apps`: the fixed apps the menu names (`ShellState.apps`); a caller without them sees every fixed app dimmed.
    /// `running`: the running-apps snapshot (`ShellState.running`); a caller without it sees every running slot dimmed.
    /// `clips`: how many clipboard items the ring can show (`ShellState.clipCount`); without it every clipboard slot is dimmed.
    /// `recent`: how many recent files the snapshot holds (`ShellState.recent`); without it every recent slot is dimmed.
    public static func liveness(_ slot: Slot, pins: Pins, resolution: Resolution, apps: [String: PinEntry] = [:],
                                running: [String] = [], clips: Int = 0, recent: Int = 0) -> Liveness {
        liveness(slot.liveWhen, pins: pins, resolution: resolution, apps: apps, running: running, clips: clips, recent: recent)
    }

    public static func liveness(_ rule: LiveRule, pins: Pins, resolution: Resolution, apps: [String: PinEntry] = [:],
                                running: [String] = [], clips: Int = 0, recent: Int = 0) -> Liveness {
        func objectRule(_ ok: (AppRef, ObjectSnapshot) -> Bool) -> Liveness {
            if case .resolving = resolution { return .resolving }
            guard let a = actionable(resolution) else { return .dimmed }
            return ok(a.app, a.object) ? .live : .dimmed
        }
        switch rule {
        case .never:
            return .dimmed
        case .always:
            return .live
        case .appInstalled(let id):
            return apps[id]?.installed == true ? .live : .dimmed
        case .runningIndex(let k):
            return k >= 1 && k <= running.count ? .live : .dimmed
        case .clipIndex(let k):
            return k >= 1 && k <= clips ? .live : .dimmed
        case .recentIndex(let k):
            return k >= 1 && k <= recent ? .live : .dimmed
        case .pin(let k):
            return pins.entry(k)?.installed == true ? .live : .dimmed
        case .anyPinFrom5:
            return (5...12).contains { pins.entry($0)?.installed == true } ? .live : .dimmed
        case .objectActionable:
            return objectRule { _, _ in true }
        case .objectHasWindows:
            return objectRule { _, o in !o.windows.isEmpty }
        case .objectActionableNotFinder:
            return objectRule { app, _ in app.bundleID != finderBundleID }
        case .objectHasBundleURL:
            return objectRule { app, _ in app.bundleURL != nil }
        case .windowIndex(let k):
            return objectRule { _, o in k >= 1 && k <= min(o.windows.count, windowSlots) }
        case .objectWindow:
            return objectRule { _, o in o.noun == .window && o.window != nil }
        case .gate(let rules):
            var resolving = false
            for r in rules {
                switch liveness(r, pins: pins, resolution: resolution, apps: apps, running: running, clips: clips, recent: recent) {
                case .live: return .live
                case .resolving: resolving = true
                case .dimmed: break
                }
            }
            return resolving ? .resolving : .dimmed
        }
    }
}

// ShellCore — what the ring shows, as plain data (slices 3 and 4): for each sector its slot, title, live or
// dimmed, and whether it is lit; the hub caption; the preview dot. Derived from ShellState plus the pin display
// names, so the HUD holds no state of its own (13 §6) and replays can check it.
//
// "What is lit is what fires" (11 §3.4) is one fact here: the lit sector is the reducer's own `preview.sector`,
// the same value `ShellReducer` fires on a click while a preview shows.

public struct SlotView: Equatable, Sendable {
    public let sector: Int
    public let slot: SlotID
    public let title: String
    public let liveness: Liveness
    /// Accent fill: the preview is on this sector and the slot is live.
    public let lit: Bool
    /// Lit, and the finger has been down `Timing.holdCommit`: lifting it now fires this slot (hold and release, owner
    /// ruling 2026-11-15). The HUD's "fires on release" cue.
    public let armed: Bool
    /// Pin number 1–12 for a pin slot that has a pin (the HUD draws its icon); nil otherwise.
    public let pin: Int?
    /// 15 §4 running dot.
    public let running: Bool
}

/// What else the HUD needs to draw a slot. Beside `SlotView`, not in it: the M3 trace hashes a SlotView's printed form.
public struct SlotFace: Equatable, Sendable {
    /// docs/19 §4: the id of the recent file on this slot. The HUD finds its name by it (`RecentNames`); two lists whose
    /// titles read the same ("Recent 1") still differ here, so the ring redraws.
    public let recent: UInt64?
    /// The node has a label of its own, which a file's name never replaces.
    public let labelled: Bool
    /// The SF Symbol the node names itself: it wins over every other icon, if macOS has it. nil on an irreversible node (Quit):
    /// a menu someone shares must not be able to dress it as something else.
    public let icon: String?
    /// The SF Symbol of what the slot does (`MenuAction.symbol`); nil: the slot id's own.
    public let symbol: String?
    /// An app command's shortcut, drawn where the icon would be.
    public let key: String

    public init(recent: UInt64?, labelled: Bool, icon: String? = nil, symbol: String? = nil, key: String = "") {
        self.recent = recent; self.labelled = labelled; self.icon = icon; self.symbol = symbol; self.key = key
    }
}

/// docs/11 §15: the open menu dial, an inner circle of whole menus. nil until the pair engages.
public struct DialView: Equatable, Sendable {
    /// `Wheel.menus`: place k is k * 360 / n degrees clockwise from the top.
    public let menus: [String]
    /// The one a release opens.
    public let index: Int

    public var name: String { DialView.title(menus[index]) }

    /// A menu's name as people read it: names in the file are [a-z0-9-] only, and `default` says nothing to anyone.
    public static func title(_ menu: String) -> String {
        guard menu != "default" else { return "Everywhere" }
        let words = menu.replacing("-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    init?(_ s: ShellState) {
        guard let h = s.hud, let i = h.wheel?.index else { return nil }
        menus = Wheel.menus(s.menuSet, current: h.menuKey, app: s.appMenu != nil)
        guard menus.indices.contains(i) else { return nil }
        index = i
    }
}

/// shortcut: the HUD (UI-owned) still reads a ring as `.one` or `.two(.apps / .windows / .more)` for its caption
/// prefix. A ring under a root branch with a built-in id reads as that branch; the root, and a ring under any other
/// branch, read `.one`. Upgrade when the HUD reads the menu path (the owner's visual pass; docs/18 §0 UI note, docs/17).
public enum RingLevel: Equatable, Sendable {
    case one
    case two(RingBranch)
}

public enum RingBranch: Equatable, Sendable {
    case apps, windows, more
}

public struct RingModel: Equatable, Sendable {
    public let level: RingLevel
    public let slots: [SlotView]
    /// One per slot, in the same order.
    public let faces: [SlotFace]
    public let caption: String
    /// The preview dot (11 §3.4), degrees clockwise from north; nil with no preview.
    public let dotDegrees: Double?
    /// The finger dot of the pad mirror: where the previewing finger is, as fractions of the pad's width and height
    /// (0...1, origin bottom-left, y up, the pad's own frame). Also shown in the dead zone; nil with no such finger.
    public let dotOnPad: Point?
    /// docs/19 §1: while the finger draws, its ink trail (the track's points, as fractions of the pad like `dotOnPad`).
    /// nil while pointing. Display only.
    public let ink: [Point]?
    /// docs/11 §15: the open menu dial; nil otherwise. No slot is lit then.
    public let dial: DialView?

    public var litSector: Int? { slots.first { $0.lit }?.sector }

    /// nil when the HUD is closed. `pinNames[k-1]` names pin k (display only; ShellCore never decides on it).
    public static func make(_ s: ShellState, pinNames: [String?]) -> RingModel? {
        guard let h = s.hud else { return nil }
        let ring = s.ring(h.level)
        let live = s.slotLiveness
        let preview = h.preview
        func name(_ k: Int) -> String? { k >= 1 && k <= pinNames.count ? pinNames[k - 1] : nil }
        let shown = SlotMap.actionable(h.resolution)?.object.windows ?? []
        let slots: [SlotView] = ring.enumerated().map { i, slot in
            var pin: Int? = nil
            var running = false
            if case .pin(let k) = slot.id, let e = s.pins.entry(k) {
                pin = k
                running = e.running
            }
            if case .openFixedApp(let id)? = slot.action { running = s.apps[id]?.running == true }
            if case .openRunning(let k)? = slot.action { running = s.runningApp(k) != nil }
            // SPEC NOTE: 11 §3.4 does not say whether a dimmed sector lights. The accent means "this fires" (15 §4
            // reserves orange for preview and fired sector), so a dimmed sector under the finger shows the dot only.
            let lit = preview?.sector == i && live[i] == .live
            // D13 (2026-11-14): a held lift fires every live slot, Quit included, so the cue shows on all of them.
            let armed = lit && preview?.held == true
            return SlotView(sector: i, slot: slot.id, title: title(slot, name: name, windows: shown, running: s.running), liveness: live[i],
                            lit: lit, armed: armed, pin: pin, running: running)
        }
        let faces = ring.map { slot -> SlotFace in
            var recent: UInt64? = nil
            if case .openRecent(let k)? = slot.action { recent = s.recentItem(k) }
            var key = ""
            if case .appCommand(_, let k)? = slot.action { key = k }
            // An app's own menus have no icons to show, and one sign for all of them would say nothing: words only.
            let bare = h.menuKey == MenuSet.appKey && slot.kind == .branch
            return SlotFace(recent: recent, labelled: slot.label != nil, icon: slot.reversibility == .irreversible ? nil : slot.icon?.symbol, symbol: bare ? "" : slot.action?.symbol, key: key)
        }
        let c = s.config
        func fraction(_ x: Double, _ y: Double) -> Point {
            Point(x: min(max(x / c.padWidthMM, 0), 1), y: min(max(y / c.padHeightMM, 0), 1))
        }
        let dot = h.finger.map { fraction($0.x, $0.y) }
        let ink = h.stroke.flatMap { $0.drawing ? $0.points.map { fraction($0.x, $0.y) } : nil }
        return RingModel(level: hudLevel(s, h.level), slots: slots, faces: faces, caption: caption(s, h, slots, ring), dotDegrees: preview?.angle,
                         dotOnPad: dot, ink: ink, dial: DialView(s))
    }

    static func hudLevel(_ s: ShellState, _ level: Level) -> RingLevel {
        guard let root = level.path.first else { return .one }
        switch SlotMap.slot(sector: root, level: .one, menu: s.menu).nodeID {
        case "apps": return .two(.apps)
        case "windows": return .two(.windows)
        case "more": return .two(.more)
        default: return .one
        }
    }

    /// Slot titles: the node's label (docs/18 §1); without one, pins by app name, verbs by name, a branch by its node id;
    /// a branch with "▸" (11 §4.3).
    /// SPEC NOTE (slice 5): a window slot shows its window's title, else "Window k". S7 F8 (docs/16 §9) asks for two
    /// lines of 14 characters truncated in the middle; that is a visual change left to slice 6. Here the HUD's
    /// existing one-line label truncates it. The slot's position is still creation order, never the title.
    static func title(_ slot: Slot, name: (Int) -> String?, windows: [WindowRef] = [], running: [String] = []) -> String {
        if slot.kind == .branch { return (slot.label ?? slot.nodeID) + " ▸" }
        if let l = slot.label { return l }
        switch slot.id {
        case .window(let k) where k >= 1 && k <= windows.count && !windows[k - 1].title.isEmpty:
            return windows[k - 1].title
        case .pin(let k): return name(k) ?? ""
        case .hide: return "Hide"
        case .window(let k): return "Window \(k)"
        case .quit: return "Quit"
        case .reveal: return "Reveal"
        // SPEC NOTE (M5): §1 gives an unlabelled app node the app's name; `apps` carries no display name yet, so a fixed
        // app without a label shows its bundle id's last part ("Safari"). Display only.
        // docs/19 §4: a running slot likewise, from the open's snapshot; past its end, empty (dimmed, inert).
        case .app:
            switch slot.action {
            case .openFixedApp(let id)?: return String(id.split(separator: ".").last ?? "")
            case .openRunning(let k)? where k >= 1 && k <= running.count: return String(running[k - 1].split(separator: ".").last ?? "")
            case .back(let k)?: return k.title   // docs/19 §9: "Back", "Unhide", "Reopen", never an app's name
            default: return ""
            }
        // docs/19 C5: a clipboard slot always carries its row's label (above).
        case .clip: return ""
        case .url: return "Open URL"
        // docs/19 §4 (D3): a recent slot is generic here: the file's name is the HUD's alone (`RecentNames`, by
        // `SlotFace.recent`) and never enters this model. One with no item is already an empty slot (ShellState.slot).
        case .file:
            // docs/19 §9: a screenshot leaf shares the document symbol; its title names where the image goes.
            if case .screenshotArea(let to)? = slot.action { return ScreenshotTo(rawValue: to)?.title ?? "" }
            if slot.action == .shelf { return "Shelf" }
            guard case .openRecent(let k)? = slot.action else { return "Open File" }
            return "Recent \(k)"
        // docs/19 §9: a snap leaf carries the windows symbol and its place's name ("Left half").
        case .windows:
            guard case .snapWindow(let to)? = slot.action else { return "" }
            return SnapPlace(rawValue: to)?.title ?? ""
        // docs/19 §9: an unlabelled set is "Set", never an item's name (a labelled one took its label above).
        case .apps:
            guard case .openSet? = slot.action else { return "" }
            return "Set"
        // Branch ids belong to branch nodes (titled above); empty and disabled nodes have no title.
        case .more, .empty: return ""
        }
    }

    // 15 §3: the hub names the object under the cursor, "Desktop" for empty space, or "unreadable" (also when the
    // 150 ms resolution deadline passed, 11 §4.4). While resolving it stays blank (11 §4.4: it reads "unreadable" only
    // at the deadline). SPEC NOTE: the lit live slot (what a click fires) still takes precedence, then the Dock
    // problem, then the ring below the root, by its branch's label; on a ring of windows with more windows than it shows
    // it reads "k of n" (11 §4.3), k = the windows this ring shows (docs/18 §5: its own window count; 8 by default).
    // SPEC NOTE: 11 §7 truncates the hub caption at 12 characters; 15 §3's fixed caption "Dock unreadable" has 15.
    // Reading used: names (apps, objects) are truncated; the fixed captions of 15 §3 are shown whole.
    static func caption(_ s: ShellState, _ h: OpenHUD, _ slots: [SlotView], _ ring: [Slot]) -> String {
        let limit = RingGeometry.hubCaptionLimit
        // docs/11 §15: while the dial is open (nothing is lit then), the hub says that a release opens a menu, and which.
        if let d = DialView(s) { return "Menu: " + truncate(d.name, 24) }
        if let lit = slots.first(where: { $0.lit }), !lit.title.isEmpty {
            return truncate(lit.title.hasSuffix(" ▸") ? String(lit.title.dropLast(2)) : lit.title, limit)
        }
        // docs/19 C2: the clipboard ring names itself; C5: with history off it says so (docs/19 §2), every slot inert.
        if h.level == .clipboard { return s.clips?.on == false ? "Clipboard history is off" : "Clipboard" }
        if s.dockUnreadable { return "Dock unreadable" }
        guard let last = h.level.path.last else {
            switch s.hub {
            case .object(let name, _): return truncate(name, limit)
            case .desktop: return "Desktop"
            case .unreadable: return "unreadable"
            case .none, .resolving: return ""
            }
        }
        let windowNodes = ring.filter { if case .raiseWindow? = $0.action { return true } else { return false } }.count
        if windowNodes > 0, let o = SlotMap.actionable(h.resolution)?.object {
            let shown = min(o.windows.count, windowNodes)
            if o.windowTotal > shown { return "\(shown) of \(o.windowTotal)" }
        }
        let opener = SlotMap.slot(sector: last, level: Level(path: h.level.path.dropLast()), menu: s.menu)
        return truncate(opener.label ?? opener.nodeID, limit)
    }

    /// 11 §7: 12 characters, then truncation.
    public static func truncate(_ s: String, _ limit: Int) -> String {
        guard s.count > limit, limit > 1 else { return s }
        return String(s.prefix(limit - 1)) + "…"
    }
}

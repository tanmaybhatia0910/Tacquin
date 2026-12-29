// ShellCore — window snapping (owner request 2026-11-21, docs/19 §9): the closed list of places, the 8-ring compass, the
// geometry and the restore memory. PURE. Every rect is in AX space (CG global: origin top-left of the primary display,
// y down, points), the space AX reads and sets; Platform flips AppKit's screens into it once (`flip`) and sets what
// `plan` returns (Platform/Apps/WindowList.snap).

/// `{"type":"snapWindow","to":"<place>"}`: the raw values are the file's words, and the log's `to` code.
public enum SnapPlace: String, CaseIterable, Codable, Sendable {
    case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight, maximize, center, restore, nextDisplay, previousDisplay

    /// `"ring": {"source": "snap", "count": 8, "start": 1}`: slot i of an 8-ring points this way (RingLayout at N = 8 is
    /// PadMap: 0 N, 1 NE, 2 E ... 7 NW, under both pad maps), so the slot that points left snaps left.
    public static let compass: [SnapPlace] = [.top, .topRight, .right, .bottomRight, .bottom, .bottomLeft, .left, .topLeft]

    /// An unlabelled node's title (HUD and config app); at most 12 characters, the hub's caption limit.
    public var title: String {
        switch self {
        case .left: return "Left half"
        case .right: return "Right half"
        case .top: return "Top half"
        case .bottom: return "Bottom half"
        case .topLeft: return "Top left"
        case .topRight: return "Top right"
        case .bottomLeft: return "Bottom left"
        case .bottomRight: return "Bottom right"
        case .maximize: return "Maximize"
        case .center: return "Center"
        case .restore: return "Restore"
        case .nextDisplay: return "Next display"
        case .previousDisplay: return "Prev display"
        }
    }
}

public enum SnapGeometry {
    /// One display: its frame and its visible frame (menu bar and Dock left out), both in AX space.
    public struct Screen: Equatable, Sendable {
        public var frame: Rect
        public var visible: Rect
        public init(frame: Rect, visible: Rect) { self.frame = frame; self.visible = visible }
    }

    /// Why a snap does nothing, as fixed codes (the log's `why`; never a name). Platform adds its own four.
    public static let refusals: Set<String> = ["no_screen", "nothing_to_restore", "one_display", "too_small",
                                               "full_screen", "minimized", "not_movable", "not_standard"]

    /// AppKit global (origin bottom-left of the primary screen, y up) to AX space, and back: the flip is its own inverse.
    /// `primaryHeight` is `NSScreen.screens[0].frame.height`, never `NSScreen.main` (docs/12 §2 step 2).
    public static func flip(_ r: Rect, primaryHeight h: Double) -> Rect {
        Rect(x: r.x, y: h - r.y - r.height, width: r.width, height: r.height)
    }

    /// The whole-point edges inside `vf` (outer edges rounded inward) and its midlines (rounded down). Every place is
    /// cut from these, so halves and quarters share edges exactly: no gap, no overlap, and they sum to the edges' box.
    static func edges(_ vf: Rect) -> (x0: Double, xm: Double, x1: Double, y0: Double, ym: Double, y1: Double) {
        let x0 = vf.minX.rounded(.up), x1 = vf.maxX.rounded(.down), y0 = vf.minY.rounded(.up), y1 = vf.maxY.rounded(.down)
        return (x0, ((x0 + x1) / 2).rounded(.down), x1, y0, ((y0 + y1) / 2).rounded(.down), y1)
    }

    /// A place's frame in the visible frame `vf`: halves, quarters, the whole (maximize), or `w`'s own size centred
    /// (shrunk to fit). nil for restore and the display moves: they are not a region of one screen.
    public static func frame(for place: SnapPlace, window w: Rect, in vf: Rect) -> Rect? {
        let e = edges(vf)
        func r(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Rect { Rect(x: a, y: c, width: b - a, height: d - c) }
        switch place {
        case .left: return r(e.x0, e.xm, e.y0, e.y1)
        case .right: return r(e.xm, e.x1, e.y0, e.y1)
        case .top: return r(e.x0, e.x1, e.y0, e.ym)
        case .bottom: return r(e.x0, e.x1, e.ym, e.y1)
        case .topLeft: return r(e.x0, e.xm, e.y0, e.ym)
        case .topRight: return r(e.xm, e.x1, e.y0, e.ym)
        case .bottomLeft: return r(e.x0, e.xm, e.ym, e.y1)
        case .bottomRight: return r(e.xm, e.x1, e.ym, e.y1)
        case .maximize: return r(e.x0, e.x1, e.y0, e.y1)
        case .center:
            let cw = min(w.width, e.x1 - e.x0), ch = min(w.height, e.y1 - e.y0)
            return Rect(x: e.x0 + ((e.x1 - e.x0 - cw) / 2).rounded(.down), y: e.y0 + ((e.y1 - e.y0 - ch) / 2).rounded(.down),
                        width: cw, height: ch)
        case .restore, .nextDisplay, .previousDisplay: return nil
        }
    }

    /// The display whose frame holds the window's centre (half-open edges: a centre on a shared edge has exactly one).
    public static func screen(of w: Rect, in screens: [Screen]) -> Int? {
        let cx = w.x + w.width / 2, cy = w.y + w.height / 2
        return screens.firstIndex { cx >= $0.frame.minX && cx < $0.frame.maxX && cy >= $0.frame.minY && cy < $0.frame.maxY }
    }

    /// The stable order next and previous display walk (wrapping): left to right, then top to bottom.
    public static func order(_ screens: [Screen]) -> [Int] {
        screens.indices.sorted { a, b in
            (screens[a].frame.minX, screens[a].frame.minY, a) < (screens[b].frame.minX, screens[b].frame.minY, b)
        }
    }

    /// `w` at the same relative place and proportions in `to` as it has in `from`, in whole points, inside `to`.
    public static func carry(_ w: Rect, from a: Rect, to b: Rect) -> Rect {
        guard a.width > 0, a.height > 0 else { return clamp(w, in: b, shrink: true) }
        let sx = b.width / a.width, sy = b.height / a.height
        return clamp(Rect(x: b.minX + ((w.x - a.minX) * sx).rounded(), y: b.minY + ((w.y - a.minY) * sy).rounded(),
                          width: (w.width * sx).rounded(), height: (w.height * sy).rounded()), in: b, shrink: true)
    }

    /// `r` moved inside `vf`'s whole-point edges (and, with `shrink`, made no larger than them). A window larger than
    /// the edges keeps its size and sits at the left (top) edge.
    static func clamp(_ r: Rect, in vf: Rect, shrink: Bool) -> Rect {
        let e = edges(vf)
        let w = shrink ? min(r.width, e.x1 - e.x0) : r.width, h = shrink ? min(r.height, e.y1 - e.y0) : r.height
        return Rect(x: max(e.x0, min(r.x, e.x1 - w)), y: max(e.y0, min(r.y, e.y1 - h)), width: w, height: h)
    }

    /// Where a window that did not take the target's size belongs: its actual size at the target's origin, moved inside
    /// the visible frame of the screen holding the target's centre (an app with a minimum size would spill off it). A
    /// window that took the size (within 1 pt) stays at the target, so a restore is never moved.
    public static func settle(_ target: Rect, actual: Rect, screens: [Screen]) -> Rect {
        guard abs(actual.width - target.width) > 1 || abs(actual.height - target.height) > 1,
              let i = screen(of: target, in: screens) else { return target }
        return clamp(Rect(x: target.x, y: target.y, width: actual.width, height: actual.height), in: screens[i].visible, shrink: false)
    }

    public enum Plan: Equatable, Sendable {
        case frame(Rect)
        /// One of `refusals`.
        case refused(String)
    }

    /// The frame `place` puts window `w` at, or why not. `remembered`: its frame from before Tacquin's snaps (restore).
    /// `resizable`: its size can be set; otherwise it only moves, its size kept and its origin at the target's,
    /// inside the visible frame.
    public static func plan(_ place: SnapPlace, window w: Rect, screens: [Screen], remembered: Rect?, resizable: Bool) -> Plan {
        guard let i = screen(of: w, in: screens) else { return .refused("no_screen") }
        var dest = screens[i].visible
        let target: Rect
        switch place {
        case .restore:
            // Put back as it was, unclamped: Tacquin moved it, this undoes that.
            guard let r = remembered else { return .refused("nothing_to_restore") }
            // Its old display may be unplugged since: a frame on no screen would strand the window, so refuse it.
            guard screen(of: r, in: screens) != nil else { return .refused("no_screen") }
            return .frame(resizable ? r : Rect(x: r.x, y: r.y, width: w.width, height: w.height))
        case .nextDisplay, .previousDisplay:
            let o = order(screens)
            guard o.count > 1, let at = o.firstIndex(of: i) else { return .refused("one_display") }
            dest = screens[o[(at + (place == .nextDisplay ? 1 : o.count - 1)) % o.count]].visible
            target = carry(w, from: screens[i].visible, to: dest)
        default:
            target = frame(for: place, window: w, in: dest) ?? w
        }
        guard target.width >= 1, target.height >= 1 else { return .refused("too_small") }
        return .frame(resizable ? target : clamp(Rect(x: target.x, y: target.y, width: w.width, height: w.height), in: dest, shrink: false))
    }
}

/// Restore's memory: each window's frame from before Tacquin snapped it, the newest `capacity` windows, in memory only
/// (never written anywhere; gone when Tacquin quits).
public struct SnapMemory: Equatable, Sendable {
    public static let capacity = 32

    /// A window: its app's pid and its `CGWindowID`. shortcut: a window with no id (the `_AXUIElementGetWindow` symbol
    /// missing) is not remembered, so restore refuses it; key by the AX element's CFHash + CFEqual if that ever happens.
    public struct Key: Hashable, Sendable {
        public var pid: Int32
        public var window: UInt32
        public init(pid: Int32, window: UInt32) { self.pid = pid; self.window = window }
    }

    struct Entry: Equatable, Sendable {
        var key: Key
        var restore: Rect
        var placed: Rect
    }

    /// Oldest first.
    var entries: [Entry] = []
    public init() {}

    public var count: Int { entries.count }

    public func restore(_ k: Key) -> Rect? { entries.last { $0.key == k }?.restore }

    /// A snap moved window `k` from `before` to `after`. A window still where Tacquin last put it keeps its first frame
    /// (left, then top, then restore returns to the frame before the left); one moved by hand since starts over.
    public mutating func snapped(_ k: Key, from before: Rect, to after: Rect) {
        let old = entries.firstIndex { $0.key == k }
        let kept = old.flatMap { SnapMemory.near(entries[$0].placed, before) ? entries[$0].restore : nil }
        if let old { entries.remove(at: old) }
        entries.append(Entry(key: k, restore: kept ?? before, placed: after))
        if entries.count > SnapMemory.capacity { entries.removeFirst(entries.count - SnapMemory.capacity) }
    }

    /// After a restore: the window is back, nothing more to undo.
    public mutating func forget(_ k: Key) { entries.removeAll { $0.key == k } }

    /// Within 2 pt on every edge (as `WindowRef.matches`).
    static func near(_ a: Rect, _ b: Rect) -> Bool {
        abs(a.x - b.x) <= 2 && abs(a.y - b.y) <= 2 && abs(a.width - b.width) <= 2 && abs(a.height - b.height) <= 2
    }
}

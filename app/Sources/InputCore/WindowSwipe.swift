// InputCore — window swipes (owner, 2026-12-27): a quick two-finger swipe, ring closed, read when both fingers lift. Runs on the
// Touch thread, once per frame: PURE, no allocation, no clock of its own. It only names a place; App asks whether the pointer is
// on a window's title bar (`onTitleBar`) and does nothing anywhere else, so an ordinary scroll stays a scroll.
import ShellCore
import TapCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

public struct WindowSwipe: Equatable, Sendable {
    // shortcut: every threshold here is untuned (no recording of a title-bar swipe), retune from use
    /// The pair travels at least this far (mm), each finger at least `share` of it ...
    public static let travelMM: Float = 10
    public static let share: Float = 0.5
    /// ... from the first finger's landing to the last one's lift within this long: not a long scroll.
    /// (0.6 s and 14 mm let none of the owner's swipes through, 2026-12-28.)
    public static let seconds = 1.0
    /// The strip at the top of a window that counts as its title bar, in points: one with a toolbar is about 52, a plain one 28.
    /// In the plain one's part the swipe is the window's even where the app draws its own (VS Code, Slack: all one web page).
    public static let titleBar = 52.0, plainBar = 28.0

    /// What is under the pointer, as far as a swipe there could mean something to the app.
    public enum Under: Equatable, Sendable { case nothing, tabs, scroller, unread }

    private enum Phase: Equatable { case idle, one, two, lifting, spent }   // spent: waits for an empty pad
    private var phase = Phase.idle
    private var began = 0.0
    private var ids: (Int32, Int32) = (-1, -1)
    private var from: (Float, Float, Float, Float) = (0, 0, 0, 0)           // each finger's landing: ax, ay, bx, by
    private var to: (Float, Float, Float, Float) = (0, 0, 0, 0)

    public init() {}

    public static func == (a: WindowSwipe, b: WindowSwipe) -> Bool { a.phase == b.phase && a.ids == b.ids && a.from == b.from && a.to == b.to }

    /// One frame. `armed`: the ring is closed and the tool is on; false drops the swipe until every finger has lifted.
    public mutating func feed(_ f: Frame, armed: Bool) -> SnapPlace? {
        var down = 0, a = -1, b = -1
        for i in 0..<f.count {
            guard f[i].down else { continue }
            down += 1
            if a < 0 { a = i } else if b < 0 { b = i }
        }
        if f.overflow { phase = .spent; return nil }
        if down == 0 {
            defer { phase = .idle }
            return (phase == .two || phase == .lifting) && armed && f.timestamp - began <= Self.seconds ? place : nil
        }
        guard armed, down <= 2, phase != .spent else { phase = .spent; return nil }
        if phase == .idle { began = f.timestamp; phase = .one }
        if down == 1 {
            if phase == .two { phase = .lifting }                          // frozen: the last finger's own path does not count
            return nil
        }
        let p = f[a], q = f[b]
        guard phase != .lifting, p.xMM.isFinite, p.yMM.isFinite, q.xMM.isFinite, q.yMM.isFinite else { phase = .spent; return nil }
        if phase == .one {
            phase = .two
            ids = (p.id, q.id)
            from = (p.xMM, p.yMM, q.xMM, q.yMM)
        }
        if (p.id, q.id) == ids { to = (p.xMM, p.yMM, q.xMM, q.yMM) } else if (q.id, p.id) == ids { to = (q.xMM, q.yMM, p.xMM, p.yMM) } else { phase = .spent }
        return nil
    }

    /// Left, right, up: full screen; down: as it was; diagonals: that quarter.
    private var place: SnapPlace? {
        let ax = to.0 - from.0, ay = to.1 - from.1, bx = to.2 - from.2, by = to.3 - from.3
        let x = (ax + bx) / 2, y = (ay + by) / 2, d = (x * x + y * y).squareRoot()
        guard d >= Self.travelMM, d < 1000 else { return nil }
        // Each finger's travel along the pair's own way: a pinch or a twist has one that goes against it.
        guard (ax * x + ay * y) / d >= Self.share * d, (bx * x + by * y) / d >= Self.share * d else { return nil }
        let eighth = Int((atan2(Double(x), Double(y)) / (.pi / 4)).rounded())  // 0 up, clockwise, -4...4
        switch (eighth + 8) % 8 {
        case 0: return .maximize
        case 1: return .topRight
        case 2: return .right
        case 3: return .bottomRight
        case 4: return .restore
        case 5: return .bottomLeft
        case 6: return .left
        default: return .topLeft
        }
    }

    /// Whether `at` is on the title bar of a window with this frame (both in AX space: y down).
    public static func onTitleBar(_ at: Point, _ w: Rect) -> Bool {
        at.x >= w.x && at.x <= w.x + w.width && at.y >= w.y && at.y <= w.y + min(titleBar, w.height)
    }

    /// Whether a swipe to `to` on the title bar is the window's. A row of tabs keeps its sideways scroll.
    public static func takes(_ to: SnapPlace, at: Point, _ w: Rect, over: Under) -> Bool {
        guard onTitleBar(at, w) else { return false }
        switch over {
        case .nothing: return true
        case .tabs: return to != .left && to != .right
        case .scroller, .unread: return at.y <= w.y + plainBar
        }
    }
}

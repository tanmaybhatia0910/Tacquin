// ShellCore — the shelf (owner, 2026-12-29; docs/19 "Tools beside the ring"): files put down on the way, to be taken out together somewhere
// else. PURE: what is on it, what empties it, its words, and where its panel goes. It is a list and nothing more: no file is moved,
// copied, opened or deleted for it. Platform's FileShelf finds the files, HUD/ShelfPanel draws it, App/DropShelf joins them.

public struct ShelfFile: Equatable, Sendable {
    /// macOS's reference to the file itself (its path, on a disk that has none).
    public let id: String
    /// Where it was when last looked at.
    public let path: String
    public init(id: String, path: String) { self.id = id; self.path = path }
}

public struct Shelf: Equatable, Sendable {
    public static let most = 100
    /// What the drag off it allows. Not `.link` or `.generic`, though Finder's has them: WhatsApp turned such a drag away (2026-12-29), and
    /// the shelves that are known to work with it offer these two.
    public static let offers: DropOps = [.copy, .move]
    /// In the order they came, each once.
    public private(set) var files: [ShelfFile] = []
    public init() {}

    /// How many went on it, and how many found no room. One that is on it already is neither.
    public mutating func add(_ new: [ShelfFile]) -> (added: Int, left: Int) {
        var added = 0, left = 0
        for f in new where !files.contains(where: { $0.id == f.id }) {
            if files.count < Shelf.most { files.append(f); added += 1 } else { left += 1 }
        }
        return (added, left)
    }

    /// `now`: what became of each of `seen`; nil for one that is gone. A file put on it since they were looked at stays as it is.
    public mutating func refresh(_ seen: [ShelfFile], _ now: [ShelfFile?]) {
        let found = Dictionary(zip(seen.map(\.id), now)) { a, _ in a }
        let held = files.compactMap { f in found.keys.contains(f.id) ? found[f.id] ?? nil : f }
        files = []
        _ = add(held)
    }

    /// The drag that took `taken` has ended with `op`: none means it was dropped nowhere, so everything stays.
    public mutating func ended(_ op: DropOps, _ taken: [ShelfFile]) {
        if op != [] { files.removeAll { f in taken.contains { $0.id == f.id } } }
    }

    public mutating func clear() { files = [] }

    // MARK: Words

    public static func count(_ n: Int) -> String { n == 1 ? "1 file" : "\(n) files" }
    public static func full(_ left: Int) -> String { "Full: \(left) left out" }
    public static let hint = "The shelf is empty. Drag files, shake, and drop them on Shelf."
    public static let copied = "Copied. Press ⌘V"
    public static let gone = "The files that were on the shelf are gone."
    public static let off = "To use the shelf, switch on Drop ring in Tacquin's menu-bar icon."

    // MARK: Its panel

    static let gap = 26.0

    /// The panel's lower left corner, for a panel that opens at `p`: beside it, never under it, whole on the screen.
    public static func place(width w: Double, height h: Double, at p: Point, in s: Rect) -> Point {
        let right = p.x + gap
        return clamp(right + w <= s.maxX ? right : p.x - gap - w, p.y - h / 2, w, h, s)
    }

    /// The same for one that changes size where it stands: its middle stays.
    public static func turn(_ old: Rect, width w: Double, height h: Double, in s: Rect) -> Point {
        clamp(old.x + (old.width - w) / 2, old.y + (old.height - h) / 2, w, h, s)
    }

    private static func clamp(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ s: Rect) -> Point {
        Point(x: max(s.minX, min(x, s.maxX - w)), y: max(s.minY, min(y, s.maxY - h)))
    }
}

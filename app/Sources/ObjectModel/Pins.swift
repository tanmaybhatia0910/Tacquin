// ObjectModel — the pin part of S3 (docs/12-object-model.md §5; docs/15-scope.md §2 row 4, §3).
// PURE: Foundation only, for file-URL parsing. No preference read, no disk, no workspace: Platform/Apps/DockPins
// reads `persistent-apps` and checks each app; this file decides order, gaps, Finder and "unreadable".
//
// Rules (12 §5, 15 §3):
// - Source: the Dock's `persistent-apps`, in Dock order. Not `persistent-others`, not `recent-apps`.
// - Spacer tiles are skipped. A tile that cannot be read stays in place as a gap: later pins never shift.
// - Finder is pin 1 (12 §5 decision; the owner may overrule, design notes).
// - Only the first 12 count.
// - Missing preference, a value that is not a list, or zero readable tiles: the list is unreadable, every pin slot
//   is dimmed and the hub says so (15 §3). Never guess (13 §13).
import Foundation
import ShellCore

/// One app tile of `persistent-apps`, as read. Every field may be missing.
public struct DockTile: Equatable, Sendable {
    public var bundleID: String?
    /// POSIX path of the app bundle (from `file-data` → `_CFURLString`).
    public var path: String?
    /// `file-label`: the name the Dock shows.
    public var label: String?

    public init(bundleID: String?, path: String?, label: String?) {
        self.bundleID = bundleID; self.path = path; self.label = label
    }

    /// The name to show on the ring: the Dock's own label, else the bundle's file name without `.app`.
    public var displayName: String {
        if let l = label, !l.isEmpty { return l }
        if let p = path {
            var name = (p.hasSuffix("/") ? String(p.dropLast()) : p).split(separator: "/").last.map(String.init) ?? ""
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            if !name.isEmpty { return name }
        }
        return bundleID ?? "?"
    }

    public static let finder = DockTile(bundleID: PinBuilder.finderBundleID, path: PinBuilder.finderPath, label: "Finder")
}

public enum DockList: Equatable, Sendable {
    /// 15 §3 "Dock list unreadable". The reason is for the terminal and the log (no app data in it).
    case unreadable(String)
    /// Dock order with spacers removed. nil = a tile that could not be read, kept in place.
    case tiles([DockTile?])
}

public enum DockParse {
    /// Parses the value of `CFPreferencesCopyAppValue("persistent-apps", "com.apple.dock")`.
    public static func parse(_ value: Any?) -> DockList {
        guard let value else { return .unreadable("persistent-apps is missing") }
        guard let list = value as? [Any] else { return .unreadable("persistent-apps is not a list") }
        var tiles: [DockTile?] = []
        for item in list {
            guard let d = item as? [String: Any] else {
                tiles.append(nil)
                continue
            }
            let type = d["tile-type"] as? String
            // 12 §5: spacer tiles are skipped (spacer-tile, small-spacer-tile, flex-spacer).
            if let type, type.contains("spacer") { continue }
            tiles.append(tile(d, type: type))
        }
        guard tiles.contains(where: { $0 != nil }) else { return .unreadable("no readable app tile in persistent-apps") }
        return .tiles(tiles)
    }

    /// One `persistent-apps` element. nil when it is not an app tile we can read (dimmed in place, never guessed).
    static func tile(_ d: [String: Any], type: String?) -> DockTile? {
        // SPEC NOTE: 12 §5 names only spacer tiles. Any other tile type than `file-tile` (or none) is not guessed at:
        // it becomes a gap, so the pins after it keep their place.
        if let type, type != "file-tile" { return nil }
        guard let td = d["tile-data"] as? [String: Any] else { return nil }
        let bid = (td["bundle-identifier"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let label = td["file-label"] as? String
        var path: String? = nil
        if let fd = td["file-data"] as? [String: Any], let s = fd["_CFURLString"] as? String {
            path = filePath(s, type: (fd["_CFURLStringType"] as? NSNumber)?.intValue ?? (fd["_CFURLStringType"] as? Int))
        }
        guard bid != nil || path != nil else { return nil }
        return DockTile(bundleID: bid, path: path, label: label)
    }

    /// `_CFURLStringType` 15 is a URL string (`file:///Applications/Safari.app/`), 0 a POSIX path.
    static func filePath(_ s: String, type: Int?) -> String? {
        switch type {
        case 0:
            return s.hasPrefix("/") ? s : nil
        case 15, nil:
            guard let u = URL(string: s), u.isFileURL else { return nil }
            let p = u.path
            return p.isEmpty ? nil : p
        default:
            return nil
        }
    }
}

/// A pin as Platform resolved it. Display name and path are for the HUD and the executor's launch path; ShellCore
/// sees only `entry`.
public struct PinInfo: Equatable, Sendable {
    public var bundleID: String
    public var path: String?
    public var name: String
    /// The bundle exists on disk and the workspace knows the bundle id (12 §5).
    public var installed: Bool
    public var running: Bool

    public init(bundleID: String, path: String?, name: String, installed: Bool, running: Bool) {
        self.bundleID = bundleID; self.path = path; self.name = name; self.installed = installed; self.running = running
    }

    public var entry: PinEntry { PinEntry(bundleID: bundleID, installed: installed, running: running) }
}

/// Pins 1–12 as the reducer and the HUD need them.
public struct PinSet: Equatable, Sendable {
    public var pins: Pins
    /// `infos[k-1]` is pin k; nil is a gap (dimmed in place). Empty when unreadable.
    public var infos: [PinInfo?]
    public var unreadableReason: String?

    public init(pins: Pins, infos: [PinInfo?], unreadableReason: String?) {
        self.pins = pins; self.infos = infos; self.unreadableReason = unreadableReason
    }

    public static let unreadable = PinSet(pins: .unreadable, infos: [], unreadableReason: "not read yet")

    public var names: [String?] { infos.map { $0?.name } }
    public var paths: [String?] { infos.map { $0?.path } }

    /// The same pins with their running flags refreshed (RunningApps, 12 §5). Order and gaps never change.
    public func withRunning(_ isRunning: (String) -> Bool) -> PinSet {
        guard case .list = pins else { return self }
        let next = infos.map { i -> PinInfo? in
            guard var i else { return nil }
            i.running = isRunning(i.bundleID)
            return i
        }
        return PinSet(pins: .list(next.map { $0?.entry }), infos: next, unreadableReason: nil)
    }
}

public enum PinBuilder {
    public static let finderBundleID = "com.apple.finder"
    public static let finderPath = "/System/Library/CoreServices/Finder.app"
    /// 15 §3: the first 12 are used.
    public static let limit = 12

    /// Finder first, then the Dock's tiles in order, at most 12. nil when the list is unreadable.
    /// SPEC NOTE: 12 §5 assumes Finder is not in `persistent-apps`. If it is, that tile is dropped, because the Dock
    /// shows Finder once, first: corner 1 and the later pins then still match the icons the owner sees.
    public static func ordered(_ list: DockList) -> [DockTile?]? {
        guard case .tiles(let tiles) = list else { return nil }
        let rest = tiles.filter { $0?.bundleID != finderBundleID }
        return Array(([DockTile.finder] + rest).prefix(limit))
    }

    /// `resolve` is Platform's disk and workspace check; nil = the tile names no app it can identify (a gap).
    public static func build(_ list: DockList, resolve: (DockTile) -> PinInfo?) -> PinSet {
        guard let tiles = ordered(list) else {
            if case .unreadable(let why) = list { return PinSet(pins: .unreadable, infos: [], unreadableReason: why) }
            return .unreadable
        }
        let infos = tiles.map { $0.flatMap(resolve) }
        return PinSet(pins: .list(infos.map { $0?.entry }), infos: infos, unreadableReason: nil)
    }
}

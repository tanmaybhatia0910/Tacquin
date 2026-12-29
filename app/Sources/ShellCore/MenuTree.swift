// ShellCore — the menu file's data model (docs/18 §1-§2, owner ruling O1 in §0): one tree of rings, recursive to any
// depth (the validator bounds it, MenuValidate.swift). Pure Codable values. Since M3 the reducer reads the compiled menu.
// Not in the file, by design: compare scope, reversibility, live rules, timing, geometry (all derived in code, §1).
//
// Decoding: the file's shape (envelope, ids, kinds, labels, icons, rings) must decode or the file is rejected. An
// action never fails the decode: an unknown type, or a known type with a bad or missing field, decodes as
// `.unsupported` and its node loads disabled in place (§3 "Node disabled").

public struct MenuTree: Codable, Equatable, Sendable {
    /// File format version (§3): 1. Since P2 the loader reads 1 or 2 (`MenuFile`; schema 1 migrated, docs/19 §3).
    public var schema: Int
    /// Raised by the writer on each save; logs only.
    public var revision: Int?
    /// Informational.
    public var writer: String?
    /// The root ring.
    public var menu: MenuRing

    public init(schema: Int = 1, revision: Int? = 0, writer: String? = nil, menu: MenuRing) {
        self.schema = schema; self.revision = revision; self.writer = writer; self.menu = menu
    }
}

/// An ordered ring: index 0 straight up, the rest clockwise (§1). Geometry comes from the count alone (§4).
public struct MenuRing: Codable, Equatable, Sendable {
    public var nodes: [MenuNode]
    /// docs/19 §4: a dynamic ring, `{"source": "running", "count": 8, "start": 1}`, in place of `nodes` (never both; then
    /// `nodes` is empty). `MenuSet.expand` turns it into `count` leaves; the schema 1 compile never does, so there it is a
    /// ring of 0 nodes (rejected).
    public var source: MenuSource?
    public init(_ nodes: [MenuNode]) { self.nodes = nodes }
    public init(source: MenuSource) { self.nodes = []; self.source = source }

    private enum CodingKeys: String, CodingKey { case nodes, source, count, start }

    /// No `source`: `nodes` decodes exactly as before D1. With `source`: `count` and `start` are required, all three of
    /// their JSON type, and `nodes` absent; anything else fails the decode (a wrong type for a ring, so the file).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard c.contains(.source) else {
            nodes = try c.decode([MenuNode].self, forKey: .nodes)
            return
        }
        guard !c.contains(.nodes) else {
            throw DecodingError.dataCorruptedError(forKey: .nodes, in: c, debugDescription: "a ring has nodes or source, never both")
        }
        nodes = []
        source = MenuSource(try c.decode(String.self, forKey: .source), count: try c.decode(Int.self, forKey: .count),
                            start: try c.decode(Int.self, forKey: .start))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        guard let s = source else { try c.encode(nodes, forKey: .nodes); return }
        try c.encode(s.name, forKey: .source)
        try c.encode(s.count, forKey: .count)
        try c.encode(s.start, forKey: .start)
    }
}

/// docs/19 §4: "item k of a source" for k = start ... start + count - 1. As the file gives it; `MenuSet.expand` checks it.
public struct MenuSource: Equatable, Sendable {
    /// `dock`, `windows`, `running`, `recent`, `clipboard` or `snap` (the closed list; `snap` is count 8, start 1 only).
    public var name: String
    public var count: Int
    public var start: Int
    public init(_ name: String, count: Int, start: Int) { self.name = name; self.count = count; self.start = start }
}

public struct MenuNode: Codable, Equatable, Sendable {
    /// 1-64 characters of [a-z0-9-], unique in the file (§1); in schema 2, unique within one menu after expansion.
    public var id: String
    /// leaf (has `action`), branch (has `ring`, or in schema 2 `use`), empty: exactly the three `SlotKind`s.
    public var kind: SlotKind
    /// At most 40 characters; absent means the default label (§1).
    public var label: String?
    public var icon: MenuIcon?
    public var action: MenuAction?
    public var ring: MenuRing?
    /// docs/19 §3: a branch's ring by the name of a shared ring (`MenuFile.rings`), instead of `ring`. Placed by
    /// `MenuSet` only (the schema 1 compile reads `ring` alone); a branch left with no ring loads disabled.
    public var use: String?

    public init(id: String, kind: SlotKind, label: String? = nil, icon: MenuIcon? = nil, action: MenuAction? = nil,
                ring: MenuRing? = nil, use: String? = nil) {
        self.id = id; self.kind = kind; self.label = label; self.icon = icon; self.action = action; self.ring = ring
        self.use = use
    }

    public static func leaf(_ id: String, _ action: MenuAction, label: String? = nil) -> MenuNode {
        MenuNode(id: id, kind: .leaf, label: label, action: action)
    }

    public static func branch(_ id: String, label: String? = nil, _ nodes: [MenuNode]) -> MenuNode {
        MenuNode(id: id, kind: .branch, label: label, ring: MenuRing(nodes))
    }

    public static func empty(_ id: String) -> MenuNode { MenuNode(id: id, kind: .empty) }
}

/// `{"symbol":"<SF Symbol name>"}` (§1). No image paths.
public struct MenuIcon: Codable, Equatable, Sendable {
    public var symbol: String
    public init(symbol: String) { self.symbol = symbol }
}

/// The closed verb set (§2), as far as this build can run it. `runShortcut` arrives in M7; until then it decodes as
/// `.unsupported` like any unknown type, so its node loads disabled.
public enum MenuAction: Equatable, Sendable {
    /// `{"type":"openApp","app":{"dock":k}}`: pin k in Dock order (k = 1...12, checked by the validator).
    case openApp(dock: Int)
    /// `{"type":"openApp","app":{"bundleID":"..."}}`: a fixed app (docs/18 §5, slice M5). Fires `Action.openPin`.
    case openFixedApp(bundleID: String)
    /// `{"type":"openApp","app":{"running":k}}` (docs/19 §4, D1): the k-th running app in launch order (k = 1...16,
    /// checked by the validator). Fires `Action.openPin` with the bundle id the open's snapshot shows.
    case openRunning(Int)
    /// `{"type":"openURL","url":"..."}`. Plain only for http and https (M5); any other scheme loads disabled until the
    /// confirmed class (M7).
    case openURL(String)
    /// `{"type":"openFile","path":"/..."}`: a document or folder (§2). Re-checked by type at execution.
    case openFile(path: String)
    /// `{"type":"openFile","recent":k}` (docs/19 §4, D3): the k-th most recently used document (k = 1...16, checked by
    /// the validator; loads disabled unless the Recent files switch is on). Fires `Action.openRecent` with the
    /// id the open's snapshot shows; the path stays in Platform's RecentFiles.
    case openRecent(Int)
    /// `{"type":"raiseWindow","index":k}`: window k of the app under the cursor (k = 1...8, checked by the validator).
    case raiseWindow(index: Int)
    /// `{"type":"copyClip","index":k}` (docs/19 §4, D2): the k-th newest clipboard item (k = 1...15, checked by the
    /// validator). Fires `Action.copyClip` with the id the open's list shows, exactly as the built-in clipboard ring.
    case copyClip(index: Int)
    /// `{"type":"snapWindow","to":"left"}` (owner request 2026-11-21, docs/19 §9): the window under the cursor at open to
    /// a place of `SnapPlace`'s closed list. The word as the file gives it; the validator disables any other in place, in
    /// its own words (so the config app shows them).
    case snapWindow(to: String)
    /// `{"type":"openSet","items":[{"app":"<bundle id>"},{"url":"https://..."},{"path":"/..."}]}` (owner request
    /// 2026-11-21, docs/19 §9): open each item in order. As the file gives it: at most `maxSetItems` + 1 items are read
    /// (a longer list is never built), and the validator checks the count and each item with its single action's rules.
    case openSet([SetItem])
    /// `{"type":"screenshotArea","to":"clipboard"|"file"}` (owner request 2026-11-21, docs/19 §9): the owner draws an
    /// area and it is captured to `to`. The word as the file gives it; the validator disables any other in place.
    case screenshotArea(to: String)
    /// `{"type":"backToApp"}`, `{"type":"unhideLast"}`, `{"type":"reopenLastQuit"}` (owner request 2026-11-21, docs/19
    /// §9): no fields (any other key is ignored, as hide's). Fires `Action.back` with the same kind.
    case back(BackKind)
    /// `{"type":"shelf"}` (owner, 2026-12-29; docs/19 "Tools beside the ring"): no fields. Shows the shelf beside the pointer.
    case shelf
    /// A command of the open app's own menus (AppMenu.swift). Made only by `CompiledMenu.adaptive`: no file can hold one (it reads
    /// as unsupported), since the id means nothing beyond this run.
    case appCommand(id: UInt64, key: String)
    case hide
    case reveal
    case quit
    /// Unknown type, or a known type with a bad or missing field. Never runs.
    case unsupported(type: String)
}

/// One item of an `openSet` (docs/19 §9): an app by bundle id, a URL, or a file or folder, as the file gives it. Prints,
/// reflects and dumps as its kind only, never its value (logs and printed state name no app, URL or path); its JSON
/// keeps the value (it is the owner's menu content, as `openURL`'s URL is).
public enum SetItem: Equatable, Sendable, Codable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    case app(String)
    case url(String)
    case path(String)
    /// Not exactly one of `app`, `url` and `path`, or not a string: the node loads disabled. Encodes as `{}`.
    case invalid

    private enum Key: String, CodingKey { case app, url, path }

    /// Never throws, like `MenuAction`'s decode: anything but one string key is `.invalid`.
    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: Key.self) else { self = .invalid; return }
        let keys = [Key.app, .url, .path].filter(c.contains)
        guard keys.count == 1, let v = try? c.decode(String.self, forKey: keys[0]) else { self = .invalid; return }
        switch keys[0] {
        case .app: self = .app(v)
        case .url: self = .url(v)
        case .path: self = .path(v)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .app(let v): try c.encode(v, forKey: .app)
        case .url(let v): try c.encode(v, forKey: .url)
        case .path(let v): try c.encode(v, forKey: .path)
        case .invalid: break
        }
    }

    public var kind: String {
        switch self {
        case .app: return "app"
        case .url: return "url"
        case .path: return "path"
        case .invalid: return "invalid"
        }
    }
    public var description: String { "<\(kind) item>" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["kind": kind]) }
}

extension MenuAction: Codable {
    private enum Key: String, CodingKey { case type, app, dock, bundleID, running, index, url, path, recent, to, items }

    /// Never throws (see the file header).
    public init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: Key.self), let type = try? c.decode(String.self, forKey: .type) else {
            self = .unsupported(type: "")
            return
        }
        switch type {
        case "openApp":
            // Exactly one of `dock`, `bundleID` and `running`; two, none or a wrong type: unsupported (disabled in place).
            let app = try? c.nestedContainer(keyedBy: Key.self, forKey: .app)
            let keys = app.map { a in [Key.dock, .bundleID, .running].filter { a.contains($0) }.count } ?? 0
            if let app, keys == 1, let k = try? app.decode(Int.self, forKey: .dock) {
                self = .openApp(dock: k)
            } else if let app, keys == 1, let id = try? app.decode(String.self, forKey: .bundleID) {
                self = .openFixedApp(bundleID: id)
            } else if let app, keys == 1, let k = try? app.decode(Int.self, forKey: .running) {
                self = .openRunning(k)
            } else {
                self = .unsupported(type: type)
            }
        case "openURL":
            if let u = try? c.decode(String.self, forKey: .url) { self = .openURL(u) } else { self = .unsupported(type: type) }
        case "openFile":
            // Exactly one of `path` and `recent` (as openApp's keys); both, none or a wrong type: unsupported.
            if c.contains(.path) != c.contains(.recent), let p = try? c.decode(String.self, forKey: .path) {
                self = .openFile(path: p)
            } else if c.contains(.path) != c.contains(.recent), let k = try? c.decode(Int.self, forKey: .recent) {
                self = .openRecent(k)
            } else {
                self = .unsupported(type: type)
            }
        case "raiseWindow":
            if let k = try? c.decode(Int.self, forKey: .index) { self = .raiseWindow(index: k) } else { self = .unsupported(type: type) }
        case "copyClip":
            if let k = try? c.decode(Int.self, forKey: .index) { self = .copyClip(index: k) } else { self = .unsupported(type: type) }
        case "snapWindow":
            if let p = try? c.decode(String.self, forKey: .to) { self = .snapWindow(to: p) } else { self = .unsupported(type: type) }
        case "openSet":
            // Bounded: at most maxSetItems + 1 elements are decoded, so a 10 000-item array builds 9 (the validator then says
            // "over 8"). `items` missing or not an array: unsupported.
            guard var u = try? c.nestedUnkeyedContainer(forKey: .items) else { self = .unsupported(type: type); return }
            var items: [SetItem] = []
            while !u.isAtEnd, items.count <= CompiledMenu.maxSetItems {
                // SetItem's decode never throws; if one ever did, the list would be silently shorter, so refuse it whole.
                guard let item = try? u.decode(SetItem.self) else { self = .unsupported(type: type); return }
                items.append(item)
            }
            self = .openSet(items)
        case "screenshotArea":
            if let p = try? c.decode(String.self, forKey: .to) { self = .screenshotArea(to: p) } else { self = .unsupported(type: type) }
        case "hide": self = .hide
        case "reveal": self = .reveal
        case "quit": self = .quit
        case "shelf": self = .shelf
        default: self = BackKind(rawValue: type).map { .back($0) } ?? .unsupported(type: type)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        switch self {
        case .appCommand: try c.encode("appCommand", forKey: .type)   // decodes as unsupported, always
        case .openApp(let k):
            try c.encode("openApp", forKey: .type)
            var app = c.nestedContainer(keyedBy: Key.self, forKey: .app)
            try app.encode(k, forKey: .dock)
        case .openFixedApp(let id):
            try c.encode("openApp", forKey: .type)
            var app = c.nestedContainer(keyedBy: Key.self, forKey: .app)
            try app.encode(id, forKey: .bundleID)
        case .openRunning(let k):
            try c.encode("openApp", forKey: .type)
            var app = c.nestedContainer(keyedBy: Key.self, forKey: .app)
            try app.encode(k, forKey: .running)
        case .openURL(let u):
            try c.encode("openURL", forKey: .type)
            try c.encode(u, forKey: .url)
        case .openFile(let p):
            try c.encode("openFile", forKey: .type)
            try c.encode(p, forKey: .path)
        case .openRecent(let k):
            try c.encode("openFile", forKey: .type)
            try c.encode(k, forKey: .recent)
        case .raiseWindow(let k):
            try c.encode("raiseWindow", forKey: .type)
            try c.encode(k, forKey: .index)
        case .copyClip(let k):
            try c.encode("copyClip", forKey: .type)
            try c.encode(k, forKey: .index)
        case .snapWindow(let p):
            try c.encode("snapWindow", forKey: .type)
            try c.encode(p, forKey: .to)
        case .openSet(let items):
            try c.encode("openSet", forKey: .type)
            try c.encode(items, forKey: .items)
        case .screenshotArea(let p):
            try c.encode("screenshotArea", forKey: .type)
            try c.encode(p, forKey: .to)
        case .back(let k): try c.encode(k.rawValue, forKey: .type)
        case .hide: try c.encode("hide", forKey: .type)
        case .reveal: try c.encode("reveal", forKey: .type)
        case .quit: try c.encode("quit", forKey: .type)
        case .shelf: try c.encode("shelf", forKey: .type)
        case .unsupported(let t): try c.encode(t, forKey: .type)
        }
    }
}

extension MenuTree {
    /// Today's fixed menu (11 §4.3, `SlotMap.level1/level2`) in the format (§1). Root order N, NE, E, SE, S, SW, W, NW.
    /// Compiled in, so the HUD is never without a menu. The selftest proves it compiles to `SlotMap`, slot for slot.
    public static let builtin = MenuTree(schema: 1, revision: 0, writer: "builtin", menu: MenuRing([
        .branch("windows", label: "Windows", (1...8).map { .leaf("win-\($0)", .raiseWindow(index: $0)) }),
        .leaf("dock-1", .openApp(dock: 1)),
        .branch("apps", label: "Apps", (5...12).map { .leaf("dock-\($0)", .openApp(dock: $0)) }),
        .leaf("dock-2", .openApp(dock: 2)),
        .leaf("hide", .hide, label: "Hide"),
        .leaf("dock-3", .openApp(dock: 3)),
        .branch("more", label: "More", [
            .leaf("reveal", .reveal, label: "Reveal"), .empty("more-1"), .empty("more-2"), .empty("more-3"),
            .leaf("quit", .quit, label: "Quit"), .empty("more-5"), .empty("more-6"), .empty("more-7"),
        ]),
        .leaf("dock-4", .openApp(dock: 4)),
    ]))
}

/// The file's envelope, schema 1 or 2 (docs/19 §3). Schema 1 decodes as a `MenuTree` and is migrated in memory
/// (`migrate1to2`); Tacquin never rewrites the file. Validated and compiled by `MenuSet.compile`.
public struct MenuFile: Codable, Equatable, Sendable {
    /// The newest format this Tacquin reads.
    public static let schema = 2
    public var schema: Int
    public var revision: Int?
    public var writer: String?
    /// Menu name to root ring; `default` is the fallback (absent: the built-in menu).
    public var menus: [String: MenuRing]
    /// Apps to menu names. Resolution does not depend on their order (`MenuSet.menu(for:)`).
    public var apps: [MenuAppRow]
    /// Shared rings by name, placed by a branch's `use`.
    public var rings: [String: MenuRing]
    public var clipboard: MenuClipboard?
    /// The menus on the menu dial, clockwise from the top (`MenuSet.appKey`: the open app's own); nil: Tacquin picks (`Wheel.menus`).
    public var dial: [String]? = nil

    public init(schema: Int = MenuFile.schema, revision: Int? = 0, writer: String? = nil, menus: [String: MenuRing],
                apps: [MenuAppRow] = [], rings: [String: MenuRing] = [:], clipboard: MenuClipboard? = nil) {
        self.schema = schema; self.revision = revision; self.writer = writer; self.menus = menus; self.apps = apps
        self.rings = rings; self.clipboard = clipboard
    }

    /// docs/19 §3: `menus.default` is the old root ring, nothing else. Pure.
    public static func migrate1to2(_ t: MenuTree) -> MenuFile {
        MenuFile(revision: t.revision, writer: t.writer, menus: ["default": t.menu])
    }

    private enum CodingKeys: String, CodingKey { case schema, revision, writer, menus, apps, rings, clipboard, dial }

    /// 1: decoded as a `MenuTree`, then migrated. 2: `menus` required, the rest optional. Any other number decodes with
    /// nothing else, so the compile rejects it by its number (and a loader can say "needs a newer Tacquin").
    /// shortcut: a JSON object naming one menu or ring twice is Foundation's to settle (it fails the decode or keeps one;
    /// the selftest records which); detect it with a raw-key pass if a writer ever emits one (the config app writes from
    /// a dictionary, so it cannot).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let schema = try c.decode(Int.self, forKey: .schema)
        if schema == 1 {
            self = MenuFile.migrate1to2(try MenuTree(from: decoder))
            return
        }
        self.init(schema: schema, revision: nil, menus: [:])
        guard schema == MenuFile.schema else { return }
        revision = try c.decodeIfPresent(Int.self, forKey: .revision)
        writer = try c.decodeIfPresent(String.self, forKey: .writer)
        menus = try c.decode([String: MenuRing].self, forKey: .menus)
        apps = try c.decodeIfPresent([MenuAppRow].self, forKey: .apps) ?? []
        rings = try c.decodeIfPresent([String: MenuRing].self, forKey: .rings) ?? [:]
        clipboard = try c.decodeIfPresent(MenuClipboard.self, forKey: .clipboard)
        dial = try c.decodeIfPresent([String].self, forKey: .dial)
    }
}

/// `{"bundleID": "...", "menu": "name"}` or `{"prefix": "com.vendor.", "menu": "name"}` (docs/19 §3). Exactly one of
/// the two keys; the validator checks it and the alphabets.
public struct MenuAppRow: Codable, Equatable, Sendable {
    public var bundleID: String?
    public var prefix: String?
    public var menu: String
    public init(bundleID: String? = nil, prefix: String? = nil, menu: String) {
        self.bundleID = bundleID; self.prefix = prefix; self.menu = menu
    }
}

/// `clipboard` (docs/19 §3): optional tuning that can only tighten ClipCore's compiled limits. ShellCore checks the
/// shape only; ClipPolicy keeps the lower of each limit (not wired in P1).
public struct MenuClipboard: Codable, Equatable, Sendable {
    public var excludeApps: [String]?
    public var maxItems: Int?
    public var maxAgeHours: Double?
    public init(excludeApps: [String]? = nil, maxItems: Int? = nil, maxAgeHours: Double? = nil) {
        self.excludeApps = excludeApps; self.maxItems = maxItems; self.maxAgeHours = maxAgeHours
    }
}

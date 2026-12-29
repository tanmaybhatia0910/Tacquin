// ShellCore — validates a decoded MenuTree and compiles it to immutable rings (docs/18 §1-§3, §5; owner ruling O1 in
// §0: depth is N levels, so a ring is named by its path). Pure. Since M3 the reducer reads every ring from one
// (`ShellState.menu`).
//
// Two failure grades (§3), positions never shifted:
// - File rejected: schema not 1, a ring of fewer than 2 or more than 8 nodes, depth over `maxDepth`, more than
//   `maxNodes` nodes, a duplicate id, an id or label over its limit. The caller keeps the menu it has.
// - Node disabled (dimmed and inert in place, siblings load): unsupported action, leaf without action, `dock` outside
//   1...12, `index` outside 1...8, a branch without a ring, irreversible on the root ring (§2 rule 1), irreversible
//   overlapping the sector of the branch that opens its ring (§2 rule 2); since M5, a bundle id outside its alphabet, a
//   URL that is not http or https, an openFile path that is not absolute or names a launcher type.
//
// SPEC NOTE: "bad or missing field" (§3 node disabled) is read as the action's fields. A wrong JSON type for an id,
// kind, label, icon or ring fails the decode, and so the file (stricter).
// SPEC NOTE: an id with characters outside [a-z0-9-] rejects the file, like an id over 64 (the id names the node in
// logs; conservative). A label's 40 "characters" are counted as Unicode scalars (stricter than grapheme clusters, and
// it bounds a combining-mark bomb on the render path).
// SPEC NOTE: "a branch whose ring is invalid on its own" (§3 node disabled) is read as a branch with no ring; a ring
// of the wrong size rejects the file (§3 file rejected names it, and M6's acceptance rejects 1 and 9 nodes).
// SPEC NOTE (M5): §2 lists `mailto` as plain. The M5 brief makes http and https the only plain schemes, so every
// other scheme, mailto included, loads disabled until the confirmed class (M7) rules on it (conservative).
// SPEC NOTE (M5): §3 gives the URL 2048 and the path 1024 "characters"; counted as UTF-8 bytes (stricter; PATH_MAX is
// bytes). Over either, the file is rejected (§3 "over any limit"). §3 names no limit for a bundle id: 1-255 of
// [A-Za-z0-9.-_] (Apple's alphabet, plus `_`, which real ids carry), else the node is disabled as a bad field.
//
// Schema 2 (docs/19 §3, slice P1): `MenuSet.compile` runs the same tree checks on each menu after expansion. Pure.
// Since P2 the loader compiles every file with it (schema 1 through `migrate1to2`), so `CompiledMenu.compile` is the
// schema 1 compile only. SPEC NOTES where 19 §3 names no grade (the stricter reading, except `clipboard`):
// - Menu and shared-ring names follow the id rule (they name nodes in logs as `menu/id`); otherwise the file is rejected.
// - An app row naming a menu the file does not define (other than `default`), with both or neither of `bundleID` and
//   `prefix`, or with a bundle id outside its alphabet: the file is rejected (bad envelope). A row whose menu was
//   dropped gets `default` (19 §3). Bundle ids and prefixes compare without case (macOS treats bundle ids so), for
//   matching and for "listed twice" alike.
// - A shared ring that holds a `use` anywhere: the file is rejected ("may not contain"). A ring used twice in one menu
//   drops that menu (menu grade, like the duplicate ids it would make). A `use` naming no shared ring, or next to a
//   `ring` on the same branch: that branch loads disabled (node grade, "a branch whose ring is invalid on its own").
// - Of the tree checks, a ring of the wrong size, a depth over `maxDepth` and a duplicate id are menu grade (19 §3
//   names them); an id, label, URL or path over its limit, a bad id, and over `maxNodes` stay file grade ("any limit").
// - `clipboard`: ShellCore cannot see ClipCore's limits, so it checks the shape only (`maxItems` at least 1,
//   `maxAgeHours` over 0, `excludeApps` bundle ids) and carries the values as given; since P2 `ClipPolicy.tightened`
//   keeps the lower of each limit, so a loosening value (maxItems 100) changes nothing.
//
// Dynamic nodes (docs/19 §4, slice D1): `openApp {"running": k}` (k 1...16, else disabled in place) and the ring shorthand
// `{"source", "count", "start"}`, expanded by `MenuSet.expand` to `count` leaves with ids `<branch id>-<k>`, which then
// meet every tree check (ring size, unique ids, `maxNodes`, k in range). SPEC NOTES where 19 §4 names no grade:
// - An unknown source, a `count` outside 2...8, or a source ring as a menu's root (no branch id to name its leaves):
//   menu grade, like a ring of the wrong size (the default menu's rejects the file). The ring is not expanded.
// - `count` and `start` are both required beside `source` (no default `start`); a wrong JSON type, a missing one, or
//   `nodes` beside `source` fails the decode, so the file (as for any ring). Recorded change: a ring with both `nodes`
//   and `source` loaded before D1 (the unknown key was ignored); so did `openApp` with `dock` and `running` (as dock k),
//   which is now unsupported (exactly one key).
// - `recent` (slice D3) expands to `openRecent` leaves; they load disabled in place unless the compile is told the owner's
//   probe passed (see below), so the ring keeps its shape either way.
//
// `recent` (docs/19 §4, slice D3): `openFile {"recent": k}` (k 1...16, else disabled in place) and the shorthand over
// `recent`. Gate (owner's instruction, 2026-11-16): every compile takes `recent: false` unless App read a recorded pass of
// the Recent files switch (Platform RecentFiles.probePassed); while off, every recent leaf loads disabled in place
// ("action type \"recent\" is not supported by this build"), in the schema 1 compile too. SPEC NOTES (stricter readings):
// - k 1...16 load (19 §4), but the snapshot holds at most `maxRecentItems` (8, the D3 brief), so k 9...16 stay empty and
//   inert, as clipboard k 8...15 do (D2).
// - What fires is an id of the open's snapshot (`Action.openRecent(id)`), not the path 19 §4 names: no path or file name
//   enters ShellCore, an effect, a pick or a record. RecentFiles holds the paths and opens through the openFile guard.
// - A recent slot is titled "Recent k" (generic) in every model and record. The ring shows the file's name in its place
//   (owner ruling, 2026-11-22) from a table only the HUD holds (`RecentNames`).
// - `openFile` with both `path` and `recent` is unsupported (exactly one key). Recorded change: it loaded as the path
//   before D3, gate or no gate. A hand-written `{"recent": k}` leaf was disabled as type "openFile"; now as "recent".
//
// `clipboard` (docs/19 §4, slice D2): `copyClip {"index": k}` (k 1...15, else disabled in place) and the shorthand over
// `clipboard`, expanded to `copyClip` leaves. Slot k is the built-in clipboard ring's slot for item k (`ShellState.slot`,
// `.clipIndex(k)`), and it fires the item's id. SPEC NOTES (the stricter readings):
// - k 8...15 load enabled but stay empty and inert in v1: item k is what the built-in ring can show (`ClipList.shown`,
//   items 1-7; "Older ▸" is not built), so a menu ring never shows an item the built-in one does not, and a count-8 ring
//   equals the built-in ring slot for slot (its slot 7 empty as well).
// - A branch over clipboard leaves keeps the §4 gate: with history off, never reported or empty it is dimmed and inert,
//   so its ring is not entered (the built-in ring a C opens is the one that says "Clipboard history is off").
// - A ring shown with no clipboard item (a root ring of `copyClip` leaves, or a mixed ring, while history is off or
//   empty) shows the built-in ring's empty slots; its caption stays the menu's (the opener's label, or the object at the
//   root), not "Clipboard history is off".
// - An item slot is titled by the item's label, never by the node's own label (as the built-in ring); an empty one has
//   no title.
// - Both schemas: the loader reads the shorthand in a schema 1 file too (through `migrate1to2`, like P2's `use`); the
//   schema 1 compile (`CompiledMenu.compile`) never expands, so a source ring there is a ring of 0 nodes (rejected).
//
// `snapWindow` (owner request 2026-11-21, docs/19 §9): `{"type":"snapWindow","to":"<place>"}`, `to` one of `SnapPlace`'s
// thirteen words, else disabled in place with the list in the words; a `to` that is not a string (or missing) is
// unsupported like any bad field. Reversible, so the root ring may hold it (§2 rules 1-2 do not apply). Scope app, live
// rule `.objectWindow` (a window is under the cursor at open). SPEC NOTES (rulings the brief leaves open):
// - The shorthand `{"source": "snap", "count": 8, "start": 1}` expands to the 8 compass places in the order of
//   `SnapPlace.compass`, ids `<branch id>-1` ... `-8` like every source. Only count 8 and start 1: any other pair is
//   menu grade, like D1's bad count (on a smaller ring the slots would not point the way they snap).
// - An app noun (the cursor on a Dock tile or an app's menu bar) has no window to snap: dimmed. The window is the one
//   under the cursor at open (D8); the commit's re-resolve checks the app only (scope app, as hide), and the executor
//   re-finds that window by id.
//
// `openSet` (owner request 2026-11-21, docs/19 §9): `{"type":"openSet","items":[...]}`, 2 to `maxSetItems` items, each
// exactly one of `{"app": bundle id}`, `{"url": ...}`, `{"path": ...}`, checked by its single action's own rule
// (`validBundleID`, `webURLProblem`, `openFileProblem`; `~/` expanded as openFile's, in `MenuSet.expand`). Reversible, so
// the root ring may hold it; scope none, live always (each item is checked again as it fires; a missing app is skipped
// then, not dimmed). SPEC NOTES (rulings the brief leaves open):
// - Grades: a URL or path item over its limit (2048 / 1024 bytes) rejects the file, exactly as a lone openURL or openFile
//   does (§3 "any limit"; the brief's "exactly the existing validation" read over its "a bad item disables the node");
//   every other bad item, and a count outside 2...8, disables the whole node in place, the words naming the first bad
//   item by its place ("item 3: ..."), quoting no more of its value than the single action's words do (a scheme, an
//   extension).
// - The decode reads at most 9 items, so a longer list is "over 8" and never built in full; an item that is not one
//   string key is `.invalid` (fixed words, no payload, so it re-encodes and decodes the same). `items` missing or not an
//   array: unsupported, like any bad field. A one-item set is disabled (the single action does that).
// - The schema 1 compile never expands `~/`, so such an item is "not absolute" there (disabled), as openFile's; so is a
//   replayed menu's (`ValidatedMenu` decodes with no home).
//
// `screenshotArea` (owner request 2026-11-21, docs/19 §9): `{"type":"screenshotArea","to":"clipboard"|"file"}`, `to`
// one of `ScreenshotTo`'s two words, else disabled in place with the list in the words; a `to` that is not a string (or
// missing) is unsupported like any bad field. Reversible (it captures and changes nothing), so the root ring may hold
// it; scope none, live always (no object: the owner draws the area after the ring has closed). The file's path is never
// in the menu or an effect: Platform builds it from fixed parts at execution (Screenshot.path).
//
// The back leaves (owner request 2026-11-21, docs/19 §9): `{"type":"backToApp"}`, `{"type":"unhideLast"}`,
// `{"type":"reopenLastQuit"}`, no fields (another key is ignored, as hide's). Reversible (each only brings back what was
// in front, hidden or running), so the root ring may hold them; scope none, live always: no target is a pick that does
// nothing at execution, never a dimmed slot or an alert. Which app comes from Platform's in-memory BackMemory then.

/// One node of a compiled ring: what `Slot` holds today, plus the node's own data (§5).
public struct CompiledNode: Equatable, Sendable {
    public let id: String
    public let kind: SlotKind
    public let sector: Int
    public let label: String?
    public let icon: MenuIcon?
    /// A leaf's action; nil for branch and empty nodes.
    public let action: MenuAction?
    public let compareScope: CompareScope
    public let reversibility: Reversibility
    /// Live when any of these holds (`CompiledMenu.liveness`). A leaf or empty node has its one rule (`.never` when
    /// empty or disabled); a branch has its gate (§5): each child's gate, a child branch's whole gate included.
    public let live: [LiveRule]
    /// Why this node loads disabled; nil when enabled.
    public let disabled: String?
}

public struct CompiledMenu: Equatable, Sendable {
    /// The schema `compile` (the schema 1 compile) takes; the loader reads 1 or 2 through `MenuSet` (docs/19 §3, P2).
    public static let schema = 1
    /// Rings deep, the root included. One constant (O1); it bounds recursion on a hostile or broken file.
    public static let maxDepth = 8
    /// Nodes in the whole tree, every ring and empty node included (O1).
    public static let maxNodes = 512
    public static let maxIDLength = 64
    public static let maxLabelLength = 40
    public static let maxURLLength = 2048
    public static let maxPathLength = 1024
    public static let maxBundleIDLength = 255
    /// docs/19 §4: k of a `running` node is 1...16; the snapshot keeps no more (`ShellState.running`).
    public static let maxRunning = 16
    /// docs/19 §2, §4: k of a `copyClip` node is 1...15, the history's cap (ClipCore's `ClipPolicy.maxItems`; ShellCore
    /// cannot name ClipCore, so the selftest ties the two).
    public static let maxClips = 15
    /// docs/19 §4 (D3): k of a `recent` node is 1...16; the snapshot keeps the newest `maxRecentItems` (the D3 brief's cap).
    public static let maxRecent = 16
    public static let maxRecentItems = 8
    /// docs/19 §9: an `openSet` holds 2 to 8 items (one is the single action).
    public static let maxSetItems = 8

    /// Types `openFile` never opens, by the last path component's extension (lowercased): apps and other bundles,
    /// scripts and Terminal launchers, installers, disk images, and location files that open URLs. Checked at load here
    /// and again at execution on the resolved target (Platform `VerbGuard.openableFile`, which adds the type, package
    /// and execute-bit tests; R7: an allow rule plus refusals, fail closed).
    public static let launcherExtensions: Set<String> = [
        "app", "appex", "action", "bundle", "component", "framework", "kext", "mdimporter", "osax", "plugin", "prefpane",
        "qlgenerator", "saver", "service", "wdgt", "xpc", "workflow",
        "command", "tool", "terminal", "term", "sh", "bash", "zsh", "csh", "tcsh", "ksh", "fish", "py", "pyc", "pl", "rb",
        "php", "lua", "tcl", "js", "mjs", "jxa", "scpt", "scptd", "applescript", "osa", "jar", "class",
        "pkg", "mpkg", "mobileconfig", "configprofile", "provisionprofile", "shortcut", "safariextz", "alfredworkflow",
        "dmg", "img", "iso", "cdr", "sparseimage", "sparsebundle", "toast",
        "webloc", "inetloc", "fileloc", "url", "ftploc", "afploc", "mailloc", "newsloc", "atloc", "vncloc",
    ]

    /// Every ring by its path: the sector of each branch from the root (`[]` is the root ring). A disabled branch has
    /// no ring here.
    public let rings: [[Int]: [CompiledNode]]

    /// Total: a path that is not in the menu has no nodes. `Level.clipboard` is built in, whatever the menu.
    public func ring(_ path: [Int]) -> [CompiledNode] {
        rings[path] ?? (path == Level.clipboard.path ? CompiledMenu.clipboardRing : [])
    }

    /// docs/19 §1, C2: the ring a C opens has 8 slots, all empty and never live until the clipboard items arrive (C5).
    static let clipboardRing: [CompiledNode] = (0..<8).map {
        CompiledNode(id: "clip-\($0 + 1)", kind: .empty, sector: $0, label: nil, icon: nil, action: nil, compareScope: .none,
                     reversibility: .reversible, live: [.never], disabled: nil)
    }

    /// `MenuTree.builtin`, compiled: the menu every `ShellState` starts with. It always compiles (selftest); if it ever
    /// did not, this is the empty menu, on which every click is inert and the HUD still opens and closes.
    public static let builtin: CompiledMenu = (try? compile(.builtin).get()) ?? CompiledMenu(rings: [:])

    /// Tests only: this menu with `node` put at `sector` of the ring at `path`, unchecked, so the selftest can show the
    /// reducer's own guards hold on a menu `compile` would never produce. The app builds menus only by `compile`.
    @_spi(Testing) public func placing(_ node: CompiledNode, at path: [Int], sector: Int) -> CompiledMenu {
        guard var ring = rings[path], ring.indices.contains(sector) else { return self }
        let n = node
        ring[sector] = CompiledNode(id: n.id, kind: n.kind, sector: sector, label: n.label, icon: n.icon, action: n.action,
                                    compareScope: n.compareScope, reversibility: n.reversibility, live: n.live,
                                    disabled: n.disabled)
        var r = rings
        r[path] = ring
        return CompiledMenu(rings: r)
    }

    public struct Rejected: Error, Equatable, Sendable {
        public let reasons: [String]
    }

    public static func compile(_ tree: MenuTree) -> Result<CompiledMenu, Rejected> {
        let problems = fileProblems(tree)
        guard problems.isEmpty else { return .failure(Rejected(reasons: problems)) }
        var rings: [[Int]: [CompiledNode]] = [:]
        compileRing(tree.menu, path: [], parent: nil, recent: false, into: &rings)   // D3 gate: never on here
        return .success(CompiledMenu(rings: rings))
    }

    /// Live, dimmed or resolving. `SlotMap.liveness` stays the only judge of each rule; a gate is live when any of its
    /// rules is, else resolving when any is resolving, else dimmed.
    public static func liveness(_ n: CompiledNode, pins: Pins, resolution: Resolution, apps: [String: PinEntry] = [:],
                                running: [String] = [], clips: Int = 0, recent: Int = 0) -> Liveness {
        SlotMap.liveness(.gate(n.live), pins: pins, resolution: resolution, apps: apps, running: running, clips: clips, recent: recent)
    }

    // MARK: File checks

    static func fileProblems(_ tree: MenuTree) -> [String] {
        (tree.schema != schema ? ["schema \(tree.schema) is not \(schema)"] : []) + treeProblems(tree.menu, at: "menu").map(\.text)
    }

    /// One menu tree's checks (§3, O1). `structural` marks a ring of the wrong size, a depth over `maxDepth` and a
    /// duplicate id: the problems that only drop a non-default menu of a schema 2 file (docs/19 §3 menu grade).
    static func treeProblems(_ root: MenuRing, at name: String) -> [(structural: Bool, text: String)] {
        var problems: [(structural: Bool, text: String)] = []
        var ids = Set<String>(), total = 0
        // Depth-first; recursion stops at `maxDepth`, so a hostile file cannot recurse without bound here.
        func walk(_ ring: MenuRing, depth: Int, at path: String) {
            // The file is rejected on any problem, so stop walking once it is hopeless (verifier M1-M2: a huge file must not be
            // walked in full). shortcut: the byte cap lives in the M6 loader, upgrade there.
            guard problems.count < 64, total <= maxNodes else { return }
            guard (2...8).contains(ring.nodes.count) else { problems.append((true, "\(path): \(ring.nodes.count) nodes, not 2 to 8")); return }
            total += ring.nodes.count
            for n in ring.nodes {
                if !validID(n.id) { problems.append((false, "\(path): id \"\(n.id.prefix(maxIDLength))\" is not 1-64 of [a-z0-9-]")) }
                if !ids.insert(n.id).inserted { problems.append((true, "\(path): duplicate id \"\(n.id.prefix(maxIDLength))\"")) }
                if let l = n.label, l.unicodeScalars.count > maxLabelLength {
                    problems.append((false, "\(path): label of \(n.id.prefix(maxIDLength)) over \(maxLabelLength) characters"))
                }
                switch n.action {
                case .openURL(let u)? where u.utf8.count > maxURLLength:
                    problems.append((false, "\(path): URL of \(n.id.prefix(maxIDLength)) over \(maxURLLength) bytes"))
                case .openFile(let p)? where p.utf8.count > maxPathLength:
                    problems.append((false, "\(path): path of \(n.id.prefix(maxIDLength)) over \(maxPathLength) bytes"))
                case .openSet(let items)?:   // the same limits and grade as openURL and openFile (SPEC NOTE above)
                    for (k, item) in items.enumerated() {
                        if case .url(let u) = item, u.utf8.count > maxURLLength {
                            problems.append((false, "\(path): URL of item \(k + 1) of \(n.id.prefix(maxIDLength)) over \(maxURLLength) bytes"))
                        }
                        if case .path(let p) = item, p.utf8.count > maxPathLength {
                            problems.append((false, "\(path): path of item \(k + 1) of \(n.id.prefix(maxIDLength)) over \(maxPathLength) bytes"))
                        }
                    }
                default: break
                }
                guard n.kind == .branch, let child = n.ring else { continue }
                if depth + 1 > maxDepth {
                    problems.append((true, "\(path): depth over \(maxDepth)"))
                } else {
                    walk(child, depth: depth + 1, at: "\(path)/\(n.id.prefix(maxIDLength))")
                }
            }
        }
        walk(root, depth: 1, at: name)
        if total > maxNodes { problems.append((false, "\(total) nodes, over \(maxNodes)")) }
        return problems
    }

    /// 1-255 of [A-Za-z0-9.-_] (see the SPEC NOTE above).
    static func validBundleID(_ id: String) -> Bool {
        (1...maxBundleIDLength).contains(id.utf8.count)
            && id.utf8.allSatisfy { ($0 >= 0x61 && $0 <= 0x7A) || ($0 >= 0x41 && $0 <= 0x5A) || ($0 >= 0x30 && $0 <= 0x39)
                || $0 == 0x2D || $0 == 0x2E || $0 == 0x5F }
    }

    static func control(_ c: Unicode.Scalar) -> Bool { c.value <= 0x20 || (0x7F...0x9F).contains(c.value) }

    /// `openURL`, plain class (M5): an http or https URL with a host and no space or control character. nil = allowed.
    /// Platform re-checks it with Foundation at execution (`VerbGuard.webURL`).
    public static func webURLProblem(_ u: String) -> String? {
        guard !u.unicodeScalars.contains(where: control) else { return "the URL has a space or control character" }
        guard let colon = u.firstIndex(of: ":") else { return "not a URL" }
        let scheme = u[..<colon].lowercased()
        guard scheme == "http" || scheme == "https" else {
            return scheme == "file" ? "file: URLs are refused (use openFile)"
                : "URL scheme \"\(scheme.prefix(16))\" needs approval (confirmed class, not in this build)"
        }
        let rest = u[u.index(after: colon)...]
        guard rest.hasPrefix("//") else { return "not a web URL (no //)" }
        let authority = rest.dropFirst(2).prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        let host = authority.split(separator: "@", omittingEmptySubsequences: false).last ?? ""
        guard !host.isEmpty, host.first != ":" else { return "the URL has no host" }
        return nil
    }

    /// `openFile` at load (pure): an absolute path, no `..`, no control character, and not a launcher by its extension.
    /// nil = allowed here; the file-system type test runs at execution on the resolved target (`VerbGuard.openableFile`).
    public static func openFileProblem(_ p: String) -> String? {
        guard p.hasPrefix("/") else { return "the path is not absolute" }
        guard !p.unicodeScalars.contains(where: { $0.value < 0x20 || (0x7F...0x9F).contains($0.value) }) else {
            return "the path has a control character"
        }
        let parts = p.split(separator: "/")
        guard !parts.contains("..") else { return "the path has \"..\"" }
        guard let last = parts.last(where: { $0 != "." }), let dot = last.lastIndex(of: ".") else { return nil }
        let ext = last[last.index(after: dot)...].lowercased()
        return launcherExtensions.contains(ext) ? "a .\(ext.prefix(16)) is a launcher type, never opened" : nil
    }

    /// `openSet` at load (docs/19 §9, pure): nil = 2 to 8 items, each passing its single action's own rule; else the
    /// words, naming the first bad item by its place (1-based). Lengths are `treeProblems`' (file grade, as openURL's).
    public static func setProblem(_ items: [SetItem]) -> String? {
        if let why = setCountProblem(items.count) { return why }
        for (k, item) in items.enumerated() {
            let why: String?
            switch item {
            case .app(let id): why = validBundleID(id) ? nil : "bundle id is not 1-255 of [A-Za-z0-9.-_]"
            case .url(let u): why = webURLProblem(u)
            case .path(let p): why = openFileProblem(p)
            case .invalid: why = "needs exactly one of app, url and path, as text"
            }
            if let why { return "item \(k + 1): \(why)" }
        }
        return nil
    }

    /// The count rule alone.
    public static func setCountProblem(_ n: Int) -> String? {
        (2...maxSetItems).contains(n) ? nil : "a set holds 2 to \(maxSetItems) items, not \(n > maxSetItems ? "over \(maxSetItems)" : "\(n)")"
    }

    /// Every node of every ring (the status item's count).
    public var nodeCount: Int { rings.values.reduce(0) { $0 + $1.count } }
    public var disabledCount: Int { rings.values.joined().filter { $0.disabled != nil }.count }
    /// The node counts of its rings: one set of ring bitmaps per count (the HUD warms them when the menu applies).
    public var ringCounts: Set<Int> { Set(rings.values.map(\.count)) }

    /// The SF Symbols its nodes name themselves (`icon`): the HUD loads them when the menu applies.
    public var iconSymbols: Set<String> { Set(rings.values.joined().compactMap { $0.icon?.symbol }) }

    /// The fixed apps the menu names (enabled nodes only), sorted: what `appsChanged` reports on (docs/18 §5).
    public var fixedAppIDs: [String] {
        Set(rings.values.joined().compactMap { n -> String? in
            if case .openFixedApp(let id)? = n.action { return id }
            return nil
        }).sorted()
    }

    static func validID(_ id: String) -> Bool {
        (1...maxIDLength).contains(id.utf8.count)
            && id.utf8.allSatisfy { ($0 >= 0x61 && $0 <= 0x7A) || ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2D }
    }

    // MARK: Compile (only after the file checks passed, so sizes and depth are already bounded)

    /// The branch that opens a ring: its sector and its own ring's node count.
    typealias Parent = (sector: Int, count: Int)

    /// `recent`: the D3 gate (the owner's probe passed); false disables every `openRecent` leaf in place.
    static func compileRing(_ ring: MenuRing, path: [Int], parent: Parent?, recent: Bool,
                            into rings: inout [[Int]: [CompiledNode]]) {
        var nodes: [CompiledNode] = []
        for (i, n) in ring.nodes.enumerated() {
            nodes.append(compileNode(n, sector: i, count: ring.nodes.count, path: path, parent: parent, recent: recent, into: &rings))
        }
        rings[path] = nodes
    }

    static func compileNode(_ n: MenuNode, sector i: Int, count: Int, path: [Int], parent: Parent?, recent: Bool,
                            into rings: inout [[Int]: [CompiledNode]]) -> CompiledNode {
        func node(_ scope: CompareScope, _ rev: Reversibility, _ live: [LiveRule], action: MenuAction? = nil) -> CompiledNode {
            CompiledNode(id: n.id, kind: n.kind, sector: i, label: n.label, icon: n.icon, action: action, compareScope: scope,
                         reversibility: rev, live: live, disabled: nil)
        }
        func disabled(_ why: String) -> CompiledNode {
            CompiledNode(id: n.id, kind: n.kind, sector: i, label: n.label, icon: n.icon, action: nil, compareScope: .none,
                         reversibility: .reversible, live: [.never], disabled: why)
        }
        switch n.kind {
        case .empty:
            return node(.none, .reversible, [.never])
        case .branch:
            guard let child = n.ring else {
                return disabled(n.use == nil ? "branch without a ring"
                                : "its \"use\" names no shared ring of this file, or comes with its own ring")
            }
            let childPath = path + [i]
            compileRing(child, path: childPath, parent: (i, count), recent: recent, into: &rings)
            let kids = rings[childPath] ?? []
            // §5 branch gate; scope app if any child needs an object.
            let scope: CompareScope = kids.contains { $0.compareScope != .none } ? .app : .none
            return node(scope, .reversible, kids.flatMap(gate))
        case .leaf:
            guard let a = n.action else { return disabled("leaf without an action") }
            switch a {
            case .unsupported(let t):
                return disabled("action type \"\(t.prefix(maxIDLength))\" is not supported by this build")
            case .openApp(let k):
                guard (1...12).contains(k) else { return disabled("dock \(k) outside 1...12") }
                return node(.none, .reversible, [.pin(k)], action: a)
            case .raiseWindow(let k):
                guard (1...8).contains(k) else { return disabled("window index \(k) outside 1...8") }
                return node(.window, .reversible, [.windowIndex(k)], action: a)
            case .hide:
                return node(.app, .reversible, [.objectActionable], action: a)
            case .reveal:
                return node(.app, .reversible, [.objectHasBundleURL], action: a)
            case .openFixedApp(let id):
                guard validBundleID(id) else { return disabled("bundle id is not 1-255 of [A-Za-z0-9.-_]") }
                return node(.none, .reversible, [.appInstalled(id)], action: a)
            case .openRunning(let k):
                guard (1...maxRunning).contains(k) else { return disabled("running \(k) outside 1...\(maxRunning)") }
                return node(.none, .reversible, [.runningIndex(k)], action: a)
            case .copyClip(let k):
                guard (1...maxClips).contains(k) else { return disabled("clipboard \(k) outside 1...\(maxClips)") }
                return node(.none, .reversible, [.clipIndex(k)], action: a)
            case .snapWindow(let p):
                guard SnapPlace(rawValue: p) != nil else {
                    return disabled("snap place \"\(p.prefix(maxIDLength))\" is not one of \(SnapPlace.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                return node(.app, .reversible, [.objectWindow], action: a)
            case .openRecent(let k):
                // D3 gate first: with no recorded probe pass this is today's disabled leaf, whatever k is.
                guard recent else { return disabled("action type \"recent\" is not supported by this build") }
                guard (1...maxRecent).contains(k) else { return disabled("recent \(k) outside 1...\(maxRecent)") }
                return node(.none, .reversible, [.recentIndex(k)], action: a)
            case .openURL(let u):
                if let why = webURLProblem(u) { return disabled(why) }
                return node(.none, .reversible, [.always], action: a)
            case .openFile(let p):
                if let why = openFileProblem(p) { return disabled(why) }
                return node(.none, .reversible, [.always], action: a)
            case .openSet(let items):
                // docs/19 §9: reversible (no placement rule); each item is checked again by its own path as it fires.
                if let why = setProblem(items) { return disabled(why) }
                return node(.none, .reversible, [.always], action: a)
            case .screenshotArea(let to):
                // docs/19 §9: reversible (it captures, changes nothing), so the root ring may hold it; no object needed.
                guard ScreenshotTo(rawValue: to) != nil else {
                    return disabled("screenshot to \"\(to.prefix(maxIDLength))\" is not one of \(ScreenshotTo.allCases.map(\.rawValue).joined(separator: ", "))")
                }
                return node(.none, .reversible, [.always], action: a)
            case .appCommand, .shelf:
                return node(.none, .reversible, [.always], action: a)
            case .back:
                // docs/19 §9: reversible, root allowed, no object; a missing target is "nothing" at execution.
                return node(.none, .reversible, [.always], action: a)
            case .quit:
                // §2 rules 1 and 2 (irreversible): never on the root ring; never overlapping its opener's sector.
                guard let p = parent else { return disabled("irreversible on the root ring") }
                if overlaps(parentSector: p.sector, parentCount: p.count, sector: i, count: count) {
                    return disabled("irreversible overlaps the sector of the branch that opens its ring")
                }
                return node(.app, .irreversible, [.objectActionableNotFinder], action: a)
            }
        }
    }

    /// §5: a child's contribution to its branch's gate. Hide, reveal and quit need only an actionable object; any
    /// other node gives its own live rule (a branch: its whole gate; empty or disabled: `.never`).
    static func gate(_ c: CompiledNode) -> [LiveRule] {
        switch c.action {
        case .hide?, .reveal?, .quit?: return [.objectActionable]
        default: return c.live
        }
    }

    /// §2 rule 2, the same spot on the pad: the node's sector and its opener's sector, each widened by the
    /// hysteresis, must not overlap in angle. SPEC NOTE: checked under both pad maps (stricter; the verdict never
    /// changes with the configured map). Only the opener is checked, as §2 and O1 say: two taps on one spot can
    /// then never commit the opener and the node, at any depth.
    static func overlaps(parentSector p: Int, parentCount np: Int, sector q: Int, count nq: Int) -> Bool {
        MapKind.allCases.contains { kind in
            let c = ShellConfig(mapKind: kind)
            let a = RingLayout(count: np, c), b = RingLayout(count: nq, c)
            let h = a.hysteresisDegrees
            let (s1, w1) = a.span(p), (s2, w2) = b.span(q)
            let start1 = s1 - h, width1 = w1 + 2 * h, start2 = s2 - h, width2 = w2 + 2 * h
            return RingGeometry.normalise(start2 - start1) < width1 || RingGeometry.normalise(start1 - start2) < width2
        }
    }
}

/// A menu file that passed the validator, as `menuChanged` carries it (docs/18 §3, slice M6; since P2 any schema, a
/// schema 1 file migrated, docs/19 §3). Made only by `compile`. Decoding one (a replay log) compiles its file again and
/// throws on a rejected file, so no event, recorded or live, can put an unvalidated menu into `ShellState.menuSet`.
public struct ValidatedMenu: Codable, Equatable, Sendable {
    /// As decoded; a schema 1 file migrated (`MenuFile.migrate1to2`).
    public let file: MenuFile
    public let set: MenuSet

    /// The default menu: all of a schema 1 file.
    public var compiled: CompiledMenu { self.set.default }
    /// The default menu's ring as a schema 1 tree: what a schema 1 file decoded to (the migration keeps revision and
    /// writer). For a schema 2 file, its `use`s are not placed.
    public var tree: MenuTree {
        MenuTree(revision: file.revision, writer: file.writer, menu: file.menus["default"] ?? MenuTree.builtin.menu)
    }

    public static let builtin = ValidatedMenu(file: .migrate1to2(.builtin), set: .builtin)

    private init(file: MenuFile, set: MenuSet) { self.file = file; self.set = set }

    /// `home`: the absolute home folder `~/` openFile paths expand to (docs/19 §3). `recent`: the D3 gate (MenuSet.compile).
    public static func compile(_ f: MenuFile, home: String, recent: Bool = false) -> Result<ValidatedMenu, CompiledMenu.Rejected> {
        MenuSet.compile(f, home: home, recent: recent).map { ValidatedMenu(file: f, set: $0) }
    }

    /// shortcut: ShellCore reads no home folder, so a replayed menu's `~/` openFile nodes load disabled (fail closed);
    /// record the home with the event if a replay ever needs them. Likewise its recent nodes (the D3 gate is off here).
    public init(from decoder: Decoder) throws {
        guard case .success(let m) = ValidatedMenu.compile(try MenuFile(from: decoder), home: "") else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "menu rejected by the validator"))
        }
        self = m
    }

    public func encode(to encoder: Encoder) throws { try file.encode(to: encoder) }
}

/// A schema 2 file, validated and compiled (docs/19 §3, slice P1): every menu that passed, by name, with `default`
/// always present, and the app rows that pick one. Made only by `compile` (and `builtin`). Pure. Since P2 the reducer
/// reads it (`ShellState.menuSet`).
public struct MenuSet: Equatable, Sendable {
    public static let maxMenus = 32
    public static let maxAppRows = 64
    public static let maxSharedRings = 32

    /// The built-in menu as the default, and nothing else: what every `ShellState` starts with.
    public static let builtin = MenuSet(menus: ["default": .builtin], dropped: [:], clipboard: nil, dial: nil, exact: [:], prefixes: [:])

    /// The compiled menus by name. `default` is always here: the built-in menu when the file has none. Set outside
    /// `compile` only by `ShellState.menu`'s setter (fixtures that set the default).
    public internal(set) var menus: [String: CompiledMenu]
    /// Non-default menus left out (menu grade) and why, by name; their apps get `default`.
    public let dropped: [String: [String]]
    /// As the file gives it, shape checked; ClipPolicy keeps the lower of each limit (see the SPEC NOTE above).
    public let clipboard: MenuClipboard?
    /// The menu dial's list, as the file gives it (a menu dropped since is still named); nil: none given. Read by `Wheel.menus`.
    public let dial: [String]?
    /// Lowercased bundle id, and lowercased prefix, to menu name.
    let exact: [String: String]
    let prefixes: [String: String]

    public var `default`: CompiledMenu { menus["default"] ?? .builtin }
    /// Every node count of every menu: the HUD warms one set of ring bitmaps per count when the file applies.
    public var ringCounts: Set<Int> { Set(menus.values.flatMap(\.ringCounts)) }
    /// The SF Symbols any menu's nodes name.
    public var iconSymbols: Set<String> { Set(menus.values.flatMap(\.iconSymbols)) }
    /// For each menu an app row names, one of its apps (bundle id): the dial shows that app's icon.
    public var menuApps: [String: String] {
        Dictionary(exact.map { ($0.value, $0.key) }, uniquingKeysWith: min).filter { menus[$0.key] != nil }
    }
    /// The fixed apps any menu names, sorted: what `appsChanged` reports on (docs/18 §5).
    public var fixedAppIDs: [String] { Set(menus.values.flatMap(\.fixedAppIDs)).sorted() }

    /// Total (docs/19 §3): the exact bundle id, else the longest matching prefix, else `default`. No bundle id, and an
    /// app whose menu was dropped, get `default`. One dictionary lookup, then at most `maxAppRows` prefixes; no I/O.
    public func menu(for bundleID: String?) -> (key: String, menu: CompiledMenu) {
        var key = "default"
        if let id = bundleID?.lowercased() {
            if let k = exact[id] {
                key = k
            } else {
                var best = 0
                for (p, k) in prefixes where p.utf8.count > best && id.hasPrefix(p) { key = k; best = p.utf8.count }
            }
        }
        return menus[key].map { (key, $0) } ?? ("default", self.default)
    }

    /// File grade first (envelope, names, app rows, clipboard, limits, `default`, any limit inside a menu), then menu
    /// grade per non-default menu, then node grade as in schema 1. `home` (absolute) replaces `~` in `~/` openFile paths.
    /// `recent`: the D3 gate; only App passes true, and only after reading a recorded probe pass (RecentFiles).
    public static func compile(_ f: MenuFile, home: String, recent: Bool = false) -> Result<MenuSet, CompiledMenu.Rejected> {
        func reject(_ r: [String]) -> Result<MenuSet, CompiledMenu.Rejected> { .failure(CompiledMenu.Rejected(reasons: r)) }
        guard f.schema == MenuFile.schema else { return reject(["schema \(f.schema) is not 1 or \(MenuFile.schema)"]) }
        var bad: [String] = []
        if f.menus.count > maxMenus { bad.append("\(f.menus.count) menus, over \(maxMenus)") }
        if f.rings.count > maxSharedRings { bad.append("\(f.rings.count) shared rings, over \(maxSharedRings)") }
        if f.apps.count > maxAppRows { bad.append("\(f.apps.count) app rows, over \(maxAppRows)") }
        if let n = f.dial?.count, !(1...WheelParams.menus.upperBound).contains(n) { bad.append("dial: \(n) menus, not 1 to \(WheelParams.menus.upperBound)") }
        guard bad.isEmpty else { return reject(bad) }  // bounds the work below

        let named = f.menus.sorted { $0.key < $1.key }, shared = f.rings.sorted { $0.key < $1.key }
        let idLimit = CompiledMenu.maxIDLength
        for name in named.map(\.key) + shared.map(\.key) where !CompiledMenu.validID(name) {
            bad.append("name \"\(name.prefix(idLimit))\" is not 1-64 of [a-z0-9-]")
        }
        for (name, ring) in shared where hasUse(ring, depth: 1) {
            bad.append("shared ring \(name.prefix(idLimit)) holds a \"use\" (shared rings are one level)")
        }
        var exact: [String: String] = [:], prefixes: [String: String] = [:]
        for (i, row) in f.apps.enumerated() {
            let at = "apps[\(i)]"
            if f.menus[row.menu] == nil && row.menu != "default" { bad.append("\(at): no menu named \"\(row.menu.prefix(idLimit))\"") }
            switch (row.bundleID, row.prefix) {
            case (let id?, nil):
                if !CompiledMenu.validBundleID(id) {
                    bad.append("\(at): bundle id is not 1-255 of [A-Za-z0-9.-_]")
                } else if exact.updateValue(row.menu, forKey: id.lowercased()) != nil {
                    bad.append("\(at): bundle id \(id) listed twice")
                }
            case (nil, let p?):
                if !validPrefix(p) {
                    bad.append("\(at): prefix is not of [A-Za-z0-9.-_], ending with a dot, with two labels or more")
                } else if prefixes.updateValue(row.menu, forKey: p.lowercased()) != nil {
                    bad.append("\(at): prefix \(p) listed twice")
                }
            default:
                bad.append("\(at): needs exactly one of bundleID and prefix")
            }
        }
        for (i, name) in (f.dial ?? []).enumerated() {   // no place numbers: an edit that moves a bad name is not a new problem
            if f.menus[name] == nil, name != "default", name != appKey { bad.append("dial: no menu named \"\(name.prefix(idLimit))\"") }
            if f.dial?.prefix(i).contains(name) == true { bad.append("dial: \"\(name.prefix(idLimit))\" is there twice") }
        }
        if let c = f.clipboard {
            if let n = c.maxItems, n < 1 { bad.append("clipboard.maxItems \(n) is under 1") }
            if let h = c.maxAgeHours, !(h > 0) { bad.append("clipboard.maxAgeHours is not over 0") }
            if c.excludeApps?.allSatisfy(CompiledMenu.validBundleID) == false {
                bad.append("clipboard.excludeApps: a bundle id is not 1-255 of [A-Za-z0-9.-_]")
            }
        }
        guard bad.isEmpty else { return reject(bad) }

        var menus: [String: CompiledMenu] = [:], dropped: [String: [String]] = [:]
        for (name, root) in named {
            var problems: [(structural: Bool, text: String)] = [], used = Set<String>()
            if root.source != nil { problems.append((true, "\(name): the root ring is a source ring (no branch id to name its leaves)")) }
            let tree = expand(root, rings: f.rings, home: home, used: &used, problems: &problems, at: name)
            problems += CompiledMenu.treeProblems(tree, at: name)
            if problems.isEmpty {
                var rings: [[Int]: [CompiledNode]] = [:]
                CompiledMenu.compileRing(tree, path: [], parent: nil, recent: recent, into: &rings)
                menus[name] = CompiledMenu(rings: rings)
            } else if name == "default" || problems.contains(where: { !$0.structural }) {
                bad += problems.map(\.text)
            } else {
                dropped[name] = problems.map(\.text)
            }
        }
        guard bad.isEmpty else { return reject(bad) }
        menus["default"] = menus["default"] ?? .builtin
        return .success(MenuSet(menus: menus, dropped: dropped, clipboard: f.clipboard, dial: f.dial, exact: exact, prefixes: prefixes))
    }

    /// One menu as compile sees it: each branch's `use` replaced by its shared ring, at most once per ring in the menu
    /// (a second use is a menu-grade problem and stays unplaced, which also bounds the copy); a `use` naming no shared
    /// ring, or next to a `ring`, is left with no ring, so the branch loads disabled. `~/` at the start of an openFile
    /// path becomes `home` + `/` when `home` is absolute; the path then meets the same checks (`..`, launcher, 1024 bytes).
    /// Shared rings hold no `use` (checked first), so this is one level. Stops at `maxDepth`; the tree checks report it.
    static func expand(_ ring: MenuRing, rings: [String: MenuRing], home: String, used: inout Set<String>,
                       problems: inout [(structural: Bool, text: String)], at path: String, depth: Int = 1) -> MenuRing {
        guard depth <= CompiledMenu.maxDepth else { return ring }
        var out: [MenuNode] = []
        for var n in ring.nodes {
            if case .openFile(let p)? = n.action, p.hasPrefix("~/"), home.hasPrefix("/") {
                n.action = .openFile(path: home + p.dropFirst())
            }
            if case .openSet(let items)? = n.action, home.hasPrefix("/") {   // docs/19 §9: a set's paths as openFile's
                n.action = .openSet(items.map { item -> SetItem in
                    guard case .path(let p) = item, p.hasPrefix("~/") else { return item }
                    return .path(home + p.dropFirst())
                })
            }
            if n.kind == .branch, let u = n.use {
                if n.ring != nil {
                    n.ring = nil
                } else if let r = rings[u] {
                    if used.insert(u).inserted {
                        n.ring = r
                        n.use = nil
                    } else {
                        problems.append((true, "\(path): shared ring \(u) used twice"))
                    }
                }
            }
            if n.kind == .branch, var r = n.ring {  // like the tree checks and compile: a leaf's stray ring is never read
                let at = "\(path)/\(n.id.prefix(CompiledMenu.maxIDLength))"
                if let d = r.source { r = dynamic(d, id: n.id, problems: &problems, at: at) }
                n.ring = expand(r, rings: rings, home: home, used: &used, problems: &problems, at: at, depth: depth + 1)
            }
            out.append(n)
        }
        return MenuRing(out)
    }

    /// docs/19 §4: a source ring as `count` hand-written leaves, k = start ... start + count - 1, ids `<id>-<k>`. An
    /// unknown source or a count outside 2...8 is a menu-grade problem and the ring stays unexpanded (0 nodes, which the
    /// tree checks also report), so nothing is allocated for a hostile count. k out of its source's range: compile
    /// disables that leaf in place. `recent` leaves load disabled unless the D3 gate is on (compileNode).
    static func dynamic(_ d: MenuSource, id: String, problems: inout [(structural: Bool, text: String)], at path: String) -> MenuRing {
        let action: (Int) -> MenuAction
        switch d.name {
        case "dock": action = { .openApp(dock: $0) }
        case "windows": action = { .raiseWindow(index: $0) }
        case "running": action = { .openRunning($0) }
        case "clipboard": action = { .copyClip(index: $0) }
        case "recent": action = { .openRecent($0) }
        case "snap":
            // Slot k - 1 of the 8-ring is compass place k - 1 (SPEC NOTE above), so only count 8 from start 1.
            guard d.count == 8, d.start == 1 else {
                problems.append((true, "\(path): a snap ring is count 8, start 1 (its slots are the compass), not count \(d.count), start \(d.start)"))
                return MenuRing(source: d)
            }
            action = { .snapWindow(to: SnapPlace.compass[$0 - 1].rawValue) }
        default:
            problems.append((true, "\(path): source \"\(d.name.prefix(CompiledMenu.maxIDLength))\" is not one of dock, windows, running, recent, clipboard, snap"))
            return MenuRing(source: d)
        }
        guard (2...8).contains(d.count) else {
            problems.append((true, "\(path): source ring count \(d.count), not 2 to 8"))
            return MenuRing(source: d)
        }
        // &+: a start near Int.max wraps instead of trapping; every such k is out of range, so its leaf loads disabled.
        return MenuRing((0..<d.count).map { i in
            let k = d.start &+ i
            return MenuNode.leaf("\(id)-\(k)", action(k))
        })
    }

    /// Whether a ring holds a `use` at any depth up to `maxDepth`.
    static func hasUse(_ r: MenuRing, depth: Int) -> Bool {
        depth <= CompiledMenu.maxDepth && r.nodes.contains { $0.use != nil || $0.ring.map { hasUse($0, depth: depth + 1) } == true }
    }

    /// "com.vendor.": the bundle-id alphabet, a final dot, and two labels or more, none empty.
    static func validPrefix(_ p: String) -> Bool {
        guard CompiledMenu.validBundleID(p), p.hasSuffix(".") else { return false }
        let labels = p.dropLast().split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { !$0.isEmpty }
    }
}

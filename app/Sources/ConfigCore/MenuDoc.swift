// ConfigCore — the config app's document (docs/18 §6, D16, slice M8): open (schema 1 migrated on the JSON, schema 2 as
// is, anything else refused for writing), the verdict Tacquin would give on the exact bytes Save writes, where a ring is,
// and what a ring shows. Pure: Foundation and ShellCore only, no file system (MenuDisk does the I/O).
//
// One reader: what the file means always comes from ShellCore's own `MenuFile` decode of the current bytes and its
// validator (`ValidatedMenu.compile`, the one Tacquin's loader runs); the JSON value is only the store that edits write
// into. Nothing here re-reads `kind`, `use`, `ring` or an action's keys by hand (docs/18 §6: no second validator).
import Foundation
import ShellCore

/// What Tacquin's loader (Platform `MenuStore.decode`) makes of some bytes: the same byte cap, bracket pre-scan, decode,
/// schema check and validator, in the same order. ConfigCore cannot import Platform, so the selftest ties these limits
/// and this verdict to MenuStore's, file by file.
public struct Verdict: Equatable, Sendable {
    public static let maxBytes = 256 * 1024
    public static let maxNesting = 3 * CompiledMenu.maxDepth + 8

    /// A node Tacquin would load disabled (dimmed and inert in place), in a menu it compiles.
    public struct Disabled: Equatable, Sendable {
        public let menu: String
        public let id: String
        public let why: String
        public var text: String { "\(menu)/\(id): \(why)" }
        var problem: String { "\(id): \(why)" }
        /// docs/18 §2 rules 1-2 (quit, the only irreversible verb in this build, is disabled for nothing else). The
        /// config app refuses to save one (§2 rule 4, §6). shortcut: matched on the validator's own wording, which the
        /// selftest pins; upgrade to a reason code if ShellCore ever gets one.
        public var placement: Bool { why.hasPrefix("irreversible") }
    }

    /// Tacquin's compiled menus, or nil when it rejects the file.
    public let set: MenuSet?
    /// Why Tacquin rejects the file (empty when it loads).
    public let rejected: [String]
    /// Menus Tacquin drops (docs/19 §3 menu grade), one line per reason.
    public let dropped: [String]
    public let disabled: [Disabled]

    public var loads: Bool { self.set != nil }
    public var placement: [Disabled] { disabled.filter(\.placement) }
    /// docs/18 §6: never write a file Tacquin would reject, or one with a node it would disable for a placement breach.
    public var savable: Bool { loads && placement.isEmpty }
    /// Everything Tacquin would complain about. An edit may not add to it (`MenuDoc.applying`). A disabled node counts by
    /// id and reason, not menu: copying a menu that holds one the file already had (a hand-written runShortcut) is not
    /// a new problem.
    public var problems: Set<String> { Set(rejected + dropped + disabled.map(\.problem)) }

    public static func of(_ d: Data, home: String) -> Verdict {
        func reject(_ r: [String]) -> Verdict { Verdict(set: nil, rejected: r, dropped: [], disabled: []) }
        guard d.count <= maxBytes else { return reject(["the file is over \(maxBytes / 1024) KB"]) }
        guard !nestingExceeds(d, limit: maxNesting) else { return reject(["nested deeper than \(maxNesting) brackets"]) }
        let file: MenuFile
        do { file = try JSONDecoder().decode(MenuFile.self, from: d) } catch { return reject([describe(error)]) }
        if file.schema > MenuFile.schema { return reject(["menu needs a newer Tacquin (schema \(file.schema))"]) }
        // recent: true: the owner may author `recent` nodes any time; Tacquin itself loads them disabled while its Recent files switch is off (D3), never rejected.
        switch ValidatedMenu.compile(file, home: home, recent: true) {
        case .failure(let r):
            return reject(r.reasons)
        case .success(let m):
            let s = m.set
            let dropped = s.dropped.sorted { $0.key < $1.key }.flatMap { name, why in why.map { "menu \(name) dropped: \($0)" } }
            var off: [Disabled] = []
            for (name, menu) in s.menus.sorted(by: { $0.key < $1.key }) {
                for (_, ring) in menu.rings.sorted(by: { $0.key.lexicographicallyPrecedes($1.key) }) {
                    for n in ring { if let why = n.disabled { off.append(Disabled(menu: name, id: n.id, why: why)) } }
                }
            }
            return Verdict(set: s, rejected: [], dropped: dropped, disabled: off)
        }
    }

    /// MenuStore's pre-scan, verbatim: `{`/`[` nesting outside strings over `limit`.
    static func nestingExceeds(_ d: Data, limit: Int) -> Bool {
        var depth = 0, inString = false, escaped = false
        for b in d {
            if inString {
                if escaped { escaped = false } else if b == 0x5C { escaped = true } else if b == 0x22 { inString = false }
            } else if b == 0x22 {
                inString = true
            } else if b == 0x7B || b == 0x5B {
                depth += 1
                if depth > limit { return true }
            } else if b == 0x7D || b == 0x5D {
                depth = max(0, depth - 1)
            }
        }
        return false
    }

    static func describe(_ e: Error) -> String {
        func at(_ path: [CodingKey]) -> String {
            path.isEmpty ? "" : " at " + path.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        }
        let text: String
        switch e as? DecodingError {
        case .dataCorrupted(let c)?:
            let detail = (c.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String ?? c.debugDescription
            text = "not valid JSON\(at(c.codingPath)): \(detail)"
        case .keyNotFound(let k, let c)?: text = "missing \"\(k.stringValue)\"\(at(c.codingPath))"
        case .typeMismatch(_, let c)?, .valueNotFound(_, let c)?: text = "wrong type\(at(c.codingPath))"
        default: text = "not readable as JSON"
        }
        return String(text.prefix(200))
    }
}

/// Why an open, an edit or a save was refused, in the validator's words where it is the validator's (`Simple.plain` for people).
public struct Refusal: Error, Equatable, Sendable {
    public let reasons: [String]
    public init(_ reasons: [String]) { self.reasons = reasons }
    public var text: String { reasons.joined(separator: "\n") }
}

/// Where a ring is: a menu, then the sector of each branch entered from its root (one that opens a shared ring too).
public struct Place: Hashable, Sendable {
    /// The two-finger dial, which holds menus, not items. No menu can have this name (Tacquin takes [a-z0-9-] only).
    public static let dial = Place("two-finger dial")
    public var menu: String
    public var steps: [Int]
    public init(_ menu: String, _ steps: [Int] = []) { self.menu = menu; self.steps = steps }
    public func entering(_ i: Int) -> Place { Place(menu, steps + [i]) }
}

/// One slot of a ring.
public struct SlotInfo: Equatable, Sendable {
    public let id: String
    public let kind: SlotKind
    /// What the HUD would title it (the label, else a default by action).
    public let title: String
    public let label: String?
    public let action: MenuAction?
    /// Tacquin loads it disabled, and why.
    public let disabled: String?
}

public struct RingInfo: Equatable, Sendable {
    public let slots: [SlotInfo]
    /// The shared ring this is, or is in (edits change every menu that uses it).
    public let shared: String?
    public var count: Int { slots.count }
}

public struct MenuDoc: Equatable, Sendable {
    /// The store: the file's own JSON (schema 1 migrated), with every edit applied.
    public let json: JSON
    /// `json` as Save writes it (pretty-printed, keys sorted).
    public let bytes: Data
    /// ShellCore's decode of `bytes`; nil when Tacquin cannot decode it (then nothing is editable).
    public let file: MenuFile?
    /// Tacquin's verdict on `bytes`.
    public let verdict: Verdict
    /// Where `~/` openFile paths point (the real home in the app, a fixed one in tests).
    public let home: String

    public static let writer = "Tacquin Config v0"
    static let newer = "a newer Tacquin Config made it"

    init(json: JSON, home: String) {
        self.json = json
        self.home = home
        bytes = MenuDoc.encode(json)
        file = try? JSONDecoder().decode(MenuFile.self, from: bytes)
        verdict = Verdict.of(bytes, home: home)
    }

    static func encode(_ j: JSON) -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(j)) ?? Data()
    }

    /// File bytes to a document. Schema 2 as is. Schema 1 migrated on the JSON (docs/18 §3: the config app applies the
    /// migration, then saves): `menu` becomes `menus.default`, every other key is kept. Refused: over Tacquin's byte or
    /// nesting limit, not a JSON object, no integer `schema`, or a schema this build does not know (written by a newer
    /// Tacquin Config): such a file is never opened for writing.
    public static func open(_ d: Data, home: String) -> Result<MenuDoc, Refusal> {
        func no(_ why: String) -> Result<MenuDoc, Refusal> { .failure(Refusal([why])) }
        guard d.count <= Verdict.maxBytes else { return no("the file is over \(Verdict.maxBytes / 1024) KB, so Tacquin does not read it") }
        guard !Verdict.nestingExceeds(d, limit: Verdict.maxNesting) else {
            return no("nested deeper than \(Verdict.maxNesting) brackets, so Tacquin does not read it")
        }
        let j: JSON
        do { j = try JSONDecoder().decode(JSON.self, from: d) } catch { return no(Verdict.describe(error)) }
        guard case .object(var o) = j else { return no("not a JSON object") }
        guard case .int(let schema)? = o["schema"] else { return no("no integer \"schema\": not opened for writing") }
        switch schema {
        case MenuFile.schema:
            break
        case 1:
            // Tacquin ignores these keys in a schema 1 file; after the migration it would read them.
            let later = ["menus", "apps", "rings", "clipboard", "dial"].filter { o[$0] != nil }
            guard later.isEmpty else {
                return no("a schema 1 file with schema 2 keys (\(later.joined(separator: ", "))): remove them, or set schema 2 by hand")
            }
            guard let menu = o["menu"] else { return no("a schema 1 file without \"menu\"") }
            o["menu"] = nil
            o["menus"] = .object(["default": menu])
            o["schema"] = .int(MenuFile.schema)
        default:
            return no("schema \(schema)\(schema > MenuFile.schema ? " (\(newer))" : ""): this Tacquin Config reads 1 and \(MenuFile.schema), so it does not open the file for writing")
        }
        return .success(MenuDoc(json: .object(o), home: home))
    }

    /// The built-in menu (`MenuTree.builtin`) as a schema 2 file: the start when there is no menu.json.
    public static func builtin(home: String) -> MenuDoc {
        MenuDoc(json: JSON(MenuFile.migrate1to2(.builtin)), home: home)
    }

    /// The starter menus (ShellCore/Starter.swift): what Tacquin shows, and this app starts from, when there is no menu.json.
    public static func starter(home: String) -> MenuDoc { MenuDoc(json: JSON(MenuFile.starter), home: home) }

    /// What Save writes: `revision` raised by one, `writer` set (docs/18 §1). Its verdict is that of these bytes.
    public func stamped() -> MenuDoc {
        var j = json
        if case .int(let r)? = j.at([.key("revision")]) { j.set([.key("revision")], .int(r &+ 1)) } else { j.set([.key("revision")], .int(1)) }
        j.set([.key("writer")], .string(MenuDoc.writer))
        return MenuDoc(json: j, home: home)
    }

    public var menuNames: [String] { (file?.menus.keys).map { $0.sorted() } ?? [] }
    public var appRows: [MenuAppRow] { file?.apps ?? [] }

    /// The menus on the two-finger dial, clockwise from the top: the file's list, else the ones Tacquin picks (`Wheel.menus`), with the open
    /// app's own among them. Never more than Tacquin takes: a longer list by hand is one it rejects, and an edit then mends it.
    public var dial: [String] {
        guard let file else { return [] }
        if let own = file.dial, !own.isEmpty { return Array(own.prefix(WheelParams.menus.upperBound)) }
        return Wheel.menus(verdict.set ?? .builtin, current: "default", app: true)
    }

    /// docs/19 §3 "what will this app get": Tacquin's own resolution (exact id, longest prefix, default). nil while Tacquin
    /// rejects the file.
    public func menuKey(for bundleID: String) -> String? { verdict.set?.menu(for: bundleID).key }

    // MARK: Where a ring is

    struct Located {
        /// The ring's JSON path in the store.
        let path: [JSONKey]
        let ring: MenuRing
        /// Tacquin's compiled ring at this place: only in a menu it compiles (not a dropped menu or a rejected file).
        let compiled: [CompiledNode]?
        let shared: String?
    }

    /// Walks the decoded file: a branch's own `ring`, else the shared ring its `use` names.
    func locate(_ p: Place) -> Located? {
        guard let f = file, var ring = f.menus[p.menu] else { return nil }
        var path: [JSONKey] = [.key("menus"), .key(p.menu)], shared: String?
        for s in p.steps {
            guard ring.source == nil, ring.nodes.indices.contains(s), ring.nodes[s].kind == .branch else { return nil }
            let n = ring.nodes[s]
            if let r = n.ring {
                path += [.key("nodes"), .index(s), .key("ring")]
                ring = r
            } else if let u = n.use, let r = f.rings[u] {
                (path, ring, shared) = ([.key("rings"), .key(u)], r, u)
            } else {
                return nil
            }
        }
        return Located(path: path, ring: ring, compiled: verdict.set?.menus[p.menu]?.rings[p.steps], shared: shared)
    }

    /// Slot `i` of the ring at `p` opens a ring the editor can show: not one Tacquin fills (`source`), and in a menu Tacquin compiles,
    /// only where Tacquin has that ring too (a branch it loads disabled is not entered).
    public func canEnter(_ p: Place, _ i: Int) -> Bool {
        guard let here = locate(p), here.ring.source == nil, let there = locate(p.entering(i)), there.ring.source == nil else { return false }
        return here.compiled == nil || there.compiled != nil
    }

    // MARK: What a ring shows

    /// nil for a ring Tacquin fills (`source`): it has no nodes of its own.
    public func ring(at p: Place) -> RingInfo? {
        guard let loc = locate(p), loc.ring.source == nil else { return nil }
        let slots = loc.ring.nodes.enumerated().map { i, n -> SlotInfo in
            SlotInfo(id: n.id, kind: n.kind, title: MenuDoc.title(n.kind, id: n.id, label: n.label, action: n.action), label: n.label, action: n.action,
                     disabled: loc.compiled.flatMap { $0.indices.contains(i) ? $0[i].disabled : nil })
        }
        return RingInfo(slots: slots, shared: loc.shared)
    }

    /// The HUD's title rule (RingModel.title, docs/18 §1 "Label default"), with the machine's names left out: the config
    /// app reads no Dock, running list, window list or clipboard.
    static func title(_ kind: SlotKind, id: String, label: String?, action: MenuAction?) -> String {
        if kind == .branch { return (label ?? id) + " ▸" }
        if let label { return label }
        switch kind {
        case .empty: return "Empty"
        case .branch, .leaf: break
        }
        switch action {
        case .openApp(let k)?: return "Dock app \(k)"
        case .openFixedApp(let b)?: return String(b.split(separator: ".").last ?? "")
        case .openRunning(let k)?: return "Running app \(k)"
        case .openURL?: return "Open URL"
        case .openFile?: return "Open File"
        case .openRecent(let k)?: return "Recent \(k)"
        case .raiseWindow(let k)?: return "Window \(k)"
        case .copyClip(let k)?: return "Clip \(k)"
        case .snapWindow(let to)?: return SnapPlace(rawValue: to)?.title ?? "Snap \(to.prefix(20))"
        case .openSet?: return "Set"
        case .screenshotArea(let to)?: return ScreenshotTo(rawValue: to)?.title ?? "Shot \(to.prefix(20))"
        case .back(let k)?: return k.title
        case .hide?: return "Hide"
        case .reveal?: return "Reveal"
        case .quit?: return "Quit"
        case .shelf?: return "Shelf"
        case .unsupported(let t)?: return "(\(t.prefix(20)))"
        case .appCommand?, nil: return id     // never in a file
        }
    }
}

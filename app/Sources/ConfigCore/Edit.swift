// ConfigCore — the edits (docs/18 §6, slice M8). Each is one whole transition on the JSON store, then judged by Tacquin's
// own validator: an edit that adds anything to `Verdict.problems` (a rejected file, a dropped menu, a node Tacquin would
// load disabled) is refused with the validator's words, and the document stays as it was. Problems the file already had
// (a hand-written runShortcut node, say) never block an edit elsewhere. Pure.
import Foundation
import ShellCore

public enum Edit: Equatable, Sendable {
    /// nil or "" removes the label (the default title then shows).
    case label(Place, Int, String?)
    /// Removes the node's own icon, so it shows the one its action has.
    case noIcon(Place, Int)
    /// Makes the slot a leaf with this action (type and target together).
    case action(Place, Int, MenuAction)
    case empty(Place, Int)
    /// Makes the slot a branch with its own ring of `count` empty nodes.
    case branch(Place, Int, count: Int)
    /// An empty node at `at` (later nodes move one sector clockwise).
    case insert(Place, at: Int)
    case remove(Place, Int)
    case move(Place, from: Int, to: Int)
    /// A new menu: a copy of the file's default menu, else of the built-in one.
    case addMenu(String)
    case removeMenu(String)
    /// The menu under another name, everywhere the file names it: its app rows and the dial too.
    case renameMenu(String, to: String)
    /// What the two-finger dial holds, clockwise from the top; nil: Tacquin picks.
    case dial([String]?)
    case addApp(MenuAppRow)
    /// App row `i` now names this menu; its other keys (unknown ones included) are kept.
    case appMenu(Int, String)
    case removeApp(Int)
}

extension MenuDoc {
    public func applying(_ e: Edit) -> Result<MenuDoc, Refusal> {
        guard file != nil else {
            return .failure(Refusal(["Tacquin cannot read this file (\(verdict.rejected.first ?? "?")): fix it by hand first"]))
        }
        let j: JSON
        switch transformed(e) {
        case .failure(let r): return .failure(r)
        case .success(let x): j = x
        }
        let next = MenuDoc(json: j, home: home)
        // In a menu Tacquin could not load before this edit, a dead item is not the edit's doing: it only shows now. One that bars every
        // save (`placement`) keeps the file unsaved until it is mended too (SimplePage.save).
        let shown = next.verdict.disabled.filter { verdict.set?.menus[$0.menu] == nil }.map(\.problem)
        let added = next.verdict.problems.subtracting(verdict.problems).subtracting(shown)
        guard added.isEmpty else { return .failure(Refusal(added.sorted())) }
        return .success(next)
    }

    func transformed(_ e: Edit) -> Result<JSON, Refusal> {
        func no(_ why: String) -> Result<JSON, Refusal> { .failure(Refusal([why])) }
        func set(_ path: [JSONKey], _ v: JSON?) -> Result<JSON, Refusal> {
            var j = json
            return j.set(path, v) ? .success(j) : no("that part of the file is not there")
        }
        func apps() -> [JSON] { if case .array(let a)? = json.at([.key("apps")]) { return a } else { return [] } }

        switch e {
        case .label(let p, let i, let l):
            return node(p, i) { $0["label"] = l.flatMap { $0.isEmpty ? nil : .string($0) } }
        case .noIcon(let p, let i):
            return node(p, i) { $0["icon"] = nil }
        case .action(let p, let i, let a):
            return node(p, i) { o in
                o["kind"] = .string("leaf"); o["action"] = JSON(a); o["ring"] = nil; o["use"] = nil
            }
        case .empty(let p, let i):
            return node(p, i) { o in
                o["kind"] = .string("empty"); o["action"] = nil; o["ring"] = nil; o["use"] = nil
            }
        case .branch(let p, let i, let n):
            guard (2...8).contains(n) else { return no("a ring has 2 to 8 nodes") }
            let kids = freshIDs(n).map(MenuDoc.emptyNode)
            return node(p, i) { o in
                o["kind"] = .string("branch"); o["action"] = nil; o["use"] = nil; o["ring"] = .object(["nodes": .array(kids)])
            }
        case .insert(let p, let at):
            let id = freshIDs(1)[0]
            return ring(p) { nodes in
                guard nodes.count < 8 else { return "a ring has at most 8 nodes" }
                guard (0...nodes.count).contains(at) else { return "no place \(at + 1) in this ring" }
                nodes.insert(MenuDoc.emptyNode(id), at: at)
                return nil
            }
        case .remove(let p, let i):
            return ring(p) { nodes in
                guard nodes.indices.contains(i) else { return "no slot \(i + 1) here" }
                guard nodes.count > 2 else { return "a ring has at least 2 nodes" }
                nodes.remove(at: i)
                return nil
            }
        case .move(let p, let from, let to):
            return ring(p) { nodes in
                guard nodes.indices.contains(from), nodes.indices.contains(to) else { return "no such slot" }
                nodes.insert(nodes.remove(at: from), at: to)
                return nil
            }
        case .addMenu(let name):
            guard file?.menus[name] == nil else { return no("a menu named \(name) exists") }
            return set([.key("menus"), .key(name)], json.at([.key("menus"), .key("default")]) ?? JSON(MenuTree.builtin.menu))
        case .removeMenu(let name):
            guard file?.menus[name] != nil else { return no("no menu named \(name)") }
            return set([.key("menus"), .key(name)], nil)
        case .renameMenu(let old, let new):
            guard old != "default", let menu = json.at([.key("menus"), .key(old)]) else { return no("no menu named \(old) that can be renamed") }
            guard !new.isEmpty else { return no("a menu needs a name") }
            guard new != "default", file?.menus[new] == nil else { return no("a menu named \(new) exists") }
            var j = json
            j.set([.key("menus"), .key(old)], nil)
            j.set([.key("menus"), .key(new)], menu)
            for (i, row) in appRows.enumerated() where row.menu == old { j.set([.key("apps"), .index(i), .key("menu")], .string(new)) }
            for (i, name) in (file?.dial ?? []).enumerated() where name == old { j.set([.key("dial"), .index(i)], .string(new)) }
            return .success(j)
        case .dial(let menus):
            if let n = menus?.count {
                guard n >= WheelParams.menus.lowerBound else { return no("the dial holds at least 2 menus") }
                guard n <= WheelParams.menus.upperBound else { return no("the dial holds at most \(WheelParams.menus.upperBound) menus") }
            }
            return set([.key("dial")], menus.map { .array($0.map(JSON.string)) })
        case .addApp(let row):
            return set([.key("apps")], .array(apps() + [JSON(row)]))
        case .appMenu(let i, let name):
            return set([.key("apps"), .index(i), .key("menu")], .string(name))
        case .removeApp(let i):
            var a = apps()
            guard a.indices.contains(i) else { return no("no app row \(i + 1)") }
            a.remove(at: i)
            return set([.key("apps")], .array(a))
        }
    }

    /// Rewrites the node array of the ring at `p` (`body` returns why not, or nil). A dynamic ring is read-only.
    func ring(_ p: Place, _ body: (inout [JSON]) -> String?) -> Result<JSON, Refusal> {
        guard let loc = locate(p) else { return .failure(Refusal(["that ring is not in the file"])) }
        guard loc.ring.source == nil else { return .failure(Refusal(["a dynamic ring is read-only here: edit it by hand"])) }
        let at = loc.path + [.key("nodes")]
        guard case .array(var nodes)? = json.at(at) else { return .failure(Refusal(["that ring has no nodes"])) }
        if let why = body(&nodes) { return .failure(Refusal([why])) }
        var j = json
        j.set(at, .array(nodes))
        return .success(j)
    }

    /// Rewrites slot `i`'s node object in place: its other keys (unknown ones included) are kept.
    func node(_ p: Place, _ i: Int, _ body: (inout [String: JSON]) -> Void) -> Result<JSON, Refusal> {
        ring(p) { nodes in
            guard nodes.indices.contains(i), case .object(var o) = nodes[i] else { return "no slot \(i + 1) here" }
            body(&o)
            nodes[i] = .object(o)
            return nil
        }
    }

    static func emptyNode(_ id: String) -> JSON { .object(["id": .string(id), "kind": .string("empty")]) }

    /// `node-k` ids unused anywhere in the file, the ids a dynamic ring mints (`<branch id>-<k>`) included: a shared
    /// ring is expanded into several menus, so unique per file is the safe reading of "unique per menu".
    func freshIDs(_ n: Int) -> [String] {
        var taken = Set<String>()
        func walk(_ r: MenuRing, depth: Int) {
            guard depth <= CompiledMenu.maxDepth + 1 else { return }
            for node in r.nodes {
                taken.insert(node.id)
                guard let c = node.ring else { continue }
                if let s = c.source { for k in 0..<min(max(s.count, 0), 8) { taken.insert("\(node.id)-\(s.start &+ k)") } }
                walk(c, depth: depth + 1)
            }
        }
        file?.menus.values.forEach { walk($0, depth: 1) }
        file?.rings.values.forEach { walk($0, depth: 1) }
        var out: [String] = [], k = 1
        while out.count < n {
            if !taken.contains("node-\(k)") { out.append("node-\(k)") }
            k += 1
        }
        return out
    }
}

/// The editor's state: the document, where it is and what is selected. The window only shows this and calls these; it decides nothing.
public struct Editor: Sendable {
    public private(set) var doc: MenuDoc
    /// The document as last opened or saved (for "unsaved changes").
    public private(set) var base: JSON
    public private(set) var place: Place
    public private(set) var selected: Int?
    /// The menu shown was opened from the dial's page, so `back` leads there.
    public private(set) var fromDial = false

    public init(_ doc: MenuDoc) {
        self.doc = doc
        base = doc.json
        place = Place("default")
        normalise()
    }

    public var ring: RingInfo? { doc.ring(at: place) }
    public var unsaved: Bool { doc.json != base }

    /// All of `edits` as one change, or none of them: then why, with the editor as it was.
    public mutating func perform(_ edits: [Edit]) -> Refusal? {
        var d = doc
        for e in edits {
            switch d.applying(e) {
            case .success(let n): d = n
            case .failure(let r): return r
            }
        }
        for case .renameMenu(place.menu, to: let new) in edits { place.menu = new }
        doc = d
        normalise()
        return nil
    }

    /// `then` (undo, redo) as the next change after this one: its document with this one's revision, which only goes up.
    public func going(to then: Editor) -> Editor {
        var e = then, j = then.doc.json
        j.set([.key("revision")], doc.json.at([.key("revision")]))
        e.doc = MenuDoc(json: j, home: doc.home)
        return e
    }

    public mutating func select(_ i: Int?) { selected = i }

    /// Into the folder at `i`, or the menu at place `i` of the dial.
    @discardableResult
    public mutating func enter(_ i: Int) -> Bool {
        if place == .dial {
            guard doc.dial.indices.contains(i), case let menu = Place(doc.dial[i]), doc.locate(menu) != nil else { return false }
            go(menu)
            fromDial = true
            return true
        }
        guard doc.canEnter(place, i) else { return false }
        place = place.entering(i)
        selected = nil
        return true
    }

    /// One ring up, or back to the dial; the branch (the menu) that was entered is selected.
    public mutating func back() {
        if let s = place.steps.popLast() {
            selected = s
        } else if fromDial {
            let menu = place.menu
            go(.dial)
            selected = doc.dial.firstIndex(of: menu)
        }
    }

    public mutating func go(_ p: Place) {
        place = p
        selected = nil
        fromDial = false
        normalise()
    }

    /// After a load or a save: the new document becomes the base; the place is kept where it still exists.
    public mutating func reset(_ d: MenuDoc) {
        doc = d
        base = d.json
        normalise()
    }

    mutating func normalise() {
        while doc.ring(at: place) == nil, !place.steps.isEmpty { place.steps.removeLast() }
        if place != .dial, doc.locate(place) == nil {
            let names = doc.menuNames
            place = Place(names.contains("default") ? "default" : names.first ?? "default")
            fromDial = false
        }
        if let s = selected, s >= (place == .dial ? doc.dial.count : ring?.count ?? 0) { selected = nil }
    }
}

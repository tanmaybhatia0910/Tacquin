// ShellCore — the adaptive menu (owner, 2026-12-27): a wheel made of the open app's own menus, for any app, with nothing to set up.
// Platform's AppMenus reads the menu bar; this picks what goes on the ring and builds it with the menu file's own compiler. PURE.
// The ring mirrors the menu bar, in its order: up to 8 menus (File, Edit, View ...), each with up to 8 commands. The choice rests on
// structure only, never on words, so it is the same in every language: commands with a keyboard shortcut first, since an app
// gives those to what people use most; the rest only fill a menu that has fewer than 4.

/// One command as read. The id is all that travels on: AppMenus finds the command by it again when it is picked.
public struct AppCommand: Codable, Equatable, Sendable {
    public let id: UInt64
    public let title: String
    public let shortcut: Bool
    /// The shortcut as menus write it ("⇧⌘S"), drawn in the icon's place; "" when there is none or it has no plain sign.
    public let key: String
    public init(id: UInt64, title: String, shortcut: Bool, key: String = "") { self.id = id; self.title = title; self.shortcut = shortcut; self.key = key }

    /// From what Accessibility says of a menu item: the key's character or its key code, and the modifiers (1 Shift, 2 Option, 4 Control,
    /// 8 no Command). Anything else in them (the Globe key), or a key without a sign here, gives "": nothing is better than wrong.
    public static func key(_ char: String, code: Int?, modifiers: Int) -> String {
        let signs = [36: "↩", 48: "⇥", 49: "Space", 53: "⎋", 76: "⌤", 115: "↖", 116: "⇞", 119: "↘", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        let k = code.flatMap { signs[$0] } ?? (["\t", "\u{19}"].contains(char) ? "⇥" : nil) ?? (char.count == 1 && char.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value != 0x7F && !(0xE000...0xF8FF).contains($0.value) } ? char.uppercased() : "")
        guard !k.isEmpty, (0..<16).contains(modifiers) else { return "" }
        return (modifiers & 4 != 0 ? "⌃" : "") + (modifiers & 2 != 0 ? "⌥" : "") + (modifiers & 1 != 0 ? "⇧" : "") + (modifiers & 8 != 0 ? "" : "⌘") + k
    }
}

public struct AppMenuPart: Codable, Equatable, Sendable {
    public let title: String
    public let commands: [AppCommand]
    public init(title: String, commands: [AppCommand]) { self.title = title; self.commands = commands }

    /// At most 8, in the menu's own order, so each keeps its place.
    var picked: [AppCommand] {
        let named = commands.filter { ClipRow(id: $0.id, label: $0.title) != nil }
        var keep = Set(named.filter(\.shortcut).prefix(8).map(\.id))
        for c in named where keep.count < 4 { keep.insert(c.id) }
        return named.filter { keep.contains($0.id) }
    }
}

/// What the bottom edge does in an app (docs/19 "Edges that fit the app"): its own commands for the next and previous tab, or to zoom.
/// Found by their shortcuts, never by words, so it is the same in every language.
public struct EdgeJob: Equatable, Sendable {
    public enum Kind: String, Sendable { case tabs, zoom }
    public let kind: Kind
    /// To the right: the next tab, or closer. To the left: the previous one, or further away.
    public let right: UInt64, left: UInt64

    /// Only ⌃⇥: ⇧⌘] moves between tabs in some apps and brings a shape to the front in others.
    static let keys: [Kind: (right: [String], left: [String])] = [.tabs: (["⌃⇥"], ["⌃⇧⇥"]), .zoom: (["⌘+", "⌘=", "⇧⌘+", "⇧⌘="], ["⌘-", "⌘−"])]
    /// Where one zooms all day and seldom changes tabs.
    // shortcut: a list by hand; let the person choose per app when somebody asks
    static let canvas = ["com.figma.", "com.bohemiancoding.sketch", "com.adobe.", "com.seriflabs.", "com.mcneel.", "com.autodesk.", "org.blenderfoundation.", "com.apple.preview"]

    /// The jobs the app offers, the first to be tried first: macOS gives many apps tab commands that are off while a window has no tabs.
    public static func all(in parts: [AppMenuPart], app: String?) -> [EdgeJob] {
        let id = app?.lowercased() ?? ""
        let order: [Kind] = canvas.contains { id.hasPrefix($0) } ? [.zoom, .tabs] : [.tabs, .zoom]
        return order.compactMap { kind in
            guard let k = keys[kind] else { return nil }
            // A pair stands together in one menu; two apart are something else (⌘- deletes cells in a spreadsheet).
            return parts.lazy.compactMap { p -> EdgeJob? in
                guard let r = p.commands.firstIndex(where: { k.right.contains($0.key) }), let l = p.commands.firstIndex(where: { k.left.contains($0.key) }), abs(r - l) <= 2 else { return nil }
                return EdgeJob(kind: kind, right: p.commands[r].id, left: p.commands[l].id)
            }.first
        }
    }
}

extension CompiledMenu {
    /// nil when the app has nothing to show (no menu bar, unreadable, or under 2 commands).
    static func adaptive(_ parts: [AppMenuPart]) -> CompiledMenu? {
        /// Cleaned as a clipboard label is: no control or direction characters, one line, 24 characters; and within the compiler's own limit,
        /// so one odd title never costs the whole menu.
        func label(_ s: String) -> String { String(String.UnicodeScalarView((ClipRow(id: 0, label: s)?.label ?? "").unicodeScalars.prefix(maxLabelLength))) }
        func ring(_ n: [MenuNode], _ id: String) -> [MenuNode] { n.count == 1 ? n + [.empty("\(id)-gap")] : n }
        var root: [MenuNode] = [], total = 0
        for (i, p) in parts.enumerated() where root.count < 8 {
            let c = p.picked
            guard !c.isEmpty, !label(p.title).isEmpty else { continue }
            total += c.count
            root.append(.branch("app-\(i)", label: label(p.title), ring(c.enumerated().map { k, x in .leaf("app-\(i)-\(k)", .appCommand(id: x.id, key: x.key), label: label(x.title)) }, "app-\(i)")))
        }
        guard total >= 2 else { return nil }
        return try? compile(MenuTree(menu: MenuRing(ring(root, "app")))).get()
    }
}

extension MenuSet {
    /// The adaptive menu's name on the dial. No menu file can hold it: a name there is only [a-z0-9-].
    public static let appKey = "This app"

    /// Whether the file itself names a menu for this app (and it loaded): that one wins over the adaptive menu.
    func hasRow(for bundleID: String?) -> Bool {
        guard let id = bundleID?.lowercased() else { return false }
        return exact[id] != nil || prefixes.keys.contains { id.hasPrefix($0) }
    }
}

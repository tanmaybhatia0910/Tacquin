// ConfigCore — the page's decisions (owner, 2026-12-27: simpler and easy to use): what an item can do in
// plain words, what a menu and an item are called, which apps get a menu, the edits one pick makes, why one is refused, and undo. Every
// change still goes through `Edit` and Tacquin's own validator. What the page does not offer is shown with a note and kept as it is. Pure.
import Foundation
import ShellCore

/// Bundle id (lowercase) to the name people know the app by.
public typealias AppNames = [String: String]

public enum SimpleChoice: CaseIterable, Sendable {
    case app, website, file, several, place, hide, quit, reveal, screenshot, clipboard, shelf, back, folder, nothing, dock, running, recent, window

    public static let groups: [(title: String, choices: [SimpleChoice])] = [
        ("Open", [.app, .website, .file, .several]),
        ("What is under the pointer", [.place, .hide, .quit, .reveal]),
        ("Tools", [.screenshot, .clipboard, .shelf, .back]),
        ("Other", [.folder, .nothing]),
        ("Less common", [.dock, .running, .recent, .window]),
    ]

    public var title: String {
        switch self {
        case .app: return "Open an app"
        case .website: return "Open a website"
        case .file: return "Open a file or folder"
        case .several: return "Open several things at once"
        case .place: return "Move this window"
        case .hide: return "Hide this app"
        case .quit: return "Quit this app"
        case .reveal: return "Show this app in Finder"
        case .screenshot: return "Take a screenshot"
        case .clipboard: return "Clipboard item"
        case .shelf: return "Open the shelf"
        case .back: return "Go back"
        case .folder: return "More items (a folder)"
        case .nothing: return "Nothing"
        case .dock: return "Open an app in the Dock"
        case .running: return "Open a running app"
        case .recent: return "Open a recent file"
        case .window: return "Show a window"
        }
    }

    /// As the real menu draws it (HUD InkRing.symbol, MenuAction.symbol).
    public var symbol: String {
        switch self {
        case .app, .dock, .running: return "app"
        case .website: return "link"
        case .file, .recent: return "doc"
        case .several: return "rectangle.3.group"
        case .place: return "macwindow.on.rectangle"
        case .hide: return "eye.slash"
        case .quit: return "xmark.circle"
        case .reveal: return "folder"
        case .screenshot: return "camera.viewfinder"
        case .clipboard: return "doc.on.clipboard"
        case .shelf: return "tray.full"
        case .back: return "arrow.uturn.backward"
        case .folder: return "ellipsis.circle"
        case .nothing: return "circle.dashed"
        case .window: return "macwindow"
        }
    }

    public var hint: String? {
        switch self {
        case .app, .website, .file, .nothing: return nil
        case .several: return "Opens everything on this list, in order."
        case .place: return "Moves the window under the pointer."
        case .hide: return "Hides the app under the pointer."
        case .quit: return "Quits the app under the pointer."
        case .reveal: return "Shows the app under the pointer in Finder."
        case .screenshot: return "You draw the area each time."
        case .clipboard: return "Copies it again, ready to paste. Works while Clipboard history is on in Tacquin's menu-bar icon."
        case .shelf: return "Shows the files you dropped on the shelf, to drag them out together. Works while dropping files is on in Tacquin's menu-bar icon."
        case .back: return nil
        case .folder: return "Opens more items."
        case .dock: return "Opens whichever app has this place in your Dock. Finder is the first."
        case .running: return "Counts the apps that are open, starting with the one opened first."
        case .recent: return "Opens a file you used lately. Works while Recent files is on in Tacquin's menu-bar icon."
        case .window: return "Brings a window of the app under the pointer to the front. The one opened first is the first."
        }
    }

    static let nth = ["first", "second", "third", "fourth", "fifth", "sixth", "seventh", "eighth", "ninth", "tenth", "eleventh", "twelfth", "thirteenth",
                      "fourteenth", "fifteenth", "sixteenth"]

    /// The closed list behind this choice; the first is what a fresh pick does. Empty: it needs something picked or typed.
    public var options: [(title: String, action: MenuAction)] {
        func places(_ n: Int, _ make: (Int) -> MenuAction) -> [(title: String, action: MenuAction)] {
            SimpleChoice.nth.prefix(n).enumerated().map { ("The \($1)", make($0 + 1)) }
        }
        func newest(_ n: Int, _ make: (Int) -> MenuAction) -> [(title: String, action: MenuAction)] {
            SimpleChoice.nth.prefix(n).enumerated().map { ($0 == 0 ? "The newest" : "The \($1) newest", make($0 + 1)) }
        }
        switch self {
        case .app, .website, .file, .several, .folder, .nothing: return []
        case .place: return SnapPlace.allCases.map { ($0.title, .snapWindow(to: $0.rawValue)) }
        case .hide: return [(title, .hide)]
        case .quit: return [(title, .quit)]
        case .reveal: return [(title, .reveal)]
        case .shelf: return [(title, .shelf)]
        case .screenshot: return [("Copy it to the clipboard", .screenshotArea(to: ScreenshotTo.clipboard.rawValue)),
                                  ("Save it on the Desktop", .screenshotArea(to: ScreenshotTo.file.rawValue))]
        // Tacquin keeps 15 and takes 16 recent files, but shows no more than these.
        case .clipboard: return newest(7) { .copyClip(index: $0) }
        case .recent: return newest(CompiledMenu.maxRecentItems) { .openRecent($0) }
        // As far as Tacquin's validator goes (`CompiledMenu.compileNode`).
        case .dock: return places(12) { .openApp(dock: $0) }
        case .running: return places(CompiledMenu.maxRunning) { .openRunning($0) }
        case .window: return places(8) { .raiseWindow(index: $0) }
        case .back: return [("To the app I used before", .back(.backToApp)), ("Show the app I just hid", .back(.unhideLast)),
                            ("Open the app I just quit", .back(.reopenLastQuit))]
        }
    }

    /// nil: not one of these answers, so it is kept as it is.
    static func of(_ a: MenuAction) -> SimpleChoice? {
        switch a {
        case .openFixedApp: return .app
        case .openURL: return .website
        case .openFile: return .file
        case .openSet(let items): return items.contains(.invalid) ? nil : .several
        default: return allCases.first { $0.options.contains { $0.action == a } }
        }
    }
}

/// One item as the page shows it.
public struct SimpleItem: Equatable, Sendable {
    /// Its own name, else the automatic one; "" for an empty place.
    public let title: String
    /// The name the person gave it; "" while it has the automatic one.
    public let name: String
    public let automatic: String
    /// An icon of its own (it wins, if macOS has it), and the one its action has.
    public let icon: String?
    public let symbol: String
    /// The app it opens, for that app's icon.
    public let app: String?
    /// nil: none of the answers here, and `note` says what it is.
    public let choice: SimpleChoice?
    public let action: MenuAction?
    public let note: String?
    /// Tacquin loads it dead, and picking an answer again mends it.
    public let off: Bool
    /// On the two-finger dial: the menu in this place, when it can be opened and changed here.
    public var menu: String? = nil
    public var empty: Bool { choice == .nothing }
    public var opens: Bool { choice == .folder || menu != nil }
}

public struct SimpleMenu: Equatable, Sendable {
    /// Its key in the file.
    public let key: String
    public let title: String
    /// The first app that gets it, for the icon.
    public let app: String?
    public var deletable: Bool { key != "default" }
}

public enum Simple {
    static let folderName = "More"

    /// The installed app's name, else the last part of its id as a word ("com.apple.mail": "Mail").
    public static func appName(_ id: String, _ names: AppNames) -> String { names[id.lowercased()] ?? word(id.split(separator: ".").last ?? "") }

    static func word(_ s: some StringProtocol) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// "https://www.example.com/x" reads "example.com".
    static func host(_ url: String) -> String {
        guard let h = URL(string: url)?.host(), !h.isEmpty else { return "Website" }
        return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h
    }

    static func fileName(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? "Your disk" }

    /// One of several things: what it is called and its symbol.
    public static func thing(_ t: SetItem, _ names: AppNames) -> (title: String, symbol: String) {
        switch t {
        case .app(let id): return (appName(id, names), "app")
        case .url(let u): return (host(u), "link")
        case .path(let p): return (fileName(p), MenuAction.openFile(path: p).symbol ?? "doc")
        case .invalid: return ("Something else", "questionmark.circle")
        }
    }

    static func automatic(_ a: MenuAction, _ names: AppNames) -> String {
        switch a {
        case .openFixedApp(let id): return appName(id, names)
        case .openURL(let u): return host(u)
        case .openFile(let p): return fileName(p)
        case .openSet: return "Several things"
        case .reveal: return "Show in Finder"
        case .openApp(let k): return counted(k, "Dock app")
        case .openRunning(let k): return counted(k, "running app")
        case .openRecent(let k): return k == 1 ? "Newest file" : counted(k, "newest file")
        case .raiseWindow(let k): return counted(k, "window")
        case .copyClip: return "Clipboard item"
        case .hide, .quit, .back, .screenshotArea, .snapWindow, .shelf: return MenuDoc.title(.leaf, id: "", label: nil, action: a)
        case .unsupported, .appCommand: return "Something else"
        }
    }

    /// "Third Dock app": eight items in a row that all say "Dock app" could not be told apart.
    static func counted(_ k: Int, _ what: String) -> String { word(SimpleChoice.nth.indices.contains(k - 1) ? SimpleChoice.nth[k - 1] + " " + what : what) }

    /// The label that makes the real menu say the automatic name; nil where it already does, or finds a better one itself (the
    /// Dock's app, the clipboard's text).
    static func label(_ a: MenuAction, _ names: AppNames) -> String? {
        switch a {
        case .openFixedApp, .openURL, .openFile, .openSet, .reveal:
            let n = String(automatic(a, names).unicodeScalars.prefix(CompiledMenu.maxLabelLength).map(Character.init))
            return n == MenuDoc.title(.leaf, id: "", label: nil, action: a) ? nil : n
        default: return nil
        }
    }

    public static let shared = "This folder is shared: a change in it shows in every menu that uses it."

    /// What an item is that none of the answers fits. `inside`: the folder it names, if the file has it.
    static func note(_ n: MenuNode, inside: MenuRing?) -> String {
        if inside?.source != nil { return "Tacquin fills this folder by itself." }
        if n.use != nil, inside == nil { return "The folder this opens is missing from your menu file, so nothing happens." }
        switch n.action {
        case .openRecent?: return "This is an older recent file than Tacquin shows, so nothing happens."
        case .copyClip?: return "This is an older clipboard item than Tacquin shows, so nothing happens."
        default: return "This was set up by hand, so it is kept as it is."
        }
    }

    // MARK: The two-finger dial

    /// Its name, the same everywhere on the page. Tacquin's own switch for it is still called “Two-finger wheel”.
    public static let dialName = "Two-finger dial"
    public static let dialHow = "Tap with three fingers, then swipe two fingers towards the menu you want, and lift. Works while “Two-finger wheel” is on in Tacquin's menu-bar icon."
    public static let openApp = "The open app's commands"
    static let openAppNote = "File, Edit and the rest of the app you are in, while “Adapt to the open app” is on in Tacquin's menu-bar icon. The dial skips it in an app that has none."
    public static let offDialOnly = "Taken off the dial."
    public static let offDial = "Taken off the dial. The menu itself is still in your menus."
    public static let allOnDial = "Every menu Tacquin can use is on the dial. To make another one, use “Add a menu…”."

    // MARK: Export and import

    public static let exportName = "Tacquin Menus.json"
    public static let exported = "Exported. To get these menus back, choose “Import Menus…”, here or on another Mac."
    public static let notExported = "Nothing was exported: there is a mistake in your menu file. Click “What's wrong?” to see it."
    public static let notExportedYet = "Nothing was exported: this item needs at least two things. Add one more, or choose something else."
    public static let exportFailed = "That couldn't be saved there, so nothing was exported. Check that the disk has room, or choose another folder."
    public static let notExportedChanged = "Nothing was exported: your menus were changed somewhere else. Quit Tacquin Config, open it again, then export."
    public static let notKept = "Nothing was imported: a copy of your menus couldn't be kept first. Check that the disk has room."
    public static let exportOwnFolder = "Nothing was exported: that is Tacquin's own folder. Choose another place, such as the Desktop."

    public static func importQuestion(_ file: String) -> String { "Replace all your menus with the ones in “\(file)”?" }
    public static let importUndo = "Undo brings yours back while Tacquin Config is open. A copy also stays in Tacquin's folder."
    public static let importOverMistake = "Undo can't bring yours back, because there is a mistake in your menu file. A copy of it is kept beside it, as menu.json.bak."
    public static let imported = "Imported. Undo brings back the menus you had."
    public static let importedOnly = "Imported."
    public static let sameMenus = "Those are the menus you have already."
    public static let importUnreadable = "That file can't be read. Nothing was changed."
    public static let importLink = "That is a link or a folder. Choose the file itself. Nothing was changed."
    public static let importTooLarge = "That file is too large for Tacquin menus. Nothing was changed."
    public static let importNewer = "A newer Tacquin made that file. Get the newest version, then import it again. Nothing was changed."
    public static let importOther = "That is not a file with Tacquin menus, or it is damaged. Nothing was changed."
    public static let importMistake = "There is a mistake in that file, so Tacquin can't use it. Nothing was changed."
    /// What the page says after either.
    public static let transferWords = [exported, notExportedChanged, notKept, notExported, notExportedYet, exportFailed, exportOwnFolder, imported, importedOnly, sameMenus,
                                       importUnreadable, importLink, importTooLarge, importNewer, importOther, importMistake]

    // MARK: What the person typed or picked

    /// "wikipedia.org" gets its https://. An address with a scheme of its own is the validator's to judge.
    public static func webAddress(_ typed: String) -> Result<String, Refusal> {
        let t = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        // "mailto:me" and "ftp://x" name a scheme; "localhost:3000" is a host and its port.
        let schemed = t.contains("://") || t.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:[^0-9]", options: .regularExpression) != nil
        let u = schemed ? t : "https://" + t
        let h = URL(string: u)?.host() ?? ""
        guard CompiledMenu.webURLProblem(u) == nil, !h.isEmpty, schemed || h.contains(".") || h == "localhost" else {
            return .failure(Refusal([notAnAddress]))
        }
        return .success(u)
    }

    /// Why Tacquin would not open this file or folder, or nil.
    public static func fileProblem(_ path: String) -> String? { CompiledMenu.openFileProblem(path).map(plain) }

    /// A menu key from a name: [a-z0-9-], unused. `none`: for a name without a usable letter.
    public static func menuKey(for app: String, taken: [String], or none: String = "app") -> String {
        let latin = (app.applyingTransform(.toLatin, reverse: false) ?? app).folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
        let base = latin.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.joined(separator: "-").prefix(48)
        let name = base.isEmpty ? none : String(base), used = Set(taken + ["default"])
        return used.contains(name) ? (2...).lazy.map { "\(name)-\($0)" }.first { !used.contains($0) } ?? name : name
    }

    /// The place next to `i` in the direction the arrow points on screen: clockwise is right on the upper half and left on the lower.
    public static func neighbour(of i: Int, count n: Int, right: Bool) -> Int {
        guard n > 0 else { return i }
        let upper = cos(Double(i) / Double(n) * 2 * .pi) > -1e-9
        return (i + (right == upper ? 1 : n - 1)) % n
    }

    // MARK: Refusals

    static let notAnAddress = "That doesn't look like a web address."
    public static let broken = "Your menu file has a mistake in it that has to be fixed first. Click “What's wrong?” to see it."
    /// One of several mistakes is mended, on screen only.
    public static let unsaved = "Not saved yet: your menu file still has a mistake in it. Click “What's wrong?” to see it."

    /// What the validator's (or this module's) words hold, and the one plain sentence shown instead. Theirs only show in "What's wrong?".
    static let sentences: [(String, String)] = [
        ("the dial holds at least", "The two-finger dial needs at least two menus."),
        ("the dial holds at most", "The two-finger dial is full: it holds up to eight menus. Remove one first."),
        ("a menu needs a name", "That name has no letter or number in it. Try another one."),
        ("irreversible on the root", "Quit only works inside a folder, so nobody hits it by mistake. Add “More items (a folder)” and put it in there."),
        ("irreversible overlaps", "This would put Quit behind the spot that opens its folder, where a slip could hit it. First move Quit to another place in that folder."),
        ("at most 8", "This is full: it holds up to eight items."),
        ("at least 2", "This needs at least two items."),
        ("a set holds", "Choose at least two things, and no more than eight."),
        ("label of", "That name is too long. Try a shorter one."),
        (".app is a launcher", "That is an app. Use “Open an app” for it."),
        ("is a launcher", "Tacquin doesn't open programs or installers this way."),
        ("depth over", "Folders can't go any deeper than this."),
        ("URL", notAnAddress),
        ("path", "Tacquin can't open that file."),
        ("bundle id is not", "Tacquin can't open that app."),
        ("listed twice", "That app already has a menu."),
        (" over ", "Your menus are full. Remove something first."),
        (", over", "Your menus are full. Remove something first."),
        ("Tacquin cannot read", broken),
    ]
    static let otherwise = "Tacquin can't do that here, so nothing was changed."
    /// What the page says when something can't be done, and after an export or import; last, the one for words `plain` does not know.
    public static let refusals = [unsaved, allOnDial] + transferWords + sentences.map(\.1) + [otherwise]

    public static func plain(_ reasons: String) -> String { sentences.first { reasons.contains($0.0) }?.1 ?? otherwise }
}

extension MenuDoc {
    /// One sentence when Tacquin rejects the file or leaves a part of it out; nil: nothing is wrong.
    public var simpleTrouble: String? {
        verdict.problems.isEmpty ? nil : verdict.loads ? "Your menu file has a mistake in it, so a part of it doesn't work." : "Your menu file has a mistake in it, so Tacquin can't use it."
    }

    public func simpleItems(at p: Place, _ names: AppNames) -> [SimpleItem] {
        if p == .dial { return dialItems }
        guard let nodes = locate(p)?.ring.nodes, let slots = ring(at: p)?.slots else { return [] }
        return zip(nodes, slots).enumerated().map { i, pair in
            let (n, slot) = pair, choice: SimpleChoice?, automatic: String, symbol: String
            switch n.kind {
            case .empty: (choice, automatic, symbol) = (.nothing, "", "plus")
            case .branch: (choice, automatic, symbol) = (canEnter(p, i) ? .folder : nil, Simple.folderName, SimpleChoice.folder.symbol)
            case .leaf:
                choice = n.action.flatMap(SimpleChoice.of)
                automatic = n.action.map { Simple.automatic($0, names) } ?? "Something else"
                symbol = n.action?.symbol ?? choice?.symbol ?? "questionmark.circle"
            }
            var app: String?
            if case .openFixedApp(let id)? = n.action { app = id }
            let title = n.kind == .empty ? "" : n.label ?? automatic, off = choice != nil && slot.disabled != nil
            return SimpleItem(title: title, name: title == automatic ? "" : title, automatic: automatic,
                              icon: n.action == .quit ? nil : n.icon?.symbol, symbol: symbol, app: app, choice: choice, action: n.action,
                              note: choice == nil ? Simple.note(n, inside: locate(p.entering(i))?.ring)
                                  : off ? "Tacquin can't use this the way it is set. Choose again what it should do."
                                  : choice == .folder && n.ring == nil ? Simple.shared : nil, off: off)
        }
    }

    /// The dial's places, each as Tacquin draws it: the menu's own name (never its apps'), and the icon of the app Tacquin picks for it.
    var dialItems: [SimpleItem] {
        dial.map { key in
            let title = DialView.title(key), open = locate(Place(key)) != nil, left = verdict.set?.dropped[key] != nil, app = key == MenuSet.appKey
            let gone = !open && !app && key != "default"
            return SimpleItem(title: title, name: title, automatic: title, icon: nil, symbol: app ? "menubar.rectangle" : "circle.grid.cross", app: verdict.set?.menuApps[key], choice: nil, action: nil,
                              note: app ? Simple.openAppNote : left ? simpleWhere(key) : gone ? "This menu is missing from your menu file. Choose another one." : nil, off: left || gone, menu: open ? key : nil)
        }
    }

    // MARK: One pick, one list of edits (empty: nothing to change)

    /// Item `i` now does `a`. The name and icon it had said what it did before, so they go; while one website or one list is only being
    /// corrected they stay.
    public func simpleSet(_ p: Place, _ i: Int, _ a: MenuAction, _ names: AppNames) -> [Edit] {
        let items = simpleItems(at: p, names)
        guard items.indices.contains(i), items[i].action != a else { return [] }
        let old = items[i], choice = SimpleChoice.of(a)
        if old.choice == choice, choice == .website || choice == .several {
            return [.action(p, i, a), .label(p, i, old.name.isEmpty ? Simple.label(a, names) : old.name)]
        }
        return [.action(p, i, a), .noIcon(p, i), .label(p, i, Simple.label(a, names))]
    }

    /// A folder of four empty places. Named, or the real menu would show its id.
    public func simpleFolder(_ p: Place, _ i: Int) -> [Edit] { [.branch(p, i, count: 4), .noIcon(p, i), .label(p, i, Simple.folderName)] }

    public func simpleNothing(_ p: Place, _ i: Int) -> [Edit] { [.empty(p, i), .noIcon(p, i), .label(p, i, nil)] }

    /// The Name field: blank gives the automatic name back.
    public func simpleName(_ p: Place, _ i: Int, _ typed: String, _ names: AppNames) -> [Edit] {
        let items = simpleItems(at: p, names), t = typed.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        guard items.indices.contains(i), items[i].name != t, !items[i].empty else { return [] }
        let automatic = items[i].action.map { Simple.label($0, names) } ?? (items[i].automatic == Simple.folderName ? Simple.folderName : nil)
        return [.label(p, i, t.isEmpty ? automatic : t)]
    }

    /// Where a new place goes: after item `i`, or the nearest spot Tacquin accepts. One more item turns every folder a little, and Quit may
    /// not end up behind the spot that opens its own. Nowhere (the menu is full, say): after `i`, to be refused in words.
    public func simpleInsert(_ p: Place, after i: Int) -> Int {
        (0...(ring(at: p)?.count ?? 0)).sorted { (abs($0 - i - 1), $0) < (abs($1 - i - 1), $1) }.first { at in
            if case .success = applying(.insert(p, at: at)) { return true } else { return false }
        } ?? i + 1
    }

    // MARK: Menus

    /// "Everywhere else" first, then the rest by name.
    public func simpleMenus(_ names: AppNames) -> [SimpleMenu] {
        menuNames.map { key -> SimpleMenu in
            if key == "default" { return SimpleMenu(key: key, title: "Everywhere else", app: nil) }
            var titles: [String] = [], apps: [String] = []
            for row in appRows where row.menu == key {
                if let id = row.bundleID {
                    titles.append(Simple.appName(id, names))
                    apps.append(id)
                } else if let prefix = row.prefix?.lowercased() {
                    let own = names.filter { $0.key.hasPrefix(prefix) }.sorted { $0.value < $1.value }
                    titles += own.isEmpty ? [Simple.word(prefix.split(separator: ".").last ?? "")] : own.map(\.value)
                    apps += own.map(\.key)
                }
            }
            return SimpleMenu(key: key, title: titles.isEmpty ? Simple.word(key.replacingOccurrences(of: "-", with: " ")) : titles.joined(separator: ", "),
                              app: apps.first)
        }.sorted { $0.deletable != $1.deletable ? !$0.deletable : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The row that decides which menu an app gets, as Tacquin resolves it: its own, else its maker's longest; nil: none does.
    func appRow(for id: String) -> Int? {
        let app = id.lowercased(), rows = appRows
        return rows.firstIndex { $0.bundleID?.lowercased() == app }
            ?? rows.indices.filter { i in rows[i].prefix.map { !$0.isEmpty && app.hasPrefix($0.lowercased()) } == true }.max { (rows[$0].prefix ?? "").utf8.count < (rows[$1].prefix ?? "").utf8.count }
    }

    /// The apps that get the menu `key`: the number of each row in the file, what it reads as, and the app, for its icon.
    public func simpleApps(_ key: String, _ names: AppNames) -> [(row: Int, title: String, app: String?)] {
        appRows.enumerated().filter { $1.menu == key }.map { i, r in
            if let id = r.bundleID { return (i, Simple.appName(id, names), id) }
            let parts = (r.prefix ?? "").split(separator: ".")   // "com.maker." is all of a maker's; a longer one some of them
            return (i, "\(parts.count > 2 ? "Some" : "All") apps by \(parts.dropFirst().first.map { Simple.word($0) } ?? "one maker")", nil)
        }
    }

    /// The menu `key` for an app: the edits, and the menu it has now, to be asked about first (nil: none of its own). An app is listed
    /// once, or Tacquin would reject the file, so its own row moves over; one that only its maker's row covers gets a row.
    public func simpleGive(app id: String, to key: String) -> (edits: [Edit], from: String?) {
        guard let i = appRow(for: id) else { return ([.addApp(MenuAppRow(bundleID: id, menu: key))], nil) }
        let row = appRows[i]
        if row.menu == key { return ([], nil) }
        return ([row.bundleID == nil ? .addApp(MenuAppRow(bundleID: id, menu: key)) : .appMenu(i, key)], row.menu)
    }

    /// A menu of its own for an app: a copy of the default one, given to the app. An app that has one: that menu, no edits.
    public func simpleAdd(app id: String, named name: String) -> (key: String, edits: [Edit]) {
        if let i = appRow(for: id), appRows[i].menu != "default" { return (appRows[i].menu, []) }
        let key = Simple.menuKey(for: name, taken: menuNames)
        return (key, [.addMenu(key)] + simpleGive(app: id, to: key).edits)
    }

    /// A menu no app gets, for the two-finger dial: a copy of the default one, put on the file's list if there is one with room.
    public func simpleAddMenu(named name: String) -> (key: String, edits: [Edit]) {
        let key = Simple.menuKey(for: name, taken: menuNames, or: "menu")
        return (key, [.addMenu(key)] + (file?.dial != nil && dial.count < WheelParams.menus.upperBound ? [.dial(dial + [key])] : []))
    }

    /// A menu Tacquin leaves out keeps its name until it is mended: under a new one, its mistakes would look new, and be refused.
    public func simpleRenames(_ key: String) -> Bool { key != "default" && verdict.set?.menus[key] != nil }

    /// The menu `key` under the name typed, which becomes its key; blank keeps the one it has. `onDial`: on the dial's page the places must
    /// not shift with the name, so the list is written as it is shown.
    public func simpleRename(_ key: String, _ typed: String, onDial: Bool = false) -> [Edit] {
        let new = Simple.menuKey(for: typed, taken: menuNames.filter { $0 != key }, or: "")
        if new == key || typed.allSatisfy(\.isWhitespace) { return [] }
        return (onDial && file?.dial == nil ? [.dial(dial)] : []) + [.renameMenu(key, to: new)]
    }

    // MARK: The two-finger dial

    /// `change` made to the dial as it is shown, which the file then lists; no edit when that changes nothing.
    public func simpleDial(_ change: (inout [String]) -> Void) -> [Edit] {
        var d = dial
        change(&d)
        return d == dial ? [] : [.dial(d)]
    }

    /// What can go in a place of the dial, by key: every menu, as the list of menus calls it, then the open app's own.
    public func simpleDialChoices(_ names: AppNames) -> [(key: String, title: String)] {
        let menus = simpleMenus(names).map { ($0.key, $0.title) }
        return (menuNames.contains("default") ? [] : [("default", "Everywhere else")]) + menus + [(MenuSet.appKey, Simple.openApp)]
    }

    /// `key` in place `i`; the menu there takes its place if it is on the dial already.
    public func simpleDialSet(_ i: Int, _ key: String) -> [Edit] {
        simpleDial { d in
            guard d.indices.contains(i) else { return }
            if let j = d.firstIndex(of: key) { d.swapAt(i, j) } else { d[i] = key }
        }
    }

    /// The first menu that is not on the dial, put after place `i`; empty: all are.
    public func simpleDialAdd(after i: Int, _ names: AppNames) -> [Edit] {
        let there = dial
        guard let new = simpleDialChoices(names).first(where: { !there.contains($0.key) && verdict.set?.dropped[$0.key] == nil }) else { return [] }
        return simpleDial { $0.insert(new.key, at: min(max(i + 1, 0), $0.count)) }
    }

    /// Where a menu without apps opens; "" for one that apps get.
    public func simpleWhere(_ key: String) -> String {
        if verdict.set?.dropped[key] != nil { return "Tacquin leaves this menu out, because there is a mistake in it." }
        /// On the dial while `open` is the menu shown, the app's own beside: where there is none, only more fit.
        func onDial(while open: String) -> Bool { verdict.set.map { Wheel.menus($0, current: open, app: true).contains(key) } ?? true }
        if key == "default" {
            return "Every app without a menu of its own uses this one. While “Adapt to the open app” is on in Tacquin's menu-bar icon, such an app shows its own commands first, and "
                + (onDial(while: MenuSet.appKey) ? "two swiping fingers bring up this menu." : "this menu can't be reached there, because it is not on the two-finger dial.")
        }
        if appRows.contains(where: { $0.menu == key }) { return "" }
        let others = (["default", MenuSet.appKey] + menuNames).filter { $0 != key }, places = others.map(onDial)
        if places.contains(true) {
            return "No app opens this menu by itself. To reach it, tap with three fingers, then swipe two fingers towards it on the dial."
                + (places.contains(false) ? " The dial holds eight menus and you have more, so this one is not always on it." : "")
        }
        return "No app opens this menu by itself, and " + (dial.count < WheelParams.menus.upperBound ? "it is not on the two-finger dial, so nothing opens it now. Add it to the dial, or give it an app."
            : "the two-finger dial has no room for it: it holds eight menus. Take one off the dial, then add this one.")
    }

    /// The menu, its place on the dial (with fewer than two left there, Tacquin picks again), and the rows that name it (the last first, so the
    /// numbers hold).
    public func simpleDelete(_ key: String) -> [Edit] {
        let left = file?.dial?.filter { $0 != key }, off: [Edit] = left == file?.dial ? [] : [.dial(left.flatMap { $0.count < WheelParams.menus.lowerBound ? nil : $0 })]
        return off + appRows.indices.reversed().filter { appRows[$0].menu == key }.map { .removeApp($0) } + [.removeMenu(key)]
    }
}

/// Undo and redo: each step is the editor before and after one saved change, so both also go back to where it was made.
public struct History: Sendable {
    /// shortcut: the last 100 changes, whole documents (a few KB each; 256 KB at most); store the edits if menus ever grow.
    static let limit = 100
    var past: [(before: Editor, after: Editor)] = [], future: [(before: Editor, after: Editor)] = []
    public init() {}

    public var undo: Editor? { past.last?.before }
    public var redo: Editor? { future.last?.after }

    public mutating func did(_ before: Editor, _ after: Editor) {
        past = (past + [(before, after)]).suffix(History.limit)
        future = []
    }

    /// Called once the undone (redone) document is saved.
    public mutating func undid() { if let s = past.popLast() { future.append(s) } }
    public mutating func redid() { if let s = future.popLast() { past.append(s) } }
}

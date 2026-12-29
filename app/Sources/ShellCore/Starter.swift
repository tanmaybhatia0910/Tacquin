// ShellCore — the menus a new Tacquin opens with (owner, 2026-12-27). They are a menu file
// like any other, compiled in, used while there is no menu.json, and what Tacquin Config starts from. They need no permission beyond
// Tacquin's own (a screenshot asks when it is used) and name no third-party app.
// `MenuTree.builtin` stays what it was: the last resort inside a broken file, and the reference the replay tests are pinned to.
// The adaptive menu (AppMenu.swift) opens in most apps; these open everywhere else, and from the dial: default, This app, dock, windows.
//
// THE LAYOUT of `default` (owner, 2026-12-29: many of the features, yet clean and easy to understand): six
// places, each one question: where should this window go, which app, which file, what about this app, back, what have I grabbed. All
// else is one ring further in.
// - The same way twice is what one does most: up, up fills the screen; Files twice is Downloads; Grab twice copies an area. App twice
//   is its list of windows, never Quit, which is at the far side.
// - The window ring points where the window goes, up fills and down puts it back, as the window swipes do (InputCore/WindowSwipe).
// - What is off until it is switched on (clipboard history, recent files) is only ever in the second ring, dimmed; the shelf says itself
//   that it wants a switch.

extension MenuFile {
    public static let starter: MenuFile = {
        let places: [SnapPlace] = [.maximize, .topRight, .right, .bottomRight, .restore, .bottomLeft, .left, .topLeft]
        func snaps(_ id: String) -> [MenuNode] {
            places.map { .leaf("\(id)-\($0.rawValue.lowercased())", .snapWindow(to: $0.rawValue), label: $0 == .maximize ? "Fill screen" : $0 == .restore ? "Put back" : nil) }
        }
        func dock(_ id: String, _ n: Int = 8) -> [MenuNode] { (1...n).map { .leaf("\(id)-\($0)", .openApp(dock: $0)) } }
        func folder(_ id: String, _ name: String) -> MenuNode { .leaf(id, .openFile(path: "~/" + name), label: name) }
        func icon(_ n: MenuNode, _ symbol: String) -> MenuNode { var n = n; n.icon = MenuIcon(symbol: symbol); return n }
        func list(_ id: String, _ label: String, _ source: String, _ count: Int, _ symbol: String) -> MenuNode {
            icon(MenuNode(id: id, kind: .branch, label: label, ring: MenuRing(source: MenuSource(source, count: count, start: 1))), symbol)
        }
        return MenuFile(revision: 0, writer: "starter", menus: [
            "default": MenuRing([
                icon(.branch("window", label: "Window", snaps("window")), "macwindow.on.rectangle"),
                icon(.branch("dock", label: "Apps", dock("dock", 7) + [list("running", "Running", "running", 8, "circle.grid.2x2")]), "square.grid.2x2"),
                icon(.branch("files", label: "Files", [list("recent", "Recent", "recent", 8, "clock"), folder("downloads", "Downloads"),
                                                       folder("documents", "Documents"), folder("desktop", "Desktop")]), "folder"),
                // Quit is first: at the top it stays clear of the spot that opened this ring (docs/18 §2 rule 2) when the ring round it is
                // changed in Tacquin Config.
                icon(.branch("app", label: "App", [.leaf("quit", .quit, label: "Quit"), .leaf("hide", .hide, label: "Hide"),
                                                   .leaf("reveal", .reveal, label: "In Finder"), list("app-windows", "Windows", "windows", 8, "macwindow"),
                                                   .leaf("reopen", .back(.reopenLastQuit), label: "Reopen"), .leaf("unhide", .back(.unhideLast), label: "Unhide")]), "app"),
                .leaf("last-app", .back(.backToApp), label: "Last app"),
                icon(.branch("grab", label: "Grab", [list("clipboard", "Clipboard", "clipboard", 7, "doc.on.clipboard"), .leaf("shelf", .shelf, label: "Shelf"),
                                                     .leaf("shot-save", .screenshotArea(to: ScreenshotTo.file.rawValue), label: "Save area"),
                                                     .leaf("shot-copy", .screenshotArea(to: ScreenshotTo.clipboard.rawValue), label: "Copy area")]), "tray.and.arrow.down"),
            ]),
            "dock": MenuRing(dock("dock")),
            "windows": MenuRing(snaps("window")),
        ])
    }()
}

extension ValidatedMenu {
    /// `home` replaces `~/`. The selftest proves it compiles with nothing disabled but recent files; if it ever did not, the built-in menu.
    /// `recent`: the Recent files switch, as for any file.
    public static func starter(home: String, recent: Bool = false) -> ValidatedMenu { (try? compile(.starter, home: home, recent: recent).get()) ?? .builtin }
}

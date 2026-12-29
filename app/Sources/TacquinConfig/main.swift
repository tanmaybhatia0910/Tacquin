// TacquinConfig — Tacquin Config (docs/18 §6, D16; DESIGN-NOTES.md): the menu editor, a window with one page. AppKit only: every decision
// is ConfigCore's (Simple, Editor, MenuDoc, MenuDisk); this file holds the window, the file and its dialogs, Simple.swift the page.
// BOUNDARY: no Accessibility use, no event tap, no IPC with Tacquin (only menu.json, which Tacquin watches),
// no network, and no menu action ever runs (scripts/check-imports.sh enforces the imports and the names). It writes only menu.json,
// menu.json.bak and a temp file in menu.json's folder, and an export where the person says; besides those it reads a file they choose to import,
// the names, ids and icons of the installed apps (SimpleViews.swift) and the system's Reduce Motion setting (Motion.swift).
// Usage: tacquin-config [path/to/menu.json]   (default: ~/Library/Application Support/Tacquin/menu.json)
// Hidden: tacquin-config --selftest [--keep]   headless check of every control (SelfTest.swift): its own mkdtemp folder only,
// the window is never shown and no dialog runs; JSON report on stdout, exit 1 on any failure. --keep leaves the folder
// for the repo selftest, which removes it. --render <folder> also draws the page to PNGs there, still never on screen.
// No menu, button or other UI reaches this mode.
import AppKit
import ConfigCore
import ShellCore

@MainActor
final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Every control in `v`'s tree.
@MainActor
func controls(_ v: NSView) -> [NSControl] { ((v as? NSControl).map { [$0] } ?? []) + v.subviews.flatMap(controls) }

@MainActor
final class Controller: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let path: String
    let home: String
    var editor: Editor?
    /// menu.json's bytes when opened or last saved (nil: there was none); a save refuses if the disk no longer matches.
    var onDisk: Data?
    /// menu.json.bak holds the file as this session found it; later saves leave it.
    var backedUp = false
    lazy var simple = SimplePage(self)

    let window = NSWindow(contentRect: NSRect(origin: .zero, size: SimplePage.size),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    /// `--selftest` only: answers a dialog instead of running it, and stands in for quitting. The app leaves them as is.
    var answer: ((NSAlert) -> NSApplication.ModalResponse)?
    var quit: () -> Void = { NSApp.terminate(nil) }

    init(path: String, home: String) {
        self.path = path
        self.home = home
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        mainMenu()
        build()
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)   // no focus ring until Tab is pressed
        NSApp.activate()
        load()
        simple.findApps()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { true }

    private var unsaved: Bool { editor?.unsaved == true || simple.unfinished }

    /// Cmd-Q with the window open asks here; closing the window asks in `windowShouldClose` (once, not twice).
    func applicationShouldTerminate(_ app: NSApplication) -> NSApplication.TerminateReply {
        guard simple.finishTyping() else { return .terminateCancel }
        return window.isVisible && unsaved && !confirm("Quit without saving your changes?") ? .terminateCancel : .terminateNow
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard simple.finishTyping() else { return false }
        return !unsaved || confirm("Close without saving your changes?")
    }

    @objc func undoChange(_ sender: Any?) { simple.undo() }
    @objc func redoChange(_ sender: Any?) { simple.redo() }
    @objc func exportMenus(_ sender: Any?) { simple.exportMenus() }
    @objc func importMenus(_ sender: Any?) { simple.importMenus() }

    // MARK: Window and menus

    func build() {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.title = "Tacquin Config"
        window.isReleasedWhenClosed = false
        window.delegate = self
        // The frosted backdrop is the window's content view, so it fills the window, follows every resize and is clipped by the
        // window's own rounded corners.
        window.contentView = simple.view
        window.contentMinSize = SimplePage.minSize
        if let screen = NSScreen.main?.visibleFrame {
            window.setContentSize(NSSize(width: min(SimplePage.size.width, screen.width), height: min(SimplePage.size.height, screen.height)))
        }
        window.recalculateKeyViewLoop()
    }

    func mainMenu() {
        let bar = NSMenu()
        let appItem = NSMenuItem(), fileItem = NSMenuItem(), editItem = NSMenuItem()
        [appItem, fileItem, editItem].forEach(bar.addItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Tacquin Config", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "Export Menus…", action: #selector(exportMenus), keyEquivalent: "E").target = self
        file.addItem(withTitle: "Import Menus…", action: #selector(importMenus), keyEquivalent: "I").target = self
        fileItem.submenu = file
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: #selector(undoChange), keyEquivalent: "z").target = self
        edit.addItem(withTitle: "Redo", action: #selector(redoChange), keyEquivalent: "Z").target = self
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        NSApp.mainMenu = bar
    }

    // MARK: Layout helpers (Simple.swift's)

    func row(_ v: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let s = NSStackView(views: v)
        s.orientation = .horizontal
        s.alignment = .centerY
        s.distribution = .fill
        s.spacing = spacing
        return s
    }

    func column(_ v: [NSView], spacing: CGFloat = 8) -> NSStackView {
        let s = NSStackView(views: v)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        return s
    }

    func width(_ v: NSView, _ w: CGFloat) {
        v.translatesAutoresizingMaskIntoConstraints = false
        v.widthAnchor.constraint(equalToConstant: w).isActive = true
    }

    /// The one stretchy view of a row: it takes the width the fixed ones leave.
    func flex(_ v: NSView) { v.setContentHuggingPriority(.init(1), for: .horizontal); v.setContentCompressionResistancePriority(.init(1), for: .horizontal) }

    /// These views are as wide as `s` (the rows of a column).
    func span(_ vs: [NSView], _ s: NSView) {
        for v in vs { v.translatesAutoresizingMaskIntoConstraints = false; v.widthAnchor.constraint(equalTo: s.widthAnchor).isActive = true }
    }

    // MARK: Dialogs

    func confirm(_ question: String, _ yes: String = "OK", more: String = "") -> Bool {
        let a = NSAlert()
        a.messageText = question
        a.informativeText = more
        a.addButton(withTitle: yes)
        a.addButton(withTitle: "Cancel")
        return run(a) == .alertFirstButtonReturn
    }

    func run(_ a: NSAlert) -> NSApplication.ModalResponse { answer?(a) ?? a.runModal() }

    /// Tacquin's own words on what is wrong with the file, for the "What's wrong?" dialog.
    func report(_ v: Verdict) -> String {
        var out: [String] = []
        if !v.rejected.isEmpty {
            out.append("Tacquin can't use this file at all:")
            out += v.rejected.map { "  • \($0)" }
        }
        if !v.dropped.isEmpty {
            out.append("Menus Tacquin leaves out (their apps get the default one):")
            out += v.dropped.map { "  • \($0)" }
        }
        if !v.disabled.isEmpty {
            out.append("Items that do nothing:")
            out += v.disabled.map { "  • \($0.text)" + ($0.placement ? "   (nothing can be saved until this one is fixed)" : "") }
        }
        return out.joined(separator: "\n")
    }

    // MARK: File

    func load() {
        /// The file is left as it is. There is no fresh start over it: one rolling backup is too little to risk the only copy of a newer file.
        func refuse(_ why: String, _ r: Refusal) {
            let a = NSAlert()
            a.messageText = "Tacquin Config can't open your menu"
            a.informativeText = why + "\n\n\(path)\n\n\(r.text)"
            a.addButton(withTitle: "Quit")
            _ = run(a)
            quit()
        }
        switch MenuDisk.read(path) {
        case .failure(let r):
            refuse("The file is not one it can read safely. Nothing was changed.", r)
        case .success(nil):
            onDisk = nil
            editor = Editor(.starter(home: home))   // what Tacquin shows until there is a file
        case .success(let d?):
            switch MenuDoc.open(d, home: home) {
            case .success(let doc):
                if d != onDisk { backedUp = false }   // another file than the one this session knows
                onDisk = d
                if editor == nil { editor = Editor(doc) } else { editor?.reset(doc) }
            case .failure(let r):
                refuse("The file is damaged, or a newer Tacquin Config made it. Nothing was changed. Get the newest version, or move the file somewhere else and start again.", r)
            }
        }
        simple.forget()
        simple.refresh()
    }

    enum Outcome { case saved, notSaved(String), reloaded }

    /// Writes the document. `notSaved` says why in plain words. `keeping`: the file it replaces becomes the backup, whatever the session has saved before.
    func write(force: Bool, keeping: Bool = false) -> Outcome {
        guard let e = editor else { return .notSaved(Simple.broken) }
        let s = e.doc.stamped()
        switch MenuDisk.save(s, to: path, expecting: onDisk, force: force, backup: !backedUp || keeping) {
        case .success(let b):
            backedUp = true          // also when there was no file: an older menu.json.bak may be all that is left of one
            onDisk = b
            editor?.reset(s)
            return .saved
        case .failure(.changedOnDisk):
            let a = NSAlert()
            a.messageText = "Your menu was changed somewhere else"
            a.informativeText = "Revert shows that version, without what you changed here. Overwrite saves yours in its place and keeps a copy of the other one."
            a.addButton(withTitle: "Cancel")
            a.addButton(withTitle: "Revert")
            // Never write over a file this build would not open for writing (a newer Tacquin Config's, say).
            let now = MenuDisk.read(path).flatMap { d -> Result<Void, Refusal> in d.map { MenuDoc.open($0, home: home).map { _ in } } ?? .success(()) }
            if case .failure = now {
                a.informativeText = "That version is one Tacquin Config can't open, so it is left as it is. Revert closes Tacquin Config."
            } else {
                a.addButton(withTitle: "Overwrite")
            }
            switch run(a) {
            case .alertSecondButtonReturn: load(); return .reloaded
            case .alertThirdButtonReturn: return write(force: true)
            default: return .notSaved("Not saved. Your menu was changed somewhere else.")
            }
        case .failure(.invalid): return .notSaved(Simple.broken)
        case .failure(.failed): return .notSaved("That couldn't be saved, so nothing was changed.")
        }
    }
}

extension Controller: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undoChange): return simple.canUndo
        case #selector(redoChange): return simple.history.redo != nil
        case #selector(exportMenus), #selector(importMenus): return editor != nil
        default: return true
        }
    }
}

if CommandLine.arguments.dropFirst().first == "--selftest" {
    let render = CommandLine.arguments.firstIndex(of: "--render").flatMap { CommandLine.arguments.dropFirst($0 + 1).first }
    exit(SelfTest.run(keep: CommandLine.arguments.contains("--keep"), render: render))
}
let home = FileManager.default.homeDirectoryForCurrentUser.path
let argument = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") }
let controller = Controller(path: argument.map { URL(fileURLWithPath: $0).standardizedFileURL.path } ?? MenuDisk.defaultPath(home: home),
                            home: home)
let app = NSApplication.shared
app.delegate = controller
app.setActivationPolicy(.regular)
app.run()

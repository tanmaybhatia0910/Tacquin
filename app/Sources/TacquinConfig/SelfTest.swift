// TacquinConfig's hidden `--selftest` (main.swift header). It builds the real Controller and window in memory and never
// shows them: activation policy .prohibited, nothing ordered front, and no dialog runs (`Controller.answer` and `quit` are
// the harness's; an unexpected dialog is a FAIL answered Cancel). It drives every control the way a click would and reads the result
// back from the file on disk. Here: the harness, and what keeps the file safe (saving, the backup, a file changed or not opened, closing).
// The page itself is in SimpleSelfTest.swift, export and import in TransferSelfTest.swift, how it moves in MotionSelfTest.swift; everywhere else motion is off.
// SAFETY: one mkdtemp folder, refused under ~/Library; the fixtures are copied in from the repo and never written; Tacquin's
// own menu folder is never named, read or written. Cut, Copy and Paste are checked for wiring only (firing them would
// touch the clipboard), and Quit is never fired.
import AppKit
import ConfigCore
import ShellCore

@MainActor
final class SelfTest {
    /// The repo selftest runs a binary only if it carries this (an older build would open its window on the real menu).
    static let marker = "tacquin-config-gui-selftest-v1"

    let dir: String
    /// The repo above the built binary (app/.build/…). Not `#filePath`: that would ship the builder's folder names in the app.
    let repo: String = {
        var u = (Bundle.main.executableURL ?? URL(fileURLWithPath: "/")).resolvingSymlinksInPath()
        while u.path != "/", !FileManager.default.fileExists(atPath: u.appendingPathComponent("app/Package.swift").path) { u.deleteLastPathComponent() }
        return u.path
    }()
    var checks: [[String: Any]] = []
    var saved: [[String: Any]] = []
    var failures = 0
    var answers: [String] = []
    var asked: [String] = []
    var quits = 0
    /// What to type into the next dialog that has a field.
    var typed = ""
    var driven = Set<String>()

    init(dir: String) { self.dir = dir }

    static func run(keep: Bool, render: String? = nil) -> Int32 {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Motion.on = false
        // Refused before anything is created, and checked again on the folder made.
        let library = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path + "/Library/"
        let base = URL(fileURLWithPath: NSTemporaryDirectory()).resolvingSymlinksInPath().path
        var template = Array((base + "/tacquin-config-selftest.XXXXXX").utf8CString)
        let made = (base + "/").hasPrefix(library) ? nil
            : template.withUnsafeMutableBufferPointer { b in mkdtemp(b.baseAddress).map { String(cString: $0) } }
        guard let made, case let dir = URL(fileURLWithPath: made).resolvingSymlinksInPath().path,
              !dir.hasPrefix(library), dir.contains("/tacquin-config-selftest.") else {
            FileHandle.standardError.write(Data("tacquin-config --selftest: no safe temp folder (refused)\n".utf8))
            return 2
        }
        let t = SelfTest(dir: dir)
        t.all()
        if let render { t.render(render, library: library) }
        let report: [String: Any] = ["harness": marker, "dir": dir, "home": t.home, "kept": keep, "passes": t.checks.count - t.failures,
                                     "failures": t.failures, "checks": t.checks, "saved": t.saved]
        if let d = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            FileHandle.standardOutput.write(d + Data("\n".utf8))
        }
        FileHandle.standardError.write(Data("\(t.checks.count - t.failures) passed, \(t.failures) failed\n".utf8))
        if !keep { try? FileManager.default.removeItem(atPath: dir) }
        return t.failures == 0 ? 0 : 1
    }

    var home: String { dir + "/home" }

    func all() {
        file()
        changedOnDisk()
        refused()
        closing()
        menus()
        radial()
        simple()
        transfer()
        motion()
        coverage()
    }

    // MARK: Plumbing

    func check(_ ok: Bool, _ control: String, _ what: String, _ detail: @autoclosure () -> String = "") {
        if !ok { failures += 1 }
        let d = ok ? "" : detail()
        checks.append(["control": control, "what": what, "ok": ok, "detail": d])
        FileHandle.standardError.write(Data("  \(ok ? "PASS" : "FAIL") \(control): \(what)\(d.isEmpty ? "" : "  — \(d)")\n".utf8))
    }

    func fixture(_ name: String) -> Data? { FileManager.default.contents(atPath: repo + "/" + name) }

    static let madeUp = [("Mail", "com.example.mail"), ("My Notes", "com.example.notes"), ("Music", "com.example.music")]
        .map { InstalledApp(name: $0.0, id: $0.1, icon: nil) }

    /// A controller on `<dir>/<name>/menu.json` (`bytes` copied there first, 0600), built and loaded as at launch, minus
    /// showing the window.
    func make(_ folderName: String, _ bytes: Data?, apps: [InstalledApp] = madeUp) -> Controller {
        let folder = dir + "/" + folderName, path = folder + "/menu.json"
        precondition(path.hasPrefix(dir + "/"))
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        if let bytes { FileManager.default.createFile(atPath: path, contents: bytes, attributes: [.posixPermissions: 0o600]) }
        let c = Controller(path: path, home: home)
        c.answer = { [unowned self] in self.reply($0) }
        c.quit = { [unowned self] in self.quits += 1 }
        c.simple.choosePath = { [unowned self] _ in self.check(false, "dialog", "no file dialog unless expected"); return nil }
        c.mainMenu()
        c.build()
        c.load()
        c.simple.arrived(apps)
        c.window.contentView?.layoutSubtreeIfNeeded()
        return c
    }

    func reply(_ a: NSAlert) -> NSApplication.ModalResponse {
        asked.append(a.messageText)
        let titles = a.buttons.map(\.title)
        func response(_ k: Int) -> NSApplication.ModalResponse { .init(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + k) }
        guard !answers.isEmpty else {
            check(false, "dialog", "no dialog unless expected", a.messageText)
            return response(titles.firstIndex(of: "Cancel") ?? 0)
        }
        (a.accessoryView as? NSTextField)?.stringValue = typed
        let want = answers.removeFirst()
        guard let k = titles.isEmpty && want == "OK" ? 0 : titles.firstIndex(of: want) else {
            check(false, "dialog", "offers \(want)", "\(a.messageText): \(titles)")
            return response(titles.firstIndex(of: "Cancel") ?? 0)
        }
        return response(k)
    }

    /// Runs `body` answering its dialogs with these button titles, in order; returns the dialogs' texts.
    @discardableResult
    func dialogs(_ replies: [String], _ body: () -> Void) -> [String] {
        answers = replies
        asked = []
        body()
        if !answers.isEmpty { check(false, "dialog", "every expected dialog appeared", "not asked: \(answers)") }
        answers = []
        return asked
    }

    /// What a control is called, for the list of those driven; nil: one of many alike (the items, the menus, the minus of a list's row).
    func name(_ v: NSControl) -> String? {
        if v is DrawnButton || v is NSScroller || v.action == nil || (v as? NSButton)?.toolTip?.hasPrefix("Remove ") == true && v.controlSize == .small { return nil }
        let says = v.cell?.accessibilityLabel() ?? ""
        if let p = v as? NSPopUpButton { return p.pullsDown ? p.itemTitle(at: 0) : says }
        return says.isEmpty ? (v as? NSButton)?.title ?? "?" : says
    }

    func use(_ v: NSControl) { name(v).map { _ = driven.insert($0) } }

    func e(_ c: Controller) -> Editor { c.editor ?? Editor(MenuDoc.builtin(home: home)) }
    func disk(_ c: Controller) -> Data? { FileManager.default.contents(atPath: c.path) }
    func listing(_ c: Controller) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: (c.path as NSString).deletingLastPathComponent)) ?? []).sorted()
    }
    func mode(_ p: String) -> Int { ((try? FileManager.default.attributesOfItem(atPath: p))?[.posixPermissions] as? NSNumber)?.intValue ?? -1 }
    var perApp: Data { fixture("examples/menu-per-app.json") ?? Data() }

    /// Another program writes the file.
    func replace(_ c: Controller, _ d: Data) { FileManager.default.createFile(atPath: c.path, contents: d, attributes: [.posixPermissions: 0o600]) }
    func backup(_ c: Controller) -> Data? { FileManager.default.contents(atPath: MenuDisk.backupPath(c.path)) }

    // MARK: Saving, a missing file, a schema 1 file

    func file() {
        let c = make("save", perApp)
        check(!e(c).unsaved && listing(c) == ["menu.json"] && disk(c) == perApp, "save", "opening a file writes nothing")
        orb(c, 3)
        var after = e(c)
        let why = after.perform([.label(e(c).place, 3, "Hide it")])
        typeIn(c.simple.nameField, "Hide it")
        check(why == nil && disk(c) == after.doc.stamped().bytes && mode(c.path) == 0o600 && backup(c) == perApp && mode(MenuDisk.backupPath(c.path)) == 0o600
              && !listing(c).contains { $0.hasSuffix(".tmp") } && !e(c).unsaved && !c.window.isDocumentEdited && said(c) == "Saved", "save",
              "a change writes menu.json (0600, revision +1), the previous file to menu.json.bak (0600), no temp left", said(c))
        saved.append(["what": "per-app, name edited", "path": c.path, "same": false])

        let m = make("missing", nil)
        check(e(m).doc == MenuDoc.starter(home: home) && listing(m).isEmpty, "save", "no menu.json: the starter menus Tacquin shows then; nothing written yet")
        orb(m, 4)
        typeIn(m.simple.nameField, "Before")
        check(mode(m.path) == 0o600 && listing(m) == ["menu.json"], "save", "the first change creates menu.json (0600), no backup")
        saved.append(["what": "no file, starter menus, name edited", "path": m.path, "same": false])

        let s1 = fixture("examples/menu-6-4.json"), o = make("schema1", s1)
        check(e(o).doc.file?.schema == 2 && e(o).ring?.count == 6 && disk(o) == s1, "save", "a schema 1 file opens (migrated in memory); not written until an edit")
        open(o, 1)
        open(o, 1)
        check(e(o).place.steps == [1, 1] && o.simple.heading.stringValue == "Dev", "folder", "two levels deep in the schema 1 file", o.simple.heading.stringValue)
        orb(o, 0)
        typeIn(o.simple.nameField, "Swift.org")
        check(disk(o).flatMap { try? JSONDecoder().decode(MenuFile.self, from: $0) }?.schema == 2 && node(o, 0, [1, 1])?.label == "Swift.org" && backup(o) == s1, "save",
              "saves the schema 1 file as schema 2; the schema 1 original is the backup")
        saved.append(["what": "schema 1 (menu-6-4), deep name edited", "path": o.path, "same": false])
    }

    // MARK: menu.json changed behind the app's back

    func changedOnDisk() {
        let c = make("changed", perApp), other = fixture("examples/menu-6-4.json") ?? Data()
        orb(c, 1)
        replace(c, other)
        let q = dialogs(["Cancel"]) { typeIn(c.simple.nameField, "Mine") }
        check(q == ["Your menu was changed somewhere else"] && disk(c) == other && backup(c) == nil && refused(c) && !e(c).unsaved && c.simple.nameField.stringValue.isEmpty, "changed on disk",
              "asks; Cancel writes nothing, not even a backup, and shows again what was there", "\(q) \(said(c))")
        dialogs(["Revert"]) { typeIn(c.simple.nameField, "Mine") }
        check(disk(c) == other && !e(c).unsaved && e(c).ring?.slots[1].id == "web" && c.onDisk == other, "changed on disk", "Revert in that dialog loads the file on disk")
        orb(c, 0)
        replace(c, perApp)
        dialogs(["Overwrite"]) { typeIn(c.simple.nameField, "Mine again") }
        check(disk(c) == e(c).doc.bytes && e(c).ring?.slots[0].label == "Mine again" && e(c).ring?.slots[1].id == "web" && backup(c) == perApp && !e(c).unsaved,
              "changed on disk", "Overwrite: saves, and the changed file goes to menu.json.bak first")

        let n = make("changed-newer", perApp), newer = Data(#"{"schema": 3, "menus": {}, "from": "a newer Tacquin Config"}"#.utf8)
        orb(n, 1)
        replace(n, newer)
        var offered: [String] = []
        n.answer = { [unowned self] a in offered = a.buttons.map(\.title); return self.reply(a) }
        dialogs(["Cancel"]) { typeIn(n.simple.nameField, "Mine") }
        n.answer = { [unowned self] in self.reply($0) }
        check(!offered.isEmpty && !offered.contains("Overwrite") && disk(n) == newer, "changed on disk",
              "the file on disk became one this build will not open (schema 3): Overwrite is not offered", "\(offered)")
        let quits = self.quits
        dialogs(["Revert", "Quit"]) { typeIn(n.simple.nameField, "Mine") }
        check(disk(n) == newer && listing(n) == ["menu.json"] && self.quits == quits + 1, "changed on disk", "Revert then refuses that file and quits; it is untouched")
    }

    // MARK: Files the app will not open for writing

    func refused() {
        let newer = Data(#"{"schema": 3, "menus": {}}"#.utf8), before = quits
        var c: Controller!, words = ""
        let q = dialogs(["Quit"]) { c = make("refused", newer) }
        check(q == ["Tacquin Config can't open your menu"] && quits == before + 1 && c.editor == nil && disk(c) == newer && listing(c) == ["menu.json"],
              "open", "a schema 3 file: says so, quits; nothing loaded or written", "\(q) quits \(quits - before)")
        c.answer = { a in words = a.informativeText; return .alertFirstButtonReturn }
        c.load()
        check(words.contains(c.path) && words.contains("schema 3"), "open", "and says which file, and what Tacquin makes of it", words)
        check(controls(c.window.contentView!).filter { !($0 is NSScroller) && $0.action != nil }.allSatisfy { !$0.isEnabled },
              "every control", "after a refused open, every control is disabled")
        sweep(c, "refused")
        check(disk(c) == newer && listing(c) == ["menu.json"], "every control", "after a refused open, every action is a no-op on disk")

        let folder = dir + "/link"
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        FileManager.default.createFile(atPath: folder + "/target.json", contents: perApp, attributes: [.posixPermissions: 0o600])
        try? FileManager.default.createSymbolicLink(atPath: folder + "/menu.json", withDestinationPath: folder + "/target.json")
        var l: Controller!
        let asks = dialogs(["Quit"]) { l = make("link", nil) }
        check(asks == ["Tacquin Config can't open your menu"] && l.editor == nil && FileManager.default.contents(atPath: folder + "/target.json") == perApp,
              "open", "menu.json is a symbolic link: refused, quits, its target untouched", "\(asks)")
        check(controls(l.window.contentView!).filter { !($0 is NSScroller) && $0.action != nil }.allSatisfy { !$0.isEnabled },
              "every control", "after a refused link, every control is disabled")
        sweep(l, "link")
        check(FileManager.default.contents(atPath: folder + "/target.json") == perApp && listing(l) == ["menu.json", "target.json"],
              "every control", "after a refused link, every action is a no-op on disk")
    }

    /// Every action of every control, sent even to disabled ones (which a click would not reach).
    func sweep(_ c: Controller, _ what: String) {
        c.answer = { [unowned self] in self.reply($0) }
        c.simple.choosePath = { _ in URL(fileURLWithPath: "/Users/Shared") }
        dialogs([]) {
            for v in controls(c.window.contentView!) where v.action != nil && !(v is NSScroller) { _ = v.sendAction(v.action, to: v.target) }
            c.undoChange(nil)
            c.redoChange(nil)
            if case .notSaved = c.write(force: true) {} else { check(false, "every control", "\(what): nothing to write") }
        }
        check(asked.isEmpty, "every control", "\(what): no dialog from any action")
    }

    // MARK: Closing, and a file with more than one mistake

    /// The only time something is on screen and not in the file: of several mistakes, some are mended.
    func closing() {
        let w = make("close", perApp)
        orb(w, 1)
        typeIn(w.simple.nameField, "x")
        dialogs([]) {
            check(w.windowShouldClose(w.window), "window close", "everything is saved: closes without asking")
            check(w.applicationShouldTerminate(NSApp) == .terminateNow, "Quit (app menu)", "the window not on screen: quits without asking again (it asked on close)")
        }
        let twice = Data(#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" }, { "id": "b", "kind": "empty" }, { "id": "c", "kind": "empty" } ] } } }"#.utf8)
        let c = make("mending", twice), s = c.simple
        orb(c, 0)
        press(s.removeButton)
        check(disk(c) == twice && listing(c) == ["menu.json"] && e(c).unsaved && s.ring.count == 4 && c.window.isDocumentEdited && said(c) == Simple.unsaved, "a file with two mistakes",
              "the first one mended stays on screen, unsaved, and says so", said(c))
        let q = dialogs(["Cancel"]) { check(!c.windowShouldClose(c.window), "window close", "with that unsaved: asks; Cancel keeps the window") }
        dialogs(["OK"]) { check(c.windowShouldClose(c.window), "window close", "OK closes") }
        check(q == ["Close without saving your changes?"], "window close", "the question", "\(q)")
        press(s.undoButton)
        check(s.ring.count == 5 && !e(c).unsaved && disk(c) == twice, "Undo", "takes it back, still without writing")
        press(s.redoButton)
        orb(c, 1)
        press(s.removeButton)
        check(nodes(c).map(\.id) == ["a", "b", "c"] && !e(c).unsaved && !c.window.isDocumentEdited && said(c) == "Saved" && backup(c) == twice && s.trouble.isHidden && !s.undoButton.isEnabled,
              "a file with two mistakes", "the last one mended saves them all; the file as it was is the backup, and undo does not go back to it", "\(nodes(c).map(\.id)) \(said(c))")

        // Tacquin sees the second mistake only once the first is mended.
        let hidden = Data(#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "a", "kind": "empty" }, { "id": "q", "kind": "leaf", "action": { "type": "quit" } }, { "id": "b", "kind": "empty" } ] } } }"#.utf8)
        let h = make("hidden-mistake", hidden)
        orb(h, 0)
        press(h.simple.removeButton)
        check(disk(h) == hidden && e(h).unsaved && said(h) == Simple.unsaved, "a file with two mistakes", "the first mended shows the second (Quit on the first level): kept on screen, unsaved", said(h))
        orb(h, 1)
        press(h.simple.removeButton)
        check(onDisk(h)?.verdict.problems.isEmpty == true && nodes(h).map(\.id) == ["a", "b"] && backup(h) == hidden && !e(h).unsaved, "a file with two mistakes", "and mending that saves both", said(h))

        let one = make("one-of-several", perApp)
        orb(one, 1)
        choose(one, one.simple.choicePopup, SimpleChoice.several.title)
        typeIn(one.simple.addWeb, "wikipedia.org")
        let asked = dialogs(["Cancel"]) { check(!one.windowShouldClose(one.window), "window close", "one thing of several on the list: asks, Cancel keeps the window") }
        check(asked == ["Close without saving your changes?"] && one.simple.list.count == 1, "window close", "the one thing is still there", "\(asked)")
    }

    // MARK: The app's menus

    func menus() {
        let c = make("menus", perApp), field = c.simple.nameField
        guard let bar = NSApp.mainMenu, bar.items.count == 3, let app = bar.items[0].submenu, let edit = bar.items[2].submenu else {
            check(false, "menu bar", "has the app, File and Edit menus")
            return
        }
        let quit = app.items.first
        check(quit?.title == "Quit Tacquin Config" && quit?.keyEquivalent == "q" && quit?.action == #selector(NSApplication.terminate(_:)),
              "Quit (app menu)", "wired to terminate, ⌘Q (not fired)")
        let pairs: [(String, String, Selector)] = [("Cut", "x", #selector(NSText.cut(_:))), ("Copy", "c", #selector(NSText.copy(_:))),
                                                   ("Paste", "v", #selector(NSText.paste(_:))), ("Select All", "a", #selector(NSText.selectAll(_:)))]
        orb(c, 1)
        let focused = c.window.makeFirstResponder(field)
        let editor = c.window.fieldEditor(false, for: field)
        for (title, key, sel) in pairs {
            let item = edit.items.first { $0.title == title }
            check(item?.action == sel && item?.target == nil && item?.keyEquivalent == key && editor?.responds(to: sel) == true,
                  "\(title) (Edit menu)", "wired to the focused field (⌘\(key.uppercased()), first responder)\(title == "Select All" ? "" : "; not fired: it would touch the clipboard")")
        }
        field.stringValue = "abcdef"
        c.window.makeFirstResponder(field)
        let selectAll = c.window.firstResponder?.tryToPerform(#selector(NSText.selectAll(_:)), with: nil) == true
        check(focused && selectAll && (c.window.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 0, length: 6),
              "Select All (Edit menu)", "fired on the focused Name field: selects all 6 characters")
        c.window.makeFirstResponder(nil)
    }

    // MARK: The owner's default menu (docs: keep it safe)

    func radial() {
        let source = "backups/menu-radial-default-20261117.json"
        guard let original = fixture(source) else {
            check(true, "default menu", "SKIP: \(source) is not in this checkout")
            return
        }
        let c = make("radial", original), start = e(c).doc.json
        // A full pass: every folder opened, every item clicked, its own name typed again and what it does picked again.
        func walk(_ depth: Int) {
            guard depth < 6 else { return }
            for i in 0..<c.simple.ring.count {
                orb(c, i)
                guard let item = c.simple.ring.orbs[i].item else { check(false, "default menu", "item \(i) is shown"); return }
                if !item.empty { typeIn(c.simple.nameField, item.name) }
                if let k = item.choice { choose(c, c.simple.choicePopup, k.title) }
                if item.opens {
                    open(c, i)
                    walk(depth + 1)
                    press(c.simple.backButton)
                }
            }
        }
        walk(0)
        check(e(c).doc.json == start && !e(c).unsaved && disk(c) == original && listing(c) == ["menu.json"],
              "default menu", "a full pass (every folder, every item, names and answers given again): nothing changed, nothing written", said(c))
        // A change and its undo: two saves.
        orb(c, 0)
        press(c.simple.addButton)
        press(c.simple.undoButton)
        let file = disk(c).flatMap { try? JSONDecoder().decode(MenuFile.self, from: $0) }
        let was = try? JSONDecoder().decode(MenuFile.self, from: original)
        check(file?.schema == 2 && file?.revision == (was?.revision ?? 0) + 2 && file?.writer == MenuDoc.writer && backup(c) == original && mode(c.path) == 0o600
              && Verdict.of(disk(c) ?? Data(), home: home).set == Verdict.of(original, home: home).set,
              "default menu", "an item added and taken back leaves schema 2, two revisions on, the original as menu.json.bak, and the same menus")
        saved.append(["what": "the owner's radial default, full pass, a change undone", "path": c.path, "same": true, "source": source])
    }

    func coverage() {
        check(NSApp.activationPolicy() == .prohibited && NSApp.windows.allSatisfy { !$0.isVisible } && !NSApp.isActive, "window",
              "not shown: at the end no window of the run is visible (\(NSApp.windows.count) built, none ordered front), the app not active")
        let all = Set(controls(make("coverage", perApp).simple.view).compactMap(name)), missing = all.subtracting(driven).sorted()
        check(missing.isEmpty && all.count >= 20, "every control", "each control with an action or input was driven at least once (\(all.count))", missing.joined(separator: ", "))
    }
}

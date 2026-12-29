// Export and import, part of the hidden `--selftest` (SelfTest.swift: the same temp folder, window never shown). `choosePath` stands in for both
// panels and `answer` for the question, so none ever opens. What matters is read back from the files on disk.
import AppKit
import ConfigCore
import ShellCore

extension SelfTest {
    func transfer() {
        transferRoundTrip()
        transferCancelled()
        transferRefused()
        transferUnsaved()
        transferWrites()
        transferChangedOnDisk()
        transferMends()
        transferBackup()
        transferNewMac()
        transferKept()
        transferMenuBar()
    }

    /// Three menus, their apps, shared folders, a dial, clipboard limits and a key no build knows.
    var whole: Data {
        guard case .object(var o)? = try? JSONDecoder().decode(JSON.self, from: perApp) else { return Data() }
        o["dial"] = .array([.string("web"), .string("default"), .string("dev")])
        o["clipboard"] = .object(["maxItems": .int(5)])
        o["future"] = .object(["x": .array([.int(1), .double(2.5)])])
        let coder = JSONEncoder()
        coder.outputFormatting = .sortedKeys   // the same bytes each time
        return (try? coder.encode(JSON.object(o))) ?? Data()
    }

    /// A file's content without what every save raises or signs.
    func content(_ d: Data?) -> JSON? {
        guard let d, case .object(var o)? = try? JSONDecoder().decode(JSON.self, from: d) else { return nil }
        o["revision"] = nil
        o["writer"] = nil
        return .object(o)
    }

    /// A folder beside the menus, as the Desktop is.
    func desk(_ name: String) -> String {
        let folder = dir + "/desk-" + name
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        return folder
    }
    func put(_ path: String, _ d: Data) -> String { FileManager.default.createFile(atPath: path, contents: d, attributes: [.posixPermissions: 0o600]); return path }
    func files(_ folder: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted() }

    /// One pick in the page's own list, with this answer to its panel; returns the panel (nil: none came).
    @discardableResult
    func transfer(_ c: Controller, _ title: String, _ path: String?) -> NSSavePanel? {
        var panel: NSSavePanel?
        c.simple.choosePath = { panel = $0; return path.map { URL(fileURLWithPath: $0) } }
        choose(c, c.simple.transfer, title)
        c.simple.choosePath = { [unowned self] _ in self.check(false, "dialog", "no file dialog unless expected"); return nil }
        return panel
    }
    @discardableResult func export(_ c: Controller, _ path: String?) -> NSSavePanel? { transfer(c, "Export Menus…", path) }
    @discardableResult func bring(_ c: Controller, _ path: String?) -> NSSavePanel? { transfer(c, "Import Menus…", path) }

    func transferRoundTrip() {
        let c = make("transfer", whole), s = c.simple, desk = desk("round"), file = desk + "/Tacquin Menus.json"
        let panel = export(c, file), out = FileManager.default.contents(atPath: file)
        check(panel.map { !($0 is NSOpenPanel) && $0.nameFieldStringValue == "Tacquin Menus.json" && $0.allowedContentTypes.first?.preferredFilenameExtension == "json" } == true, "Export Menus…",
              "a save panel with a name filled in", panel?.nameFieldStringValue ?? "no panel")
        check(content(out) == content(whole) && content(out) != nil && mode(file) == 0o600 && files(desk) == ["Tacquin Menus.json"] && disk(c) == whole && listing(c) == ["menu.json"]
              && said(c) == Simple.exported && !refused(c), "Export Menus…", "everything the menu file holds, unknown keys too, in one file (0600), nothing left beside it; the menus are untouched", said(c))

        // Everything changes: a menu goes, an item, the dial.
        press(rows(c)[1])
        dialogs(["Delete"]) { press(s.deleteButton) }
        orb(c, 1)
        press(s.removeButton)
        press(s.dialRow)
        orb(c, 0)
        press(s.rightButton)
        let mine = disk(c), revision = onDisk(c)?.file?.revision ?? 0
        check(content(mine) != content(whole), "Import Menus…", "the menus are others by now")
        var panelBack: NSSavePanel?
        let q = dialogs(["Replace"]) { panelBack = bring(c, file) }
        check((panelBack as? NSOpenPanel).map { !$0.allowsMultipleSelection && !$0.canChooseDirectories && $0.allowedContentTypes.first?.preferredFilenameExtension == "json" } == true,
              "Import Menus…", "an open panel for one file")
        check(q == ["Replace all your menus with the ones in “Tacquin Menus.json”?"], "Import Menus…", "one question, with the file's name", "\(q)")
        check(content(disk(c)) == content(whole) && disk(c) == e(c).doc.bytes && Verdict.of(disk(c) ?? Data(), home: home).savable && mode(c.path) == 0o600 && onDisk(c)?.file?.revision == revision + 1
              && said(c) == Simple.imported && !refused(c) && !e(c).unsaved && e(c).place == Place("default") && rows(c).count == 3 && !listing(c).contains { $0.hasSuffix(".tmp") },
              "Import Menus…", "every menu, app, shared folder, the dial and the unknown keys are back, saved as any change is", said(c))
        saved.append(["what": "menus exported, changed and imported", "path": c.path, "same": false])
        func kept() -> [Data?] { listing(c).filter { $0.hasPrefix("menu.before-import-") }.sorted().map { FileManager.default.contents(atPath: (c.path as NSString).deletingLastPathComponent + "/" + $0) } }
        check(kept() == [mine], "Import Menus…", "the menus from before it are kept in a file of their own, byte for byte", "\(listing(c))")
        press(s.undoButton)
        check(content(disk(c)) == content(mine) && disk(c) == e(c).doc.bytes && said(c) == "Saved" && rows(c).count == 2, "Undo", "one step brings back the menus from before the import, on disk too", said(c))
        press(s.redoButton)
        check(content(disk(c)) == content(whole), "Redo", "and the imported ones again")
        // The wrong file, undone and redone, then another: menu.json.bak moves on, the copy of one's own does not.
        dialogs(["Replace"]) { bring(c, put(desk + "/../wrong.json", Self.four)) }
        check(kept().count == 2 && kept().contains(mine), "Import Menus…", "a second import keeps the first copy too", "\(listing(c))")
        press(s.undoButton)

        // Changed by hand while the app is open: exporting what is on screen would leave that out without a word.
        let was = disk(c)!, old = FileManager.default.contents(atPath: file)
        FileManager.default.createFile(atPath: c.path, contents: Self.four, attributes: [.posixPermissions: 0o600])
        export(c, file)
        check(said(c) == Simple.notExportedChanged && refused(c) && FileManager.default.contents(atPath: file) == old, "Export Menus…", "menu.json changed somewhere else: says so, writes nothing", said(c))
        FileManager.default.createFile(atPath: c.path, contents: was, attributes: [.posixPermissions: 0o600])

        // What is typed and not entered yet belongs to it.
        press(rows(c)[0])
        orb(c, 1)
        c.window.makeFirstResponder(s.nameField)
        s.nameField.currentEditor()?.string = "Typed last"
        export(c, file)
        check((FileManager.default.contents(atPath: file).flatMap { try? MenuDoc.open($0, home: home).get() })?.ring(at: Place("default"))?.slots[1].label == "Typed last", "Export Menus…", "a name being typed is entered first")
        let same = disk(c)
        bring(c, file)
        check(disk(c) == same && said(c) == Simple.sameMenus, "Import Menus…", "the menus there are already: says so, asks and writes nothing", said(c))
    }

    func transferCancelled() {
        let c = make("transfer-cancel", perApp), desk = desk("cancel"), file = put(desk + "/other.json", Self.four)
        export(c, nil)
        check(files(desk) == ["other.json"] && disk(c) == perApp && listing(c) == ["menu.json"] && said(c).isEmpty, "Export Menus…", "Cancel in the panel: nothing", said(c))
        orb(c, 2)
        let doc = e(c).doc
        bring(c, nil)
        dialogs(["Cancel"]) { bring(c, file) }
        check(disk(c) == perApp && listing(c) == ["menu.json"] && e(c).doc == doc && e(c).selected == 2 && !c.simple.undoButton.isEnabled && said(c).isEmpty,
              "Import Menus…", "Cancel in the panel, or to the question: nothing", said(c))
    }

    /// Not one byte, on screen or on disk, comes from a file Tacquin would not take.
    func transferRefused() {
        let c = make("transfer-refused", perApp), desk = desk("refused"), before = e(c).doc
        func two(_ first: String) -> Data { Data(#"{ "schema": 2, "menus": { "default": { "nodes": [ \#(first), { "id": "b", "kind": "empty" } ] } } }"#.utf8) }
        let good = put(desk + "/good.json", Self.four)
        try? FileManager.default.createSymbolicLink(atPath: desk + "/link.json", withDestinationPath: good)
        try? FileManager.default.createDirectory(atPath: desk + "/folder.json", withIntermediateDirectories: false)
        mkfifo(desk + "/pipe.json", 0o600)
        try? FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: put(desk + "/locked.json", Self.four))
        for (name, bytes, words) in [
            ("an id twice", two(#"{ "id": "b", "kind": "empty" }"#), Simple.importMistake),
            ("Quit on the first level", two(#"{ "id": "q", "kind": "leaf", "action": { "type": "quit" } }"#), Simple.importMistake),
            ("no menus in it", Data(#"{ "schema": 2 }"#.utf8), Simple.importMistake),
            ("a newer format", Data(#"{ "schema": 3, "menus": {}, "from": "a newer Tacquin Config" }"#.utf8), Simple.importNewer),
            ("too large", Self.four + Data(repeating: 0x20, count: Verdict.maxBytes), Simple.importTooLarge),
            ("too large once it is written out", Data(#"{ "schema": 2, "future": [\#(String(repeating: "1,", count: 60_000))1], "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] } } }"#.utf8), Simple.importTooLarge),
            ("words", Data("Dear diary".utf8), Simple.importOther), ("nothing", Data(), Simple.importOther), ("cut short", Self.four.prefix(200), Simple.importOther),
            ("another app's settings", Data(#"{ "name": "x", "version": 1 }"#.utf8), Simple.importOther), ("a list", Data("[1]".utf8), Simple.importOther),
            ("a format there never was", Data(#"{ "schema": 0 }"#.utf8), Simple.importOther),
            ("brackets without end", Data(String(repeating: "[", count: 100_000).utf8), Simple.importOther),
            ("link", nil, Simple.importLink), ("folder", nil, Simple.importLink), ("pipe", nil, Simple.importLink),
            ("missing", nil, Simple.importUnreadable), ("locked", nil, Simple.importUnreadable),
        ] as [(String, Data?, String)] {
            c.simple.say("")
            dialogs([]) { bring(c, bytes.map { put(desk + "/file.json", $0) } ?? desk + "/\(name).json") }
            check(disk(c) == perApp && listing(c) == ["menu.json"] && e(c).doc == before && !e(c).unsaved && !c.simple.undoButton.isEnabled && refused(c) && said(c) == words && said(c).hasSuffix("Nothing was changed."),
                  "Import Menus…", "a rejected file (\(name)) changes nothing and says why, without a question", said(c))
        }
        // Not this user's own: a file from a stick or another account is judged by what is in it. (menu.json itself has to be the user's.)
        var owner = ""
        if case .failure(let r) = MenuDisk.read("/private/etc/hosts") { owner = r.text }
        dialogs([]) { bring(c, "/private/etc/hosts") }
        check(owner.contains("not owned by you") && said(c) == Simple.importOther, "Import Menus…", "someone else's file is read; menu.json would not be", "\(owner) / \(said(c))")

        // After a file it does not open, neither does anything.
        var n: Controller!
        let newer = Data(#"{"schema": 3, "menus": {}}"#.utf8)
        dialogs(["Quit"]) { n = make("transfer-closed", newer) }
        n.exportMenus(nil)
        n.importMenus(nil)
        check(disk(n) == newer && listing(n) == ["menu.json"] && !n.simple.transfer.isEnabled, "Import Menus…", "after a refused open: no panel, nothing written")
    }

    /// What is on screen and not in the file is never exported as if it were, nor something else in its place.
    func transferUnsaved() {
        let twice = Data(#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" }, { "id": "b", "kind": "empty" }, { "id": "c", "kind": "empty" } ] } } }"#.utf8)
        let c = make("transfer-unsaved", twice)
        func none(_ c: Controller, _ why: String, _ what: String) {
            choose(c, c.simple.transfer, "Export Menus…")   // the harness fails it if a panel comes
            check(refused(c) && said(c) == why, "Export Menus…", what, said(c))
        }
        none(c, Simple.notExported, "a file with a mistake: says so, asks for no place")
        orb(c, 0)
        press(c.simple.removeButton)
        none(c, Simple.notExported, "one of two mistakes mended, on screen only: says so, asks for no place")
        check(e(c).unsaved && disk(c) == twice, "Export Menus…", "and what was mended stays on screen")
        let s = make("transfer-several", perApp)
        orb(s, 1)
        choose(s, s.simple.choicePopup, SimpleChoice.several.title)
        typeIn(s.simple.addWeb, "wikipedia.org")
        none(s, Simple.notExportedYet, "one thing of several on the list: says so, asks for no place")
        check(s.simple.list.count == 1, "Export Menus…", "and the one thing stays")
    }

    func transferWrites() {
        let c = make("transfer-writes", perApp), desk = desk("writes"), file = desk + "/Tacquin Menus.json", old = Data("what was there".utf8)
        _ = put(file, old)
        for step in MenuDisk.Step.allCases where step != .backup {
            let why = MenuDisk.export(e(c).doc, to: file, menu: c.path, failAt: step)
            check(why == Simple.exportFailed && FileManager.default.contents(atPath: file) == old && files(desk) == ["Tacquin Menus.json"], "Export Menus…",
                  "over a file that is there, failing at \(step): says so, the old file is whole, nothing left beside it", "\(why ?? "-") \(files(desk))")
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: desk)
        export(c, file)
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: desk)
        check(refused(c) && said(c) == Simple.exportFailed && FileManager.default.contents(atPath: file) == old, "Export Menus…", "into a folder that takes no files: says so, the old file is whole", said(c))
        export(c, file)
        check(content(FileManager.default.contents(atPath: file)) == content(perApp) && files(desk) == ["Tacquin Menus.json"] && said(c) == Simple.exported, "Export Menus…", "over a file that is there: replaced", said(c))
        let target = put(desk + "/target", old), link = desk + "/link.json"
        try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: target)
        export(c, link)
        check(FileManager.default.contents(atPath: target) == old && content(FileManager.default.contents(atPath: link)) == content(perApp), "Export Menus…", "over a link: a file in its place, what it led to is untouched")

        // Tacquin's own folder, also by another way in: over menu.json it would pass by the backup and the changed-on-disk check.
        let own = (c.path as NSString).deletingLastPathComponent, way = desk + "/way"
        try? FileManager.default.createSymbolicLink(atPath: way, withDestinationPath: own)
        for p in [c.path, own + "/mine.json", way + "/menu.json"] {
            export(c, p)
            check(refused(c) && said(c) == Simple.exportOwnFolder && disk(c) == perApp && listing(c) == ["menu.json"], "Export Menus…", "into Tacquin's own folder: refused", said(c))
        }
    }

    func transferChangedOnDisk() {
        let c = make("transfer-changed", perApp), file = put(desk("changed") + "/four.json", Self.four), other = fixture("examples/menu-6-4.json") ?? Data(), doc = e(c).doc
        replace(c, other)
        let q = dialogs(["Replace", "Cancel"]) { bring(c, file) }
        check(q.last == "Your menu was changed somewhere else" && disk(c) == other && listing(c) == ["menu.json"] && e(c).doc == doc && refused(c) && !c.simple.undoButton.isEnabled,
              "Import Menus…", "the menu file changed meanwhile: asks; Cancel changes nothing", "\(q) \(said(c))")
        dialogs(["Replace", "Overwrite"]) { bring(c, file) }
        check(content(disk(c)) == content(Self.four) && backup(c) == other && said(c) == Simple.imported, "Import Menus…", "Overwrite imports; the other version is the backup", said(c))
        replace(c, perApp)
        dialogs(["Replace", "Revert"]) { bring(c, put(desk("changed") + "/six.json", other)) }
        check(disk(c) == perApp && rows(c).count == 3 && !c.simple.undoButton.isEnabled, "Import Menus…", "Revert shows the file on disk and imports nothing", said(c))
    }

    /// Over a file with a mistake there is no undo (it could not be saved): the question says so, and the copy is there.
    func transferMends() {
        let file = put(desk("mends") + "/four.json", Self.four)
        for (name, bad) in [("twice", #"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "a", "kind": "empty" } ] } } }"#),
                            ("unreadable", #"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "twig" }, { "id": "b", "kind": "empty" } ] } } }"#)] {
            let c = make("transfer-\(name)", Data(bad.utf8))
            var words = ""
            c.answer = { [unowned self] in words = $0.informativeText; return self.reply($0) }
            dialogs(["Replace"]) { bring(c, file) }
            check(words == Simple.importOverMistake && content(disk(c)) == content(Self.four) && backup(c) == Data(bad.utf8) && !c.simple.undoButton.isEnabled && c.simple.trouble.isHidden && said(c) == Simple.importedOnly,
                  "Import Menus…", "over a file with a mistake (\(name)): says there is no undo, imports, and the file as it was is the backup", "\(words) / \(said(c))")
        }
        let c = make("transfer-whole", perApp)
        var words = ""
        c.answer = { [unowned self] in words = $0.informativeText; return self.reply($0) }
        dialogs(["Cancel"]) { bring(c, file) }
        check(words == Simple.importUndo, "Import Menus…", "over menus without one: says that Undo brings them back", words)
    }

    /// Undo ends with the app; menu.json.bak does not.
    func transferBackup() {
        let c = make("transfer-backup", perApp), desk = desk("backup"), one = put(desk + "/one.json", Self.four), two = put(desk + "/two.json", fixture("examples/menu-6-4.json") ?? Data())
        orb(c, 1)
        typeIn(c.simple.nameField, "Mine")
        let mine = disk(c)
        dialogs(["Replace"]) { bring(c, one) }
        check(backup(c) == mine && mine != perApp, "backup", "an import keeps the menus it replaces, with what was changed since the app was opened")
        dialogs(["Replace"]) { bring(c, two) }
        check(backup(c) == mine && content(disk(c)) != content(Self.four), "backup", "a second one (the first was the wrong file) leaves that copy")
        press(c.simple.undoButton)
        press(c.simple.undoButton)
        check(content(disk(c)) == content(mine) && backup(c) == mine, "Undo", "each import is one step")
        // Work done after an import is the person's own again, also where there was no menu file at first.
        for (name, start) in [("transfer-between", perApp), ("transfer-between-new", nil)] as [(String, Data?)] {
            let b = make(name, start)
            dialogs(["Replace"]) { bring(b, one) }
            orb(b, 1)
            typeIn(b.simple.nameField, "Since then")
            let since = disk(b)
            dialogs(["Replace"]) { bring(b, two) }
            check(backup(b) == since && content(since) != content(Self.four), "backup", "import, change, import another (\(start == nil ? "no menu file at first" : "a menu file")): the copy has the change")
        }
    }

    func transferNewMac() {
        let c = make("transfer-new", nil), desk = desk("new"), start = desk + "/start.json"
        export(c, start)
        check(content(FileManager.default.contents(atPath: start)) == content(MenuDoc.starter(home: home).bytes) && listing(c).isEmpty, "Export Menus…", "no menu file yet: the menus Tacquin shows then")
        // An old file, writable by everybody, as one off a stick may be.
        let old = put(desk + "/old.json", fixture("examples/menu-6-4.json") ?? Data())
        try? FileManager.default.setAttributes([.posixPermissions: 0o666], ofItemAtPath: old)
        dialogs(["Replace"]) { bring(c, old) }
        check(onDisk(c)?.file?.schema == 2 && nodes(c).count == 6 && mode(c.path) == 0o600 && listing(c) == ["menu.json"], "Import Menus…", "on a new Mac, a file of the first format: creates the menu file (0600) in today's", said(c))
        saved.append(["what": "a schema 1 file imported on a new Mac", "path": c.path, "same": true, "source": "examples/menu-6-4.json"])
        press(c.simple.undoButton)
        check(content(disk(c)) == content(MenuDoc.starter(home: home).bytes), "Undo", "brings the starting menus back")
        press(c.simple.redoButton)
    }

    /// What Tacquin loads although a part of it does nothing here; and approvals, which no import brings (docs/18 §6).
    func transferKept() {
        let odd = Data(#"""
        { "schema": 2, "rings": { "confirmed": { "nodes": [ { "id": "r1", "kind": "empty", "confirmed": "tag" }, { "id": "r2", "kind": "empty" } ] } },
          "menus": { "confirmed": { "nodes": [ { "id": "c1", "kind": "empty" }, { "id": "c2", "kind": "empty" } ] }, "default": { "nodes": [
          { "id": "gone", "kind": "leaf", "action": { "type": "openApp", "app": { "bundleID": "com.example.not-installed" } } },
          { "id": "file", "kind": "leaf", "action": { "type": "openFile", "path": "/nowhere/at all.pdf" } },
          { "id": "sc", "kind": "leaf", "label": "Coffee", "action": { "type": "runShortcut", "name": "Make Coffee" }, "confirmed": "tag" },
          { "id": "in", "kind": "branch", "label": "In", "ring": { "nodes": [ { "id": "i1", "kind": "leaf", "action": { "type": "hide" }, "confirmed": "tag" }, { "id": "i2", "kind": "empty" } ] } },
          { "id": "more", "kind": "branch", "label": "More", "use": "confirmed" } ] } } }
        """#.utf8)
        let c = make("transfer-kept", perApp), file = put(desk("kept") + "/odd.json", odd)
        dialogs(["Replace"]) { bring(c, file) }
        let tagless = String(decoding: odd, as: UTF8.self).replacingOccurrences(of: #", "confirmed": "tag""#, with: "")
        check(content(disk(c)) == content(Data(tagless.utf8)) && onDisk(c)?.menuNames == ["confirmed", "default"] && !c.simple.trouble.isHidden, "Import Menus…",
              "an app and a file this Mac has not, and an action no build runs, come as they are; approvals do not", said(c))
        saved.append(["what": "a file with things this Mac has not, imported", "path": c.path, "same": false])
    }

    func transferMenuBar() {
        let c = make("transfer-bar", perApp), desk = desk("bar"), file = desk + "/Tacquin Menus.json"
        guard let menu = NSApp.mainMenu?.items.dropFirst().first?.submenu, menu.title == "File", menu.items.count == 2 else { check(false, "File menu", "has Export and Import"); return }
        check(menu.items.map(\.title) == ["Export Menus…", "Import Menus…"] && menu.items.map(\.keyEquivalent) == ["E", "I"] && menu.items.allSatisfy { $0.target === c && c.validateMenuItem($0) }, "File menu", "⇧⌘E and ⇧⌘I",
              "\(menu.items.map { "\($0.title) \($0.keyEquivalent)" })")
        c.simple.choosePath = { _ in URL(fileURLWithPath: file) }
        menu.performActionForItem(at: 0)
        orb(c, 1)
        press(c.simple.removeButton)
        dialogs(["Replace"]) { menu.performActionForItem(at: 1) }
        check(content(disk(c)) == content(perApp) && files(desk) == ["Tacquin Menus.json"], "File menu", "both do what the page's own do", said(c))
        c.editor = nil
        check(menu.items.allSatisfy { !c.validateMenuItem($0) }, "File menu", "off without a menu file it can open")

        let small = make("transfer-words", perApp)
        small.window.setContentSize(SimplePage.minSize)
        for words in Simple.transferWords { small.simple.say(words); simpleGeometry(small, SimplePage.minSize, "the minimum size, \"\(words.prefix(30))…\"", quiet: true) }
        let spoken = NSAccessibility.unignoredDescendant(of: small.simple.transfer) as? NSAccessibilityProtocol
        check(!small.simple.transfer.isHiddenOrHasHiddenAncestor && spoken?.accessibilityLabel() == "Export or import…" && [.popUpButton, .menuButton].contains(spoken?.accessibilityRole()),
              "Export or import…", "is on the page, also in the smallest window; VoiceOver says what it is", "\(spoken?.accessibilityLabel() ?? "-") \(spoken?.accessibilityRole()?.rawValue ?? "-")")
    }
}

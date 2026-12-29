// The page's part of the hidden `--selftest` (SelfTest.swift: the same temp folder, window never shown, no dialog run). Every
// control is driven as a click would, on a list of made-up apps, and what matters is read back from the file on disk. `--render
// <folder>` then draws the page to PNGs, off screen, with the icons of the apps installed here.
import AppKit
import ConfigCore
import ShellCore

extension SelfTest {
    func simple() {
        simpleOpens()
        simpleChoices()
        simpleSeveral()
        simpleNames()
        simpleTyping()
        simpleItems()
        simpleMenus()
        simpleUndo()
        simpleRefusals()
        simpleKept()
        simpleShared()
        simpleWhere()
        simpleWheel()
        simpleDial()
        simpleDialMenus()
        simpleRename()
        simpleTrouble()
        simpleLayout()
        simpleApps()
    }

    // MARK: Plumbing

    /// What is on disk, as Tacquin's own validator reads it.
    func onDisk(_ c: Controller) -> MenuDoc? { disk(c).flatMap { try? MenuDoc.open($0, home: home).get() } }
    func nodes(_ c: Controller) -> [MenuNode] { onDisk(c)?.file?.menus["default"]?.nodes ?? [] }
    func node(_ c: Controller, _ i: Int, _ steps: [Int] = []) -> MenuNode? {
        var ring = nodes(c)
        for s in steps { ring = ring.indices.contains(s) ? ring[s].ring?.nodes ?? [] : [] }
        return ring.indices.contains(i) ? ring[i] : nil
    }

    func orb(_ c: Controller, _ i: Int, clicks: Int = 1) {
        c.window.contentView?.layoutSubtreeIfNeeded()
        let o = c.simple.ring.orbs[i], at = o.convert(NSPoint(x: o.bounds.midX, y: o.bounds.midY), to: nil)
        guard !o.isHidden, let e = NSEvent.mouseEvent(with: .leftMouseDown, location: at, modifierFlags: [], timestamp: 0, windowNumber: c.window.windowNumber,
                                                      context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) else {
            check(false, "item", "\(i) can be clicked")
            return
        }
        o.mouseDown(with: e)
    }

    /// A double-click, as AppKit sends it: the first click, then the second.
    func open(_ c: Controller, _ i: Int) {
        orb(c, i)
        orb(c, i, clicks: 2)
    }

    func press(_ b: NSButton) {
        use(b)
        if !b.isEnabled || b.isHiddenOrHasHiddenAncestor { check(false, "\(b.title) button", "enabled and visible before use") }
        b.performClick(nil)
    }

    func choose(_ c: Controller, _ p: NSPopUpButton, _ title: String) {
        use(p)
        guard !p.isHiddenOrHasHiddenAncestor, let k = p.itemArray.firstIndex(where: { $0.title == title }) else {
            check(false, "simple popup", "visible and offers \(title)", "\(p.itemTitles)")
            return
        }
        p.selectItem(at: k)
        p.sendAction(p.action, to: p.target)
    }

    func typeIn(_ f: NSTextField, _ s: String) {
        use(f)
        if f.isHiddenOrHasHiddenAncestor { check(false, "simple field", "visible before use") }
        f.stringValue = s
        f.sendAction(f.action, to: f.target)
    }

    func said(_ c: Controller) -> String { c.simple.status.stringValue }
    func refused(_ c: Controller) -> Bool { c.simple.status.textColor == Look.refused && !said(c).isEmpty }
    func rows(_ c: Controller) -> [MenuRow] { c.simple.menuRows.arrangedSubviews.compactMap { $0 as? MenuRow } }

    static let four = Data(#"""
    { "schema": 2, "revision": 3, "menus": { "default": { "nodes": [
      { "id": "a", "kind": "leaf", "label": "Hide", "action": { "type": "hide" } },
      { "id": "b", "kind": "leaf", "label": "Last app", "icon": { "symbol": "star" }, "action": { "type": "backToApp" } },
      { "id": "c", "kind": "empty" },
      { "id": "d", "kind": "branch", "label": "Stuff", "ring": { "nodes": [ { "id": "d1", "kind": "empty" }, { "id": "d2", "kind": "empty" },
        { "id": "d3", "kind": "leaf", "action": { "type": "reveal" } } ] } } ] } } }
    """#.utf8)

    // MARK: First launch

    func simpleOpens() {
        let c = make("first", nil), s = c.simple
        check(c.window.title == "Tacquin Config" && c.window.contentView === s.view && c.window.contentMinSize == SimplePage.minSize && c.window.styleMask.contains(.resizable)
              && s.trouble.isHiddenOrHasHiddenAncestor && s.troubleButton.isHiddenOrHasHiddenAncestor, "simple page", "is what the app opens with; nothing is wrong, so nothing says so")
        check(e(c).doc == MenuDoc.starter(home: home) && rows(c).map(\.title) == ["Everywhere else", "Dock", "Windows"], "simple page", "no menu file: the menus Tacquin shows then", "\(rows(c).map(\.title))")
        for i in 0..<s.ring.count { orb(c, i) }
        s.openFolder(nil)
        s.goBack(nil)
        check(c.windowShouldClose(c.window) && listing(c) == [], "simple page", "no menu file: looking around and closing writes nothing", "\(listing(c))")
        orb(c, 0)
        choose(c, s.choicePopup, "Nothing")
        check(listing(c) == ["menu.json"] && mode(c.path) == 0o600 && node(c, 0)?.kind == .empty && said(c) == "Saved" && !refused(c),
              "simple page", "the first change creates it (0600)", said(c))
        saved.append(["what": "simple page, no file, one item emptied", "path": c.path, "same": false])
    }

    // MARK: What an item does

    func simpleChoices() {
        let c = make("choices", Self.four), s = c.simple
        check(s.clickHint.stringValue == "Click an item to choose what it does." && !s.clickHint.isHiddenOrHasHiddenAncestor && s.choicePopup.isHidden && s.nameField.isHiddenOrHasHiddenAncestor,
              "simple question", "nothing selected: says to click an item, shows no control of an item")
        orb(c, 1)
        check(s.question.stringValue == "What should this do?" && s.choicePopup.titleOfSelectedItem == "Go back" && s.nameField.stringValue == "Last app"
              && s.optionPopup.titleOfSelectedItem == "To the app I used before" && s.clickHint.isHidden && s.addApp.isHiddenOrHasHiddenAncestor, "simple question", "a click on an item shows what it does and its name")
        let before = disk(c)
        choose(c, s.choicePopup, "Open an app")
        check(disk(c) == before && !s.appPopup.isHidden && s.webField.isHidden && s.optionPopup.isHidden && s.nameField.isHiddenOrHasHiddenAncestor,
              "Open an app", "shows only the list of apps; nothing is saved before one is picked")
        orb(c, 0)
        orb(c, 1)
        check(s.choicePopup.titleOfSelectedItem == "Go back" && s.appPopup.isHidden, "Open an app", "clicking another item drops the unfinished choice")
        choose(c, s.choicePopup, "Open an app")
        choose(c, s.appPopup, "My Notes")
        check(node(c, 1)?.action == .openFixedApp(bundleID: "com.example.notes") && node(c, 1)?.label == "My Notes" && node(c, 1)?.icon == nil
              && node(c, 1)?.id == "b" && s.ring.orbs[1].item?.title == "My Notes" && s.nameField.stringValue.isEmpty
              && s.nameField.placeholderString == "My Notes" && said(c) == "Saved",
              "Open an app", "writes the app; the old name and icon go, the app's name is the automatic one", "\(String(describing: node(c, 1)))")
        s.choosePath = { _ in URL(fileURLWithPath: "/nowhere/Nothing.app") }
        let kept = disk(c)
        choose(c, s.appPopup, "Other…")
        check(disk(c) == kept && refused(c) && s.appPopup.titleOfSelectedItem == "My Notes", "Open an app", "Other… with something that is no app: says so, changes nothing", said(c))

        choose(c, s.choicePopup, "Open a website")
        check(!s.webField.isHidden && s.appPopup.isHidden && s.webField.stringValue.isEmpty, "Open a website", "shows only the address field")
        typeIn(s.webField, "  www.wikipedia.org/wiki ")
        check(node(c, 1)?.action == .openURL("https://www.wikipedia.org/wiki") && node(c, 1)?.label == "wikipedia.org"
              && s.webField.stringValue == "https://www.wikipedia.org/wiki", "Open a website", "adds https://, named after the site", "\(String(describing: node(c, 1)))")
        typeIn(s.nameField, "Look up")
        typeIn(s.webField, "https://example.com/")
        check(node(c, 1)?.action == .openURL("https://example.com/") && node(c, 1)?.label == "Look up", "Open a website", "a corrected address keeps the name given to it")

        choose(c, s.choicePopup, "Open a file or folder")
        s.choosePath = { _ in URL(fileURLWithPath: "/Users/Shared") }
        press(s.fileButton)
        check(node(c, 1)?.action == .openFile(path: "/Users/Shared") && node(c, 1)?.label == "Shared" && s.fileName.stringValue == "Shared",
              "Open a file or folder", "writes the path; shows its name only", "\(String(describing: node(c, 1)))")
        s.choosePath = { _ in nil }
        let same = disk(c)
        press(s.fileButton)
        check(disk(c) == same, "Open a file or folder", "a cancelled dialog changes nothing")

        // Every choice with a closed list: picking it does the first, the second popup the rest.
        for k in SimpleChoice.allCases where !k.options.isEmpty && k != .quit {
            orb(c, 1)
            choose(c, s.choicePopup, k.title)
            var ok = node(c, 1)?.action == k.options[0].action && s.optionPopup.isHidden == (k.options.count < 2)
            for o in k.options.dropFirst() {
                choose(c, s.optionPopup, o.title)
                ok = ok && node(c, 1)?.action == o.action && s.optionPopup.titleOfSelectedItem == o.title
            }
            check(ok && s.choicePopup.titleOfSelectedItem == k.title, k.title, "each of its \(k.options.count) writes its own action", "\(String(describing: node(c, 1)))")
        }
        choose(c, s.choicePopup, "Go back")
        choose(c, s.optionPopup, SimpleChoice.back.options.last!.title)
        check(node(c, 1)?.label == nil, "Go back", "leaves the real menu's own name to it")
        let bak = FileManager.default.contents(atPath: MenuDisk.backupPath(c.path)), now = disk(c)
        choose(c, s.optionPopup, SimpleChoice.back.options.last!.title)
        choose(c, s.choicePopup, "Go back")
        check(disk(c) == now && FileManager.default.contents(atPath: MenuDisk.backupPath(c.path)) == bak, "simple page", "picking what is already set saves nothing, so the backup stays")

        choose(c, s.choicePopup, "More items (a folder)")
        check(node(c, 1)?.kind == .branch && node(c, 1)?.ring?.nodes.count == 4 && node(c, 1)?.label == "More" && !s.openButton.isHidden,
              "More items (a folder)", "a folder of four empty places, named")
        press(s.openButton)
        check(s.question.stringValue == "Click an item to choose what it does." && s.clickHint.isHidden && s.addApp.isHiddenOrHasHiddenAncestor && s.sharedNote.isHidden, "More items (a folder)", "inside, with nothing selected: only the hint")
        orb(c, 3)
        choose(c, s.choicePopup, "Quit this app")
        check(node(c, 3, [1])?.action == .quit, "Quit this app", "accepted inside a folder", said(c))
        press(s.backButton)
        let full = disk(c)
        choose(c, s.choicePopup, "More items (a folder)")
        check(disk(c) == full && node(c, 3, [1])?.action == .quit, "More items (a folder)", "picked again on a folder: what is in it stays")
        choose(c, s.choicePopup, "Nothing")
        check(node(c, 1) == MenuNode.empty("b") && s.nameField.isHiddenOrHasHiddenAncestor && s.ring.orbs[1].item?.empty == true,
              "Nothing", "an empty place, no name left behind", "\(String(describing: node(c, 1)))")
        check(FileManager.default.contents(atPath: MenuDisk.backupPath(c.path)) != nil && onDisk(c)?.verdict.problems.isEmpty == true,
              "simple page", "every save kept its backup; Tacquin has nothing to say about the file")
        saved.append(["what": "simple page, every choice", "path": c.path, "same": false])
    }

    func simpleSeveral() {
        let c = make("several", Self.four), s = c.simple, before = disk(c)
        orb(c, 0)
        choose(c, s.choicePopup, "Open several things at once")
        choose(c, s.addApp, "Mail")
        check(disk(c) == before && s.things.arrangedSubviews.count == 1 && s.note.stringValue == "Add at least two things.",
              "Open several things", "one thing is not saved yet; says that two are needed", s.note.stringValue)
        typeIn(s.addWeb, "example.com")
        check(node(c, 0)?.action == .openSet([.app("com.example.mail"), .url("https://example.com")]) && s.addWeb.stringValue.isEmpty,
              "Open several things", "the second one saves the list")
        s.choosePath = { _ in URL(fileURLWithPath: "/Users/Shared") }
        press(s.addFile)
        typeIn(s.nameField, "Morning")
        func minus() -> NSButton? { controls(s.things).compactMap { $0 as? NSButton }.first }
        minus().map(press)
        check(node(c, 0)?.action == .openSet([.url("https://example.com"), .path("/Users/Shared")]) && node(c, 0)?.label == "Morning",
              "Open several things", "a file joins, the first thing goes, the name stays")
        let two = disk(c)
        minus().map(press)
        check(disk(c) == two && refused(c) && s.things.arrangedSubviews.count == 2, "Open several things", "removing one of two: refused, both stay", said(c))
    }

    func simpleNames() {
        let c = make("names", Self.four), s = c.simple
        orb(c, 0)
        typeIn(s.nameField, " Out of sight ")
        check(node(c, 0)?.label == "Out of sight" && s.ring.orbs[0].item?.title == "Out of sight", "Name field", "names the item")
        typeIn(s.nameField, "")
        check(node(c, 0)?.label == nil && s.nameField.placeholderString == "Hide" && s.ring.orbs[0].item?.title == "Hide", "Name field", "blank: the automatic name")
        typeIn(s.nameField, String(repeating: "x", count: 40))
        check(node(c, 0)?.label?.count == 40, "Name field", "forty characters, Tacquin's limit, are taken")
        orb(c, 3)
        typeIn(s.nameField, "")
        check(node(c, 3)?.label == "More" && s.ring.orbs[3].item?.title == "More", "Name field", "a folder always has a name in the file (the real menu would show its id)")
        // Typed, then a click on another item: it belongs to the first one.
        orb(c, 0)
        let focused = c.window.makeFirstResponder(s.nameField)
        s.nameField.currentEditor()?.string = "Typed"
        orb(c, 1)
        check(focused && node(c, 0)?.label == "Typed" && node(c, 1)?.label == "Last app" && e(c).selected == 1 && said(c) == "Saved",
              "Name field", "typing is entered when another item is clicked, for the item it was typed for",
              "\(String(describing: node(c, 0)?.label)) \(String(describing: node(c, 1)?.label))")
        c.window.makeFirstResponder(s.nameField)
        s.nameField.currentEditor()?.string = "Not this"
        let kept = disk(c)
        c.undoChange(nil)
        check(disk(c) == kept && s.nameField.stringValue == "Last app", "Undo", "while typing: takes back the typing only", s.nameField.stringValue)
        c.window.makeFirstResponder(nil)
        c.window.makeFirstResponder(s.nameField)
        s.nameField.currentEditor()?.string = "Closing"
        check(c.windowShouldClose(c.window) && node(c, 1)?.label == "Closing", "window close", "enters what was typed, and asks nothing", "\(String(describing: node(c, 1)?.label))")
    }

    /// Typed into the field itself, as a person does: entered once by Return, and by a click on another item.
    func simpleTyping() {
        let c = make("typing", Self.four), s = c.simple
        func revision() -> Int { onDisk(c)?.file?.revision ?? 0 }
        func typed(_ f: NSTextField, _ words: String, _ enter: () -> Void) {
            check(c.window.makeFirstResponder(f) && f.currentEditor() != nil, "simple field", "takes the keyboard")
            f.currentEditor()?.string = words
            enter()
        }
        // Closing with words that are refused: the window stays, once, and nothing is saved.
        let k = make("typing-close", Self.four), before = disk(k)
        orb(k, 0)
        choose(k, k.simple.choicePopup, "Open a website")
        k.window.makeFirstResponder(k.simple.webField)
        k.simple.webField.currentEditor()?.string = "not a site"
        check(!k.windowShouldClose(k.window) && disk(k) == before && !said(k).isEmpty, "close", "with a refused address typed: the window stays and says why", said(k))
        check(k.windowShouldClose(k.window), "close", "asked again, it closes")
        // A backup from before the file was lost outlives the first changes made without it.
        let b = make("lost", nil), good = Data("the only copy".utf8)
        FileManager.default.createFile(atPath: b.path + ".bak", contents: good)
        for _ in 0..<2 { orb(b, 0); press(b.simple.removeButton) }
        check(onDisk(b) != nil && FileManager.default.contents(atPath: b.path + ".bak") == good, "backup", "an older one is kept when there was no menu file")
        b.load()
        orb(b, 0)
        press(b.simple.removeButton)
        check(FileManager.default.contents(atPath: b.path + ".bak") == good, "backup", "and with the same file loaded again")
        // The list of apps is read in the background and may arrive while something is typed.
        orb(b, 0)
        b.window.makeFirstResponder(b.simple.nameField)
        b.simple.nameField.currentEditor()?.string = "Half a na"
        b.simple.arrived(Self.madeUp)
        check(b.simple.nameField.currentEditor()?.string == "Half a na", "simple field", "the list of apps arriving late leaves what is being typed", b.simple.nameField.stringValue)
        func pressReturn(_ f: NSTextField) { (f.currentEditor() as? NSTextView)?.insertNewline(nil) }
        orb(c, 0)
        choose(c, s.choicePopup, "Open a website")
        var r = revision()
        typed(s.webField, "wikipedia.org") { pressReturn(s.webField) }
        check(node(c, 0)?.action == .openURL("https://wikipedia.org") && revision() == r + 1, "Open a website", "typed, then Return: saved once", "\(revision() - r)")
        r = revision()
        typed(s.webField, "example.com") { orb(c, 1) }
        check(node(c, 0)?.action == .openURL("https://example.com") && node(c, 1)?.label == "Last app" && e(c).selected == 1 && revision() == r + 1,
              "Open a website", "typed, then a click on another item: saved once, for the first", "\(revision() - r) \(String(describing: node(c, 0)))")
        orb(c, 0)
        choose(c, s.choicePopup, "Open several things at once")
        choose(c, s.addApp, "Mail")
        r = revision()
        typed(s.addWeb, "one.example") { pressReturn(s.addWeb) }
        check(node(c, 0)?.action == .openSet([.app("com.example.mail"), .url("https://one.example")]) && revision() == r + 1, "Open several things", "a site typed, then Return: added once", "\(revision() - r)")
        r = revision()
        typed(s.addWeb, "two.example") { orb(c, 1) }
        check(node(c, 0)?.action == .openSet([.app("com.example.mail"), .url("https://one.example"), .url("https://two.example")]) && e(c).selected == 1 && revision() == r + 1,
              "Open several things", "a site typed, then a click on another item: added once, to the first", "\(revision() - r) \(String(describing: node(c, 0)))")
    }

    // MARK: Items: add, remove, move, folders

    func simpleItems() {
        let c = make("items", Self.four), s = c.simple
        check(!s.removeButton.isEnabled && !s.leftButton.isEnabled && s.addButton.isEnabled, "item buttons", "nothing selected: only Add is on")
        orb(c, 0)
        press(s.addButton)
        check(s.ring.count == 5 && e(c).selected == 1 && node(c, 1)?.kind == .empty, "Add button", "an empty place after the selected one, selected")
        press(s.removeButton)
        check(s.ring.count == 4 && e(c).selected == nil && nodes(c).map(\.id) == ["a", "b", "c", "d"], "Remove button", "takes it out again")
        orb(c, 1)
        press(s.rightButton)   // from 3 o'clock, which counts as the upper half: clockwise
        check(nodes(c).map(\.id) == ["a", "c", "b", "d"] && e(c).selected == 2, "Move right button", "one place on; still selected")
        press(s.rightButton)   // from the bottom, where right on screen is the other way round
        check(nodes(c).map(\.id) == ["a", "b", "c", "d"] && e(c).selected == 1, "Move right button", "at the bottom it goes right on screen, not clockwise")
        press(s.leftButton)
        check(nodes(c).map(\.id) == ["b", "a", "c", "d"] && e(c).selected == 0, "Move left button", "and back up to the left")
        orb(c, 3)
        orb(c, 3, clicks: 2)
        check(e(c).place.steps == [3] && s.heading.stringValue == "Stuff" && !s.backButton.isHidden && s.deleteButton.isHidden && s.ring.count == 3,
              "folder", "a double-click opens it; its name on top, and Back")
        press(s.backButton)
        check(e(c).place.steps.isEmpty && e(c).selected == 3 && s.backButton.isHidden && s.heading.stringValue == "Everywhere else", "Back button", "back, the folder selected")
        while s.ring.count < 8, !refused(c) { press(s.addButton) }
        let full = disk(c)
        press(s.addButton)
        check(disk(c) == full && refused(c) && s.ring.count == 8, "Add button", "a ninth: refused", said(c))
        let t = make("two", Data(#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] } } }"#.utf8))
        orb(t, 0)
        let two = disk(t)
        press(t.simple.removeButton)
        check(disk(t) == two && refused(t) && t.simple.ring.count == 2, "Remove button", "down to two: refused", said(t))
    }

    // MARK: Menus

    func simpleMenus() {
        let c = make("menus", perApp), s = c.simple
        check(rows(c).map(\.title) == ["Everywhere else", "Safari, Chrome, Firefox", "Xcode, VSCode, Jetbrains"],
              "Your menus", "the default one first, then each by the apps that get it", "\(rows(c).map(\.title))")
        press(rows(c)[1])
        check(e(c).place == Place("web") && rows(c)[1].chosen && !rows(c)[0].chosen && s.heading.stringValue == "Safari, Chrome, Firefox"
              && !s.deleteButton.isHidden, "Your menus", "a click shows that menu")
        choose(c, s.addMenu, "My Notes")
        let f = onDisk(c)?.file
        check(f?.menus["my-notes"] == f?.menus["default"] && f?.apps.last == MenuAppRow(bundleID: "com.example.notes", menu: "my-notes") && f?.apps.count == 7
              && e(c).place == Place("my-notes") && s.heading.stringValue == "My Notes",
              "Add a menu for an app", "one step: a copy of the default menu, given to the app, and shown")
        let once = disk(c)
        press(rows(c)[0])
        choose(c, s.addMenu, "My Notes")
        check(disk(c) == once && e(c).place == Place("my-notes"), "Add a menu for an app", "an app that has one: shows it, writes nothing")
        let q = dialogs(["Cancel"]) { press(s.deleteButton) }
        check(q == ["Delete the menu “My Notes”?"] && disk(c) == once, "Delete this menu", "asks once; Cancel keeps it", "\(q)")
        dialogs(["Delete"]) { press(s.deleteButton) }
        check(onDisk(c)?.file?.menus["my-notes"] == nil && onDisk(c)?.file?.apps.count == 6 && e(c).place == Place("default") && s.deleteButton.isHidden,
              "Delete this menu", "the menu and its app row go together; the default one cannot be deleted")
        press(rows(c)[2])
        dialogs(["Delete"]) { press(s.deleteButton) }
        check(onDisk(c)?.file?.apps.count == 3 && onDisk(c)?.menuNames == ["default", "web"], "Delete this menu", "a menu of several apps: all its rows go")
        c.undoChange(nil)
        check(onDisk(c)?.file?.apps.count == 6 && onDisk(c)?.menuNames == ["default", "dev", "web"] && e(c).place == Place("dev"),
              "Undo", "brings a deleted menu back, and shows it")
        saved.append(["what": "simple page, menus added and deleted", "path": c.path, "same": false])
    }

    // MARK: Undo and redo

    func simpleUndo() {
        let c = make("undo", Self.four), s = c.simple, start = nodes(c)
        check(!s.undoButton.isEnabled && !s.redoButton.isEnabled, "Undo", "nothing to undo at first")
        orb(c, 2)
        choose(c, s.choicePopup, "Hide this app")
        let one = nodes(c)
        orb(c, 0)
        press(s.removeButton)
        check(FileManager.default.contents(atPath: c.path + ".bak") == Self.four, "backup", "after two saves it is still the file as this session found it")
        let two = nodes(c), revision = onDisk(c)?.file?.revision ?? 0
        press(s.undoButton)
        check(one != start && nodes(c) == one && e(c).selected == 0 && s.redoButton.isEnabled && onDisk(c)?.file?.revision == revision + 1 && said(c) == "Saved",
              "Undo", "the last change is taken back on disk, the item selected again; the revision still goes up")
        press(s.undoButton)
        check(nodes(c) == start && !s.undoButton.isEnabled, "Undo", "and the one before it")
        press(s.redoButton)
        press(s.redoButton)
        check(two != one && nodes(c) == two && !s.redoButton.isEnabled, "Redo", "both again, saved")
        press(s.undoButton)
        orb(c, 1)
        typeIn(s.nameField, "New")
        check(!s.redoButton.isEnabled, "Redo", "a new change ends it")
        guard let edit = NSApp.mainMenu?.items.last?.submenu, let undo = edit.items.first(where: { $0.title == "Undo" }),
              let redo = edit.items.first(where: { $0.title == "Redo" }) else {
            check(false, "Edit menu", "has Undo and Redo")
            return
        }
        check(undo.keyEquivalent == "z" && redo.keyEquivalent == "Z" && c.validateMenuItem(undo) && !c.validateMenuItem(redo),
              "Edit menu", "⌘Z and ⇧⌘Z, on when there is something to do")
    }

    // MARK: Refusals

    func simpleRefusals() {
        let c = make("refusals", Self.four), s = c.simple
        orb(c, 0)
        let before = disk(c), doc = e(c).doc
        func refusedHere(_ control: String, _ what: String, _ words: String) {
            check(disk(c) == before && e(c).doc == doc && refused(c) && said(c).contains(words) && !s.undoButton.isEnabled,
                  control, "\(what): refused in plain words, nothing changed", said(c))
        }
        choose(c, s.choicePopup, "Quit this app")
        refusedHere("Quit this app", "on the first level", "only works inside a folder")
        check(s.choicePopup.titleOfSelectedItem == "Hide this app", "Quit this app", "the list shows again what the item does")
        typeIn(s.nameField, String(repeating: "x", count: 41))
        refusedHere("Name field", "a name over the limit", "too long")
        choose(c, s.choicePopup, "Open a website")
        typeIn(s.webField, "not a site")
        refusedHere("Open a website", "no address", "web address")
        check(s.webField.stringValue == "not a site", "Open a website", "what was typed stays, to be corrected")
        choose(c, s.choicePopup, "Open a file or folder")
        s.choosePath = { _ in URL(fileURLWithPath: "/Applications/Some.app") }
        press(s.fileButton)
        refusedHere("Open a file or folder", "an app", "Open an app")

        // Changed on disk meanwhile: the existing dialog.
        func replace(_ d: Data) { FileManager.default.createFile(atPath: c.path, contents: d, attributes: [.posixPermissions: 0o600]) }
        func change() { orb(c, 0); choose(c, s.choicePopup, "Nothing") }
        replace(perApp)
        let q = dialogs(["Cancel"]) { change() }
        check(q == ["Your menu was changed somewhere else"] && disk(c) == perApp && e(c).doc == doc && refused(c),
              "changed on disk", "asks; Cancel writes nothing and drops the change", "\(q) \(said(c))")
        dialogs(["Overwrite"]) { change() }
        check(node(c, 0)?.kind == .empty && FileManager.default.contents(atPath: MenuDisk.backupPath(c.path)) == perApp && s.undoButton.isEnabled,
              "changed on disk", "Overwrite saves; the other version is the backup")
        replace(perApp)
        orb(c, 1)
        dialogs(["Revert"]) { choose(c, s.choicePopup, "Hide this app") }
        check(disk(c) == perApp && rows(c).count == 3 && !s.undoButton.isEnabled, "changed on disk", "Revert shows the file on disk; the steps back go with the old one")

        // A folder that cannot be written.
        let w = make("locked", Self.four), folder = (w.path as NSString).deletingLastPathComponent
        orb(w, 0)
        try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder)
        choose(w, w.simple.choicePopup, "Nothing")
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        check(disk(w) == Self.four && !e(w).unsaved && refused(w) && w.simple.ring.orbs[0].item?.title == "Hide",
              "simple page", "a save that fails: the screen shows what the file still has", said(w))

        let n = quits, newer = Data(#"{"schema": 3, "menus": {}}"#.utf8)
        var r: Controller!
        let asks = dialogs(["Quit"]) { r = make("newer", newer) }
        check(asks == ["Tacquin Config can't open your menu"] && quits == n + 1 && disk(r) == newer && listing(r) == ["menu.json"]
              && controls(r.simple.view).filter { !($0 is NSScroller) }.allSatisfy { !$0.isEnabled },
              "simple page", "a file from a newer version: says so, quits, writes nothing; no control works", "\(asks)")
        // Tacquin would reject this one (an id twice): it is shown, and not saved over.
        let bad = Data(#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "a", "kind": "empty" } ] } } }"#.utf8)
        let b = make("broken", bad)
        check(!b.simple.trouble.isHiddenOrHasHiddenAncestor && b.simple.trouble.stringValue.contains("mistake") && b.simple.troubleButton.isEnabled && !b.simple.troubleButton.isHiddenOrHasHiddenAncestor,
              "simple page", "a file with a mistake: says so, with a button that shows it", b.simple.trouble.stringValue)
        orb(b, 0)
        choose(b, b.simple.choicePopup, "Hide this app")
        check(disk(b) == bad && !e(b).unsaved && refused(b) && said(b) == Simple.broken, "simple page", "and does not save over it", said(b))
    }

    // MARK: What the page keeps as it is

    func simpleKept() {
        let bytes = Data(#"""
        { "schema": 2, "future": { "x": [1, 2.5] }, "rings": { "more": { "nodes": [ { "id": "m1", "kind": "empty" }, { "id": "m2", "kind": "empty" } ] },
            "unused": { "nodes": [ { "id": "u1", "kind": "empty" }, { "id": "u2", "kind": "empty" } ] } },
          "menus": { "default": { "nodes": [
          { "id": "sc", "kind": "leaf", "label": "Coffee", "action": { "type": "runShortcut", "name": "Make Coffee", "extra": [1, 2] } },
          { "id": "run", "kind": "branch", "label": "Running", "ring": { "source": "running", "count": 4, "start": 1 } },
          { "id": "gone", "kind": "branch", "label": "Gone", "use": "gone" },
          { "id": "dock", "kind": "leaf", "action": { "type": "openApp", "app": { "dock": 13 } }, "confirmed": "tag" },
          { "id": "file", "kind": "leaf", "action": { "type": "openFile", "recent": 9 } },
          { "id": "clip", "kind": "leaf", "action": { "type": "copyClip", "index": 12 } },
          { "id": "more", "kind": "branch", "label": "Shared", "use": "more" },
          { "id": "last", "kind": "empty" } ] } } }
        """#.utf8)
        let c = make("kept", bytes), s = c.simple
        func raw(_ path: [JSONKey]) -> JSON? { disk(c).flatMap { try? JSONDecoder().decode(JSON.self, from: $0) }?.at(path) }
        func at(_ i: Int) -> [JSONKey] { [.key("menus"), .key("default"), .key("nodes"), .index(i)] }
        func kept() -> [JSON?] { (0..<7).map { raw(at($0)) } + [raw([.key("future")]), raw([.key("rings")])] }
        let was = kept()
        var plain = true, stays = true, said: Set<String> = []
        for i in 0..<6 {
            orb(c, i)
            plain = plain && s.choicePopup.titleOfSelectedItem == "Keep as it is" && !s.note.isHidden && [s.appPopup, s.optionPopup, s.webField, s.openButton].allSatisfy(\.isHidden)
            said.insert(s.note.stringValue)
            choose(c, s.choicePopup, "Keep as it is")
            open(c, i)
            stays = stays && e(c).place.steps.isEmpty
        }
        check(plain && said.count == 5, "Keep as it is", "each says in one sentence what it is, with no other control", "\(said)")
        check(stays && disk(c) == bytes, "Keep as it is", "a folder that Tacquin fills and a missing one do not open; picking it changes nothing")
        orb(c, 7)
        choose(c, s.choicePopup, "Hide this app")
        press(s.removeButton)
        press(s.undoButton)
        check(kept() == was && !was.contains(nil) && node(c, 7)?.action == .hide, "Keep as it is", "changes elsewhere, and undo, leave them exactly as they were, unknown keys and a shared folder no menu uses too")
        orb(c, 0)
        typeIn(s.nameField, "Tea")
        check(node(c, 0)?.label == "Tea" && raw(at(0) + [.key("action")]) == was[0]?.at([.key("action")]), "Keep as it is", "a new name leaves what it does alone")
        choose(c, s.choicePopup, "Open an app in the Dock")
        check(node(c, 0)?.action == .openApp(dock: 1) && s.optionPopup.titleOfSelectedItem == "The first" && !s.choicePopup.itemTitles.contains("Keep as it is"), "Keep as it is", "until something else is picked")
        saved.append(["what": "simple page, beside things set up by hand", "path": c.path, "same": false])
    }

    // MARK: Shared folders

    func simpleShared() {
        let c = make("shared", perApp), s = c.simple
        func shared(_ ring: String) -> [MenuNode] { onDisk(c)?.file?.rings[ring]?.nodes ?? [] }
        let menus = onDisk(c)?.file?.menus
        orb(c, 0)
        check(s.choicePopup.titleOfSelectedItem == "More items (a folder)" && s.note.stringValue == Simple.shared && !s.openButton.isHidden && s.sharedNote.isHidden,
              "shared folder", "is a folder like any other, with a sentence that it is shared", s.note.stringValue)
        open(c, 0)
        check(e(c).place == Place("default", [0]) && s.ring.count == 6 && !s.sharedNote.isHiddenOrHasHiddenAncestor && s.heading.stringValue == "Windows", "shared folder", "opens; the sentence is there while it is open")
        orb(c, 1)
        check(s.choicePopup.titleOfSelectedItem == "Show a window" && s.optionPopup.titleOfSelectedItem == "The second" && !s.sharedNote.isHidden, "shared folder", "its items are edited like any other")
        choose(c, s.choicePopup, "Move this window")
        choose(c, s.optionPopup, "Right half")
        check(shared("windows")[1].action == .snapWindow(to: "right") && onDisk(c)?.file?.menus == menus, "shared folder", "a change lands in the shared folder; no menu gets a copy", "\(shared("windows")[1])")
        press(s.backButton)
        press(rows(c)[1])
        open(c, 0)
        check(e(c).place.menu == "web" && s.ring.orbs[1].item?.action == .snapWindow(to: "right"), "shared folder", "another menu that uses it shows the change")
        press(s.undoButton)
        press(s.undoButton)
        check(shared("windows")[1].action == .raiseWindow(index: 2) && e(c).place == Place("default", [0]) && e(c).selected == 1, "shared folder", "undo takes it back, and goes to where it was made")

        // Quit is in the shared folder More, which every menu here opens from its last place: no change may put it behind that spot.
        press(rows(c)[0])
        let before = disk(c)
        open(c, 5)
        orb(c, 2)
        press(s.leftButton)
        check(disk(c) == before && refused(c) && said(c).contains("move Quit") && shared("more")[2].action == .quit, "shared folder", "moving Quit in it behind the spot that opens it: refused", said(c))
        press(s.backButton)
        var stopped = false
        while s.ring.count > 2, !stopped {
            orb(c, 0)
            let then = disk(c)
            press(s.removeButton)
            stopped = disk(c) == then
        }
        check(stopped && refused(c) && said(c).contains("move Quit") && s.ring.count > 2, "Remove button", "taking out items until More would turn its Quit behind the spot that opens it: refused, nothing removed", said(c))
        saved.append(["what": "simple page, a shared folder edited", "path": c.path, "same": false])
    }

    // MARK: Which apps get a menu

    func apps(_ c: Controller) -> [String] { c.simple.things.arrangedSubviews.compactMap { r in controls(r).compactMap { $0 as? NSTextField }.first?.stringValue } }
    func minus(_ c: Controller, _ k: Int) {
        let rows = c.simple.things.arrangedSubviews
        guard rows.indices.contains(k) else { check(false, "Remove an app", "row \(k) is there"); return }
        controls(rows[k]).compactMap { $0 as? NSButton }.first.map(press)
    }

    func simpleWhere() {
        let c = make("where", perApp), s = c.simple
        check(s.question.stringValue == "Where this menu opens" && s.whereNote.stringValue.contains("without a menu of its own") && s.addApp.isHiddenOrHasHiddenAncestor, "Where this menu opens", "Everywhere else: one line, no list to change",
              s.whereNote.stringValue)
        press(rows(c)[2])
        check(apps(c) == ["Xcode", "VSCode", "All apps by Jetbrains"] && s.whereNote.isHidden && !s.addApp.isHiddenOrHasHiddenAncestor && s.addFile.isHidden && s.addWeb.isHidden,
              "Where this menu opens", "an app's menu: its apps, a maker's in words, and a list to add one", "\(apps(c))")
        choose(c, s.addApp, "Mail")
        check(onDisk(c)?.menuKey(for: "com.example.mail") == "dev" && apps(c).last == "Mail" && said(c) == "Saved", "Add an app", "gets this menu")
        let once = disk(c)
        choose(c, s.addApp, "Mail")
        check(disk(c) == once && !refused(c) && said(c).contains("already"), "Add an app", "one that has it: says so, writes nothing", said(c))
        press(rows(c)[1])
        let q = dialogs(["Cancel"]) { choose(c, s.addApp, "Mail") }
        check(q.count == 1 && q[0].contains("Mail") && disk(c) == once, "Add an app", "one that has another menu: asks; Cancel changes nothing", "\(q)")
        dialogs(["Give It This One"]) { choose(c, s.addApp, "Mail") }
        check(onDisk(c)?.verdict.problems.isEmpty == true && onDisk(c)?.menuKey(for: "com.example.mail") == "web" && onDisk(c)?.appRows.count == 7 && apps(c).last == "Mail",
              "Add an app", "yes: it moves over, listed once, so Tacquin still takes the file")
        press(s.undoButton)
        check(onDisk(c)?.menuKey(for: "com.example.mail") == "dev", "Undo", "gives it back its menu")
        press(rows(c)[2])
        minus(c, 2)
        check(apps(c) == ["Xcode", "VSCode", "Mail"] && onDisk(c)?.menuKey(for: "com.jetbrains.goland") == "default" && onDisk(c)?.appRows.count == 6, "Remove an app", "the maker's row goes, the others stay", "\(apps(c))")
        for _ in 0..<3 { minus(c, 0) }
        check(apps(c).isEmpty && onDisk(c)?.menuNames.contains("dev") == true && s.whereNote.stringValue.contains("two fingers") && s.heading.stringValue == "Dev",
              "Remove an app", "without its last app the menu stays, and says how it is reached", s.whereNote.stringValue)
        saved.append(["what": "simple page, apps given and taken", "path": c.path, "same": false])
    }

    func simpleWheel() {
        let c = make("wheel", perApp), s = c.simple, start = disk(c), entry = "A menu for the two-finger dial…"
        typed = "Films"
        let q = dialogs(["Cancel"]) { choose(c, s.addMenu, entry) }
        check(q == ["A menu for the two-finger dial"] && disk(c) == start, entry, "asks for a name; Cancel adds nothing", "\(q)")
        typed = "My Films"
        dialogs(["Add"]) { choose(c, s.addMenu, entry) }
        let f = onDisk(c)?.file
        check(f?.menus["my-films"] == f?.menus["default"] && f?.apps.count == 6 && e(c).place == Place("my-films") && s.heading.stringValue == "My films" && apps(c).isEmpty
              && s.whereNote.stringValue.contains("swipe two fingers") && !s.addApp.isHiddenOrHasHiddenAncestor, entry, "a copy of the default menu under that name, shown, with how to reach it", s.whereNote.stringValue)
        typed = "  "
        dialogs(["Add"]) { choose(c, s.addMenu, entry) }
        check(s.heading.stringValue == "Menu" && onDisk(c)?.verdict.problems.isEmpty == true, entry, "no name typed: still a menu Tacquin takes", s.heading.stringValue)
        choose(c, s.addApp, "Music")
        check(onDisk(c)?.menuKey(for: "com.example.music") == "menu" && s.heading.stringValue == "Music" && s.whereNote.isHidden, entry, "given an app, it is that app's menu")
        typed = ""
        saved.append(["what": "simple page, a menu for the wheel", "path": c.path, "same": false])
    }

    // MARK: The two-finger dial

    func titles(_ c: Controller) -> [String] { c.simple.ring.orbs.prefix(c.simple.ring.count).map { $0.item?.title ?? "-" } }
    func dial(_ c: Controller) -> [String]? { onDisk(c)?.file?.dial }
    static let app = MenuSet.appKey

    func simpleDial() {
        let c = make("dial", nil), s = c.simple
        check(s.dialRow.title == "Two-finger dial" && !s.dialRow.chosen && !rows(c).contains(s.dialRow) && !s.dialRow.isHiddenOrHasHiddenAncestor, "Two-finger dial", "an entry of its own, apart from the menus")
        press(s.dialRow)
        check(e(c).place == .dial && s.dialRow.chosen && !rows(c).contains(where: \.chosen) && s.heading.stringValue == "Two-finger dial" && titles(c) == ["Everywhere", "This app", "Dock", "Windows"]
              && s.backButton.isHidden && s.deleteButton.isHidden, "Two-finger dial", "shows the menus Tacquin puts on it, called what the dial calls them", "\(titles(c))")
        check(s.question.stringValue == "How this dial opens" && s.whereNote.stringValue == Simple.dialHow && !s.clickHint.isHidden && [s.choicePopup, s.dialPopup, s.addApp, s.openButton, s.nameField].allSatisfy(\.isHiddenOrHasHiddenAncestor)
              && !s.removeButton.isEnabled && !s.leftButton.isEnabled && s.addButton.isEnabled, "Two-finger dial", "nothing selected: what it is and how it opens, no control of a place")
        orb(c, 1)
        check(s.question.stringValue == "Which menu goes here?" && s.dialPopup.titleOfSelectedItem == "The open app's commands" && s.note.stringValue.contains("Adapt to the open app") && s.nameField.isHiddenOrHasHiddenAncestor
              && s.openButton.isHidden && s.choicePopup.isHidden, "Two-finger dial", "the open app's own: said in plain words; it has no name to change and nothing to open", s.note.stringValue)
        orb(c, 1, clicks: 2)
        orb(c, 2)
        check(s.dialPopup.titleOfSelectedItem == "Dock" && s.dialPopup.itemTitles == ["Everywhere else", "Dock", "Windows", "The open app's commands"] && s.nameField.stringValue == "Dock" && !s.nameField.isHiddenOrHasHiddenAncestor
              && s.nameLabel.stringValue == "Name on the dial" && s.openButton.title == "Edit this menu" && !s.openButton.isHidden && s.note.isHidden && s.clickHint.isHidden,
              "Two-finger dial", "a menu: which one it is, its name, and a button that opens it", "\(s.dialPopup.itemTitles)")
        choose(c, s.dialPopup, "Dock")
        check(e(c).place == .dial && listing(c) == [], "Two-finger dial", "looking around and picking what is there writes nothing", "\(listing(c))")

        press(s.rightButton)   // the third of four is at the bottom, where right on screen is one place back
        check(dial(c) == ["default", "dock", Self.app, "windows"] && e(c).selected == 1 && said(c) == "Saved", "Move right button", "the first change writes the dial as it was shown, with that one moved", "\(String(describing: dial(c)))")
        press(s.leftButton)
        check(dial(c) == ["dock", "default", Self.app, "windows"] && e(c).selected == 0, "Move left button", "moves it on the dial")
        choose(c, s.dialPopup, "Windows")
        check(dial(c) == ["windows", "default", Self.app, "dock"] && e(c).selected == 0 && s.nameField.stringValue == "Windows", "Which menu goes here", "one that is on the dial already swaps places", "\(String(describing: dial(c)))")
        press(s.removeButton)
        check(dial(c) == ["default", Self.app, "dock"] && onDisk(c)?.menuNames == ["default", "dock", "windows"] && said(c) == Simple.offDial && !refused(c) && e(c).selected == nil && e(c).place == .dial, "Remove button",
              "takes the menu off the dial, and says that the menu itself stays", said(c))
        orb(c, 0)
        press(s.addButton)
        check(dial(c) == ["default", "windows", Self.app, "dock"] && e(c).selected == 1 && s.dialPopup.titleOfSelectedItem == "Windows", "Add button", "puts the one that is missing after the chosen place, selected")
        let all = disk(c)
        press(s.addButton)
        check(disk(c) == all && refused(c) && said(c) == Simple.allOnDial, "Add button", "all menus are on it: says so, changes nothing", said(c))
        press(s.undoButton)
        press(s.undoButton)
        check(dial(c) == ["windows", "default", Self.app, "dock"] && e(c).place == .dial && e(c).selected == 0, "Undo", "brings it back to its place")
        press(rows(c)[1])
        press(s.undoButton)
        check(dial(c) == ["dock", "default", Self.app, "windows"] && e(c).place == .dial && s.dialRow.chosen, "Undo", "from a menu's page goes back to the dial, where the change was made")
        press(s.redoButton)
        check(dial(c) == ["windows", "default", Self.app, "dock"] && e(c).place == .dial, "Redo", "too")
        for i in [0, 0] { orb(c, i); press(s.removeButton) }
        let two = disk(c)
        orb(c, 0)
        press(s.removeButton)
        check(dial(c) == [Self.app, "dock"] && disk(c) == two && refused(c) && said(c).contains("at least two menus") && s.ring.count == 2, "Remove button", "down to two: refused in plain words", said(c))
        saved.append(["what": "two-finger dial, moved, swapped, removed, added", "path": c.path, "same": false])

        // The file changed meanwhile: the dial's changes go through the same dialog.
        replace(c, perApp)
        let q = dialogs(["Cancel"]) { press(s.leftButton) }
        check(q == ["Your menu was changed somewhere else"] && disk(c) == perApp && titles(c) == ["This app", "Dock"] && refused(c), "changed on disk", "a change to the dial asks too; Cancel writes nothing and drops it", "\(q)")
    }

    func simpleDialMenus() {
        let c = make("dial-menus", perApp), s = c.simple
        press(s.dialRow)
        check(titles(c) == ["Everywhere", "This app", "Dev", "Web"] && s.ring.orbs.prefix(4).map { $0.item?.app } == [nil, nil, "com.apple.dt.xcode", "com.apple.safari"], "Two-finger dial",
              "a menu that goes by its apps in the list is shown by its own name, with the icon the dial gives it", "\(titles(c)) \(s.ring.orbs.prefix(4).map { $0.item?.app })")
        orb(c, 3)
        check(s.dialPopup.titleOfSelectedItem == "Safari, Chrome, Firefox" && s.nameField.stringValue == "Web", "Two-finger dial", "the choice goes by the list's name, the Name field by the dial's")
        press(s.openButton)
        check(e(c).place == Place("web") && s.heading.stringValue == "Safari, Chrome, Firefox" && rows(c)[1].chosen && !s.dialRow.chosen && !s.backButton.isHidden, "Edit this menu", "opens it, with a way back")
        orb(c, 3)
        typeIn(s.nameField, "Look up")
        open(c, 0)
        press(s.backButton)
        check(e(c).place == Place("web") && !s.backButton.isHidden, "Back button", "first out of a folder in it")
        press(s.backButton)
        check(e(c).place == .dial && e(c).selected == 3 && s.dialRow.chosen && s.backButton.isHidden, "Back button", "then to its place on the dial")
        check(dial(c) == nil && onDisk(c)?.file?.menus["web"]?.nodes[3].label == "Look up", "Two-finger dial", "a change in a menu leaves the dial to Tacquin")
        open(c, 2)
        check(e(c).place == Place("dev") && !s.backButton.isHidden, "Two-finger dial", "a double-click opens a menu too")
        dialogs(["Delete"]) { press(s.deleteButton) }
        check(onDisk(c)?.menuNames == ["default", "web"] && dial(c) == nil && onDisk(c)?.verdict.problems.isEmpty == true, "Delete this menu", "with no list of its own the dial needs no change")
        c.undoChange(nil)

        // With a list: deleting takes the menu off it, and a menu made for the dial joins while there is room.
        press(s.dialRow)
        orb(c, 1)
        press(s.removeButton)
        check(dial(c) == ["default", "dev", "web"], "Two-finger dial", "the open app's own can be taken off", "\(String(describing: dial(c)))")
        check(said(c) == Simple.offDialOnly, "Remove button", "and nothing is said of a menu, as it is none", said(c))
        press(rows(c)[2])
        dialogs(["Delete"]) { press(s.deleteButton) }
        check(dial(c) == ["default", "web"] && onDisk(c)?.menuNames == ["default", "web"], "Delete this menu", "takes it off the dial in the same step")
        c.undoChange(nil)
        check(dial(c) == ["default", "dev", "web"] && onDisk(c)?.appRows.count == 6, "Undo", "and one undo brings back all of it")
        for n in ["One", "Two", "Three", "Four", "Five", "Six"] {
            typed = n
            dialogs(["Add"]) { choose(c, s.addMenu, "A menu for the two-finger dial…") }
        }
        typed = ""
        check(dial(c) == ["default", "dev", "web", "one", "two", "three", "four", "five"] && s.heading.stringValue == "Six" && s.whereNote.stringValue.contains("no room"), "A menu for the two-finger dial…",
              "goes on the dial while there is room; the one too many says that it is not on it", s.whereNote.stringValue)
        press(s.dialRow)
        let full = disk(c)
        press(s.addButton)
        check(disk(c) == full && refused(c) && said(c).contains("up to eight menus"), "Add button", "a ninth: refused in plain words", said(c))
        choose(c, { orb(c, 0); return s.dialPopup }(), "Six")
        check(dial(c) == ["six", "dev", "web", "one", "two", "three", "four", "five"] && titles(c)[0] == "Six", "Which menu goes here", "one that is not on it takes the place")
        press(rows(c)[0])
        check(s.whereNote.stringValue.contains("not on the two-finger dial"), "Where this menu opens", "and the page of the one that left says so", s.whereNote.stringValue)
        dialogs(["Delete"]) { press(rows(c).first { $0.key == "six" }!); press(s.deleteButton) }
        for k in ["one", "two", "three", "four", "five", "dev"] { press(rows(c).first { $0.key == k }!); dialogs(["Delete"]) { press(s.deleteButton) } }
        check(dial(c) == nil && onDisk(c)?.menuNames == ["default", "web"] && disk(c).map { !String(decoding: $0, as: UTF8.self).contains("dial") } == true, "Delete this menu", "with fewer than two left on it, the dial is Tacquin's to fill again")
        saved.append(["what": "two-finger dial, menus added and deleted", "path": c.path, "same": false])

        // By hand: a menu that is not there. Tacquin rejects the file; here it can be put right.
        let b = make("dial-broken", Data(#"{ "schema": 2, "dial": ["gone", "default"], "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] }, "mine": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] } } }"#.utf8))
        press(b.simple.dialRow)
        orb(b, 0)
        check(!b.simple.trouble.isHidden && b.simple.dialPopup.titleOfSelectedItem == "Choose a menu…" && b.simple.note.stringValue.contains("missing") && b.simple.openButton.isHidden, "Two-finger dial", "a menu that is missing from the file says so", b.simple.note.stringValue)
        choose(b, b.simple.dialPopup, "Mine")
        check(dial(b) == ["mine", "default"] && said(b) == "Saved" && b.simple.trouble.isHidden, "Two-finger dial", "and choosing another one mends the file", said(b))
        let two = make("dial-broken-twice", Data(#"{ "schema": 2, "dial": ["default", "gone1", "gone2", "mine"], "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] }, "mine": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] } } }"#.utf8))
        press(two.simple.dialRow)
        orb(two, 1)
        press(two.simple.removeButton)
        check(e(two).unsaved && said(two) == Simple.unsaved && two.simple.ring.count == 3, "Remove button", "of two missing menus the first goes, unsaved until the other does", said(two))
        orb(two, 1)
        press(two.simple.removeButton)
        check(dial(two) == ["default", "mine"] && !e(two).unsaved && said(two) == Simple.offDialOnly, "Remove button", "then both changes are saved", said(two))
    }

    func simpleRename() {
        let c = make("rename", perApp), s = c.simple
        press(s.dialRow)
        orb(c, 2)
        typeIn(s.nameField, "Code & Tools")
        check(onDisk(c)?.menuNames == ["code-tools", "default", "web"] && onDisk(c)?.appRows.filter { $0.menu == "code-tools" }.count == 3 && dial(c) == ["default", Self.app, "code-tools", "web"] && titles(c)[2] == "Code tools"
              && s.nameField.stringValue == "Code tools" && e(c).selected == 2 && said(c) == "Saved", "Name on the dial", "the menu, its apps and its place on the dial go by the new name; it stays where it was", "\(titles(c)) \(String(describing: dial(c)))")
        typeIn(s.nameField, "Web")
        check(titles(c)[2] == "Web 2" && onDisk(c)?.menuNames.contains("web") == true, "Name on the dial", "a name that is taken gets a number, the other menu is left alone", "\(titles(c))")
        let kept = disk(c)
        typeIn(s.nameField, "")
        check(disk(c) == kept && s.nameField.stringValue == "Web 2", "Name on the dial", "left blank: the name stays")
        typeIn(s.nameField, "!!!")
        check(disk(c) == kept && refused(c) && said(c).contains("letter"), "Name on the dial", "a name without a letter: refused in plain words", said(c))
        press(s.undoButton)
        press(s.undoButton)
        check(onDisk(c)?.menuNames == ["default", "dev", "web"] && dial(c) == nil && e(c).place == .dial, "Undo", "takes a name back everywhere at once")
        // Typed, then a click on another place: for the menu it was typed for.
        orb(c, 3)
        c.window.makeFirstResponder(s.nameField)
        s.nameField.currentEditor()?.string = "Surf"
        orb(c, 0)
        check(titles(c) == ["Everywhere", "This app", "Dev", "Surf"] && e(c).selected == 0 && onDisk(c)?.menuKey(for: "com.apple.safari") == "surf" && s.nameField.isHiddenOrHasHiddenAncestor, "Name on the dial", "typing is entered when another place is clicked", "\(titles(c))")
        orb(c, 3)
        c.window.makeFirstResponder(s.nameField)
        s.nameField.currentEditor()?.string = "Waves"
        choose(c, s.dialPopup, "Dev" == titles(c)[2] ? "Xcode, VSCode, Jetbrains" : "-")
        check(titles(c) == ["Everywhere", "This app", "Waves", "Dev"], "Name on the dial", "and when another menu is chosen there", "\(titles(c))")

        // On a menu's own page: only where its title is its name.
        press(rows(c)[1])
        check(s.nameField.isHiddenOrHasHiddenAncestor, "Name field", "a menu with apps goes by them: no name to change on its page")
        typed = "Films"
        dialogs(["Add"]) { choose(c, s.addMenu, "A menu for the two-finger dial…") }
        typed = ""
        check(!s.nameField.isHiddenOrHasHiddenAncestor && s.nameField.stringValue == "Films" && s.nameLabel.stringValue == "Name", "Name field", "a menu no app opens has its name there")
        typeIn(s.nameField, "Holiday films")
        check(e(c).place == Place("holiday-films") && s.heading.stringValue == "Holiday films" && dial(c)?.last == "holiday-films" && rows(c).contains { $0.chosen && $0.title == "Holiday films" }, "Name field", "renamed, on the dial too, and still shown", s.heading.stringValue)
        c.window.makeFirstResponder(s.nameField)
        s.nameField.currentEditor()?.string = "A trip"
        press(rows(c).first { $0.chosen }!)
        check(e(c).place == Place("a-trip") && s.heading.stringValue == "A trip", "Name field", "typing is entered when the menu's own row is clicked, and that menu stays", s.heading.stringValue)
        c.window.makeFirstResponder(s.nameField)
        s.nameField.currentEditor()?.string = "Zoo"
        press(rows(c).first { $0.key == "waves" }!)
        check(e(c).place == Place("waves") && onDisk(c)?.menuNames.contains("zoo") == true, "Name field", "and when another row is, that one opens", s.heading.stringValue)
        press(rows(c)[0])
        check(s.nameField.isHiddenOrHasHiddenAncestor, "Name field", "“Everywhere else” keeps its name")
        saved.append(["what": "menus renamed", "path": c.path, "same": false])
    }

    // MARK: A file with a mistake in it

    func simpleTrouble() {
        var shown: [(String, String)] = []
        func broken(_ name: String, _ json: String) -> Controller {
            let c = make(name, Data(json.utf8))
            shown = []
            c.answer = { a in
                shown.append((a.informativeText, ((a.accessoryView as? NSScrollView)?.documentView as? NSTextView)?.string ?? ""))
                return .alertFirstButtonReturn
            }
            press(c.simple.troubleButton)
            return c
        }
        // Rejected: an id twice; and an address Tacquin only speaks of once it reads the file.
        let r = broken("trouble-rejected", #"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "a", "kind": "empty" }, { "id": "m", "kind": "leaf", "action": { "type": "openURL", "url": "mailto:me@example.com" } } ] } } }"#)
        check(r.simple.trouble.stringValue.contains("can't use it") && shown.count == 1 && shown[0].0.contains(r.path) && shown[0].1.contains("duplicate id \"a\""), "What's wrong?", "shows Tacquin's own words and where the file is", "\(shown)")
        orb(r, 0)
        press(r.simple.removeButton)
        check(onDisk(r)?.verdict.savable == true && nodes(r).count == 2 && said(r) == "Saved" && r.simple.trouble.stringValue.contains("a part of it"), "a file with a mistake", "the change that mends it is saved; the dead address left is a lesser one", said(r))
        orb(r, 1)
        choose(r, r.simple.choicePopup, "Hide this app")
        check(onDisk(r)?.verdict.problems.isEmpty == true && r.simple.trouble.isHidden && r.simple.troubleButton.isHidden, "a file with a mistake", "with that mended too, nothing is said any more")
        saved.append(["what": "simple page, a rejected file mended", "path": r.path, "same": false])
        // Quit on the first level: Tacquin loads the file, but none with it is ever saved.
        let quit = #"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "q", "kind": "leaf", "action": { "type": "quit" } }, { "id": "b", "kind": "empty" } ] } } }"#, p = broken("trouble-quit", quit)
        orb(p, 1)
        choose(p, p.simple.choicePopup, "Hide this app")
        check(disk(p) == Data(quit.utf8) && refused(p) && said(p) == Simple.broken && shown[0].1.contains("irreversible on the root ring"), "a file with a mistake", "Quit on the first level: a change beside it is not saved", said(p))
        orb(p, 0)
        choose(p, p.simple.choicePopup, "Nothing")
        check(node(p, 0)?.kind == .empty && onDisk(p)?.verdict.problems.isEmpty == true && p.simple.trouble.isHidden, "a file with a mistake", "putting something else in Quit's place is", said(p))
        // Not even readable as a menu: nothing to edit, and it is left alone.
        let odd = #"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "twig" }, { "id": "b", "kind": "empty" } ] } } }"#, o = broken("trouble-unreadable", odd)
        choose(o, o.simple.addMenu, "Mail")
        check(o.simple.form.isHidden && o.simple.ring.count == 0 && refused(o) && disk(o) == Data(odd.utf8) && shown[0].1.contains("kind"), "a file with a mistake", "one Tacquin cannot read at all: the page is empty, says so, and writes nothing", "\(said(o)) \(shown)")
    }

    // MARK: Layout and words

    func simpleLayout() {
        let c = make("layout", perApp), s = c.simple
        for (size, what) in [(SimplePage.size, "the size it opens with"), (SimplePage.minSize, "the minimum size"), (NSSize(width: 1500, height: 950), "a large window")] {
            c.window.setContentSize(size)
            press(rows(c)[0])
            simpleGeometry(c, size, "\(what), Everywhere else")
            press(rows(c)[2])
            simpleGeometry(c, size, "\(what), an app's menu, nothing selected")
            for (i, state) in [(0, "a shared folder"), (1, "an app"), (3, "a folder")] {
                orb(c, i)
                simpleGeometry(c, size, "\(what), \(state)")
            }
            orb(c, 1)
            choose(c, s.choicePopup, "Open several things at once")
            for a in ["Mail", "Music"] { choose(c, s.addApp, a) }
            simpleGeometry(c, size, "\(what), several things")
            c.undoChange(nil)
            choose(c, s.choicePopup, "Quit this app")
            simpleGeometry(c, size, "\(what), a refusal")
            for k in [SimpleChoice.dock, .running, .recent, .window] {
                orb(c, 1)
                choose(c, s.choicePopup, k.title)
                choose(c, s.optionPopup, k.options.last!.title)
                simpleGeometry(c, size, "\(what), \(k.title)", quiet: true)
            }
            open(c, 0)
            simpleGeometry(c, size, "\(what), in a shared folder")
            orb(c, 1)
            simpleGeometry(c, size, "\(what), an item in a shared folder")
            press(s.dialRow)
            simpleGeometry(c, size, "\(what), the dial, nothing selected")
            for (i, state) in [(1, "the open app's own"), (3, "a menu on the dial")] {
                orb(c, i)
                simpleGeometry(c, size, "\(what), \(state)")
            }
            s.say(Simple.offDial)
            simpleGeometry(c, size, "\(what), a menu taken off", quiet: true)
            for refusal in Simple.refusals { s.say(refusal, refused: true); simpleGeometry(c, size, "\(what), \"\(refusal.prefix(30))…\"", quiet: true) }
        }
        // The most there is to say: a mistake in the file, more menus than the dial holds, all in the smallest window.
        let m = make("layout-most", Self.most)
        m.window.setContentSize(SimplePage.minSize)
        press(rows(m)[rows(m).count - 1])
        simpleGeometry(m, SimplePage.minSize, "the minimum size, a mistake and too many menus")
        check(!m.simple.trouble.isHidden && m.simple.whereNote.stringValue.contains("eight menus"), "simple page", "says both", m.simple.whereNote.stringValue)

        // Words: nothing on the page, in its lists or for VoiceOver speaks the file's language.
        let banned = "\\b(rings?|nodes?|schema|leaf|leaves|branch(es)?|bundles?|ids?|json|prefix|urls?|slots?|advanced|[0-9]+)\\b"
        var texts = SimpleChoice.allCases.flatMap { [$0.title, $0.hint ?? ""] + $0.options.map(\.title) } + SimpleChoice.groups.map(\.title) + Simple.refusals
        for c in [c, m] {
            func read(_ step: () -> Void) {
                step()
                for v in controls(c.simple.view) {
                    texts += [v.toolTip ?? "", v.cell?.accessibilityLabel() ?? "", (v as? NSButton)?.title ?? "", (v as? NSTextField)?.stringValue ?? "", (v as? NSTextField)?.placeholderString ?? ""]
                    texts += (v as? NSPopUpButton)?.itemTitles ?? []
                }
            }
            for row in rows(c).reversed() + [c.simple.dialRow] {
                read { press(row) }
                if row === rows(c)[0] || row === c.simple.dialRow { for i in 0..<c.simple.ring.count { read { orb(c, i) } } }
            }
        }
        press(rows(c)[2])
        orb(c, s.ring.count - 1)
        let bad = Set(texts.filter { $0.range(of: banned, options: [.regularExpression, .caseInsensitive]) != nil })
        check(bad.isEmpty, "simple page", "plain words everywhere (\(Set(texts).count) texts)", "\(bad)")
        // VoiceOver's element for a button is its cell.
        let spoken = s.ring.orbs.prefix(s.ring.count).map { NSAccessibility.unignoredDescendant(of: $0) as? NSAccessibilityProtocol }
        check(spoken.allSatisfy { $0?.accessibilityRole() == .button && $0?.accessibilityLabel()?.isEmpty == false }
              && s.ring.orbs.prefix(s.ring.count).allSatisfy(\.canBecomeKeyView) && spoken.map { $0?.isAccessibilitySelected() } == [false, false, false, false, false, true],
              "items", "each is a button for VoiceOver and the Tab key, with a name and whether it is selected",
              "\(spoken.map { "\(String(describing: $0)) \($0?.accessibilityRole()?.rawValue ?? "-") \($0?.accessibilityLabel() ?? "-") \($0?.isAccessibilitySelected() ?? false)" })")
        let missing = SimpleChoice.allCases.flatMap { [$0.symbol] + $0.options.compactMap(\.action.symbol) }.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil }
        check(missing.isEmpty, "simple page", "macOS has every icon", "\(missing)")
    }

    /// A mailto address (dead in Tacquin), and ten menus.
    static let most = Data((#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "leaf", "action": { "type": "openURL", "url": "mailto:me@example.com" } }, { "id": "b", "kind": "empty" } ] }"#
        + "abcdefghi".map { #", "work-\#($0)": { "nodes": [ { "id": "a", "kind": "empty" }, { "id": "b", "kind": "empty" } ] }"# }.joined() + " } }").utf8)

    /// `quiet`: one check for all of it, only when it fails.
    func simpleGeometry(_ c: Controller, _ size: NSSize, _ what: String, quiet: Bool = false) {
        let root = c.simple.view, s = c.simple
        root.layoutSubtreeIfNeeded()
        var out: [String] = [], cut: [String] = [], missed: [String] = []
        for v in controls(root) where !v.isHiddenOrHasHiddenAncestor && !(v is NSScroller) {
            let name = "\(Swift.type(of: v)) \"\(((v as? NSButton)?.title ?? v.stringValue).prefix(40))\""
            v.scrollToVisible(v.bounds)
            let r = v.convert(v.bounds, to: root)
            if !root.bounds.insetBy(dx: -0.5, dy: -0.5).contains(r) || r.width < 8 || r.height < 8 { out.append("\(name) \(r)") }
            if v.isEnabled, v.action != nil {
                let p = NSPoint(x: r.midX, y: r.midY)
                if root.hitTest(root.superview?.convert(p, from: root) ?? p)?.isDescendant(of: v) != true { missed.append(name) }
            }
            // Names (of menus, items, files) shorten with "…"; the page's own words must fit.
            if let f = v as? NSTextField, !f.isEditable, f !== s.heading, f !== s.fileName, !f.isDescendant(of: s.things), let cell = f.cell {
                let need = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: cell.wraps ? f.frame.width : 1e6, height: 1e6))
                if need.width > f.frame.width + 0.5 || need.height > f.frame.height + 0.5 { cut.append("\(name) needs \(need) in \(f.frame.size)") }
            } else if let b = v as? NSButton, !(b is DrawnButton), b !== s.appPopup, let cell = b.cell {
                let need = (cell as? NSPopUpButtonCell).map { shownWidth(b, $0) } ?? cell.cellSize.width
                if need > b.frame.width + 0.5 { cut.append("\(name) needs \(need) in \(b.frame.width)") }
            }
        }
        let orbs = s.ring.orbs.prefix(s.ring.count).map(\.frame)
        let apart = orbs.indices.allSatisfy { i in orbs.indices.allSatisfy { j in i == j || hypot(orbs[i].midX - orbs[j].midX, orbs[i].midY - orbs[j].midY) >= orbs[i].width } }
        let whole = apart && orbs.allSatisfy { s.ring.bounds.contains($0) && $0.width >= 60 }
        if quiet, root.frame.size == size, out.isEmpty, cut.isEmpty, missed.isEmpty, whole { return }
        check(root.frame.size == size && out.isEmpty, "simple page", "\(what): everything inside the window", "\(root.frame.size) \(out)")
        check(cut.isEmpty, "simple page", "\(what): no words cut off", cut.joined(separator: ", "))
        check(missed.isEmpty, "simple page", "\(what): a click on each control reaches it", missed.joined(separator: ", "))
        check(whole, "simple page", "\(what): the items are whole, apart and large enough", "\(orbs) in \(s.ring.bounds)")
    }

    /// The width a popup needs for the item it shows (its own answer is for its longest).
    func shownWidth(_ b: NSButton, _ p: NSPopUpButtonCell) -> CGFloat {
        guard let item = p.arrowPosition == .noArrow ? p.itemArray.first : p.selectedItem else { return 0 }
        let words = (item.title as NSString).size(withAttributes: [.font: b.font ?? .systemFont(ofSize: 13)]).width
        return words + (item.image.map { $0.size.width + 6 } ?? 0) + (p.arrowPosition == .noArrow ? 16 : 40)
    }

    // MARK: The list of installed apps

    func simpleApps() {
        let root = dir + "/apps"
        func make(_ path: String, _ id: String?) {
            let contents = root + "/" + path + "/Contents"
            try? FileManager.default.createDirectory(atPath: contents, withIntermediateDirectories: true)
            var info = ["CFBundlePackageType": "APPL", "CFBundleName": "Not this name"]
            info["CFBundleIdentifier"] = id
            try? PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: URL(fileURLWithPath: contents + "/Info.plist"))
        }
        make("Zebra.app", "test.zebra")
        make("Vendor/Apple Tree.app", "test.tree")
        make("Vendor/Deep/Hidden.app", "test.deep")
        make("Copy of Zebra.app", "test.Zebra")
        make("Nameless.app", nil)
        make("Zebra.app/Contents/Helper.app", "test.helper")
        let found = InstalledApp.all(in: [root, root + "/missing"], and: [])
        check(found.map(\.name) == ["Apple Tree", "Copy of Zebra"] && found.map(\.id) == ["test.tree", "test.Zebra"],
              "app list", "one folder down and no deeper, one of two with the same id, none without one, by name", "\(found.map(\.name))")
    }

    // MARK: --render

    func render(_ folder: String, library: String) {
        let out = URL(fileURLWithPath: folder).standardizedFileURL.resolvingSymlinksInPath().path
        guard !(out + "/").hasPrefix(library) else { check(false, "--render", "not under ~/Library (refused)"); return }
        try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        let apps = InstalledApp.all()
        func shot(_ c: Controller, _ name: String) {
            // The window server makes the frosted glass; off screen its view is a flat grey, so it is quietened and a dark plate put under.
            c.simple.view.blendingMode = .withinWindow
            c.simple.view.state = .inactive
            draw(c.window, name)
        }
        func draw(_ window: NSWindow, _ name: String) {
            guard let v = window.contentView?.superview else { return }
            v.layoutSubtreeIfNeeded()
            guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            let plate = NSImage(size: v.bounds.size, flipped: false) { r in
                NSColor(white: 0.12, alpha: 1).setFill()
                r.fill()
                return rep.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            let png = plate.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
            check((try? png?.write(to: URL(fileURLWithPath: out + "/\(name).png"))) != nil, "--render", name)
        }
        let a = make("render-default", nil, apps: apps), s = a.simple
        shot(a, "1-everywhere-else")
        orb(a, 4)
        shot(a, "2-item")
        choose(a, s.choicePopup, SimpleChoice.shelf.title)
        shot(a, "2-item-shelf")
        a.undoChange(nil)
        open(a, 1)
        orb(a, 2)
        shot(a, "3-dock-item")
        press(s.backButton)
        a.window.setContentSize(SimplePage.minSize)
        choose(a, s.choicePopup, "Quit this app")
        shot(a, "4-refusal-minimum")
        press(rows(a)[1])
        shot(a, "5-wheel-menu-minimum")

        // Apps of their own, a maker's row, a shared folder.
        let b = make("render-apps", perApp, apps: apps), t = b.simple
        press(rows(b)[2])
        for n in ["Mail", "Notes"] where apps.contains(where: { $0.name == n }) { choose(b, t.addApp, n) }
        shot(b, "6-app-menu")
        open(b, 0)
        shot(b, "7-shared-folder")
        orb(b, 1)
        shot(b, "8-shared-folder-item")
        press(t.backButton)
        shot(b, "9-shared-folder-from-outside")
        orb(b, 1)
        choose(b, t.choicePopup, "Open several things at once")
        for n in ["Mail", "Calendar"] { choose(b, t.addApp, n) }
        typeIn(t.addWeb, "example.com")
        while t.ring.count < 8, !refused(b) { press(t.addButton) }
        orb(b, 1)
        b.window.setContentSize(SimplePage.minSize)
        shot(b, "10-several-things-minimum")

        // Tacquin rejects this one: an id twice.
        let r = make("render-rejected", Data(#"{ "schema": 2, "menus": { "default": { "nodes": [ { "id": "a", "kind": "leaf", "action": { "type": "hide" } }, { "id": "a", "kind": "leaf", "action": { "type": "openApp", "app": { "bundleID": "com.apple.mail" } } }, { "id": "s", "kind": "leaf", "label": "Coffee", "action": { "type": "runShortcut", "name": "x" } }, { "id": "b", "kind": "empty" } ] } } }"#.utf8), apps: apps)
        shot(r, "11-rejected-file")
        orb(r, 2)
        choose(r, r.simple.choicePopup, "Hide this app")
        shot(r, "12-rejected-file-refusal")

        // The two dialogs with something of their own in them.
        for (c, open, name) in [(r, { self.press(r.simple.troubleButton) }, "14-whats-wrong-dialog"), (a, { self.choose(a, s.addMenu, "A menu for the two-finger dial…") }, "15-dial-menu-dialog")] as [(Controller, () -> Void, String)] {
            c.answer = { d in d.layout(); draw(d.window, name); return .cancel }
            open()
        }

        // The dial: as Tacquin fills it, then two, three and eight menus, with the longest names there can be.
        let d = make("render-dial", perApp, apps: apps), u = d.simple
        press(u.dialRow)
        shot(d, "16-dial")
        orb(d, 3)
        shot(d, "17-dial-menu")
        orb(d, 1)
        shot(d, "18-dial-open-app")
        press(u.removeButton)
        shot(d, "19-dial-three")
        orb(d, 0)
        press(u.removeButton)
        d.window.setContentSize(SimplePage.minSize)
        shot(d, "20-dial-two-minimum")
        orb(d, 0)
        press(u.removeButton)
        shot(d, "21-dial-two-refusal-minimum")
        for n in ["Photographs and Films", "Wwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwww", "Tax", "Everything I need for work", "Music", "Reading", "One more"] {
            typed = n
            dialogs(["Add"]) { choose(d, u.addMenu, "A menu for the two-finger dial…") }
        }
        typed = ""
        shot(d, "22-no-room-on-the-dial-minimum")
        press(u.dialRow)
        shot(d, "23-dial-eight-minimum")
        orb(d, 3)
        shot(d, "24-dial-eight-longest-minimum")
        d.window.setContentSize(SimplePage.size)
        shot(d, "25-dial-eight")

        // The most there is to say, in the smallest window.
        let m = make("render-most", Self.most, apps: apps)
        m.window.setContentSize(SimplePage.minSize)
        press(rows(m)[rows(m).count - 1])
        shot(m, "13-longest-texts-minimum")

        // Export and import: the question, and the longest things said, in the smallest window.
        let x = make("render-transfer", perApp, apps: apps), file = put(desk("render") + "/Tacquin Menus.json", Self.four)
        for (c, name) in [(x, "26-import-question"), (r, "27-import-question-over-a-mistake")] {
            c.answer = { d in d.layout(); draw(d.window, name); return .cancel }
            bring(c, file)
        }
        x.window.setContentSize(SimplePage.minSize)
        export(x, desk("render") + "/out.json")
        shot(x, "28-exported-minimum")
        bring(x, put(desk("render") + "/words.json", Data("Dear diary".utf8)))
        shot(x, "29-import-refused-minimum")

        film(apps) { picture, name in
            let png = picture.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
            check((try? png?.write(to: URL(fileURLWithPath: out + "/\(name).png"))) != nil, "--render", name)
        }
    }
}

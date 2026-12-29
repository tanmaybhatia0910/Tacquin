// TacquinConfig — the page (owner, 2026-12-27: simpler and easy to use): your menus, one of them drawn like the
// real thing, and one question about the item you click; with none clicked, which apps get this menu. No Save button: a change that
// Tacquin accepts is saved at once by `Controller.write` (its backup, its changed-on-disk check, its refusals), and undo saves too. What
// an item can do, every name and every refusal is ConfigCore's (Simple.swift there); this file shows state and forwards clicks.
import AppKit
import ConfigCore
import ShellCore

@MainActor
final class SimplePage: NSObject {
    static let size = NSSize(width: 980, height: 640), minSize = NSSize(width: 820, height: 560)

    unowned let c: Controller
    let view = Look.backdrop()
    private(set) var history = History()
    private(set) var apps: [InstalledApp] = []
    private(set) var names: AppNames = [:]
    private var icons: [String: NSImage] = [:]
    /// A choice that still needs something picked or typed; nothing is saved until it has it. `list`: its several things so far.
    private(set) var pending: SimpleChoice?
    private(set) var list: [SetItem] = []
    /// `--selftest` stands in for the file dialogs.
    var choosePath: (NSSavePanel) -> URL? = { $0.runModal() == .OK ? $0.url : nil }

    let menuRows = MenuList(), addMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    let dialRow = MenuRow(title: Simple.dialName, target: nil, action: #selector(pickedDial))
    let transfer = NSPopUpButton(frame: .zero, pullsDown: true)
    let ring = OrbRing(), heading = NSTextField(labelWithString: ""), status = NSTextField(wrappingLabelWithString: "")
    let choicePopup = NSPopUpButton(), appPopup = NSPopUpButton(), optionPopup = NSPopUpButton()
    /// The menu in a place of the dial.
    let dialPopup = NSPopUpButton()
    let webField = NSTextField(), nameField = NSTextField(), note = NSTextField(wrappingLabelWithString: ""), fileName = NSTextField(labelWithString: "")
    let things = NSStackView(), addApp = NSPopUpButton(frame: .zero, pullsDown: true), addWeb = NSTextField()
    let form = NSStackView(), question = NSTextField(wrappingLabelWithString: ""), nameLabel = NSTextField(labelWithString: "Name")
    /// In a shared folder; where a menu opens that no app gets; what to do next.
    let sharedNote = NSTextField(wrappingLabelWithString: Simple.shared), whereNote = NSTextField(wrappingLabelWithString: "")
    static let clickItem = "Click an item to choose what it does."
    let clickHint = NSTextField(wrappingLabelWithString: clickItem)
    /// The file has a mistake in it.
    let trouble = NSTextField(wrappingLabelWithString: "")
    lazy var troubleButton = button("What's wrong?", nil, #selector(showTrouble))
    lazy var backButton = button("Back", "chevron.left", #selector(goBack))
    lazy var deleteButton = button("Delete this menu", "trash", #selector(deleteMenu))
    lazy var leftButton = button("", "arrow.left", #selector(moveLeft), says: "Move left")
    lazy var rightButton = button("", "arrow.right", #selector(moveRight), says: "Move right")
    lazy var addButton = button("Add", "plus", #selector(addItem), says: "Add an item")
    lazy var removeButton = button("Remove", "minus", #selector(removeItem), says: "Remove this item")
    lazy var undoButton = button("Undo", "arrow.uturn.backward", #selector(Controller.undoChange), to: c)
    lazy var redoButton = button("Redo", "arrow.uturn.forward", #selector(Controller.redoChange), to: c)
    lazy var openButton = button("Open this folder", "arrow.down.right.circle", #selector(openFolder))
    lazy var fileButton = button("Choose…", nil, #selector(pickFile), says: "Choose a file or folder")
    lazy var addFile = button("Add a file or folder…", "doc", #selector(addThingFile))
    private lazy var several = c.column([things, addApp, addFile, addWeb], spacing: 8)

    init(_ c: Controller) {
        self.c = c
        super.init()
        build()
    }

    // MARK: Layout

    private func button(_ title: String, _ symbol: String?, _ action: Selector, says: String? = nil, to target: AnyObject? = nil) -> NSButton {
        let b = PressButton(title: title, target: target ?? self, action: action)
        if let symbol {
            b.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            b.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        }
        b.borderShape = .capsule
        b.toolTip = says
        if let says { b.says(says) }
        return b
    }

    /// `content` in a view that scrolls down when it must and is never wider than its column.
    private func scroller(_ content: NSView) -> NSScrollView {
        let s = NSScrollView(), host = FlippedView()
        s.drawsBackground = false
        s.hasVerticalScroller = true
        s.autohidesScrollers = true
        s.automaticallyAdjustsContentInsets = false
        s.documentView = host
        host.addSubview(content)
        for v in [host, content] { v.translatesAutoresizingMaskIntoConstraints = false }
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: s.contentView.topAnchor), host.leadingAnchor.constraint(equalTo: s.contentView.leadingAnchor),
            host.widthAnchor.constraint(equalTo: s.contentView.widthAnchor),
            content.topAnchor.constraint(equalTo: host.topAnchor), content.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: host.trailingAnchor), content.bottomAnchor.constraint(equalTo: host.bottomAnchor)])
        return s
    }

    private func build() {
        let title = NSTextField(labelWithString: "Your menus")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = Look.text
        let menus = scroller(menuRows)
        addMenu.target = self
        addMenu.action = #selector(pickedNewMenu)
        (addMenu.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow   // the words need the room
        trouble.font = .systemFont(ofSize: 12)
        trouble.textColor = Look.refused
        dialRow.target = self
        dialRow.isBordered = false
        dialRow.lightsItself = true
        dialRow.heightAnchor.constraint(equalToConstant: dialRow.intrinsicContentSize.height).isActive = true
        dialRow.image = Look.symbol("circle.grid.cross", 15, Look.text2)
        transfer.addItems(withTitles: ["Export or import…", "Export Menus…", "Import Menus…"])
        transfer.target = self
        transfer.action = #selector(pickedTransfer)
        (transfer.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        let line = NSBox()
        line.boxType = .separator
        let left = c.column([title, menus, trouble, troubleButton, addMenu, line, dialRow, transfer], spacing: 10)
        c.span([menus, trouble, addMenu, line, dialRow, transfer], left)

        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        heading.textColor = Look.text
        heading.lineBreakMode = .byTruncatingTail
        c.flex(heading)
        deleteButton.isBordered = false
        deleteButton.alphaValue = 0.8
        let head = c.row([backButton, heading, deleteButton], spacing: 10)
        for o in ring.orbs {
            o.target = self
            o.action = #selector(pickedOrb)
            o.onOpen = { [weak self] in self?.openFolder(nil) }
        }
        let tools = c.row([leftButton, removeButton, addButton, rightButton])
        status.font = .systemFont(ofSize: 12)
        status.alignment = .center
        let steps = c.row([undoButton, redoButton])
        let centre = NSView()
        for v in [head, ring, tools, steps, status] { v.translatesAutoresizingMaskIntoConstraints = false; centre.addSubview(v) }
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: centre.topAnchor), head.heightAnchor.constraint(equalToConstant: 28),
            ring.topAnchor.constraint(equalTo: head.bottomAnchor, constant: 8), tools.topAnchor.constraint(equalTo: ring.bottomAnchor, constant: 12),
            steps.topAnchor.constraint(equalTo: tools.bottomAnchor, constant: 10), status.topAnchor.constraint(equalTo: steps.bottomAnchor, constant: 8),
            status.bottomAnchor.constraint(equalTo: centre.bottomAnchor),
            status.heightAnchor.constraint(equalToConstant: 48),   // room for the longest refusal, so that nothing jumps when one shows
            tools.centerXAnchor.constraint(equalTo: centre.centerXAnchor), steps.centerXAnchor.constraint(equalTo: centre.centerXAnchor)]
            + [head, ring, status].flatMap { [$0.leadingAnchor.constraint(equalTo: centre.leadingAnchor), $0.trailingAnchor.constraint(equalTo: centre.trailingAnchor)] })

        question.font = .systemFont(ofSize: 15, weight: .semibold)
        question.textColor = Look.text
        for f in [note, sharedNote, whereNote, clickHint] {
            f.font = .systemFont(ofSize: 12)
            f.textColor = Look.text2
        }
        nameLabel.textColor = Look.text2
        fileName.textColor = Look.text
        fileName.lineBreakMode = .byTruncatingMiddle
        c.flex(fileName)
        things.orientation = .vertical
        things.spacing = 4
        for (p, action) in [(choicePopup, #selector(pickedChoice)), (appPopup, #selector(pickedApp)), (optionPopup, #selector(pickedOption)), (dialPopup, #selector(pickedDialMenu)), (addApp, #selector(addThingApp))] {
            p.target = self
            p.action = action
        }
        choicePopup.controlSize = .large
        dialPopup.controlSize = .large
        for (f, action, hint) in [(webField, #selector(typedWeb), "wikipedia.org"), (addWeb, #selector(addThingWeb), "Add a website: wikipedia.org"), (nameField, #selector(typedName), "")] {
            f.target = self
            f.action = action
            f.placeholderString = hint
            f.cell?.sendsActionOnEndEditing = true   // clicking somewhere else enters what was typed, as Return does
            f.bezelStyle = .roundedBezel
            f.borderShape = .capsule
            f.controlSize = .large
        }
        choicePopup.says("What this item does")
        appPopup.says("App")
        optionPopup.says("How")
        dialPopup.says("The menu in this place")
        webField.says("Web address")
        addWeb.says("Add a website")
        nameField.says("Name")
        let fileRow = c.row([fileName, fileButton])
        let name = c.column([nameLabel, nameField], spacing: 4)
        let rows: [NSView] = [sharedNote, question, whereNote, choicePopup, dialPopup, appPopup, optionPopup, webField, fileRow, several, note, openButton, name, clickHint]
        rows.forEach(form.addArrangedSubview)
        for v in [form, status] { v.wantsLayer = true }
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 12
        for v in [sharedNote, appPopup, webField, fileRow, openButton] { form.setCustomSpacing(24, after: v) }   // the name is a matter of its own
        c.span([sharedNote, question, whereNote, choicePopup, dialPopup, appPopup, optionPopup, webField, fileRow, several, note, name, clickHint], form)
        c.span([things, addApp, addWeb], several)
        c.span([nameField], name)

        let side = GlassCard(left, inset: 12), panel = GlassCard(scroller(form), inset: 16)
        // A list's longest app name must not widen a column.
        for p in [addMenu, transfer, choicePopup, dialPopup, appPopup, optionPopup, addApp] { c.flex(p) }
        for v in [side, centre, panel] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        c.width(side, 188)
        c.width(panel, 272)
        NSLayoutConstraint.activate([side, centre, panel].flatMap { [$0.topAnchor.constraint(equalTo: view.topAnchor, constant: 44),
                                                                     $0.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16)] }
            + [side.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16), centre.leadingAnchor.constraint(equalTo: side.trailingAnchor, constant: 16),
               panel.leadingAnchor.constraint(equalTo: centre.trailingAnchor, constant: 16), panel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16)])
        fillAppLists()
    }

    // MARK: Installed apps

    /// Reads the list once, off the main thread; until then an app shows by the name its item has.
    func findApps() {
        Task { arrived(await Task.detached { InstalledApp.all() }.value) }
    }

    /// Something may be typed by now.
    func arrived(_ found: [InstalledApp]) {
        use(found)
        refresh(fields: false)
    }

    func use(_ found: [InstalledApp]) {
        apps = found
        for a in found {
            names[a.id.lowercased()] = a.name
            icons[a.id.lowercased()] = a.icon.map { NSImage(cgImage: $0, size: NSSize(width: 18, height: 18)) }
        }
        fillAppLists()
    }

    private func appItems() -> [NSMenuItem] {
        let other = NSMenuItem(title: "Other…", action: nil, keyEquivalent: "")
        return apps.map { a in
            let m = NSMenuItem(title: a.name, action: nil, keyEquivalent: "")
            m.representedObject = a.id
            m.image = icons[a.id.lowercased()]
            return m
        } + [.separator(), other]
    }

    private func fill(_ p: NSPopUpButton, _ items: [NSMenuItem]) {
        p.removeAllItems()
        items.forEach { p.menu?.addItem($0) }
    }

    /// A pull-down's first item is its title.
    private func fillAppLists() {
        let dial = NSMenuItem(title: "A menu for the two-finger dial…", action: nil, keyEquivalent: "")
        dial.tag = SimplePage.forDial
        dial.image = Look.symbol("circle.grid.cross", 13, Look.text2)
        for (p, title, first) in [(addMenu, "Add a menu…", [dial, .sectionHeader(title: "A menu for an app")]), (addApp, "Add an app…", [])] {
            fill(p, [NSMenuItem(title: title, action: nil, keyEquivalent: "")] + first + appItems())
        }
    }
    private static let forDial = 1

    /// The app picked in one of these lists; "Other…" asks for one. nil: none (the reason is shown, or the person cancelled).
    private func picked(_ p: NSPopUpButton) -> (id: String, name: String)? {
        if let id = p.selectedItem?.representedObject as? String { return (id, Simple.appName(id, names)) }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        guard let url = choosePath(panel) else { return nil }
        guard let a = InstalledApp.read(url) else { say("That isn't an app Tacquin can open.", refused: true); return nil }
        if names[a.id.lowercased()] == nil { use((apps + [a]).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) }
        return (a.id, a.name)
    }

    // MARK: State to screen

    private var item: SimpleItem? { c.editor.flatMap { e in e.selected.flatMap { i in items.indices.contains(i) ? items[i] : nil } } }
    private var items: [SimpleItem] = []
    /// What the item does, or is about to.
    private var choice: SimpleChoice? { pending ?? item?.choice }

    /// Another file: the steps back no longer fit.
    func forget() {
        history = History()
        pending = nil
        list = []
        imported = nil
    }

    static let savedText = "Saved"

    func say(_ text: String, refused: Bool = false) {
        status.stringValue = text
        status.textColor = refused ? Look.refused : Look.hint
        Motion.say(status, refused: refused, passing: text == SimplePage.savedText)
        if refused {
            NSAccessibility.post(element: c.window, notification: .announcementRequested, userInfo: [
                .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    /// `fields` false keeps what is typed (after a refusal, or when the app list arrives).
    func refresh(fields: Bool = true) {
        c.window.isDocumentEdited = c.editor?.unsaved == true
        guard let e = c.editor else {   // a file this app does not open
            controls(view).forEach { $0.isEnabled = false }
            return
        }
        items = e.doc.simpleItems(at: e.place, names)
        trouble.stringValue = e.doc.simpleTrouble ?? ""
        for v in [trouble, troubleButton] { v.isHidden = trouble.stringValue.isEmpty }
        let shown = e.place.menu, menus = e.doc.simpleMenus(names), menu = menus.first { $0.key == shown }

        while menuRows.arrangedSubviews.count > menus.count { menuRows.arrangedSubviews.last?.removeFromSuperview() }
        while menuRows.arrangedSubviews.count < menus.count {
            let r = MenuRow(title: "", target: self, action: #selector(pickedMenu))
            r.isBordered = false
            menuRows.addArrangedSubview(r)
            c.span([r], menuRows)
        }
        for case let (r as MenuRow, m) in zip(menuRows.arrangedSubviews, menus) {
            r.key = m.key
            r.title = m.title
            r.toolTip = m.title
            r.image = icon(m)
            r.chosen = m.key == shown
            r.needsDisplay = true
        }

        let folder = !e.place.steps.isEmpty, dial = e.place == .dial
        if dialRow.chosen != dial { Motion.swap(dialRow) }
        dialRow.chosen = dial
        backButton.isHidden = !folder && !e.fromDial
        deleteButton.isHidden = folder || menu?.deletable != true
        heading.stringValue = e.place.steps.last.flatMap { step in
            var up = e.place
            up.steps.removeLast()
            let there = e.doc.simpleItems(at: up, names)
            return there.indices.contains(step) ? there[step].title : nil
        } ?? menu?.title ?? (dial ? Simple.dialName : "Your menu")
        ring.middle.image = menu?.app.flatMap { icons[$0.lowercased()] }
        ring.setAccessibilityLabel(heading.stringValue)
        ring.show(dial ? e.doc.dial : e.ring?.slots.map(\.id) ?? [], opening(e)) {
            for (i, o) in ring.orbs.enumerated() {
                let it = items.indices.contains(i) ? items[i] : nil
                o.item = it
                o.chosen = i == e.selected
                o.picture = it?.app.flatMap { icons[$0.lowercased()] }
                o.toolTip = it?.title
                o.says(it.map { $0.empty ? "Empty place" : "\($0.title). \($0.choice?.title ?? $0.note ?? (dial ? "A menu on the dial" : ""))" } ?? "")
            }
        }
        last = (e.place, e.fromDial)
        let some = item != nil
        for b in [leftButton, rightButton, removeButton] { b.isEnabled = some }
        addButton.isEnabled = !items.isEmpty
        for (b, words) in [(addButton, dial ? "Put a menu on the dial" : "Add an item"), (removeButton, dial ? "Take this menu off the dial" : "Remove this item")] {
            b.toolTip = words
            b.says(words)
        }
        showForm(e, fields)
        undoButton.isEnabled = canUndo
        redoButton.isEnabled = history.redo != nil
        view.layoutSubtreeIfNeeded()
        menuRows.light(menuRows.arrangedSubviews.first { ($0 as? MenuRow)?.chosen == true })
    }

    /// The menu on screen, to know which way the next one opens.
    private var last: (place: Place, fromDial: Bool)?
    private func opening(_ e: Editor) -> OrbRing.Change {
        guard let last, last.place != e.place else { return .same }
        let was = last.place, now = e.place
        if was != .dial, now.steps == was.steps, !e.doc.menuNames.contains(was.menu), ring.ids == e.ring?.slots.map(\.id) { return .same }   // renamed
        if now.menu == was.menu, now.steps.dropLast() == was.steps[...], let i = now.steps.last { return .out(of: i) }
        if now.menu == was.menu, was.steps.dropLast() == now.steps[...], let i = was.steps.last { return .into(i) }
        if was == .dial, e.fromDial { return .out(of: ring.ids.firstIndex(of: now.menu)) }
        if now == .dial, last.fromDial, let i = e.doc.dial.firstIndex(of: was.menu) { return .into(i) }
        return .out(of: nil)
    }

    private func icon(_ m: SimpleMenu) -> NSImage? {
        m.app.flatMap { icons[$0.lowercased()] } ?? Look.symbol(m.deletable ? (m.app == nil ? "circle.grid.2x2" : "app") : "macbook", 15, Look.text2)
    }

    /// The menu whose own name the Name field holds: the one in the chosen place of the dial, or the one shown, when no app opens it (a menu
    /// that apps get is called after them).
    private var named: String? {
        guard let e = c.editor else { return nil }
        let key: String
        if e.place == .dial, let i = e.selected, e.doc.dial.indices.contains(i) { key = e.doc.dial[i] }
        else if e.selected == nil, e.place.steps.isEmpty, !e.doc.appRows.contains(where: { $0.menu == e.place.menu }) { key = e.place.menu }
        else { return nil }
        return e.doc.simpleRenames(key) ? key : nil
    }

    /// The right side: the question, and only the control its answer needs. No item clicked: the menu itself, and its apps. On the dial: the
    /// menu in the place clicked, else how the dial opens.
    private func showForm(_ e: Editor, _ fields: Bool) {
        let dial = e.place == .dial, spot = dial ? item : nil, idle = dial && spot == nil
        let it = dial ? nil : item, now = choice, set: (MenuAction) -> Bool = { it?.action == $0 }
        let about = it == nil && e.place.steps.isEmpty && !dial, everywhere = e.place.menu == "default"
        form.isHidden = e.doc.file == nil
        sharedNote.isHidden = e.ring?.shared == nil
        let asked = question.stringValue
        question.stringValue = it != nil ? "What should this do?" : spot != nil ? "Which menu goes here?" : idle ? "How this dial opens" : about ? "Where this menu opens" : Self.clickItem
        whereNote.stringValue = about ? e.doc.simpleWhere(e.place.menu) : idle ? Simple.dialHow : ""
        if question.stringValue != asked { Motion.swap(form) }
        whereNote.isHidden = whereNote.stringValue.isEmpty
        clickHint.stringValue = dial ? "Click a menu to put another one in its place." : Self.clickItem
        clickHint.isHidden = !about && !idle
        choicePopup.isHidden = it == nil
        fill(choicePopup, (it != nil && now == nil ? [NSMenuItem(title: "Keep as it is", action: nil, keyEquivalent: "")] : [])
            + SimpleChoice.groups.flatMap { g in
                [NSMenuItem.sectionHeader(title: g.title)] + g.choices.map { k in
                    let m = NSMenuItem(title: k.title, action: nil, keyEquivalent: "")
                    m.representedObject = k
                    m.image = NSImage(systemSymbolName: k.symbol, accessibilityDescription: nil)
                    return m
                }
            })
        choicePopup.select(choicePopup.itemArray.first { ($0.representedObject as? SimpleChoice) == now })
        if now == nil { choicePopup.selectItem(at: 0) }

        dialPopup.isHidden = spot == nil
        if let i = e.selected, spot != nil {
            let menus = Dictionary(uniqueKeysWithValues: e.doc.simpleMenus(names).map { ($0.key, icon($0)) })
            fill(dialPopup, e.doc.simpleDialChoices(names).map { key, title in
                let m = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                m.representedObject = key
                m.image = menus[key] ?? Look.symbol("menubar.rectangle", 15, Look.text2)
                return m
            })
            // A menu the file names and does not have.
            if !dialPopup.itemArray.contains(where: { $0.representedObject as? String == e.doc.dial[i] }) { dialPopup.insertItem(withTitle: "Choose a menu…", at: 0) }
            dialPopup.select(dialPopup.itemArray.first { $0.representedObject as? String == e.doc.dial[i] } ?? dialPopup.itemArray.first)
        }

        appPopup.isHidden = now != .app
        if now == .app {
            let id = pending == nil ? it?.app : nil, known = id.map { names[$0.lowercased()] != nil } ?? false
            let first = id == nil ? [NSMenuItem(title: "Choose an app…", action: nil, keyEquivalent: "")]
                : known ? [] : [NSMenuItem(title: it?.automatic ?? "", action: nil, keyEquivalent: "")]
            first.first?.representedObject = id ?? ""
            fill(appPopup, first + appItems())
            appPopup.select(appPopup.itemArray.first { ($0.representedObject as? String)?.lowercased() == (id ?? "").lowercased() })
        }

        let options = now?.options ?? []
        optionPopup.isHidden = options.count < 2
        fill(optionPopup, options.map { o in
            let m = NSMenuItem(title: o.title, action: nil, keyEquivalent: "")
            m.image = now == .place ? o.action.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) } : nil
            return m
        })
        if let k = options.firstIndex(where: { set($0.action) }) { optionPopup.selectItem(at: k) }

        webField.isHidden = now != .website
        fileButton.superview?.isHidden = now != .file
        if case .openFile(let p)? = it?.action, pending == nil {
            fileName.stringValue = Simple.thing(.path(p), names).title
            fileName.toolTip = p
        } else {
            fileName.stringValue = "Nothing chosen yet"
            fileName.toolTip = nil
        }

        if case .openSet(let set)? = it?.action, pending == nil { list = set }
        // The several things, or the apps that get this menu.
        let rows: [(tag: Int, title: String, symbol: String, app: String?)] = about
            ? e.doc.simpleApps(e.place.menu, names).map { ($0.row, $0.title, $0.app == nil ? "square.stack" : "app", $0.app) }
            : now != .several ? [] : list.enumerated().map { k, t in
                let (title, symbol) = Simple.thing(t, names)
                if case .app(let id) = t { return (k, title, symbol, id) } else { return (k, title, symbol, nil) }
            }
        several.isHidden = now != .several && !about || about && everywhere && rows.isEmpty
        addApp.isHidden = about && everywhere
        for v in [addFile, addWeb] { v.isHidden = about }
        form.setCustomSpacing(several.isHidden ? 24 : 12, after: whereNote)
        form.setCustomSpacing(about ? 24 : 12, after: several)
        things.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (tag, title, symbol, app) in rows {
            let name = NSTextField(labelWithString: title), picture = NSImageView()
            picture.image = app.flatMap { icons[$0.lowercased()] } ?? Look.symbol(symbol, 13, Look.text2)
            name.toolTip = title
            c.width(picture, 20)
            picture.heightAnchor.constraint(equalToConstant: 22).isActive = true   // with an icon or a symbol, the rows are one height
            name.lineBreakMode = .byTruncatingTail
            name.textColor = Look.text
            c.flex(name)
            let minus = button("", "minus", #selector(removeThing), says: "Remove \(title)")
            minus.tag = tag
            minus.controlSize = .small
            let r = c.row([picture, name, minus])
            things.addArrangedSubview(r)
            c.span([r], things)
        }
        things.isHidden = things.arrangedSubviews.isEmpty

        note.stringValue = [spot?.note, pending == nil ? it?.note : nil, pending == .several && list.count < 2 ? "Add at least two things." : nil, now?.hint].compactMap { $0 }.first ?? ""
        note.isHidden = note.stringValue.isEmpty
        openButton.isHidden = now != .folder && spot?.menu == nil
        openButton.title = dial ? "Edit this menu" : "Open this folder"
        form.setCustomSpacing(openButton.isHidden ? 24 : 12, after: note)
        form.setCustomSpacing(note.isHidden ? 24 : 12, after: optionPopup)
        nameField.superview?.isHidden = named == nil && (it == nil || pending != nil || it?.empty == true)
        nameField.placeholderString = named.map(DialView.title) ?? it?.automatic
        nameLabel.stringValue = dial ? "Name on the dial" : "Name"
        if fields {
            nameField.stringValue = shownName
            webField.stringValue = shownWeb
            addWeb.stringValue = ""
        }
    }

    private var shownName: String { named.map(DialView.title) ?? item?.name ?? "" }
    private var shownWeb: String { if pending == nil, case .openURL(let u)? = item?.action { return u } else { return "" } }

    // MARK: Changes

    private var place: Place { c.editor?.place ?? Place("default") }

    /// Something is typed and not entered yet.
    private var typing: Bool {
        [(nameField, shownName), (webField, shownWeb), (addWeb, "")].contains { $0.0.currentEditor() != nil && $0.0.stringValue != $0.1 }
    }

    /// Enters what is typed. Before anything that moves to another item, or it would be lost or land on the wrong one.
    /// False when it was refused, not saved, or the file was loaded again: then whatever was to follow waits, or it would act on
    /// another item, or close the window on words that were never kept. Asked again, there is nothing typed any more.
    @discardableResult
    func finishTyping() -> Bool {
        dropped = false
        if c.editor != nil, c.window.firstResponder is NSTextView { c.window.makeFirstResponder(nil) }
        return !dropped
    }
    private var dropped = false

    /// All of `edits` as one change, saved at once; or none, and why. `then` moves the selection with it.
    @discardableResult
    private func change(_ edits: [Edit], then: (inout Editor) -> Void = { _ in }) -> Bool {
        guard let before = c.editor else { return false }
        var next = before
        if let why = next.perform(edits) {
            say(Simple.plain(why.text), refused: true)
            refresh(fields: false)
            dropped = true
            return false
        }
        then(&next)
        guard next.doc.json != before.doc.json else {   // nothing new: a save would only push out the one backup
            c.editor = next
            pending = nil
            refresh()
            return true
        }
        return take(next, over: before)
    }

    /// `next` in the place of `before`, saved, as one step to undo.
    private func take(_ next: Editor, over before: Editor, keeping: Bool = false) -> Bool {
        guard save(next, keeping: keeping), let after = c.editor else { return false }
        // Back over a repair would be back to a file that is never saved (menu.json.bak still has it).
        if after.doc.verdict.savable, !before.doc.verdict.savable { history = History() } else { history.did(before, after) }
        pending = nil
        refresh()
        return true
    }

    /// Writes `next` as the menu file; what is on screen is always what is saved, so a failed save leaves the editor as it was. The one
    /// exception: of several mistakes in the file, those mended so far stay on screen unsaved, or nobody could get to the last.
    private func save(_ next: Editor, keeping: Bool = false) -> Bool {
        let before = c.editor
        c.editor = next
        if let before, !next.doc.verdict.savable, before.unsaved || next.doc.verdict.problems.isStrictSubset(of: before.doc.verdict.problems)
            || (next.doc.verdict.loads && (!before.doc.verdict.loads || before.doc.verdict.savable)) {   // one mended: only now Tacquin sees the next
            say(Simple.unsaved, refused: true)
            return true
        }
        switch c.write(force: false, keeping: keeping) {
        case .saved:
            say(SimplePage.savedText)
            return true
        case .notSaved(let why):
            c.editor = before
            say(why, refused: true)
        case .reloaded:
            say("This is the menu as it was changed somewhere else.")
        }
        refresh()
        dropped = true
        return false
    }

    /// One thing of several is on the list: closing would lose it.
    var unfinished: Bool { pending == .several && !list.isEmpty }

    var canUndo: Bool { typing || history.undo != nil }

    /// Typing that was not entered is what goes first.
    func undo() {
        if typing { refresh(); return }
        guard let now = c.editor, let then = history.undo else { return }
        pending = nil
        guard save(now.going(to: then)) else { return }
        history.undid()
        refresh()
    }

    func redo() {
        guard let now = c.editor, let then = history.redo else { return }
        pending = nil
        guard save(now.going(to: then)) else { return }
        history.redid()
        refresh()
    }

    // MARK: Export and import

    @objc func pickedTransfer(_ sender: Any?) { if transfer.indexOfSelectedItem == 1 { exportMenus() } else { importMenus() } }

    /// Opens on the Desktop, or macOS would take the folder last used, which "Other…" makes Applications.
    private func json<P: NSSavePanel>(_ panel: P) -> P {
        panel.allowedContentTypes = [.json]
        panel.directoryURL = .desktopDirectory
        return panel
    }

    /// The menus as they are saved. What is only on screen is not among them, so then nothing is exported.
    func exportMenus() {
        guard c.editor != nil, finishTyping(), let e = c.editor else { return }
        if e.unsaved || !e.doc.verdict.savable { say(Simple.notExported, refused: true); return }
        if unfinished { say(Simple.notExportedYet, refused: true); return }
        guard case .success(let disk) = MenuDisk.read(c.path), disk == c.onDisk else { say(Simple.notExportedChanged, refused: true); return }
        let panel = json(NSSavePanel())
        panel.nameFieldStringValue = Simple.exportName
        guard let to = choosePath(panel)?.path else { return }
        let why = MenuDisk.export(e.doc, to: to, menu: c.path)
        say(why ?? Simple.exported, refused: why != nil)
    }

    /// The menus as the last import left them. While they are still that, another import (that was the wrong file) leaves the backup, which
    /// holds the person's own; else it makes what it replaces the backup.
    private var imported: JSON?

    /// Another file's menus instead of all there are, after one question, as one change. `MenuDisk.menus` lets through only what can be saved:
    /// `save` would show the rest on screen.
    func importMenus() {
        guard c.editor != nil, finishTyping(), let url = choosePath(json(NSOpenPanel())) else { return }
        let doc: MenuDoc
        switch MenuDisk.menus(in: url.path, home: c.home) {
        case .failure(let r): say(r.text, refused: true); return
        case .success(let d): doc = d
        }
        guard let shown = c.editor else { return }
        if shown.going(to: Editor(doc)).doc.json == shown.doc.json { say(Simple.sameMenus); return }
        let undo = shown.doc.verdict.savable
        guard c.confirm(Simple.importQuestion(url.lastPathComponent), "Replace", more: undo ? Simple.importUndo : Simple.importOverMistake),
              let now = c.editor else { return }
        let copy = c.onDisk.map { MenuDisk.keep($0, beside: c.path) }
        if case .some(nil) = copy { say(Simple.notKept, refused: true); return }
        guard take(now.going(to: Editor(doc)), over: now, keeping: now.doc.json != imported) else {
            if case let made?? = copy { unlink(made) }       // nothing was replaced
            return
        }
        imported = c.editor?.doc.json
        say(undo ? Simple.imported : Simple.importedOnly)
    }

    /// Moves about the menus; nothing in the file changes.
    private func move(_ body: (inout Editor) -> Void) {
        say("")
        guard finishTyping(), var e = c.editor else { return }
        body(&e)
        c.editor = e
        pending = nil
        refresh()
    }

    // MARK: Menus and items

    @objc func pickedMenu(_ r: MenuRow) {
        let key = r.key   // entering what was typed may reuse the row for another menu
        let before = c.editor?.doc.menuNames ?? []
        move { e in   // what was typed may have been this menu's new name
            let now = e.doc.menuNames
            e.go(Place(now.contains(key) ? key : now.first { !before.contains($0) } ?? key))
        }
    }

    @objc func pickedDial(_ sender: Any?) { move { $0.go(.dial) } }

    @objc func pickedNewMenu(_ sender: Any?) {
        guard finishTyping(), let doc = c.editor?.doc else { return }
        let new: (key: String, edits: [Edit])
        if addMenu.selectedItem?.tag == SimplePage.forDial {
            guard let name = askName() else { return }
            new = doc.simpleAddMenu(named: name)
        } else {
            guard let app = picked(addMenu) else { return }
            new = doc.simpleAdd(app: app.id, named: app.name)
        }
        if new.edits.isEmpty { move { $0.go(Place(new.key)) } } else { change(new.edits) { $0.go(Place(new.key)) } }
    }

    /// What a menu without an app is called; nil: cancelled.
    private func askName() -> String? {
        let a = NSAlert(), field = NSTextField(frame: NSRect(x: 0, y: 0, width: 230, height: 24))
        a.messageText = "A menu for the two-finger dial"
        a.informativeText = "What should it be called?"
        field.placeholderString = "Work"
        field.says("Name")
        a.accessoryView = field
        a.addButton(withTitle: "Add")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        return c.run(a) == .alertFirstButtonReturn ? field.stringValue : nil
    }

    @objc func deleteMenu(_ sender: Any?) {
        guard finishTyping(), let doc = c.editor?.doc, let m = doc.simpleMenus(names).first(where: { $0.key == place.menu }), m.deletable,
              c.confirm("Delete the menu “\(m.title)”?", "Delete") else { return }
        change(doc.simpleDelete(m.key)) { $0.go(Place("default")) }
    }

    /// The app gets the menu shown. One that has another is asked about, then moved: listed twice, Tacquin would reject the file.
    private func give(_ app: (id: String, name: String)) {
        guard let doc = c.editor?.doc else { return }
        let (edits, from) = doc.simpleGive(app: app.id, to: place.menu)
        if edits.isEmpty { say("\(app.name) gets this menu already."); return }
        if let other = doc.simpleMenus(names).first(where: { $0.key == from }),
           !c.confirm("\(app.name) gets the menu “\(other.title)” now. Give it this one instead?", "Give It This One") { return }
        change(edits)
    }

    /// Tacquin's own words about the file, and where it is: for whoever wrote it by hand.
    @objc func showTrouble(_ sender: Any?) {
        guard let doc = c.editor?.doc else { return }
        let a = NSAlert(), scroll = NSTextView.scrollableTextView()
        a.messageText = "What's wrong in your menu file"
        a.informativeText = "These are Tacquin's own words. What is wrong with an item can mostly be fixed here: click it and choose again, or remove it. Anything else has to be fixed in the file:\n\(c.path)"
        scroll.frame = NSRect(x: 0, y: 0, width: 420, height: 160)
        if let t = scroll.documentView as? NSTextView {
            t.string = c.report(doc.verdict)
            t.isEditable = false
            t.font = .systemFont(ofSize: 11)
        }
        a.accessoryView = scroll
        a.addButton(withTitle: "OK")
        _ = c.run(a)
    }

    @objc func pickedOrb(_ o: Orb) {
        guard let i = ring.orbs.firstIndex(of: o) else { return }
        move { $0.select(i) }
    }

    @objc func openFolder(_ sender: Any?) {
        guard item?.opens == true else { return }
        move { e in if let i = e.selected { e.enter(i) } }
    }

    @objc func goBack(_ sender: Any?) { move { $0.back() } }

    @objc func addItem(_ sender: Any?) {
        guard finishTyping(), let e = c.editor else { return }
        if e.place == .dial {
            let after = e.selected ?? items.count - 1, edits = e.doc.simpleDialAdd(after: after, names)
            if edits.isEmpty { say(Simple.allOnDial, refused: true) } else { change(edits) { $0.select(after + 1) } }
            return
        }
        let at = e.doc.simpleInsert(e.place, after: e.selected ?? items.count - 1)
        change([.insert(place, at: at)]) { $0.select(at) }
    }

    @objc func removeItem(_ sender: Any?) {
        guard finishTyping(), let e = c.editor, let i = e.selected else { return }
        guard e.place == .dial else { change([.remove(place, i)]) { $0.select(nil) }; return }
        let menu = e.doc.dial.indices.contains(i) && e.doc.menuNames.contains(e.doc.dial[i])
        if change(e.doc.simpleDial { $0.remove(at: i) }, then: { $0.select(nil) }), c.editor?.unsaved == false { say(menu ? Simple.offDial : Simple.offDialOnly) }
    }

    @objc func moveLeft(_ sender: Any?) { step(right: false) }
    @objc func moveRight(_ sender: Any?) { step(right: true) }

    private func step(right: Bool) {
        guard finishTyping(), let e = c.editor, let i = e.selected else { return }
        let to = Simple.neighbour(of: i, count: items.count, right: right)
        change(e.place == .dial ? e.doc.simpleDial { $0.insert($0.remove(at: i), at: to) } : [.move(place, from: i, to: to)]) { $0.select(to) }
    }

    @objc func pickedDialMenu(_ sender: Any?) {
        // Read first: entering what was typed may be a new name for the menu here, and fills the list again.
        let key = dialPopup.selectedItem?.representedObject as? String, same = c.editor.flatMap { e in e.selected.map { e.doc.simpleDialSet($0, key ?? "").isEmpty } } == true
        guard finishTyping(), let key, !same, let e = c.editor, e.place == .dial, let i = e.selected else { refresh(); return }
        change(e.doc.simpleDialSet(i, key))
    }

    // MARK: What an item does

    private func set(_ a: MenuAction) {
        guard finishTyping(), let e = c.editor, let i = e.selected else { refresh(); return }
        change(e.doc.simpleSet(e.place, i, a, names))
    }

    @objc func pickedChoice(_ sender: Any?) {
        guard let k = choicePopup.selectedItem?.representedObject as? SimpleChoice else { return }
        say("")
        guard finishTyping() else { refresh(); return }
        pending = nil
        guard let e = c.editor, let i = e.selected, k != item?.choice else { refresh(); return }
        if k == .folder { change(e.doc.simpleFolder(e.place, i)) }
        else if k == .nothing { change(e.doc.simpleNothing(e.place, i)) }
        else if let first = k.options.first { set(first.action) }
        else {
            pending = k
            list = []
            refresh()
        }
    }

    @objc func pickedOption(_ sender: Any?) {
        guard let options = choice?.options, options.indices.contains(optionPopup.indexOfSelectedItem) else { return }
        set(options[optionPopup.indexOfSelectedItem].action)
    }

    @objc func pickedApp(_ sender: Any?) {
        guard let app = picked(appPopup), !app.id.isEmpty else { refresh(); return }
        set(.openFixedApp(bundleID: app.id))
    }

    @objc func typedWeb(_ sender: Any?) {
        guard choice == .website, webField.stringValue != shownWeb else { return }
        if let u = web(webField) { set(.openURL(u)) } else if webField.stringValue.isEmpty { refresh() }
    }

    /// The address in `f`, or nil: blank, or refused.
    private func web(_ f: NSTextField) -> String? {
        if f.stringValue.allSatisfy(\.isWhitespace) { return nil }
        switch Simple.webAddress(f.stringValue) {
        case .success(let u): return u
        case .failure(let r): say(r.text, refused: true); dropped = true; return nil
        }
    }

    private func path() -> String? {
        guard finishTyping() else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        guard let p = choosePath(panel)?.path else { return nil }
        if let why = Simple.fileProblem(p) { say(why, refused: true); return nil }
        return p
    }

    @objc func pickFile(_ sender: Any?) { if let p = path() { set(.openFile(path: p)) } }

    @objc func typedName(_ sender: Any?) {
        if let key = named, let doc = c.editor?.doc {
            if nameField.stringValue != shownName { change(doc.simpleRename(key, nameField.stringValue, onDial: place == .dial)) }
            return
        }
        guard let e = c.editor, let i = e.selected, pending == nil, nameField.stringValue != shownName else { return }
        change(e.doc.simpleName(e.place, i, nameField.stringValue, names))
    }

    // MARK: Several things, or the apps that get this menu

    /// Two are needed before there is anything to save.
    private func use(_ l: [SetItem]) {
        if pending == .several, l.count < 2 {
            list = l
            refresh()
        } else {
            set(.openSet(l))
        }
    }

    @objc func addThingApp(_ sender: Any?) {
        guard finishTyping(), let app = picked(addApp) else { return }
        if item == nil { give(app) } else { use(list + [.app(app.id)]) }
    }
    @objc func addThingFile(_ sender: Any?) { if let p = path() { use(list + [.path(p)]) } }
    @objc func addThingWeb(_ sender: Any?) { if choice == .several, let u = web(addWeb) { use(list + [.url(u)]) } }
    @objc func removeThing(_ sender: NSButton) {
        guard finishTyping() else { return }
        if item == nil { change([.removeApp(sender.tag)]); return }
        guard list.indices.contains(sender.tag) else { return }
        var l = list
        l.remove(at: sender.tag)
        use(l)
    }
}

// App — slice 8, 13 §7 StatusItem: the health line, the metrics line, Pause/Resume and Quit (13 §5 row 8). Plain
// system controls only. Slice 9: titled Tacquin (D14), and in Tacquin.app a Launch at login toggle (SMAppService.mainApp).
// The menu shows counts and states only: no app names, no key data. docs/19 C4: the Clipboard history switch, its
// item count and Clear (never a label or any clipboard text). docs/18 §6: Edit Menu… opens Tacquin Config. docs/19 §4: the
// Recent files switch and a line saying why it is off or which folders macOS refused (never a file). docs/11 §15: the
// Two-finger wheel switch. A line per trackpad setting that competes with the tap (InputCore.GestureConflict).
import AppKit
import ClipCapture
import InputCore
import Platform
import ServiceManagement
import ShellCore

@MainActor
final class StatusItem: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let metricsLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "Pause", action: nil, keyEquivalent: "")
    /// docs/18 M6: which menu is active, and the last load problem (hidden when there is none).
    private let menuLine = NSMenuItem(title: "Menu: built-in", action: nil, keyEquivalent: "")
    private let menuProblemLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    /// In `GestureConflict.allCases` order, each hidden unless its setting is on (read again each time the menu opens).
    private let conflictLines = GestureConflict.allCases.map { NSMenuItem(title: $0.menuLine, action: nil, keyEquivalent: "") }
    /// docs/19 §4: off until switched on here. RunMode keeps the state (the marker in Tacquin's folder, so a menu file cannot
    /// turn it on) and tells this item what to show.
    private let recentItem = NSMenuItem(title: "Recent files", action: nil, keyEquivalent: "")
    private let onRecent: (Bool) -> Void
    /// Hidden unless the switch stayed off, or macOS refused Desktop, Documents or Downloads (owner's instruction, 2026-11-18).
    private let recentProblemLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let onOpen: () -> Void
    /// docs/19 §9: hidden unless a screenshot pick found the Screen Recording permission missing.
    private let screenshotProblemLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let reloadItem = NSMenuItem(title: "Reload menu", action: nil, keyEquivalent: "")
    private let onReloadMenu: () -> Void
    /// docs/18 §6: Tacquin Config, the copy inside Tacquin.app first (Platform.AppLookup). Nothing else passes between the two apps:
    /// it writes menu.json and MenuStore's watch loads it.
    private let editItem = NSMenuItem(title: "Edit Menu…", action: nil, keyEquivalent: "")
    /// Hidden until a click fails; never reset when the menu opens (the click closed it, so it must survive to be seen).
    private let editProblemLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    /// Slice 9: only when running from the bundle (SMAppService.mainApp registers the bundle itself).
    private let loginItem: NSMenuItem?
    /// As `editProblemLine`: hidden until a click fails, never reset when the menu opens, or nobody could read it.
    private let loginProblemLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let log: LogWriter
    private let onPause: (Bool) -> Void
    private let onQuit: () -> Void
    private var paused = false
    private var shown: (RunStatus, String)?
    /// docs/19 §2: off until switched on here. The choice lives in Tacquin's own preferences (this key), never in the
    /// menu file, so a menu file cannot turn capture on. The items themselves are memory only.
    static let clipboardKey = "clipboardHistory"
    private let clips: ClipCapture
    private let clipItem = NSMenuItem(title: "Clipboard history", action: nil, keyEquivalent: "")
    private let clipCountLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let clipClearItem = NSMenuItem(title: "Clear clipboard history", action: nil, keyEquivalent: "")
    /// docs/11 §15 ruling 1: wheel mode, on until switched off here. Like `clipboardKey`: Tacquin's own preferences, never
    /// the menu file; only this item writes it. Absent reads as on (`bool(forKey:)` would read false).
    static let wheelKey = "wheelMode"
    private var wheelOn: Bool
    private let onWheel: (Bool) -> Void
    private let wheelItem = NSMenuItem(title: "Two-finger wheel", action: nil, keyEquivalent: "")

    /// The tick when another item lights (HUDPanel.haptics), on until switched off here; kept like `wheelKey`.
    static let hapticKey = "hapticFeedback"
    private var hapticOn = UserDefaults.standard.object(forKey: StatusItem.hapticKey) as? Bool ?? true
    private let onHaptic: (Bool) -> Void
    private let hapticItem = NSMenuItem(title: "Haptic feedback", action: nil, keyEquivalent: "")

    /// The edge slider (InputCore.EdgeSlide), off until switched on here: the tools beside the ring start off.
    static let edgeKey = "edgeVolume"
    private var edgesOn = UserDefaults.standard.bool(forKey: StatusItem.edgeKey)
    private let onEdges: (Bool) -> Void
    private let edgeItem = NSMenuItem(title: "Edge controls", action: nil, keyEquivalent: "")
    private let edgeLine = NSMenuItem(title: "Slide one finger up or down.  Left edge: brightness.  Right edge: volume.", action: nil, keyEquivalent: "")

    /// The bottom edge (ShellCore.EdgeJob), off until switched on here.
    static let bottomKey = "bottomEdge"
    private var bottomOn = UserDefaults.standard.bool(forKey: StatusItem.bottomKey)
    private let onBottom: (Bool) -> Void
    private let bottomItem = NSMenuItem(title: "Bottom edge fits the app", action: nil, keyEquivalent: "")
    private let bottomLine = NSMenuItem(title: "Slide one finger along the bottom edge: switches tabs, or zooms where there are none.", action: nil, keyEquivalent: "")

    /// Window swipes (InputCore.WindowSwipe), off until switched on here.
    static let swipeKey = "windowSwipes"
    private var swipesOn = UserDefaults.standard.bool(forKey: StatusItem.swipeKey)
    private let onSwipes: (Bool) -> Void
    private let swipeItem = NSMenuItem(title: "Window swipes", action: nil, keyEquivalent: "")
    /// How to do it, in sight while it is on: a tooltip alone was not found (owner, 2026-12-28).
    private let swipeLines = ["Point at the bar at the top of a window, then swipe two fingers:",
                              "\u{2190} \u{2192} half the screen    \u{2196} \u{2197} \u{2199} \u{2198} a corner    \u{2191} fill the screen    \u{2193} put it back"]
        .map { NSMenuItem(title: $0, action: nil, keyEquivalent: "") }

    /// The drop ring (DropRing.swift), off until switched on here.
    static let dropKey = "dropRing"
    private var dropOn = UserDefaults.standard.bool(forKey: StatusItem.dropKey)
    private let onDrop: (Bool) -> Void
    private let dropItem = NSMenuItem(title: "Drop ring", action: nil, keyEquivalent: "")
    private let dropLine = NSMenuItem(title: "While dragging files, tap three fingers or shake the pointer. Shelf keeps them for later.", action: nil, keyEquivalent: "")
    /// Hidden unless the last drop failed.
    private let dropProblemLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    /// The shelf (DropShelf.swift), both hidden while nothing is on it.
    private let shelfItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let shelfClearItem = NSMenuItem(title: "Clear shelf (no file is deleted)", action: nil, keyEquivalent: "")
    private let onShelf: () -> Void, onClearShelf: () -> Void

    /// The adaptive menu (ShellCore/AppMenu.swift), off until switched on here (owner, 2027-01-01).
    static let adaptiveKey = "adaptiveMenu"
    private var adaptiveOn = StatusItem.adaptiveAtLaunch(.standard)
    /// 1.0.0 had it on unless switched off: a Mac set up with that keeps it. Saved at the first launch, since a new Mac is set up later too.
    static func adaptiveAtLaunch(_ d: UserDefaults) -> Bool {
        if d.object(forKey: adaptiveKey) == nil { d.set(d.bool(forKey: RunMode.setupKey), forKey: adaptiveKey) }
        return d.bool(forKey: adaptiveKey)
    }
    private let onAdaptive: (Bool) -> Void
    private let adaptiveItem = NSMenuItem(title: "Adapt to the open app", action: nil, keyEquivalent: "")

    init(launchAtLogin: Bool, log: LogWriter, clips: ClipCapture, onPause: @escaping (Bool) -> Void,
         onReloadMenu: @escaping () -> Void, onWheel: @escaping (Bool) -> Void, onHaptic: @escaping (Bool) -> Void, onAdaptive: @escaping (Bool) -> Void, onEdges: @escaping (Bool) -> Void, onBottom: @escaping (Bool) -> Void, onSwipes: @escaping (Bool) -> Void, onDrop: @escaping (Bool) -> Void, onShelf: @escaping () -> Void, onClearShelf: @escaping () -> Void, onRecent: @escaping (Bool) -> Void,
         onOpen: @escaping () -> Void, onQuit: @escaping () -> Void) {
        self.log = log
        self.clips = clips
        self.onPause = onPause
        self.onWheel = onWheel
        self.onHaptic = onHaptic
        self.onAdaptive = onAdaptive
        self.onEdges = onEdges
        self.onBottom = onBottom
        self.onSwipes = onSwipes
        self.onDrop = onDrop
        self.onShelf = onShelf
        self.onClearShelf = onClearShelf
        self.onRecent = onRecent
        self.onOpen = onOpen
        wheelOn = UserDefaults.standard.object(forKey: StatusItem.wheelKey) as? Bool ?? true
        self.onReloadMenu = onReloadMenu
        self.onQuit = onQuit
        loginItem = launchAtLogin ? NSMenuItem(title: "Launch at login", action: nil, keyEquivalent: "") : nil
        super.init()
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        let title = NSMenuItem(title: "Tacquin", action: nil, keyEquivalent: "")
        title.isEnabled = false
        statusLine.isEnabled = false
        metricsLine.isEnabled = false
        menuLine.isEnabled = false
        menuProblemLine.isEnabled = false
        menuProblemLine.isHidden = true
        for line in conflictLines {
            line.isEnabled = false
            line.isHidden = true
        }
        recentItem.target = self
        recentItem.action = #selector(toggleRecent)
        recentProblemLine.isEnabled = false
        recentProblemLine.isHidden = true
        loginProblemLine.isEnabled = false
        loginProblemLine.isHidden = true
        screenshotProblemLine.isEnabled = false
        screenshotProblemLine.isHidden = true
        reloadItem.target = self
        reloadItem.action = #selector(reloadMenu)
        editItem.target = self
        editItem.action = #selector(editMenu)
        editProblemLine.isEnabled = false
        editProblemLine.isHidden = true
        pauseItem.target = self
        pauseItem.action = #selector(togglePause)
        loginItem?.target = self
        loginItem?.action = #selector(toggleLogin)
        clipItem.target = self
        clipItem.action = #selector(toggleClipboard)
        clipClearItem.target = self
        clipClearItem.action = #selector(clearClipboard)
        clipCountLine.isEnabled = false
        wheelItem.target = self
        wheelItem.action = #selector(toggleWheel)
        wheelItem.toolTip = "With the ring open, swipe two fingers towards another ring, then lift."
        hapticItem.target = self
        hapticItem.action = #selector(toggleHaptic)
        edgeItem.target = self
        edgeItem.action = #selector(toggleEdges)
        adaptiveItem.target = self
        adaptiveItem.action = #selector(toggleAdaptive)
        adaptiveItem.toolTip = "In an app without a menu of its own in your menu file, the ring shows that app's own menus and commands."
        swipeItem.target = self
        swipeItem.action = #selector(toggleSwipes)
        for l in swipeLines { l.isEnabled = false; l.indentationLevel = 1 }
        bottomItem.target = self
        bottomItem.action = #selector(toggleBottom)
        bottomLine.isEnabled = false
        bottomLine.indentationLevel = 1
        edgeLine.isEnabled = false
        edgeLine.indentationLevel = 1
        dropItem.target = self
        dropItem.action = #selector(toggleDrop)
        for l in [dropLine, dropProblemLine] { l.isEnabled = false; l.indentationLevel = 1 }
        dropProblemLine.isHidden = true
        shelfItem.action = #selector(openShelf)
        shelfClearItem.action = #selector(clearShelf)
        for i in [shelfItem, shelfClearItem] { i.target = self; i.indentationLevel = 1 }
        setShelf(0, usable: false)
        let quit = NSMenuItem(title: "Quit Tacquin", action: #selector(quit), keyEquivalent: "")
        quit.target = self
        for i in [title, statusLine, metricsLine] + conflictLines + [menuLine, menuProblemLine, screenshotProblemLine, .separator(), pauseItem, reloadItem,
                  editItem, editProblemLine, adaptiveItem, wheelItem, hapticItem, edgeItem, edgeLine, bottomItem, bottomLine, swipeItem] + swipeLines + [dropItem, dropLine, dropProblemLine, shelfItem, shelfClearItem, .separator(), clipItem, clipCountLine, clipClearItem, recentItem, recentProblemLine, .separator()]
            + (loginItem.map { [$0, loginProblemLine] } ?? []) + [quit] {
            menu.addItem(i)
        }
        item.menu = menu
        refreshLogin()
        clips.setOn(UserDefaults.standard.bool(forKey: StatusItem.clipboardKey))   // absent: false
        refreshClipboard()
        onWheel(wheelOn)
        wheelItem.state = wheelOn ? .on : .off
        onHaptic(hapticOn)
        hapticItem.state = hapticOn ? .on : .off
        onEdges(edgesOn)
        edgeItem.state = edgesOn ? .on : .off
        edgeLine.isHidden = !edgesOn
        showBottom()
        onSwipes(swipesOn)
        swipeItem.state = swipesOn ? .on : .off
        swipeLines.forEach { $0.isHidden = !swipesOn }
        showDrop()
        onAdaptive(adaptiveOn)
        adaptiveItem.state = adaptiveOn ? .on : .off
        // Visible from creation: an item with no image and no title has zero width and never shows.
        item.button?.image = MenuBarMark.image("Tacquin")
    }

    /// Main, from RunMode.updateArming. Cheap; changes nothing when nothing changed.
    func update(_ status: RunStatus, paused: Bool, metrics: String) {
        self.paused = paused
        pauseItem.title = paused ? "Resume" : "Pause"
        if let s = shown, s.0 == status, s.1 == metrics { return }
        shown = (status, metrics)
        statusLine.title = status.text
        metricsLine.title = metrics
        guard let b = item.button else { return }
        let symbol: String
        switch status {
        case .armed: symbol = ""                         // the mark itself
        case .paused: symbol = "pause.circle"
        case .needsPermission: symbol = "exclamationmark.triangle"
        case .ending, .suspended, .secureInput, .tapOff, .capturing: symbol = "hand.raised.slash"
        }
        if let img = symbol.isEmpty ? MenuBarMark.image(status.text) : NSImage(systemSymbolName: symbol, accessibilityDescription: status.text) {
            img.isTemplate = true
            b.image = img
            b.title = ""
        } else {
            b.image = nil
            b.title = status == .paused ? "3F paused" : "3F off"
        }
        b.toolTip = "Tacquin: \(status.text)"
    }

    /// docs/18 M6: e.g. "Menu: custom, 18 nodes" and "Menu problem: the file is writable by group or others".
    func setMenu(_ line: String, problem: String?) {
        menuLine.title = line
        menuProblemLine.title = problem.map { "Menu problem: \($0)" } ?? ""
        menuProblemLine.isHidden = problem == nil
    }

    /// RunMode, each time the menu opens: a line per conflict, gone once the setting is changed.
    func setConflicts(_ found: [GestureConflict]) {
        for (c, line) in zip(GestureConflict.allCases, conflictLines) { line.isHidden = !found.contains(c) }
    }

    /// docs/19 §4: the switch, and RecentFiles.offReason's or accessProblem's line (nil hides it). `checking`: the check runs
    /// (up to RecentFiles.checkLimit, plus any prompt), and a click would only start another. No alert, no modal.
    func setRecent(on: Bool, checking: Bool = false, problem: String? = nil) {
        recentItem.title = checking ? "Recent files: checking…" : "Recent files"
        recentItem.state = checking ? .mixed : on ? .on : .off
        recentItem.isEnabled = !checking
        recentProblemLine.title = problem ?? ""
        recentProblemLine.isHidden = problem == nil
    }

    @objc private func toggleRecent() { onRecent(recentItem.state != .on) }

    /// docs/19 §9: Screenshot.permissionLine while macOS refuses the capture; nil hides it. No alert, no modal.
    func setScreenshotProblem(_ text: String?) {
        screenshotProblemLine.title = text ?? ""
        screenshotProblemLine.isHidden = text == nil
    }

    /// A drop that did not work out, counts and the place only; nil hides it.
    func setDropProblem(_ text: String?) {
        dropProblemLine.title = text ?? ""
        dropProblemLine.isHidden = text == nil
    }

    /// RunMode, each time the menu opens. Files stay on it while the switch is off or Tacquin is paused, and wait.
    func setShelf(_ n: Int, usable: Bool) {
        shelfItem.title = "Shelf (\(Shelf.count(n)))…"
        shelfItem.isEnabled = usable
        for i in [shelfItem, shelfClearItem] { i.isHidden = n == 0 }
    }

    @objc private func openShelf() { onShelf() }
    @objc private func clearShelf() { onClearShelf() }

    @objc private func togglePause() { onPause(!paused) }
    @objc private func reloadMenu() { onReloadMenu() }

    /// A click only. Never blocks (no alert: a modal loop would stall Main's 1 s poll) and never fails: when the app is
    /// not found, or macOS will not open it, a line under the item says so and nothing else happens.
    @objc private func editMenu() {
        guard let url = AppLookup.url(EditorApp.bundleID) else {
            setEditProblem("The menu editor is missing: download Tacquin again")
            return
        }
        setEditProblem(nil)
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, err in
            guard let err else { return }
            let text = err.localizedDescription
            DispatchQueue.main.async { MainActor.assumeIsolated { self.setEditProblem("The menu editor did not open: \(text)") } }
        }
    }

    private func setEditProblem(_ text: String?) {
        editProblemLine.title = text ?? ""
        editProblemLine.isHidden = text == nil
    }

    @objc private func quit() { onQuit() }

    // MARK: Launch at login (slice 9)

    /// Read each time the menu opens, so a change made in System Settings ▸ General ▸ Login Items shows.
    func menuWillOpen(_ menu: NSMenu) {
        refreshLogin()
        refreshClipboard()
        onOpen()
    }

    // MARK: Clipboard history (docs/19 C4)

    private func refreshClipboard() {
        let on = clips.isOn, n = clips.count
        clipItem.state = on ? .on : .off
        clipCountLine.title = "\(n) clipboard item\(n == 1 ? "" : "s"), in memory only"
        clipCountLine.isHidden = !on
        clipClearItem.isEnabled = n > 0
    }

    @objc private func toggleClipboard() {
        let on = !clips.isOn
        UserDefaults.standard.set(on, forKey: StatusItem.clipboardKey)
        clips.setOn(on)                        // off also clears the history
        refreshClipboard()
    }

    @objc private func clearClipboard() {
        clips.clear()
        refreshClipboard()
    }

    // MARK: Wheel mode (docs/11 §15 ruling 1)

    @objc private func toggleWheel() {
        wheelOn.toggle()
        UserDefaults.standard.set(wheelOn, forKey: StatusItem.wheelKey)
        onWheel(wheelOn)                       // RunMode applies it while the ring is closed: from the next open
        wheelItem.state = wheelOn ? .on : .off
    }

    @objc private func toggleHaptic() {
        hapticOn.toggle()
        UserDefaults.standard.set(hapticOn, forKey: StatusItem.hapticKey)
        onHaptic(hapticOn)
        hapticItem.state = hapticOn ? .on : .off
    }

    @objc private func toggleEdges() {
        edgesOn.toggle()
        UserDefaults.standard.set(edgesOn, forKey: StatusItem.edgeKey)
        onEdges(edgesOn)
        edgeItem.state = edgesOn ? .on : .off
        edgeLine.isHidden = !edgesOn
    }

    @objc private func toggleBottom() {
        bottomOn.toggle()
        UserDefaults.standard.set(bottomOn, forKey: StatusItem.bottomKey)
        showBottom()
    }

    private func showBottom() {
        onBottom(bottomOn)
        bottomItem.state = bottomOn ? .on : .off
        bottomLine.isHidden = !bottomOn
    }

    @objc private func toggleSwipes() {
        swipesOn.toggle()
        UserDefaults.standard.set(swipesOn, forKey: StatusItem.swipeKey)
        onSwipes(swipesOn)
        swipeItem.state = swipesOn ? .on : .off
        swipeLines.forEach { $0.isHidden = !swipesOn }
    }

    @objc private func toggleDrop() {
        dropOn.toggle()
        UserDefaults.standard.set(dropOn, forKey: StatusItem.dropKey)
        showDrop()
    }

    private func showDrop() {
        onDrop(dropOn)
        dropItem.state = dropOn ? .on : .off
        dropLine.isHidden = !dropOn
        if !dropOn { setDropProblem(nil) }
    }

    @objc private func toggleAdaptive() {
        adaptiveOn.toggle()
        UserDefaults.standard.set(adaptiveOn, forKey: StatusItem.adaptiveKey)
        onAdaptive(adaptiveOn)
        adaptiveItem.state = adaptiveOn ? .on : .off
    }

    private func refreshLogin() {
        guard let i = loginItem else { return }
        switch SMAppService.mainApp.status {
        case .enabled:
            i.title = "Launch at login"; i.state = .on
        case .requiresApproval:
            i.title = "Launch at login: allow Tacquin in System Settings ▸ Login Items"; i.state = .mixed
        default:                                     // .notRegistered, .notFound
            i.title = "Launch at login"; i.state = .off
        }
    }

    /// On: register. Off: unregister. Waiting for approval: open the Login Items pane (macOS decides there).
    @objc private func toggleLogin() {
        let app = SMAppService.mainApp
        let before = app.status
        var failure: String?
        do {
            switch before {
            case .enabled: try app.unregister()
            case .requiresApproval: SMAppService.openSystemSettingsLoginItems()
            default: try app.register()
            }
        } catch {
            failure = error.localizedDescription
        }
        let after = app.status
        log.log(["type": "login_item", "before": StatusItem.name(before), "after": StatusItem.name(after),
                 "error": failure ?? NSNull()])
        refreshLogin()
        loginProblemLine.title = failure.map { "Launch at login did not change: \($0)" } ?? ""
        loginProblemLine.isHidden = failure == nil
        if failure == nil, after == .requiresApproval, before != .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }

    private static func name(_ s: SMAppService.Status) -> String {
        switch s {
        case .enabled: return "enabled"
        case .requiresApproval: return "requires_approval"
        case .notRegistered: return "not_registered"
        case .notFound: return "not_found"
        default: return "unknown"
        }
    }
}

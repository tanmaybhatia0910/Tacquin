// App — the drop ring (docs/19 "Tools beside the ring"; owner, 2026-12-29): while files are dragged, a three-finger tap or a shake of
// the pointer opens a ring of places to drop them. Joins the drag's reads (Platform), the rules (ShellCore) and the panel (HUD).
// It uses no gate, no freeze and no swallowing: its one event source is a global NSEvent monitor, which can hold nothing, there only
// while the switch is on; its timer runs only while the ring is up. Logs codes and counts, never a name or path.
import AppKit
import HUD
import InputCore
import Platform
import ShellCore

@MainActor
final class DropRing {
    private unowned let run: RunMode
    private(set) var on = false
    var haptics = true { didSet { panel?.haptics = haptics } }
    private var panel: DropPanel?
    private var monitor: Any?
    private var timer: DispatchSourceTimer?
    private var fade: DispatchWorkItem?
    private var shake = ShakeTracker(), watch = DragWatch(idle: DragBoard.count), session = DropSession()
    /// Drags ended so far: a look that comes back after its drag has ended opens nothing.
    private var drag = 0
    private var looking = false
    /// The ring that is up, or was last: its files, the drag pasteboard's count for them, its places, and the last answer given.
    private var files: [URL] = [], count = 0, targets: [DropTarget] = [], answer: DropOps = [], allowed: DropOps = []
    private var rings = 0
    /// Moves and copies, one drop after another; never Main.
    private let work = DispatchQueue(label: "tacquin.drop", qos: .userInitiated)
    private var share: NSSharingService?
    let shelf: DropShelf

    init(run: RunMode) {
        self.run = run
        shelf = DropShelf(run: run)
    }

    func set(_ on: Bool) {
        self.on = on && !run.dry
        shelf.on = self.on
        guard self.on else { stop(); return }
        if panel == nil {
            let p = DropPanel(config: run.state.config)
            p.haptics = haptics
            p.over = { [weak self] in self?.over($0, $1) ?? [] }
            p.drop = { [weak self] in self?.drop($0, $1) ?? false }
            p.ended = { [weak self] in self?.tick(button: false) }
            panel = p
        }
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] e in
            let at = e.locationInWindow, t = e.timestamp        // no window: the screen's own points
            MainActor.assumeIsolated { self?.dragged(at, t) }
        }
    }

    /// The switch goes off, or Tacquin ends. The panel is kept: let go in the middle of its close it would stay on screen.
    func stop() {
        close("off")
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        shake = ShakeTracker()
    }

    // MARK: The drag

    private func isFileDrag() -> Bool {
        watch.isFileDrag(button: CGEventSource.buttonState(.combinedSessionState, button: .left), count: DragBoard.count, types: DragBoard.types)
    }

    private func dragged(_ at: CGPoint, _ t: Double) {
        if shake.feed(x: at.x, y: at.y, at: t), isFileDrag() { open("shake") }
    }

    /// A three-finger tap while the left button drags something. True: files, so the tap is not the menu ring's, whatever the switch says.
    func tapped() -> Bool {
        guard isFileDrag() else { return false }
        open("tap")
        return true
    }

    /// The left button came up after a drag, or went down anew (the Input thread saw it).
    func dragEnded() {
        watch.ended(count: DragBoard.count)
        shake = ShakeTracker()
        drag += 1
        looking = false
        tick(button: false)
    }

    // MARK: Open and close

    private var mayOpen: Bool {
        DropRules.opens(on: on, dry: run.dry, armed: run.conditions.armed, ringOpen: run.state.hud != nil || run.gate.isOpen, up: session.isUp || looking, out: shelf.isOut)
    }

    private func open(_ by: String) {
        guard mayOpen else { return }
        let found = DragBoard.files(), count = DragBoard.count, drag = self.drag
        guard !found.isEmpty else { return }
        looking = true
        DispatchQueue.global(qos: .userInitiated).async {
            let look = FileDrop.look(found)
            DispatchQueue.main.async { MainActor.assumeIsolated { RunMode.current?.dropRing?.show(look, found, count, drag: drag, by: by) } }
        }
    }

    private func show(_ look: FileDrop.Look, _ found: [URL], _ count: Int, drag: Int, by: String) {
        guard drag == self.drag else { return }
        looking = false
        guard mayOpen, isFileDrag(), let panel, let (cursor, screen) = run.cursorAndScreen() else { return }
        let places = DropRules.withShelf(DropRules.targets(airDrop: FileDrop.airDrop(found) != nil, folders: look.folders, opening: look.opening,
                                                           defaults: look.defaults, own: Bundle.main.bundleIdentifier))
        (files, self.count, targets, answer) = (found, count, places, [])
        rings += 1
        fade?.cancel()
        let p = Placement.place(cursor: cursor, visibleFrame: screen)
        panel.show(p, places, icons: places.map { if case .app(let a) = $0 { return NSWorkspace.shared.icon(forFile: a.path) } else { return nil } },
                   caption: idleCaption)
        session.open(at: MachClock.now(), under: panel.hit(Point(x: cursor.x - p.centre.x, y: cursor.y - p.centre.y)))
        panel.takesMouse = session.takesMouse
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 0.05, repeating: 0.05)
        t.setEventHandler { MainActor.assumeIsolated { RunMode.current?.dropRing?.tick(button: CGEventSource.buttonState(.combinedSessionState, button: .left)) } }
        t.activate()
        timer = t
        run.log.log(["type": "drop_ring", "event": "open", "by": by, "targets": places.count, "files": found.count])
    }

    private var idleCaption: String { Shelf.count(files.count) }

    /// Escape is read as "is it down now", like the listen tap's one fact, and only while the ring is up. It reaches the drag as ever.
    private func tick(button: Bool) {
        let why = session.tick(now: MachClock.now(), button: button, escape: CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(ListenRouter.escapeKeyCode)))
        if let why { gone(why) }
    }

    /// Pause, sleep, another app, a lost permission: whatever the ring shows goes, a drop's last words too.
    func close(_ why: String) {
        let up = session.isUp
        session = DropSession()
        if up { gone(why) } else { hide() }
    }

    private func gone(_ why: String) {
        hide()
        run.log.log(["type": "drop_ring", "event": "close", "why": why])
    }

    private func hide() {
        timer?.cancel()
        timer = nil
        fade?.cancel()
        fade = nil
        panel?.hide()
    }

    // MARK: The panel's callbacks

    private func over(_ k: Int?, _ allowed: DropOps) -> DropOps {
        let a = k.map { DropRules.answer(targets[$0], allowed, option: NSEvent.modifierFlags.contains(.option)) } ?? []
        session.hover(k, takes: !a.isEmpty, now: MachClock.now())
        (answer, self.allowed) = session.lit == nil ? ([], []) : (a, allowed)
        if session.isUp { panel?.light(session.lit, caption: session.lit.map { targets[$0].caption(a) } ?? idleCaption) }
        return answer
    }

    /// What was lit and said is what happens: the last answer counts, not the keys as they are once the button is up.
    private func drop(_ k: Int?, _ count: Int) -> Bool {
        guard session.isUp, !run.dry, k != nil, k == session.lit, count == self.count, !answer.isEmpty, let i = session.take() else {
            close("refused")
            return false
        }
        timer?.cancel()
        timer = nil
        panel?.takesMouse = session.takesMouse
        act(targets[i])
        return true
    }

    private func act(_ target: DropTarget) {
        let files = self.files, ring = rings
        var record: [String: Any] = ["type": "drop_ring", "event": "drop", "target": target.kind, "files": files.count]
        switch target {
        case .shelf:
            hideSoon(0)                                  // the tile beside it says the rest
            record["result"] = "requested"
            run.log.log(record)
            shelf.store(files)
        case .airDrop:
            hideSoon(0)
            record["result"] = "requested"
            DispatchQueue.main.async { [weak self] in    // once macOS has ended the drag
                self?.share = FileDrop.airDrop(files)
                self?.share?.perform(withItems: files)
            }
            run.log.log(record)
        case .app(let app):
            panel?.say("Opening in \(app.name)")
            hideSoon(1)
            FileDrop.open(files, app: app.path) { [weak self] ok in
                guard let self, !run.finished else { return }
                record["result"] = ok ? "done" : "failed"
                run.log.log(record)
                run.statusItem?.setDropProblem(ok ? nil : "Drop ring: \(app.name) did not open the \(files.count == 1 ? "file" : "files")")
            }
        case .folder(let place):
            let move = answer != .copy, copy = allowed.contains(.copy)
            panel?.say(move ? "Moving…" : "Copying…")
            hideSoon(3)                                  // a long copy goes on without the ring
            work.async {
                let t = FileDrop.put(files.map(\.path), into: place.path, move: move, copy: copy)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let run = RunMode.current, !run.finished, let me = run.dropRing else { return }
                        run.log.log(["type": "drop_ring", "event": "drop", "target": target.kind, "files": files.count, "result": t.code,
                                     "moved": t.moved, "copied": t.copied, "failed": t.failed, "denied": t.denied])
                        let line = t.line(place.name, move: move)
                        run.statusItem?.setDropProblem(t.failed == 0 ? nil : "Drop ring: \(line)" + (t.denied ? ". Allow Tacquin in \(RecentFiles.filesAndFolders)" : ""))
                        guard me.rings == ring, me.fade != nil else { return }   // the ring has gone, or is a newer one
                        me.panel?.say(line)
                        me.hideSoon(1.5)
                    }
                }
            }
        }
    }

    private func hideSoon(_ seconds: Double) {
        fade?.cancel()
        let f = DispatchWorkItem { MainActor.assumeIsolated { RunMode.current?.dropRing?.hide() } }
        fade = f
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: f)
    }
}

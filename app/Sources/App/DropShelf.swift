// App — the shelf (docs/19 "Tools beside the ring"; owner, 2026-12-29): files put down from one drag or several, taken out together in
// another. Joins the files (Platform/FileShelf), the rules (ShellCore/Shelf) and the panel (HUD/ShelfPanel). It is part of the drop ring
// and its switch. A list in memory, gone when Tacquin ends: Tacquin does nothing to the files; whatever they are dropped on does. Logs
// codes and counts, never a name or path.
import AppKit
import HUD
import Platform
import ShellCore

@MainActor
final class DropShelf {
    private unowned let run: RunMode
    private var shelf = Shelf(), looks: [String: FileShelf.Look] = [:]
    private var panel: ShelfPanel?
    private var fade: DispatchWorkItem?
    /// What the drag off it took; nil while there is none.
    private var taken: [ShelfFile]?
    /// How many of those are folders, for the log: many apps take none.
    private var folders = 0

    /// The drop ring's switch. Off, like Pause, puts the panel away and keeps the files.
    var on = false { didSet { if !on { putAway() } } }
    var isUsable: Bool { on && !run.conditions.paused && !run.finished }
    var count: Int { shelf.files.count }
    /// Its own files are on their way out: no drop ring for them, and nothing goes on it.
    /// The button too: an end that macOS never tells must not shut the shelf for good.
    var isOut: Bool { taken != nil && NSEvent.pressedMouseButtons & 1 == 1 }
    /// What it says with nothing on it.
    private var bare = Shelf.hint

    init(run: RunMode) { self.run = run }

    // MARK: In

    func store(_ files: [URL]) {
        let at = run.cursorAndScreen()
        look(adding: files) { me, added, left in
            me.run.log.log(["type": "shelf", "event": "add", "files": files.count, "added": added, "held": me.count, "result": left > 0 ? "full" : added > 0 ? "done" : "nothing"])
            me.run.statusItem?.setDropProblem(left > 0 ? "Shelf: it holds \(Shelf.most) files, so \(left) \(left == 1 ? "was" : "were") left out" : nil)
            let inSight = at.map { me.panel?.stands(on: $0.1) == true } ?? true
            if me.isUsable { me.show(left > 0 ? Shelf.full(left) : nil, at: inSight ? nil : at) }
        }
    }

    // MARK: Out

    private func pulled() {
        look { me, _, _ in
            guard me.isUsable, !me.isOut, let panel = me.panel, panel.isShown else { return }
            me.show()                                    // the count as it is now, or that there is none
            let out = me.shelf.files.compactMap { me.looks[$0.id] }
            guard !out.isEmpty else { return }
            me.taken = out.map(\.file)
            me.folders = out.filter { $0.url.hasDirectoryPath }.count
            if !panel.drag(out.map { ($0.url, $0.icon) }) { me.taken = nil }
        }
    }

    /// The files go on the clipboard, as ⌘C in Finder puts them there; they stay on the shelf.
    private func copy() {
        look { me, _, _ in
            guard me.isUsable, me.panel?.isShown == true else { return }
            let urls = me.shelf.files.compactMap { me.looks[$0.id]?.url as NSURL? }
            guard !urls.isEmpty else { me.show(); return }
            NSPasteboard.general.clearContents()
            let ok = NSPasteboard.general.writeObjects(urls)
            me.run.log.log(["type": "shelf", "event": "copy", "files": urls.count, "result": ok ? "done" : "failed"])
            if ok { me.show(Shelf.copied) }
        }
    }

    private func ended(_ op: DropOps) {
        guard let taken else { return }
        self.taken = nil
        run.dropRing?.dragEnded()
        shelf.ended(op, taken)
        run.log.log(["type": "shelf", "event": "out", "files": taken.count, "folders": folders, "held": count, "op": Int(op.rawValue), "result": op == [] ? "kept" : "taken"])
        if count == 0 { putAway() } else if panel?.isShown == true { show() }
    }

    // MARK: The panel

    /// From the ring's action or the status menu: beside the pointer, wherever it stood.
    func open(_ by: String) {
        guard !run.dry, !run.finished, let at = run.cursorAndScreen() else { return }
        look { me, _, _ in
            me.run.log.log(["type": "shelf", "event": "open", "by": by, "held": me.count, "result": me.isUsable ? "done" : "off"])
            me.show(me.isUsable ? nil : Shelf.off, at: at)
        }
    }

    func clear() {
        run.log.log(["type": "shelf", "event": "clear", "files": count])
        shelf.clear()
        looks = [:]
        putAway()
    }

    func putAway() {
        fade?.cancel()
        fade = nil
        panel?.hide()
    }

    /// `note`: said for a few seconds in place of the count. With nothing to hold, the panel goes by itself.
    private func show(_ note: String? = nil, at: (Point, Rect)? = nil) {
        let p = panel ?? make()
        panel = p
        fade?.cancel()
        fade = nil
        let empty = count == 0 || !isUsable
        p.show(note ?? (empty ? bare : Shelf.count(count)), icons: empty ? [] : shelf.files.suffix(3).compactMap { looks[$0.id]?.icon }, at: at)
        if empty || note != nil { later(empty) }
    }

    private func later(_ goes: Bool) {
        let f = DispatchWorkItem {
            MainActor.assumeIsolated {
                guard let me = RunMode.current?.dropRing?.shelf, let p = me.panel, p.isShown else { return }
                if p.isLit { me.later(goes) } else if goes { me.putAway() } else { me.show() }
            }
        }
        fade = f
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: f)
    }

    private func make() -> ShelfPanel {
        let p = ShelfPanel()
        p.over = { [weak self] allowed in
            guard let self, isUsable, !isOut else { return [] }
            return DropRules.answer(.shelf, allowed, option: false)
        }
        p.drop = { [weak self] count in
            let files = DragBoard.files()
            guard let self, isUsable, !isOut, count == DragBoard.count, !files.isEmpty else { return false }
            store(files)
            return true
        }
        p.pulled = { [weak self] in self?.pulled() }
        p.ended = { [weak self] in self?.ended($0) }
        p.clicked = { [weak self] in self?.copy() }
        p.away = { [weak self] in self?.putAway() }
        return p
    }

    // MARK: The files

    /// Where they are now and which are gone, off Main (a disk may be slow); with `new` ones put on it. Then `done`, on Main.
    // shortcut: a file on a disk that does not answer holds up the whole shelf; look at each apart if somebody meets that
    private func look(adding new: [URL] = [], done: @escaping @MainActor @Sendable (DropShelf, _ added: Int, _ left: Int) -> Void) {
        let seen = shelf.files
        DispatchQueue.global(qos: .userInitiated).async {
            let now = seen.map(FileShelf.now), found = new.compactMap { FileShelf.file($0.path) }
            let looks = FileShelf.look(now.compactMap { $0 } + found)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let run = RunMode.current, !run.finished, let me = run.dropRing?.shelf else { return }
                    me.shelf.refresh(seen, now)
                    me.bare = me.count == 0 && !seen.isEmpty ? Shelf.gone : Shelf.hint
                    let (added, left) = me.shelf.add(found)
                    for l in looks { me.looks[l.file.id] = l }
                    me.looks = me.looks.filter { id, _ in me.shelf.files.contains { $0.id == id } }
                    done(me, added, left)
                }
            }
        }
    }
}

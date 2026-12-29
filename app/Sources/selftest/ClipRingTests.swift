// docs/19 §5 row C5: the clipboard ring shows the items. `clipsChanged` (ids and cleaned labels only), the list frozen at
// open (a change while open applies at the close), empty slots inert, history off says so and is all inert, a pick fires
// `Action.copyClip` carrying the id only, by click, tap-click or held lift; `copyClip` blocked when dry (the every-Action
// test in VerbTests covers the debug flags too); a stale id refused at execution; the whole path C -> pick -> fire ->
// copy through a fake ClipCapture; a label never carries a control, newline or bidirectional character.
// Runs last: its steps are not in the M3 trace, and it draws Cs (after StrokeWiringTests' zero-drawing check).
// SAFETY: pure, or fake pasteboards on a private queue. Nothing here touches the system clipboard.
import ClipCapture
import ClipCore
import Foundation
import InputCore
import ObjectModel
import Platform
import ShellCore

enum ClipRingTests {
    @MainActor
    static func run(_ t: Checker) {
        rows(t)
        historyOff(t)
        items(t)
        frozenAtOpen(t)
        fireCarriesTheID(t)
        dryAndExecutor(t)
        fullPath(t)
    }

    // MARK: Helpers

    static func row(_ id: UInt64, _ label: String) -> ClipRow { ClipRow(id: id, label: label)! }

    /// `n` rows, newest first, ids `from` upward.
    static func list(_ n: Int, from: UInt64 = 1) -> ClipList {
        ClipList(on: true, rows: (0..<n).map { row(from + UInt64($0), "txt-item-\(from + UInt64($0))") })
    }

    /// Granted, pins read, `clips` reported (if given) before the open at 10, resolved at 10.02, then a C drawn from
    /// 10.2 that opens the clipboard ring (lifted at about 10.61).
    static func clipboard(_ c: ClipList?) -> Session {
        var x = Session(ShellState())
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        if let c { x.send(.clipsChanged(c), at: 9.5) }
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        StrokeWiringTests.stroke(&x, StrokeWiringTests.c, downAt: 10.2)
        return x
    }

    static func model(_ x: Session) -> RingModel? { RingModel.make(x.s, pinNames: Trace.names) }

    /// No control, bidirectional control or newline anywhere.
    static func clean(_ s: String) -> Bool {
        !s.unicodeScalars.contains { $0.properties.generalCategory == .control || $0.properties.isBidiControl }
            && !s.contains { $0.isNewline }
    }

    static func json<T: Encodable>(_ v: T) -> String {
        String(decoding: (try? JSONEncoder().encode(v)) ?? Data(), as: UTF8.self)
    }

    // MARK: ClipRow: cleaned again, never printed or recorded

    static func rows(_ t: Checker) {
        t.section("C5 clipboard rows (docs/19 §2): one clean line, never printed, recorded as counts only")
        let hostile = ClipRow(id: 1, label: "a\u{07}b\u{202E}c\nd\u{2028}e\u{00}f\u{200F}\u{2066}g\r\th")
        t.check(hostile?.label == "abc d efg  h" && hostile.map { clean($0.label) } == true,
                "controls and bidirectional controls dropped, newlines and tabs become spaces", hostile?.label ?? "nil")
        t.check(ClipRow(id: 2, label: String(repeating: "x", count: 40))?.label.count == ClipRow.maxCharacters,
                "cut to 25 characters (24 plus the ellipsis ClipCore adds)")
        t.check(ClipRow(id: 3, label: "\u{07}\u{202E}\n \t") == nil && ClipRow(id: 3, label: "") == nil,
                "nothing left but spaces: no row (a blank slot never goes live)")
        let bomb = ClipRow(id: 4, label: "a" + String(repeating: "\u{0301}", count: 5000))
        t.check(bomb.map { $0.label.unicodeScalars.count <= 100 } == true, "a combining-mark pile-up is bounded to 100 scalars")
        let texts = ["txt-hello world", "  \n\n  txt-second\tline \u{202E}here\nmore", "txt-" + String(repeating: "long ", count: 20),
                     "txt-émoji 👩‍👩‍👧 ok", "txt-\u{0007}bell\u{001B}[31mred"]
        let through = texts.map { ClipStore.label($0) }
        t.check(through.allSatisfy { ClipRow(id: 9, label: $0)?.label == $0 && clean($0) },
                "every label ClipCore makes passes through unchanged, and is clean", through.joined(separator: " | "))

        let secret = row(42, "txt-secret-label")
        let ev = ShellEvent.clipsChanged(ClipList(on: true, rows: [secret]))
        var dumped = ""
        dump(secret, to: &dumped)
        let shown = ["\(secret)", String(reflecting: secret), dumped, "\(ev)", String(reflecting: ev),
                     "\(Mirror(reflecting: secret).children.map { "\($0.value)" })"]
        t.check(!shown.contains { $0.contains("secret") }, "print, debug print, dump, mirror: no label", shown.joined(separator: " | "))
        let rec = json(ShellRecord(t: 1, event: ev))
        let back = try? JSONDecoder().decode(ShellRecord.self, from: Data(rec.utf8))
        guard case .clipsChanged(let l)? = back?.event else { t.check(false, "a clipsChanged record decodes", rec); return }
        t.check(!rec.contains("secret") && rec.contains("\"chars\":16") && l.rows.first?.id == 42
                && l.rows.first?.label == String(repeating: "•", count: 16) && l.on,
                "a replay record keeps the id and the length, never the label (decoded: masked)", rec)
        var s = ShellState()
        s.clips = ClipList(on: true, rows: [secret])
        s.pendingClips = s.clips
        let state = json(s)
        let decoded = try? JSONDecoder().decode(ShellState.self, from: Data(state.utf8))
        t.check(!state.contains("secret") && !state.contains("clips") && decoded != nil && decoded?.clips == nil,
                "the state does not code its clipboard list (like the menu): a decoded state has none")
    }

    // MARK: History off

    static func historyOff(_ t: Checker) {
        t.section("C5 history off (docs/19 §2): the ring says so, and every slot is inert")
        for (name, c) in [("off", ClipList(on: false)), ("off, with rows it must ignore", ClipList(on: false, rows: list(3).rows))] {
            var x = clipboard(c)
            let m = model(x)
            t.check(x.hud?.level == .clipboard && m?.caption == "Clipboard history is off"
                    && m?.slots.allSatisfy { $0.liveness == .dimmed && $0.slot == .empty && $0.title.isEmpty } == true
                    && x.s.slotLiveness == Array(repeating: .dimmed, count: 8), "\(name): caption, 8 empty dimmed slots")
            let click = x.click(sector: 0, at: 10.7, id: 2)
            let held = HoldReleaseTests.holdRelease(&x, F.axis(1), id: 3, downAt: 10.8, liftAt: 11.2)
            t.check(fired(click) == nil && click.contains(.pulseHub) && fired(held) == nil && x.hud?.level == .clipboard,
                    "\(name): a click and a held lift fire nothing; the ring stays")
        }
    }

    // MARK: Items, empty slots

    static func items(_ t: Checker) {
        t.section("C5 the items (docs/19 §2): newest at N, clockwise; a missing item is an empty, inert slot")
        var x = clipboard(list(3))
        let m = model(x)
        let shown = m?.slots.prefix(3).map(\.title) ?? []
        t.check(shown == ["txt-item-1", "txt-item-2", "txt-item-3"] && m?.slots.prefix(3).map(\.slot) == [.clip(1), .clip(2), .clip(3)]
                && m?.slots.prefix(3).allSatisfy { $0.liveness == .live } == true && m?.caption == "Clipboard",
                "3 items: slots 0-2 live, titled by their labels, caption Clipboard", "\(shown)")
        t.check(m?.slots.dropFirst(3).allSatisfy { $0.liveness == .dimmed && $0.slot == .empty && $0.title.isEmpty } == true,
                "slots 3-7: empty and dimmed (slots never close up)")
        let empty = x.click(sector: 5, at: 10.7, id: 2)
        t.check(fired(empty) == nil && empty.contains(.pulseHub) && x.hud?.level == .clipboard, "a click on an empty slot is inert")
        x.send(.pad(F.one(F.axis(2), id: 4, downAt: 10.8)), at: 10.84)
        t.check(model(x)?.litSector == 2 && model(x)?.caption == "txt-item-3",
                "a finger on an item lights it; the hub reads its label (12-character rule)", model(x)?.caption ?? "")

        let full = clipboard(list(15))
        let f = model(full)
        t.check(f?.slots.prefix(ClipList.shown).map(\.title) == (1...7).map { "txt-item-\($0)" }
                && f?.slots[7].liveness == .dimmed && f?.slots[7].slot == .empty,
                "15 items: slots 0-6 are items 1-7; slot 7 stays empty and inert (\"Older ▸\" is not in v1, SPEC NOTE)")
        let long = clipboard(ClipList(on: true, rows: [row(1, "txt-a-much-longer-label-…")]))
        t.check(model(long)?.slots[0].title == "txt-a-much-longer-label-…" && RingModel.truncate("txt-a-much-longer-label-…", 12) == "txt-a-much-…",
                "a 25-character label is the slot's title; the HUD's one-line drawing cuts it at 12")
    }

    // MARK: Frozen at open

    static func frozenAtOpen(_ t: Checker) {
        t.section("C5 frozen at open (docs/19 §2): a list that arrives while the HUD is open applies at the close")
        let a = list(2, from: 1), b = list(3, from: 10), c = list(1, from: 20)
        var x = Session(ShellState())
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        let closed = x.send(.clipsChanged(a), at: 9.5)
        t.check(closed.isEmpty && x.s.clips == a && x.s.pendingClips == nil, "while closed: applied at once, no effect")
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        let early = x.send(.clipsChanged(b), at: 10.1)
        t.check(early.isEmpty && x.s.clips == a && x.s.pendingClips == b, "while open: held back, no effect")
        StrokeWiringTests.stroke(&x, StrokeWiringTests.c, downAt: 10.2)
        t.check(x.hud?.level == .clipboard && model(x)?.slots.prefix(3).map(\.title) == ["txt-item-1", "txt-item-2", ""],
                "a C opens the ring with the list the HUD opened with")
        x.send(.clipsChanged(c), at: 10.65)
        t.check(model(x)?.slots.prefix(3).map(\.title) == ["txt-item-1", "txt-item-2", ""] && x.s.pendingClips == c,
                "a change while the clipboard ring shows: the ring does not move, the newest waits")
        let back = x.send(.threeFingerTap(F.ctx(1)), at: 10.7)
        t.check(x.hud?.level == .one && hidden(back) == nil, "a three-finger tap steps back to the ring the C was drawn on (C2)")
        StrokeWiringTests.stroke(&x, StrokeWiringTests.c, downAt: 10.8)
        let fx = x.click(sector: 1, at: 11.3, id: 2)
        t.check(fired(fx) == .copyClip(id: 2) && x.hud == nil && x.s.clips == c && x.s.pendingClips == nil,
                "a pick copies from the frozen list; the close then applies the newest one", "\(fx)")
        var y = x
        y.send(.threeFingerTap(F.ctx(2)), at: 12)
        StrokeWiringTests.stroke(&y, StrokeWiringTests.c, downAt: 12.2)
        t.check(model(y)?.slots.prefix(2).map(\.title) == ["txt-item-20", ""], "the next open shows the newest list")
    }

    // MARK: The fire

    static func fireCarriesTheID(_ t: Checker) {
        t.section("C5 the fire (docs/19 §2): Action.copyClip with the id only, by click, tap-click or held lift")
        let secret = ClipList(on: true, rows: [row(7, "txt-secret-label-one"), row(5, "txt-secret-label-two")])
        var x = clipboard(secret)
        let before = x.s
        let fx = x.click(sector: 0, at: 10.7, id: 2)
        let fires = fx.filter { if case .fire = $0 { true } else { false } }
        t.check(fires == [.fire(.copyClip(id: 7))] && hidden(fx) == .fired && afterimage(fx) == 0,
                "a press on slot 0 fires copyClip(7), once, and closes", "\(fx)")
        t.check(index(fx, { $0 == .closeGate }) < index(fx, { if case .fire = $0 { true } else { false } })
                && index(fx, { $0 == .releasePointer }) < index(fx, { if case .fire = $0 { true } else { false } }),
                "the gate is closed and the pointer released before the copy")
        let pick = Pick.from(before: before, effects: fx, eventTime: 10.7)
        let fields = pick.map { $0.fields.values.map { "\($0)" } } ?? ["?"]
        t.check(pick?.slot == .clip(1) && pick?.fields["slot"] as? String == "clip1" && pick?.fields["verb"] as? String == "copyClip"
                && !fields.contains { $0.contains("secret") } && !json(fx).contains("secret") && !"\(fx)".contains("secret"),
                "the pick record and the effects carry the slot, the verb and the id: no label", json(fx))

        var tap = clipboard(secret)
        let lifted = LiftedContact(id: 2, xMM: F.pos(F.axis(1), 20).0, yMM: F.pos(F.axis(1), 20).1, downAt: 10.7, liftedAt: 10.78)
        let tfx = tap.send(.leftMouseDown(PadSnapshot(touching: 0, active: [], lifted: lifted)), at: 10.8)
        t.check(fired(tfx) == .copyClip(id: 5), "a tap-click on slot 1 fires copyClip(5)", "\(tfx)")
        var held = clipboard(secret)
        let hfx = HoldReleaseTests.holdRelease(&held, F.axis(0), id: 3, downAt: 10.7, liftAt: 11.1)
        t.check(fired(hfx) == .copyClip(id: 7) && held.hud == nil, "a held lift on slot 0 fires copyClip(7) (hold and release)", "\(hfx)")
    }

    // MARK: Dry, and the executor

    @MainActor
    static func dryAndExecutor(_ t: Checker) {
        t.section("C5 copyClip under --dry and debug flags (EffectPolicy), and in the executor")
        let a = Action.copyClip(id: 3)
        var calls: [UInt64] = []
        let dry = ActionExecutor.copyClip(a, dry: true) { calls.append($0) }
        t.check(dry == .notExecuted && calls.isEmpty, "--dry: the executor never calls the write")
        let flags = [DebugFlags(neverAck: true), DebugFlags(noCloseTimers: true)]
        t.check(flags.allSatisfy { EffectPolicy.drops(.fire(a), flags: $0, dry: false) } && EffectPolicy.drops(.fire(a), flags: DebugFlags(), dry: true),
                "any debug flag, or --dry: the fire is dropped before the executor")
        let run = ActionExecutor.copyClip(a, dry: false) { calls.append($0) }
        t.check(run == .requested && calls == [3], "a plain run: the write gets the id, and only the id")
        let other = ActionExecutor.copyClip(.openURL("https://www.apple.com/"), dry: false) { calls.append($0) }
        var perform: ActionExecutor.Outcome?
        ActionExecutor.perform(a, dry: false, axQueue: .main) { perform = $0 }
        t.check(other == .notExecuted && calls == [3] && perform == .notExecuted && ActionExecutor.open(a, dry: false, onError: { _ in }) == .notExecuted
                && ObjectVerb(a) == nil, "copyClip runs only on its own path: not an object verb, not an open")
    }

    // MARK: The whole path, through a fake ClipCapture

    /// What ClipCapture last published, as App turns it into a ClipList.
    final class Published: @unchecked Sendable {
        private let lock = NSLock()
        private var _list: ClipList?, _done: [Bool] = []
        var list: ClipList? { lock.withLock { _list } }
        var done: [Bool] { lock.withLock { _done } }
        func set(_ on: Bool, _ s: [ClipSummary]) {
            lock.withLock { _list = ClipList(on: on, rows: s.compactMap { ClipRow(id: $0.id, label: $0.label) }) }
        }
        func copied(_ ok: Bool) { lock.withLock { _done.append(ok) } }
    }

    @MainActor
    static func fullPath(_ t: Checker) {
        t.section("C5 the whole path (fake pasteboard): copy, tap, C, pick, copied back; stale id refused; off")
        let q = DispatchQueue(label: "selftest.clipring")
        let board = ClipTests.FakeBoard(), env = ClipTests.Env(), out = Published()
        let c = ClipCapture(board: board, secureInput: { env.secure }, frontApp: { env.app }, queue: q, now: { env.now },
                            log: { env.add($0) }, rows: { out.set($0, $1) })
        func settle() { q.sync {} }
        func copied(_ text: String, types: [String] = [ClipTests.plain]) {
            q.sync { board.copy(text, types: types) }
            c.poll()
            settle()
        }
        func execute(_ fx: [Effect], dry: Bool = false) {
            guard let a = fired(fx) else { return }
            _ = ActionExecutor.copyClip(a, dry: dry) { id in c.copy(id) { out.copied($0) } }
            settle()
        }

        c.poll(); settle()
        t.check(out.list == nil, "off at start: nothing published (App reports the off list itself)")
        c.setOn(true); settle()
        t.check(out.list == ClipList(on: true), "switched on: an empty list is published")
        copied("txt-c5-first\nsecond line of it")
        copied("txt-c5-\u{202E}rlo\u{07}bell")
        copied("txt-c5-password", types: [ClipTests.plain, "org.nspasteboard.ConcealedType"])
        env.app = "com.1password.1password"
        copied("txt-c5-from-manager")
        env.app = "com.example.editor"
        let l = out.list
        t.check(l?.rows.map(\.label) == ["txt-c5-rlobell", "txt-c5-first"] && l?.rows.map(\.id) == [2, 1]
                && l.map { $0.rows.allSatisfy { clean($0.label) } } == true,
                "two copies published newest first as clean one-line labels; the concealed and the manager's copy are not",
                "\(l?.rows.map(\.label) ?? [])")

        var x = clipboard(l)
        t.check(model(x)?.slots.prefix(2).map(\.title) == ["txt-c5-rlobell", "txt-c5-first"]
                && model(x).map { m in m.slots.allSatisfy { clean($0.title) } && clean(m.caption) } == true,
                "the ring shows the published labels; no title or caption has a control character")
        let fx = x.click(sector: 1, at: 10.7, id: 2)
        t.check(fired(fx) == .copyClip(id: 1), "the pick on slot 1 fires copyClip(1)")
        execute(fx)
        t.check(q.sync { board.text } == "txt-c5-first\nsecond line of it" && q.sync { board.typeNames } == [ClipTests.plain]
                && board.writes == 1 && out.done == [true],
                "executed: the whole text is back on the clipboard as plain text, and done says copied")
        c.poll(); settle()
        t.check(out.list == l, "Tacquin's own write is not taken again: the list is unchanged")

        var d = clipboard(out.list)
        execute(d.click(sector: 0, at: 10.7, id: 2), dry: true)
        t.check(board.writes == 1 && out.done == [true], "--dry: the same pick writes nothing")

        var stale = clipboard(out.list)
        c.clear(); settle()
        stale.send(.clipsChanged(out.list!), at: 10.65)
        let sfx = stale.click(sector: 0, at: 10.7, id: 2)
        t.check(fired(sfx) == .copyClip(id: 2) && out.list == ClipList(on: true), "cleared while open: the frozen ring still fires id 2")
        execute(sfx)
        t.check(board.writes == 1 && out.done == [true, false] && stale.s.clips == ClipList(on: true),
                "a stale id is refused at execution: nothing written, done says not copied; the close applies the empty list")

        c.setOn(false); settle()
        t.check(out.list == ClipList(on: false), "switched off: the off list is published")
        t.check(model(clipboard(out.list))?.caption == "Clipboard history is off", "and the ring then says so")

        let texts = ["txt-c5-first", "second line", "rlo", "txt-c5-password", "txt-c5-from-manager"]
        let lines = env.records.compactMap { (try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]))
            .map { String(decoding: $0, as: UTF8.self) } }
        t.check(!lines.isEmpty && !lines.contains { l in texts.contains { l.contains($0) } }
                && lines.contains { $0.contains("\"copied\":true") } && lines.contains { $0.contains("\"copied\":false") },
                "the capture's log: codes and counts only, the copy outcome included")
    }
}

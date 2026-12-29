// ShellCore — the transition function of docs/11-interaction.md as a pure reducer:
// (state, event, now) -> (state, effects). It emits effects and performs none. Time arrives as `now` (seconds);
// nothing here reads a clock, touches the OS, or keeps global state, so any session replays from its event log.
//
// Timers: the state holds one deadline per TimerID. A `timerFired` event acts only if that deadline is armed and
// reached (within Timing.epsilon); a stale one is ignored, an early one re-arms the same deadline.

public enum ShellReducer {
    public static func reduce(_ state: ShellState, _ event: ShellEvent, now: Double) -> (ShellState, [Effect]) {
        var step = Step(s: state, now: now)
        step.handle(event)
        return (step.s, step.fx)
    }

    /// Feeds records in order; returns each step's resulting state and effects.
    public static func run(_ initial: ShellState, _ records: [ShellRecord]) -> [(state: ShellState, effects: [Effect])] {
        var s = initial
        var out: [(state: ShellState, effects: [Effect])] = []
        for r in records {
            let (n, fx) = reduce(s, r.event, now: r.t)
            out.append((n, fx))
            s = n
        }
        return out
    }
}

private struct Step {
    var s: ShellState
    var fx: [Effect] = []
    let now: Double

    init(s: ShellState, now: Double) {
        self.s = s
        self.s.wheelNote = WheelNote()   // a log note is this step's only
        // Time never runs backwards inside one open: an earlier stamp is treated as the latest recorded time.
        self.now = s.hud.map { max(now, $0.timeFloor) } ?? now
    }

    var timing: Timing { s.config.timing }
    var eps: Double { Timing.epsilon }
    /// Input geometry of the ring now shown (docs/18 §4): N is the ring's own count.
    var layout: RingLayout { RingLayout(count: s.menu.ring(s.hud?.level.path ?? []).count, s.config) }

    mutating func handle(_ e: ShellEvent) {
        switch e {
        case .threeFingerTap(let ctx): threeFingerTap(ctx)
        case .leftMouseDown(let pad): leftMouseDown(pad)
        // 11 §2: right or other mouse-down, any mouse-up, any drag: swallowed, no effect, in every state.
        // This includes a mouse-up whose down was swallowed by a HUD that has since closed (C12).
        case .otherMouseDown, .mouseUp, .mouseDragged: return
        case .pad(let pad): padUpdate(pad)
        case .escapeKey: close(.escape)
        case .otherKeyDown: close(.otherKey)
        case .scroll: close(.scroll)
        case .system(let c): close(.system(c))
        case .timerFired(let id): timerFired(id)
        case .strokeTick: strokeTick()
        case .objectResolved(let g, let o): objectResolved(g, o)
        case .reResolved(let g, let c, let o): reResolved(g, c, o)
        case .cardResult(let g, let id, let c): cardResult(g, id, c)
        case .pinsChanged(let p): pinsChanged(p)
        case .appsChanged(let a): appsChanged(a)
        case .menuChanged(let m): menuChanged(m)
        // docs/19 §3 (P2): only held; it changes no open (the menu is chosen at the open) and shows nothing.
        case .frontAppChanged(let id):
            if id != s.frontApp, s.hud == nil { s.appMenu = nil }   // the last app's; the switch has closed the ring already
            s.frontApp = id
        case .appMenuChanged(let p):
            if s.hud == nil { s.appMenu = CompiledMenu.adaptive(p) } else { s.pendingAppMenu = p }
        case .clipsChanged(let c): clipsChanged(c)
        case .runningChanged(let r): runningChanged(r)
        case .recentChanged(let r): recentChanged(r)
        case .accessibilityChanged(let granted): accessibilityChanged(granted)
        case .gateForcedClosed(let r): close(.gateForced(r))
        }
    }

    // MARK: Open, step back, close

    mutating func threeFingerTap(_ ctx: TapContext) {
        guard var h = s.hud else { open(ctx); return }
        // 11 §2: at the root (level 1) a three-finger tap closes the HUD.
        guard !h.level.isRoot else { close(.threeFingerTap); return }
        // 11 §10: L2 RING -> L1 COMPASS, dwell restarts. With N levels (docs/18 O1) it steps back one level; the dwell
        // restarts only on reaching the root (rings below it do not bloom, so there it stays stopped).
        let before = idleDeadline(h)
        if h.pending != nil {
            h.pending = nil
            fx.append(.stopTimer(.reResolve))
        }
        // docs/19 §1: the clipboard ring steps back to the ring the C was drawn on (any ring, at any depth).
        if h.level == .clipboard {
            h.level = h.strokeReturn ?? .one
            h.strokeReturn = nil
        } else {
            h.level.path.removeLast()
        }
        h.bloomed = false
        // docs/18 §4: a preview index is never carried across levels (M4 report: it kept the child ring's lit sector).
        h.preview = nil
        h.finger = nil
        h.wheel = nil
        let dwell: Double? = h.level.isRoot ? now + timing.dwell : nil
        h.dwellDeadline = dwell
        // The tap fires on its last lift: unless a contact is still known to be down, a new no-contact
        // stretch starts now.
        if h.idleSince != nil { h.idleSince = now }
        s.hud = h
        if let d = dwell { fx.append(.startTimer(.dwell, deadline: d)) }
        rearmIdle(before)
        markInput()
        fx.append(.render)
    }

    mutating func open(_ ctx: TapContext) {
        // NO ACCESSIBILITY (11 §10): the HUD does not open. The Touch thread has already opened the gate, so it is
        // closed again here (fail open, 13 §5 row 4).
        guard s.accessibility else {
            fx += [.closeGate, .permissionNeeded]
            return
        }
        let p = Placement.place(cursor: ctx.cursor, visibleFrame: ctx.visibleFrame)
        let g = ctx.generation
        let dwell = now + timing.dwell, resolve = now + timing.resolveDeadline
        s.hud = OpenHUD(generation: g, openedAt: now, placement: p, level: .one, bloomed: false, resolution: .resolving,
                        resolveDeadline: resolve, cards: Cards(), preview: nil, idleSince: now, dwellDeadline: dwell,
                        pending: nil, lastInputAt: now)
        // docs/19 §3 (P2): the menu is chosen once, by the front app, and read by every ring until the close. Total: an
        // unknown, odd or missing bundle id gets `default` (fail open).
        // An app the file has no row for gets its adaptive menu, when there is one (owner, 2026-12-27).
        s.hud?.menuKey = s.appMenu != nil && !s.menuSet.hasRow(for: s.frontApp) ? MenuSet.appKey : s.menuSet.menu(for: s.frontApp).key
        // 13 §8 order: show the panel, freeze the pointer, ack the gate; then resolution and cards start.
        fx += [.showHUD(p), .freezePointer, .ackOpen(generation: g), .resolve(generation: g), .fetchCards(generation: g),
               .startTimer(.dwell, deadline: dwell), .startTimer(.idleClose, deadline: now + timing.idleCloseCompass),
               .startTimer(.resolve, deadline: resolve),
               .startTimer(.maxOpenWithoutInput, deadline: now + timing.maxOpenWithoutInput)]
    }

    /// Every close: stop armed timers, close the gate, free the pointer, hide (fade or afterimage).
    mutating func close(_ reason: CloseReason, afterimage: Int? = nil) {
        guard let h = s.hud else { return }
        if h.dwellDeadline != nil { fx.append(.stopTimer(.dwell)) }
        if h.idleSince != nil { fx.append(.stopTimer(.idleClose)) }
        if h.resolveDeadline != nil { fx.append(.stopTimer(.resolve)) }
        if h.pending != nil { fx.append(.stopTimer(.reResolve)) }
        fx.append(.stopTimer(.maxOpenWithoutInput))
        fx += [.closeGate, .releasePointer, .hideHUD(reason, afterimageSector: afterimage)]
        s.hud = nil
        // docs/18 §3: a menu that arrived while open applies now. A verb this close fires was read from the old menu.
        if let m = s.pendingMenuSet {
            s.menuSet = m
            s.pendingMenuSet = nil
        }
        // docs/19 §2 (C5): so does a clipboard list. A copy this close fires was read from the list the HUD opened with.
        if let c = s.pendingClips {
            s.clips = c
            s.pendingClips = nil
        }
        // docs/19 §4: and the running apps. An app this close opens was read from the list the HUD opened with.
        if let r = s.pendingRunning {
            s.running = r
            s.pendingRunning = nil
        }
        // docs/19 §4 (D3): and the recent files. A file this close opens was read from the list the HUD opened with.
        if let p = s.pendingAppMenu {
            s.appMenu = CompiledMenu.adaptive(p)
            s.pendingAppMenu = nil
        }
        if let r = s.pendingRecent {
            s.recent = r
            s.pendingRecent = nil
        }
    }

    // MARK: Clicks

    mutating func leftMouseDown(_ pad: PadSnapshot) {
        // CLOSED: nothing fires. A click that Input swallowed before Main processed the open lands here and is lost,
        // the safe direction (13 §4).
        guard s.hud != nil else { return }
        // SPEC NOTE: "what is lit is what fires" (11 §3.4) is read as the highlight showing when the down arrives,
        // before the click's own frame is applied. A press that skews the finger across a boundary (M0 §7.1) still
        // fires the sector the owner saw lit.
        let lit = s.hud?.preview
        var previewChanged = applyPad(pad)
        // docs/19 §1: a press cancels a stroke being drawn (the track follows `.pad` updates only, so a click's frame
        // never starts or feeds one). With the drawing finger still down nothing is lit, so the click below commits by
        // raw geometry, exactly as today: a stroke can cost a held-lift pick, never a click. A tap-click whose frame is
        // the first to show the drawing finger lifted finds it spent, so it is inert. SPEC NOTE: that lift is not
        // classified (a C is opened only by its own lift update; conservative, nothing fires).
        if let h = s.hud, h.stroke?.drawing == true, let key = h.strokeTouch {
            if pad.active.isEmpty, let l = pad.lifted, key.same(ContactKey(id: l.id, downAt: l.downAt)) { s.hud?.committed = key }
            s.hud?.stroke = nil
            s.hud?.strokeTouch = nil
            previewChanged = true
        }
        if var h = s.hud, h.idleSince != nil, clickContact(pad, openedAt: h.openedAt) != nil {
            // SPEC NOTE: a click is contact on the pad even when its frame shows none (tap to click lifts first,
            // R16), so it ends the current no-contact stretch. S7 F2 (docs/16 §3 change 2): only an eligible click
            // contact does; a click with no eligible contact (a palm, a finger down before the open, an external
            // mouse) does not hold a false open (conservative reading, 2026-11-14).
            let before = idleDeadline(h)
            h.idleSince = now
            s.hud = h
            rearmIdle(before)
        }
        guard let h = s.hud else { return }

        // SPEC NOTE: 11 §2 does not cover a click while an earlier commit waits for its re-resolve (up to 150 ms).
        // Conservative reading: inert, and the pending commit is left to finish.
        if h.pending != nil { inert(previewChanged); return }

        // 11 §3.3: two or more active contacts are ambiguous: inert.
        guard pad.active.count <= 1 else { inert(previewChanged); return }
        // docs/11 §15: while the menu dial is open (its pair on the pad) a click is inert.
        if h.wheel?.engaged == true { inert(previewChanged); return }

        // 11 §3.4: if a preview is lit (and the click contact, if any, is the lit one), the lit sector fires.
        // Otherwise the click contact's position decides (ruling on 11 §13.2: a lifted contact within 500 ms
        // counts, so tap to click commits). No click contact and nothing lit: inert.
        let c = clickContact(pad, openedAt: h.openedAt)
        // How the click was made, for the pick record and the R16 counts only: a press is a mouse-down whose click
        // contact is the eligible contact still down (the single active contact); anything else is a tap-click.
        // D13 (2026-11-14) removed D12's press-only rule: it no longer decides whether any slot fires.
        let via: CommitVia = pad.active.count == 1 && c != nil ? .press : .tapClick
        let sector: Int
        let touch: ContactKey
        if let p = lit, c == nil || c?.id == p.contactID {
            sector = p.sector
            touch = c.map { ContactKey(id: $0.id, downAt: $0.downAt) } ?? p.contact
        } else if let c {
            guard let raw = layout.sector(xMM: c.xMM, yMM: c.yMM) else { inert(previewChanged); return }
            sector = raw
            touch = ContactKey(id: c.id, downAt: c.downAt)
        } else {
            inert(previewChanged)
            return
        }
        // Owner ruling 2026-11-15: the same touch never commits twice. A click by a touch that already committed (by
        // release, or by an earlier click while still down) is inert. SPEC NOTE: the ruling names the two cross cases
        // (click after release, release after click); "the same touch must never fire twice" is read as covering a
        // second press by a finger kept down too (conservative: fewer fires). That press used to commit at level 2.
        if let done = h.committed, done.same(touch) { inert(previewChanged); return }
        if h.dialed(touch) { inert(previewChanged); return }   // docs/11 §15: the dial's own fingers, lifted a moment ago
        attempt(sector: sector, touch: touch, via: via, previewChanged: previewChanged)
    }

    /// A click or a release on `sector` by `touch`, already past its own checks (contact, dead zone, pending).
    /// Liveness, the re-resolve and the commit are the same for both: a release-commit is "exactly like a click", on
    /// every slot (D13, 2026-11-14: Quit included).
    mutating func attempt(sector: Int, touch: ContactKey, via: CommitVia, previewChanged: Bool) {
        guard var h = s.hud else { return }
        let slot = s.slot(sector: sector, level: h.level)
        guard SlotMap.liveness(slot, pins: s.pins, resolution: h.resolution, apps: s.apps, running: s.running, clips: s.clipCount, recent: s.recent.count) == .live else { inert(previewChanged); return }
        // D13 (owner instruction 2026-11-14, superseding D12's press-only Quit): Quit commits like any other level-2
        // slot, by a press, a tap-click or a held lift of an eligible contact. What still guards it: never on the root
        // ring (action(for:)), the re-resolve identity check (reResolved), VerbGuard at execution, and EffectPolicy.
        // The touch is spent: it lights nothing more and cannot commit again in this open.
        h.committed = touch
        var cleared = false
        if let p = h.preview, p.contact.same(touch) {
            h.preview = nil
            h.finger = nil
            cleared = true
        }
        s.hud = h

        if slot.compareScope == .none {
            commit(slot, window: nil)
            return
        }
        // 11 §4.4, 12 §4: an object slot re-resolves with the frozen point before it fires or descends.
        let id = s.nextCommitID
        s.nextCommitID += 1
        let deadline = now + timing.resolveDeadline
        h.pending = PendingCommit(id: id, slot: slot.id, level: h.level, sector: sector, deadline: deadline, via: via, at: now)
        s.hud = h
        fx += [.reResolve(generation: h.generation, commit: id), .startTimer(.reResolve, deadline: deadline)]
        markInput()
        if previewChanged || cleared { fx.append(.render) }
    }

    /// The click contact (PadSnapshot contract): the single active contact, else the last lifted one if it lifted
    /// at most `clickContactLiftWindow` before this mouse-down, else none. S7 F3 (docs/16 §4): a contact is
    /// eligible only if it touched down at or after the HUD opened, so the opening tap's own fingers and contacts
    /// already resting never commit. An ineligible contact is no click contact (the click is inert).
    func clickContact(_ pad: PadSnapshot, openedAt: Double) -> ActiveContact? {
        if pad.active.count == 1 { return pad.active[0].downAt >= openedAt - eps ? pad.active[0] : nil }
        guard pad.active.isEmpty, let l = pad.lifted, l.downAt >= openedAt - eps else { return nil }
        let gap = now - l.liftedAt
        guard gap >= -eps, gap <= timing.clickContactLiftWindow + eps else { return nil }
        return ActiveContact(id: l.id, xMM: l.xMM, yMM: l.yMM, downAt: l.downAt)
    }

    /// An input that changed state: restart the hard cap.
    mutating func markInput() {
        guard s.hud != nil else { return }
        s.hud?.lastInputAt = now
        fx.append(.startTimer(.maxOpenWithoutInput, deadline: now + timing.maxOpenWithoutInput))
    }

    mutating func reResolved(_ g: UInt64, _ commitID: Int, _ fresh: ObjectSnapshot) {
        guard var h = s.hud, g == h.generation, let p = h.pending, p.id == commitID else { return }
        h.pending = nil
        s.hud = h
        fx.append(.stopTimer(.reResolve))
        // A late answer counts as a timeout: inert (12 §4).
        guard now <= p.deadline + eps, p.level == h.level else { inert(false); return }
        let slot = s.slot(sector: p.sector, level: p.level)
        guard let then = SlotMap.actionable(h.resolution), let current = SlotMap.actionable(.resolved(fresh)),
              then.app.identity == current.app.identity else { inert(false); return }
        switch slot.compareScope {
        case .window:
            // 12 §4: re-found by window id (title + frame fallback); gone or ambiguous: inert. Never by index.
            guard case .raiseWindow(let k)? = slot.action, k >= 1, k <= then.object.windows.count else { inert(false); return }
            let target = then.object.windows[k - 1]
            let hits = fresh.windows.filter { $0.matches(target) }
            guard hits.count == 1 else { inert(false); return }
            commit(slot, window: hits[0])
        case .app, .none:
            // Same app; the slot must still be live for the object as it is now.
            guard SlotMap.liveness(slot, pins: s.pins, resolution: .resolved(fresh), apps: s.apps, running: s.running, clips: s.clipCount, recent: s.recent.count) == .live else { inert(false); return }
            commit(slot, window: nil)
        }
    }

    /// A live slot was clicked (and, for object slots, the re-resolve matched).
    mutating func commit(_ slot: Slot, window: WindowRef?) {
        guard let h = s.hud else { return }
        switch slot.kind {
        case .branch:
            // Opening a branch appends its sector to the path (docs/18 O1). A branch with no ring is inert (total).
            let child = Level(path: slot.level.path + [slot.sector])
            guard !s.menu.ring(child.path).isEmpty else { inert(false); return }
            descend(to: child)
        case .leaf:
            guard let action = action(for: slot, h, window: window) else { inert(false); return }
            // FIRE: act, close in the same step, 90 ms afterimage of the fired sector (11 §9, §10). The gate is
            // closed and the pointer released before the verb runs.
            close(.fired, afterimage: slot.sector)
            fx.append(.fire(action))
        case .empty:
            inert(false)
        }
    }

    /// A ring below the current one opens: a branch, or the clipboard ring a C opens (docs/19 §1).
    mutating func descend(to level: Level) {
        guard var h = s.hud else { return }
        let before = idleDeadline(h)
        h.level = level
        h.bloomed = false
        h.wheel = nil   // docs/18 §4: an index is never carried across rings
        // 11 §5: the dwell timer restarts on each level change, but level-2 rings do not bloom in M1, so at
        // level 2 (and below) it is simply stopped; it starts again on the way back to level 1.
        if h.dwellDeadline != nil {
            h.dwellDeadline = nil
            fx.append(.stopTimer(.dwell))
        }
        s.hud = h
        rearmIdle(before)
        markInput()
        fx.append(.render)
    }

    /// The verb a leaf fires, read off its menu node (docs/18 §5). nil (inert) for anything else.
    func action(for slot: Slot, _ h: OpenHUD, window: WindowRef?) -> Action? {
        // docs/19 §2 (C5): a clipboard slot copies its row, read from the same list that made it live (frozen at open).
        // The fire carries the id only.
        if slot.level == .clipboard { return s.clipRow(slot.sector).map { .copyClip(id: $0.id) } }
        switch slot.action {
        case .openApp(let k)?:
            return s.pins.entry(k).map { .openPin(bundleID: $0.bundleID) }
        case .hide?:
            return SlotMap.actionable(h.resolution).map { .hide($0.app.identity) }
        case .quit?:
            // 11 §4.2, docs/18 O1: irreversible, so never on the root ring. The validator already disables one placed
            // there; this is the reducer's own check, whatever the menu says.
            guard !slot.level.isRoot else { return nil }
            return SlotMap.actionable(h.resolution).map { .quit($0.app.identity) }
        case .reveal?:
            guard let a = SlotMap.actionable(h.resolution), let url = a.app.bundleURL else { return nil }
            return .revealInFinder(a.app.identity, bundleURL: url)
        case .raiseWindow?:
            guard let a = SlotMap.actionable(h.resolution), let w = window else { return nil }
            return .raiseWindow(app: a.app.identity, window: w)
        case .openFixedApp(let id)?:
            // docs/18 §5: a fixed app fires the pins' own verb, so the executor path is unchanged.
            guard s.apps[id]?.installed == true else { return nil }
            return .openPin(bundleID: id)
        case .openRunning(let k)?:
            // docs/19 §4: the concrete bundle id from the open's snapshot (held while open), never the index.
            return s.runningApp(k).map { .openPin(bundleID: $0) }
        case .copyClip(let k)?:
            // docs/19 §4 (D2): the built-in ring's fire: the id of item k of the list the HUD opened with, never the index.
            return s.clipItem(k).map { .copyClip(id: $0.id) }
        case .appCommand(let id, _)?:
            return .appCommand(id: id)
        case .shelf?:
            return .shelf
        case .openURL(let u)?:
            return .openURL(u)
        case .openFile(let p)?:
            return .openFile(path: p)
        case .openSet(let items)?:
            // docs/19 §9: the validated items; each is checked again as it fires (a missing app is skipped there).
            return .openSet(items: items)
        case .screenshotArea(let to)?:
            // docs/19 §9: no object; the validator already disabled any other word.
            return ScreenshotTo(rawValue: to).map { .screenshotArea(to: $0) }
        case .back(let k)?:
            // docs/19 §9: no object; Platform's BackMemory names the app at execution (none: nothing happens).
            return .back(k)
        case .openRecent(let k)?:
            // docs/19 §4 (D3): the id of item k of the list the HUD opened with, never the index (and never a path).
            return s.recentItem(k).map { .openRecent(id: $0) }
        case .snapWindow(let to)?:
            // docs/19 §9, D8: the window under the cursor at open (the re-resolve checked its app is still the one).
            guard let a = SlotMap.actionable(h.resolution), a.object.noun == .window, let w = a.object.window,
                  let p = SnapPlace(rawValue: to) else { return nil }
            return .snapWindow(app: a.app.identity, window: w, to: p)
        case .unsupported?, nil:
            return nil
        }
    }

    /// Inert click: state unchanged, hub pulse (11 §2).
    mutating func inert(_ previewChanged: Bool) {
        if previewChanged { fx.append(.render) }
        fx.append(.pulseHub)
    }

    // MARK: Touch: preview and the idleClose pause

    mutating func padUpdate(_ pad: PadSnapshot) {
        guard let before = s.hud else { return }
        let changed = applyPad(pad, follow: true)
        // Hold and release (owner ruling 2026-11-15): the lift of a held, lit touch commits the sector that was lit.
        if let r = releaseTarget(before.preview, pad) {
            // 11 §2 SPEC NOTE (a click while a commit waits for its re-resolve is inert) applies to a release too.
            if s.hud?.pending != nil { inert(changed); return }
            attempt(sector: r.sector, touch: r.touch, via: .release, previewChanged: changed)
            return
        }
        if followWheel(pad) || changed { fx.append(.render) }
    }

    // MARK: The menu dial (docs/11 §15)

    /// Feeds the reading to the dial. Returns whether what the HUD shows of it changed (nothing until engaged, so a pair that
    /// never engages renders nothing new). An engaged pair's release switches the menu, keeps it when it is the open's own, and
    /// is inert (hub pulse) while a commit waits for its re-resolve; it never fires a node. Every engage and every end of a
    /// followed pair is noted for the log (`ShellState.wheelNote`).
    mutating func followWheel(_ pad: PadSnapshot) -> Bool {
        guard var h = s.hud, s.wheelRing else { return false }
        let old = h.wheel, menus = Wheel.menus(s.menuSet, current: h.menuKey, app: s.appMenu != nil)
        var w = old ?? Wheel(count: menus.count, current: menus.firstIndex(of: h.menuKey) ?? 0)
        let released = w.feed(pad, openedAt: h.openedAt)
        h.wheel = w.phase == .idle ? nil : w
        if w.engaged, old?.engaged != true {
            s.wheelNote = WheelNote("engage", w)
            h.dialed += w.pair
        }
        s.hud = h
        guard let end = w.end else { return old?.index != h.wheel?.index }
        var event = end.rawValue, open: String? = nil
        if let i = released {
            if h.pending != nil {
                event = "pending"
                fx.append(.pulseHub)   // as a click then (11 §2)
            } else if i == w.current || i >= menus.count {
                event = "kept"
            } else {
                event = "switched"
                open = menus[i]
            }
        }
        s.wheelNote = WheelNote(event, old ?? w)
        if let open { switchMenu(open) }   // renders
        return open == nil && old?.index != h.wheel?.index
    }

    /// The dial's release (docs/11 §15) opens `key`'s root ring, as a step back to the root does,
    /// except that it restarts no hard cap (owner: wheel input never does). The open's object, cards, pins and lists stay;
    /// every ring, liveness and commit reads the new menu from here (`ShellState.menu`). SPEC NOTE: the dwell restarts and
    /// the bloom ends, as on any level change (11 §5).
    mutating func switchMenu(_ key: String) {
        guard var h = s.hud else { return }
        let before = idleDeadline(h)
        h.menuKey = key
        h.level = .one
        h.strokeReturn = nil
        h.stroke = nil
        h.strokeTouch = nil
        h.preview = nil
        h.finger = nil
        h.wheel = nil
        h.bloomed = false
        h.dwellDeadline = now + timing.dwell
        s.hud = h
        fx.append(.startTimer(.dwell, deadline: now + timing.dwell))
        rearmIdle(before)
        fx.append(.render)
    }

    /// Hold and release (owner ruling 2026-11-15, 11 §3.3): the sector a lift commits, or nil if the lift is inert.
    /// `lit` is the preview before this snapshot was applied: "the sector that was lit when it lifts".
    /// - The lit touch is the one that lifted (id and touch-down time), and it lifted in this snapshot: a preview is
    ///   shown only for the single active contact of the last snapshot, so a lifted record that matches it is fresh.
    /// - It touched down after the open (F3 eligibility, 16 §4) and was down at least `holdCommit`; a shorter touch
    ///   stays on the tap-to-click path.
    /// - It has not already committed (by click or release), and it was not drawing when it lifted (docs/19 §1: that
    ///   lift marks it committed in `followStroke`, before this runs).
    /// - No other active contact is down at the lift (two or more contacts: no release-commit), nor was at any reading
    ///   of the touch (`OpenHUD.accompanied`, advisor ruling 2026-11-16): such a touch is never `held`.
    /// - Its last position is outside the dead zone and still in the lit sector (within the 3° hysteresis).
    /// - The lit sector is live. Dimmed, resolving, empty: inert.
    /// SPEC NOTE: three conservative readings. (1) The release needs the "fires on release" cue to have been showing
    /// (`held`), as well as a touch of at least `holdCommit`: what is shown is what fires. (2) A lift whose last
    /// position left the lit sector or entered the dead zone (a coalesced frame can carry that) is inert, not a commit
    /// of either sector. (3) An inert lift is silent: no hub pulse. A lift is not a click, and lifting in the centre
    /// is how a held finger cancels; the ring stays.
    func releaseTarget(_ lit: Preview?, _ pad: PadSnapshot) -> (sector: Int, touch: ContactKey)? {
        guard let h = s.hud, let p = lit, p.held, pad.active.isEmpty, let l = pad.lifted else { return nil }
        let touch = ContactKey(id: l.id, downAt: l.downAt)
        guard touch.same(p.contact), l.downAt >= h.openedAt - eps,
              l.liftedAt - l.downAt + eps >= timing.holdCommit else { return nil }
        if let done = h.committed, done.same(touch) { return nil }
        let ring = layout, map = ring.map
        guard map.radius(xMM: l.xMM, yMM: l.yMM) >= ring.deadZoneMM else { return nil }
        let theta = map.angle(xMM: l.xMM, yMM: l.yMM)
        guard ring.degreesOutside(theta, sector: p.sector) < ring.hysteresisDegrees else { return nil }
        let slot = s.slot(sector: p.sector, level: h.level)
        guard SlotMap.liveness(slot, pins: s.pins, resolution: h.resolution, apps: s.apps, running: s.running, clips: s.clipCount, recent: s.recent.count) == .live else { return nil }
        // docs/19 §1: a touch that drew in this open never release-commits an irreversible node, even after standing
        // still. SPEC NOTE: no confirmed class exists yet (M7), so `.irreversible` is the whole rule.
        if slot.reversibility == .irreversible, let d = h.drew, d.same(touch) { return nil }
        return (p.sector, touch)
    }

    /// Applies a pad reading to idleClose, the stroke (`follow`: `.pad` updates only) and preview. Returns whether the
    /// preview, the finger dot or the ink changed.
    mutating func applyPad(_ pad: PadSnapshot, follow: Bool = false) -> Bool {
        guard var h = s.hud else { return false }
        // 11 §3.3 (advisor ruling 2026-11-16): a touch that shares the pad with another active contact is never armed.
        // shortcut: only readings the reducer sees count (coalesced; an overflow frame reads as none), so a co-contact
        // shown in no seen frame is missed; upgrade by having Touch flag overlaps per touch if the owner's logs show one.
        if pad.active.count > 1 {
            for c in pad.active where !h.accompanied.contains(where: { $0.same(ContactKey(id: c.id, downAt: c.downAt)) }) {
                h.accompanied.append(ContactKey(id: c.id, downAt: c.downAt))
            }
        }
        if eligibleOnPad(pad, openedAt: h.openedAt) {
            // S7 F2 (docs/16 §3 change 2): the timer pauses only while an **eligible** contact is on the pad: one that
            // touched down at or after the gate opened and is not resting (S5 §4; `active` already excludes resting
            // contacts). A palm or thumb that was already down no longer holds a false open to the 10 s cap.
            // SPEC NOTE: docs/11 §2 still reads "pauses while a finger is on the pad"; 16 §3 is the later ruling.
            if h.idleSince != nil {
                h.idleSince = nil
                fx.append(.stopTimer(.idleClose))
            }
        } else if h.idleSince == nil {
            h.idleSince = now
            fx.append(.startTimer(.idleClose, deadline: now + idleLimit(h)))
        }
        s.hud = h
        // docs/19 §1: the stroke first, so a drawing touch lights nothing (and a C's lift may change the ring).
        let inked = follow && followStroke(pad)
        guard var after = s.hud else { return inked }
        let old = after.preview, oldFinger = after.finger
        after.preview = nextPreview(old, pad)
        after.finger = fingerOnPad(pad, after)
        s.hud = after
        return inked || old != after.preview || oldFinger != after.finger
    }

    // MARK: The C stroke (docs/19 §1)

    var strokeParams: StrokeParams { .v1 }

    /// What the HUD draws as ink: the track's points while it is drawing.
    static func ink(_ h: OpenHUD) -> [StrokeSample]? { h.stroke?.drawing == true ? h.stroke?.points : nil }

    /// Follows the single eligible touch that has not committed (F3 eligibility, 11 §3.3): a new point per pad update.
    /// Any other reading (two or more active contacts, none, a different touch, an overflowing frame) drops the track.
    /// The followed touch's lift adds its last position; if it was drawing, the path is classified: a C opens the
    /// clipboard ring, anything else does nothing, and either way the touch is spent. Returns whether the ink changed.
    mutating func followStroke(_ pad: PadSnapshot) -> Bool {
        guard var h = s.hud else { return false }
        let p = strokeParams, inkBefore = Step.ink(h)
        func drop() { h.stroke = nil; h.strokeTouch = nil }
        if pad.active.count == 1 {
            let c = pad.active[0], key = ContactKey(id: c.id, downAt: c.downAt)
            if c.downAt >= h.openedAt - eps, h.committed.map({ !$0.same(key) }) ?? true, !h.dialed(key) {
                if h.strokeTouch.map({ !$0.same(key) }) ?? true {
                    h.stroke = StrokeTrack()
                    h.strokeTouch = key
                }
                let was = h.stroke?.drawing == true
                h.stroke?.add(StrokeSample(t: now, x: c.xMM, y: c.yMM), p)
                if let tr = h.stroke, tr.drawing {
                    h.drew = key
                    if !was { fx.append(.strokeTick(deadline: (tr.stillSince ?? now) + p.stillSeconds)) }
                }
            } else {
                drop()
            }
            s.hud = h
        } else if pad.active.isEmpty, let l = pad.lifted, let key = h.strokeTouch, var tr = h.stroke,
                  key.same(ContactKey(id: l.id, downAt: l.downAt)) {
            // A lifted record that matches the touch followed in the last reading is this frame's lift.
            tr.add(StrokeSample(t: now, x: l.xMM, y: l.yMM), p)
            drop()
            if tr.drawing {
                // The touch is spent: its lift never release-commits (releaseTarget), and a tap-click it makes is inert.
                h.committed = key
                s.hud = h
                if tr.lift(p) == .recognised(.c) { openClipboard() }
                return true
            }
            s.hud = h
        } else {
            drop()
            s.hud = h
        }
        return inkBefore != s.hud.flatMap(Step.ink)
    }

    /// A recognised C opens the built-in clipboard ring from any ring, at any depth (docs/19 §1). Inside the clipboard
    /// ring a C does nothing. SPEC NOTE: so does a C while a commit waits for its re-resolve (as a click then, 11 §2).
    mutating func openClipboard() {
        guard var h = s.hud, h.level != .clipboard, h.pending == nil else { return }
        h.strokeReturn = h.level
        s.hud = h
        descend(to: .clipboard)
    }

    /// Effect.strokeTick: no update since means the drawing finger is where it was last seen. Standing still for
    /// `stillSeconds` makes it pointing again: the ink clears, its sector lights and the cue shows, so a lift commits as
    /// today (except an irreversible node, releaseTarget). Not yet still: the tick is asked for again. Stale: nothing.
    mutating func strokeTick() {
        guard var h = s.hud, var tr = h.stroke, tr.drawing, let key = h.strokeTouch, let last = tr.latest else { return }
        let p = strokeParams
        tr.hold(at: now, p)
        h.stroke = tr
        s.hud = h
        if tr.drawing {
            fx.append(.strokeTick(deadline: max((tr.stillSince ?? now) + p.stillSeconds, now)))
            return
        }
        // The held position, as the one active contact it is.
        let held = PadSnapshot(touching: 1, active: [ActiveContact(id: key.id, xMM: last.x, yMM: last.y, downAt: key.downAt)])
        let lit = nextPreview(nil, held)
        s.hud?.preview = lit
        fx.append(.render)
    }

    /// The HUD's dot (pad mirror): the previewing finger's position, under the preview's own rules except the dead
    /// zone (inside it the dot shows over the hub and nothing is lit).
    func fingerOnPad(_ pad: PadSnapshot, _ h: OpenHUD) -> Point? {
        guard pad.active.count == 1 else { return nil }
        let c = pad.active[0]
        guard c.downAt >= h.openedAt - eps, now - c.downAt + eps >= timing.previewOnset else { return nil }
        if let done = h.committed, done.same(ContactKey(id: c.id, downAt: c.downAt)) { return nil }
        if h.dialed(ContactKey(id: c.id, downAt: c.downAt)) { return nil }   // docs/11 §15, as nextPreview
        return Point(x: c.xMM, y: c.yMM)
    }

    /// S7 F2: an active (not resting) contact that touched down at or after the open.
    func eligibleOnPad(_ pad: PadSnapshot, openedAt: Double) -> Bool {
        pad.active.contains { $0.downAt >= openedAt - eps }
    }

    /// 11 §3.4: a single active contact down for at least 30 ms lights its sector; 3° boundary hysteresis.
    func nextPreview(_ old: Preview?, _ pad: PadSnapshot) -> Preview? {
        guard pad.active.count == 1 else { return nil }
        let c = pad.active[0]
        // S7 F3: an ineligible contact (down before the HUD opened) lights no preview, so it cannot commit via `lit`.
        if let o = s.hud?.openedAt, c.downAt < o - eps { return nil }
        guard now - c.downAt + eps >= timing.previewOnset else { return nil }
        // Owner ruling 2026-11-15: a touch that already committed lights nothing (it cannot fire again, and what is
        // lit is what fires).
        if let done = s.hud?.committed, done.same(ContactKey(id: c.id, downAt: c.downAt)) { return nil }
        // docs/11 §15: a finger of the open dial's pair lights nothing.
        if s.hud?.dialed(ContactKey(id: c.id, downAt: c.downAt)) == true { return nil }
        // docs/19 §1: while drawing nothing is lit (what is lit is what fires, and nothing may fire). The track, when
        // there is one, is this contact's: followStroke ran on this reading first.
        if s.hud?.stroke?.drawing == true { return nil }
        let ring = layout, map = ring.map
        // SPEC NOTE: 11 §3.4 gives hysteresis only between sectors. Inside the dead zone nothing is lit (there is no
        // sector), with no radial hysteresis; a click there with no preview is inert by raw geometry.
        guard map.radius(xMM: c.xMM, yMM: c.yMM) >= ring.deadZoneMM else { return nil }
        let theta = map.angle(xMM: c.xMM, yMM: c.yMM)
        var sector = ring.sector(angle: theta)
        if let p = old, p.contactID == c.id, p.sector != sector,
           ring.degreesOutside(theta, sector: p.sector) < ring.hysteresisDegrees {
            sector = p.sector
        }
        // 11 §3.3: an accompanied touch stays lit (clicks unchanged) but never shows the cue, so its lift never commits.
        let key = ContactKey(id: c.id, downAt: c.downAt)
        return Preview(contactID: c.id, sector: sector, angle: theta, downAt: c.downAt,
                       held: now - c.downAt + eps >= timing.holdCommit && !(s.hud?.accompanied.contains { $0.same(key) } ?? false))
    }

    // SPEC NOTE: idleClose. 11 §2 says "No contact on the pad for idleClose: close" and "the timer pauses while a
    // finger is on the pad". Read together: the HUD closes after one unbroken no-contact stretch of idleClose; a
    // contact stops the clock and the next stretch starts from zero when the pad is empty again. Resuming the
    // remaining time instead would close the HUD after less than idleClose without contact, against the table row.
    // SPEC NOTE: "4 s at compass state, 10 s once bloomed" is read per state: 10 s while L1 BLOOMED, 4 s in
    // L1 COMPASS and in L2 RING (level-2 rings do not bloom). The limit applies to the current stretch.
    func idleLimit(_ h: OpenHUD) -> Double {
        h.level == .one && h.bloomed ? timing.idleCloseBloomed : timing.idleCloseCompass
    }

    func idleDeadline(_ h: OpenHUD) -> Double? {
        h.idleSince.map { $0 + idleLimit(h) }
    }

    /// After a state change, re-arm idleClose if its deadline moved.
    mutating func rearmIdle(_ before: Double?) {
        guard let h = s.hud, let d = idleDeadline(h), d != before else { return }
        fx.append(.startTimer(.idleClose, deadline: d))
    }

    // MARK: Timers

    mutating func timerFired(_ id: TimerID) {
        guard var h = s.hud else { return }
        let armed: Double?
        switch id {
        case .dwell: armed = h.dwellDeadline
        case .idleClose: armed = idleDeadline(h)
        case .resolve: armed = h.resolveDeadline
        case .reResolve: armed = h.pending?.deadline
        case .maxOpenWithoutInput: armed = h.lastInputAt + timing.maxOpenWithoutInput
        }
        guard let d = armed else { return }
        if now + eps < d {
            fx.append(.startTimer(id, deadline: d))
            return
        }
        switch id {
        case .dwell:
            // 11 §5: no commit for `dwell` -> L1 BLOOMED. The compass does not move, resize or relabel.
            let before = idleDeadline(h)
            h.dwellDeadline = nil
            guard h.level == .one, !h.bloomed else { s.hud = h; return }
            h.bloomed = true
            s.hud = h
            rearmIdle(before)
            fx.append(.render)
        case .idleClose:
            close(.idle)
        case .maxOpenWithoutInput:
            close(.maxOpenWithoutInput)
        case .resolve:
            // 11 §4.4: not returned in 150 ms -> N, S, W stay dimmed and the hub reads "unreadable".
            h.resolveDeadline = nil
            if h.resolution == .resolving {
                h.resolution = .unreadable(.timeout)
                s.hud = h
                fx.append(.render)
            } else {
                s.hud = h
            }
        case .reResolve:
            // 12 §4: a re-resolve timeout is an inert click.
            h.pending = nil
            s.hud = h
            inert(false)
        }
    }

    // MARK: Values from the platform

    mutating func objectResolved(_ g: UInt64, _ o: ObjectSnapshot) {
        guard var h = s.hud, g == h.generation, h.resolution == .resolving, let d = h.resolveDeadline else { return }
        h.resolveDeadline = nil
        fx.append(.stopTimer(.resolve))
        if now > d + eps {
            // 12 §2 step 11: past the deadline the answer is dropped.
            h.resolution = .unreadable(.timeout)
        } else if o.noun == .unreadable {
            h.resolution = .unreadable(o.unreadableReason ?? .axError)
        } else {
            h.resolution = .resolved(o)
        }
        s.hud = h
        fx.append(.render)
    }

    mutating func cardResult(_ g: UInt64, _ id: CardID, _ c: CardContent) {
        guard var h = s.hud, g == h.generation, h.cards[id] != c else { return }
        h.cards[id] = c
        s.hud = h
        // Cards are shown only at bloom (13 §8).
        if h.level == .one && h.bloomed { fx.append(.render) }
    }

    mutating func pinsChanged(_ p: Pins) {
        var pins = p
        if case .list(let l) = p, l.count > 12 { pins = .list(Array(l.prefix(12))) }
        guard pins != s.pins else { return }
        s.pins = pins
        // Applied to the existing views even while closed, so an open constructs nothing (15 §4).
        fx.append(.render)
    }

    /// docs/18 §3: applied only while closed; while open it waits for the close, and the newest one wins. Nothing is
    /// shown while closed, so nothing renders.
    mutating func menuChanged(_ m: ValidatedMenu) {
        guard s.hud == nil else { s.pendingMenuSet = m.set; return }
        s.pendingMenuSet = nil
        s.menuSet = m.set
    }

    /// docs/19 §2 (C5): as `menuChanged`: at once while closed, else at the close (the list is frozen at open), the newest
    /// one winning. Nothing is shown while closed, so nothing renders.
    mutating func clipsChanged(_ c: ClipList) {
        guard s.hud == nil else { s.pendingClips = c; return }
        s.pendingClips = nil
        s.clips = c
    }

    /// docs/19 §4 (D1): as `clipsChanged`: at once while closed, else at the close, the newest one winning. At most
    /// `CompiledMenu.maxRunning` kept (no slot reads past it). Nothing is shown while closed, so nothing renders.
    mutating func runningChanged(_ r: [String]) {
        let list = Array(r.prefix(CompiledMenu.maxRunning))
        guard s.hud == nil else { s.pendingRunning = list; return }
        s.pendingRunning = nil
        s.running = list
    }

    /// docs/19 §4 (D3): as `runningChanged`: at once while closed, else at the close, the newest one winning. At most
    /// `CompiledMenu.maxRecentItems` kept. Nothing is shown while closed, so nothing renders.
    mutating func recentChanged(_ r: [UInt64]) {
        let list = Array(r.prefix(CompiledMenu.maxRecentItems))
        guard s.hud == nil else { s.pendingRecent = list; return }
        s.pendingRecent = nil
        s.recent = list
    }

    /// docs/18 §5: like the pins, applied to the existing views even while closed.
    mutating func appsChanged(_ a: [String: PinEntry]) {
        guard a != s.apps else { return }
        s.apps = a
        fx.append(.render)
    }

    mutating func accessibilityChanged(_ granted: Bool) {
        let was = s.accessibility
        s.accessibility = granted
        // Only a revocation acts; a repeated "still not granted" from the 5 s check (12 §7) does nothing. The
        // first-launch explanation is the platform's (Permissions); a tap without a grant asks for it again (open).
        guard !granted, was || s.hud != nil else { return }
        // 12 §7: revoked while running -> close the gate and the HUD at once, release the pointer.
        close(.accessibilityRevoked)
        fx.append(.permissionNeeded)
    }
}

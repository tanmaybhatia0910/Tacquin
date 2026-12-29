// Slice 5 selftests: the resolution procedure (docs/12 §2) on fixtures, window creation order (§2 step 10), Quit
// committing like any level-2 slot (D13), every object verb blocked when dry or under a debug flag (EffectPolicy),
// the verb guard rules (VerbRules, moved from r17probe), and the ring's labels (N ▸ titles, hub captions).
import Foundation
import InputCore
import ObjectModel
import ShellCore

enum ObjectTests {
    static func run(_ t: Checker) {
        resolveFixtures(t)
        dockFixtures(t)
        resolvedInTheReducer(t)
        windowOrder(t)
        quitCommits(t)
        dryBlocksEveryVerb(t)
        verbRules(t)
        labels(t)
    }

    // MARK: fixtures

    static let own: Int32 = 4242

    static func app(_ pid: Int32 = 501, _ bundle: String? = "com.apple.TextEdit", name: String = "TextEdit",
                    path: String? = "/System/Applications/TextEdit.app", regular: Bool = true, launch: Double? = 1000,
                    terminated: Bool = false) -> AppFacts {
        AppFacts(pid: pid, bundleID: bundle, name: name, bundlePath: path, regular: regular, launchDate: launch,
                 terminated: terminated)
    }

    static func win(_ id: UInt32?, _ title: String? = nil, subrole: String? = "AXStandardWindow", role: String? = "AXWindow",
                    x: Double = 100, frame: Bool = true, minimised: Bool = false) -> WindowFacts {
        WindowFacts(role: role, subrole: subrole, title: title ?? id.map { "W\($0)" } ?? "untitled", minimised: minimised,
                    frame: frame ? Rect(x: x, y: 100, width: 600, height: 400) : nil, windowID: id)
    }

    /// TextEdit's windows as AX lists them: front to back (most recent first), not creation order.
    static let axList = [win(13, "Three", x: 180), win(11, "One", x: 100), win(12, "Two", x: 140)]

    static func early(_ hit: Hit, _ a: AppFacts?) -> ObjectResolve.Early { ObjectResolve.early(hit, app: a, ownPID: own) }

    static func finish(_ a: AppFacts = app(), _ el: ElementFacts?, dock: Bool = false, list: [WindowFacts]? = axList,
                       capacity: Int = 8) -> ObjectSnapshot {
        ObjectResolve.finish(a, ownPID: own, element: el, fromDock: dock, list: list, capacity: capacity)
    }

    // MARK: 12 §2 steps 1–9

    static func resolveFixtures(_ t: Checker) {
        t.section("resolve (12 §2) on fixtures: hit test, pid, own panel, record, regular")
        t.check(early(.noPoint, nil) == .verdict(.unreadable(.axError)), "step 1: no cursor point -> unreadable")
        t.check(early(.failed(.axError), nil) == .verdict(.unreadable(.axError))
                && early(.failed(.timeout), nil) == .verdict(.unreadable(.timeout)),
                "step 3: an AX error or the deadline -> unreadable (never 'empty'), reason kept")
        t.check(ObjectResolve.hitFailure(expired: true) == .timeout && ObjectResolve.hitFailure(expired: false) == .axError,
                "step 3: a failed hit test after the deadline counts as a timeout")
        t.check(early(.element(pid: nil), app()) == .verdict(.unreadable(.axError)), "step 4: no pid -> unreadable")
        t.check(early(.element(pid: own), app(own)) == .verdict(.unreadable(.ownPanel)),
                "step 5: the HUD's own pid -> unreadable (ownPanel), never an object")
        t.check(early(.element(pid: 501), nil) == .verdict(.unreadable(.axError))
                && early(.element(pid: 501), app(terminated: true)) == .verdict(.unreadable(.axError)),
                "step 6: no app record (or a terminated one) -> unreadable")
        let clock = app(300, "com.apple.controlcenter", name: "Control Centre", regular: false)
        t.check(early(.element(pid: 300), clock) == .verdict(.unreadable(.notRegular)),
                "step 7: a non-regular process (menu-bar clock, Control Centre) -> unreadable (15 §6 test 10)")
        let dock = app(77, "com.apple.dock", name: "Dock", regular: false)
        t.check(early(.element(pid: 77), dock) == .dock, "step 6 before 7: the Dock (not regular) goes to the Dock rule")
        t.check(early(.element(pid: 501), app()) == .app(app()), "a regular app goes on to the element")

        let finder = app(200, "com.apple.finder", name: "Finder", path: "/System/Library/CoreServices/Finder.app")
        let desk = finish(finder, ElementFacts(role: "AXScrollArea", subrole: nil))
        let icon = finish(finder, ElementFacts(role: "AXImage", subrole: nil))
        t.check(desk.noun == .empty && desk.source == .desktop && icon.noun == .empty && desk.app == nil,
                "step 7: a Finder element with no window (desktop, with or without an icon) -> empty, source desktop")
        let fmenu = finish(finder, ElementFacts(role: "AXMenuBarItem", subrole: nil))
        t.check(fmenu.noun == .app && fmenu.source == .menuBar && fmenu.app?.bundleID == "com.apple.finder",
                "step 7: Finder's menu bar is not the desktop -> app noun (menu bar)")
        let fwin = finish(finder, ElementFacts(role: "AXStaticText", subrole: nil, windowAttribute: win(5, "Downloads")))
        t.check(fwin.noun == .window && fwin.window?.id == 5, "a Finder window is a window, not the desktop")

        let w = finish(app(), ElementFacts(role: "AXTextArea", subrole: nil, windowAttribute: win(12, "Two", x: 140)))
        t.check(w.noun == .window && w.source == .window && w.window?.id == 12 && w.window?.title == "Two"
                && w.app?.identity == AppIdentity(pid: 501, bundleID: "com.apple.TextEdit", launchDate: 1000)
                && w.app?.bundleURL == "/System/Applications/TextEdit.app" && w.app?.isOwnProcess == false,
                "step 8: kAXWindowAttribute -> window noun carrying its app (pid, bundle id, launch date, bundle)")
        t.check(w.windows.map(\.id) == [11, 12, 13] && w.windowTotal == 3,
                "step 10: the window list in creation order (ascending id), not AX's front-to-back order")
        let top = finish(app(), ElementFacts(role: "AXButton", subrole: nil, topLevel: win(11, "One")))
        let selfW = finish(app(), ElementFacts(role: "AXWindow", subrole: "AXStandardWindow", asWindow: win(13, "Three")))
        t.check(top.noun == .window && top.window?.id == 11 && selfW.noun == .window && selfW.window?.id == 13,
                "step 8: else kAXTopLevelUIElementAttribute, else the element itself if it is an AXWindow")
        let sheet = finish(app(), ElementFacts(role: "AXButton", subrole: nil, windowAttribute: win(14, role: "AXSheet")))
        t.check(sheet.noun == .app && sheet.source == .menuBar && sheet.window == nil,
                "12 §1: a 'window' whose role is not AXWindow is not accepted -> app noun")
        let menu = finish(app(), ElementFacts(role: "AXMenuBarItem", subrole: nil))
        let noRole = finish(app(), ElementFacts(role: nil, subrole: nil))
        t.check(menu.noun == .app && menu.source == .menuBar && menu.windows.count == 3 && noRole.noun == .unreadable,
                "step 9: no window but a regular app -> app noun (menu bar); role unreadable too -> unreadable")
        let noList = finish(app(), ElementFacts(role: "AXTextArea", subrole: nil, windowAttribute: win(12)), list: nil)
        t.check(noList.noun == .window && noList.windows.isEmpty && noList.windowTotal == 0,
                "step 10: window list unreadable -> the object stands, with no windows (N stays dimmed)")
        t.check(finish(app(), nil).noun == .unreadable, "no element facts for a non-Dock object -> unreadable (no partial objects)")
        t.check(ResolveBudget.remaining(deadline: 1.0, now: 0.9).map { abs($0 - 0.1) < 1e-9 } == true
                && ResolveBudget.remaining(deadline: 1.0, now: 1.0) == nil
                && ResolveBudget.remaining(deadline: 1.0, now: 0.9995) == nil
                && ResolveBudget.remaining(deadline: .nan, now: 0) == nil,
                "each AX call gets the time remaining; under 1 ms left, no call starts (12 §2)")
    }

    static func dockFixtures(_ t: Checker) {
        t.section("resolve (12 §2 step 6): Dock tiles")
        let safari = app(610, "com.apple.Safari", name: "Safari", path: "/Applications/Safari.app")
        t.check(ObjectResolve.dock(subrole: "AXApplicationDockItem", itemBundleID: "com.apple.Safari", running: [safari], ownPID: own)
                == .app(safari), "an app tile whose app runs once -> that app")
        let o = finish(safari, nil, dock: true, list: [win(40), win(41, subrole: "AXDialog")])
        t.check(o.noun == .app && o.source == .dockItem && o.window == nil && o.windows.map(\.id) == [40],
                "a Dock app tile -> app noun (source dockItem) with its standard windows for N")
        let others = ["AXSeparatorDockItem", "AXFolderDockItem", "AXTrashDockItem", "AXMinimizedWindowDockItem", nil]
        t.check(others.allSatisfy { ObjectResolve.dock(subrole: $0, itemBundleID: nil, running: [], ownPID: own)
                    == .verdict(ObjectSnapshot(noun: .empty, source: .dockBackground)) },
                "any other Dock element (background, divider, folder, Trash, minimised window) -> empty")
        t.check(ObjectResolve.dock(subrole: "AXApplicationDockItem", itemBundleID: nil, running: [], ownPID: own)
                == .verdict(.unreadable(.axError)), "an app tile whose URL cannot be read -> unreadable, not empty (SPEC NOTE)")
        t.check(ObjectResolve.dock(subrole: "AXApplicationDockItem", itemBundleID: "com.apple.Safari", running: [], ownPID: own)
                == .verdict(.unreadable(.notRegular)), "an app tile whose app is not running -> unreadable (nothing to hide or quit)")
        let twice = [safari, app(611, "com.apple.Safari", name: "Safari")]
        t.check(ObjectResolve.dock(subrole: "AXApplicationDockItem", itemBundleID: "com.apple.Safari", running: twice, ownPID: own)
                == .verdict(.unreadable(.axError)), "an app tile whose app runs twice -> unreadable (ambiguous, SPEC NOTE)")
        t.check(ObjectResolve.dock(subrole: "AXApplicationDockItem", itemBundleID: "x.own", running: [app(own, "x.own")], ownPID: own)
                == .verdict(.unreadable(.ownPanel)), "a tile for this process itself -> unreadable")
    }

    /// The resolver's answers through the reducer: 15 §3 rows and §6 test 11.
    static func resolvedInTheReducer(_ t: Checker) {
        t.section("resolved objects in the reducer (15 §3, §6 tests 10-11)")
        let desktop = ObjectSnapshot(noun: .empty, source: .desktop)
        var inert = 0, pulses = 0
        for sector in [0, 4, 6] {
            var x = Session.open(object: desktop)
            let fx = x.click(sector: sector, at: 10.3)
            if fired(fx) == nil && x.phase == .l1Compass && x.pendingID == nil { inert += 1 }
            if fx.contains(.pulseHub) { pulses += 1 }
        }
        var c = Session.open(object: desktop)
        let corner = c.click(sector: 1, at: 10.3)
        let m = RingModel.make(Session.open(object: desktop).s, pinNames: PrototypeTests.names())
        t.check(inert == 3 && pulses == 3 && fired(corner) == .openPin(bundleID: "com.apple.finder")
                && m?.caption == "Desktop" && [0, 4, 6].allSatisfy { m?.slots[$0].liveness == .dimmed },
                "desktop: hub 'Desktop'; N, S, W dimmed and inert with a hub pulse; a corner fires (test 11)")
        let u = Session.open(object: .unreadable(.notRegular))
        let um = RingModel.make(u.s, pinNames: PrototypeTests.names())
        t.check(um?.caption == "unreadable" && [0, 4, 6].allSatisfy { um?.slots[$0].liveness == .dimmed }
                && [1, 2, 3, 5, 7].allSatisfy { um?.slots[$0].liveness == .live },
                "unreadable (menu-bar clock): hub 'unreadable'; N, S, W dimmed; corners and E live (test 10)")
        let ownPanel = Session.open(object: ObjectSnapshot(noun: .window, app: F.app(own: true), window: F.windows[0], windows: F.windows))
        t.check([0, 4, 6].allSatisfy { ownPanel.s.slotLiveness[$0] == .dimmed }, "12 §8: an object of our own pid dims N, S and W")
        let empty = Session.open(object: ObjectSnapshot(noun: .app, app: F.app(), windows: []))
        t.check(empty.s.slotLiveness[0] == .dimmed && empty.s.slotLiveness[4] == .live && empty.s.slotLiveness[6] == .live,
                "an app with no standard window: N dimmed, S and W live")
        // N ▸ window 2, and between open and commit window 1 closed: the raise finds window 2 by id, not by index.
        var x = Session.open()
        x.click(sector: 0, at: 10.3)
        x.answer(F.object(), at: 10.31)
        x.click(sector: 1, at: 10.5)
        let fresh = F.object(windows: [F.windows[1], F.windows[2]])
        let fx = x.answer(fresh, at: 10.51)
        t.check(fired(fx) == .raiseWindow(app: F.app().identity, window: F.windows[1]),
                "N ▸ window 2 after window 1 closed: raises window 2 by id (12 §8), never 'the 2nd window'")
    }

    // MARK: 12 §2 step 10

    static func windowOrder(_ t: Checker) {
        t.section("window creation order (12 §2 step 10), capacity from the ring (D12)")
        let r = WindowOrder.order(axList, capacity: 8)
        t.check(r.shown.map(\.id) == [11, 12, 13] && r.total == 3 && r.shown.map(\.title) == ["One", "Two", "Three"],
                "AX front-to-back [13, 11, 12] -> creation order [11, 12, 13]")
        let mixed = [win(20), win(21, subrole: "AXDialog"), win(22, subrole: "AXFloatingWindow"), win(23, role: "AXSheet"),
                     win(24, subrole: "AXSystemDialog"), win(19)]
        t.check(WindowOrder.order(mixed, capacity: 8).shown.map(\.id) == [19, 20],
                "only AXWindow + AXStandardWindow count (dialogs, floating windows, sheets do not)")
        let many = (0..<11).map { win(UInt32(100 - $0)) }
        let capped = WindowOrder.order(many, capacity: 8)
        t.check(capped.shown.count == 8 && capped.total == 11 && capped.shown.first?.id == 90 && capped.shown.last?.id == 97,
                "more than 8: the first 8 by creation, total 11 recorded")
        t.check(WindowOrder.order(many, capacity: 6).shown.count == 6 && WindowOrder.order(many, capacity: 0).shown.isEmpty,
                "the cap is a parameter: a 6-slot branch shows 6 (D12 configurable menus)")
        t.check(SlotMap.windowSlots == SlotMap.level2(.windows).count && SlotMap.windowSlots == 8
                && ObjectSnapshot(noun: .app, windows: many.map(\.ref)).windows.count == SlotMap.windowSlots,
                "N's ring size comes from the slot map; the snapshot caps at it")
        let noID = [win(nil, "B", x: 300), win(31), win(nil, "C", x: 400, frame: false), win(30), win(31), win(nil, "A", x: 200)]
        let o = WindowOrder.order(noID, capacity: 8)
        t.check(o.shown.map(\.id) == [30, 31, nil, nil] && o.shown.compactMap { $0.id == nil ? $0.title : nil } == ["B", "A"]
                && o.total == 4,
                "no id: after the windows with ids, in AX order; no id and no frame: left out; a repeated id: one window")
        let shown = WindowOrder.order(axList, capacity: 8).shown
        t.check(WindowOrder.refind(F.win(12, "renamed"), in: shown) == 1, "re-find by id ignores a title change")
        let fallback = [F.win(nil, "Doc", x: 100), F.win(nil, "Doc", x: 300)]
        t.check(WindowOrder.refind(F.win(nil, "Doc", x: 301), in: fallback) == 1
                && WindowOrder.refind(F.win(nil, "Doc", x: 100), in: [F.win(nil, "Doc", x: 100), F.win(nil, "Doc", x: 101)]) == nil
                && WindowOrder.refind(F.win(99, "Gone"), in: shown) == nil,
                "fallback: title + frame within 2 pt, exactly one match; ambiguous or gone -> nil (inert)")
    }

    // MARK: Quit (D13, superseding D12's press-only rule)

    static func toMore(_ x: inout Session) {
        x.click(sector: 6, at: 10.3)
        x.answer(F.object(), at: 10.31)
    }

    @discardableResult
    static func tapClick(_ x: inout Session, sector: Int, at t: Double, id: Int32 = 5) -> [Effect] {
        let (px, py) = F.pos(F.axis(sector), 25)
        let l = LiftedContact(id: id, xMM: px, yMM: py, downAt: t - 0.09, liftedAt: t - 0.02)
        return x.send(.leftMouseDown(PadSnapshot(touching: 0, active: [], lifted: l)), at: t)
    }

    static func reResolveSent(_ fx: [Effect]) -> Bool { fx.contains { if case .reResolve = $0 { return true } else { return false } } }

    /// A press: the click's own frame still shows the finger (the single active contact).
    @discardableResult
    static func press(_ x: inout Session, sector: Int, at t: Double, id: Int32 = 1, downAt: Double? = nil) -> [Effect] {
        x.send(.leftMouseDown(F.one(F.axis(sector), 25, id: id, downAt: downAt ?? t - 0.010)), at: t)
    }

    static func quitCommits(_ t: Checker) {
        // CHANGED by D13 (owner instruction 2026-11-14, superseding D12's press-only Quit). The owner's run log showed
        // most clicks on Quit arriving as tap-clicks (touch 60-105 ms, lifted before the down), which D12 made inert.
        // These checks used to prove a tap-click, a contact-less lit click, a held lift and a non-press pending commit
        // on Quit were inert; each now proves it quits, through the same re-resolve as every other object slot.
        t.section("Quit commits like any level-2 slot: press, tap-click or held lift by an eligible contact (D13)")
        do {
            var x = Session.open()
            toMore(&x)
            let fx = x.click(sector: 4, at: 10.6)
            let sent = reResolveSent(fx)
            let q = x.answer(F.object(), at: 10.61)
            t.check(sent && fired(q) == .quit(F.app().identity), "a press (finger still down) on W ▸ S re-resolves, then quits")
        }
        do {
            var x = Session.open()
            toMore(&x)
            let fx = tapClick(&x, sector: 4, at: 10.6)
            let early = fired(fx)
            let q = x.answer(F.object(), at: 10.61)
            t.check(early == nil && reResolveSent(fx) && x.hud?.committed == nil && fired(q) == .quit(F.app().identity),
                    "a tap-click on Quit (touch 70 ms, lifted 20 ms before the down) re-resolves, then quits (D13)")
        }
        do {
            var x = Session.open()
            toMore(&x)
            x.send(.pad(F.one(F.axis(4), 25, id: 7, downAt: 10.5)), at: 10.54)
            let lit = x.hud?.preview?.sector
            let fx = x.send(.leftMouseDown(PadSnapshot(touching: 0, active: [])), at: 10.6)
            let q = x.answer(F.object(), at: 10.61)
            t.check(lit == 4 && reResolveSent(fx) && fired(q) == .quit(F.app().identity),
                    "Quit lit by an eligible finger, the click's frame shows no contact: what is lit fires (D13)")
        }
        do {
            var x = Session.open()
            toMore(&x)
            let fx = HoldReleaseTests.holdRelease(&x, F.axis(4), id: 8, downAt: 10.4, liftAt: 10.8)
            let q = x.answer(F.object(), at: 10.81)
            t.check(fired(fx) == nil && reResolveSent(fx) && fired(q) == .quit(F.app().identity),
                    "a held lift (400 ms) on Quit re-resolves, then quits (D13)")
        }
        do {
            // A pending Quit made by a tap-click fires when the re-resolve matches (the commit no longer re-checks via).
            var x = Session.open()
            toMore(&x)
            x.s.hud?.pending = PendingCommit(id: 99, slot: .quit, level: .two(.more), sector: 4, deadline: 10.75,
                                             via: .tapClick, at: 10.6)
            let fx = x.send(.reResolved(generation: 1, commit: 99, F.object()), at: 10.61)
            t.check(fired(fx) == .quit(F.app().identity), "a pending tap-click Quit fires when the re-resolve matches (D13)")
        }
        // Unchanged guards. The re-resolve identity check: pid, bundle id and launch date must all match.
        for (what, other) in [("pid", AppIdentity(pid: 502, bundleID: "com.apple.TextEdit", launchDate: 1000)),
                              ("bundle id", AppIdentity(pid: 501, bundleID: "com.x.other", launchDate: 1000)),
                              ("launch date", AppIdentity(pid: 501, bundleID: "com.apple.TextEdit", launchDate: 1001))] {
            var x = Session.open()
            toMore(&x)
            tapClick(&x, sector: 4, at: 10.6)
            let fx = x.answer(F.object(identity: other), at: 10.61)
            t.check(fired(fx) == nil && fx.contains(.pulseHub) && x.phase == .l2Ring(.more),
                    "a tap-click Quit whose re-resolve finds another \(what): inert with a hub pulse, More stays")
        }
        do {
            // A re-resolve answer after the 150 ms deadline counts as a timeout: inert.
            var x = Session.open()
            toMore(&x)
            tapClick(&x, sector: 4, at: 10.6)
            let fx = x.answer(F.object(), at: 10.80)
            t.check(fired(fx) == nil, "a tap-click Quit whose re-resolve answers late (200 ms): inert")
        }
        // Eligibility (S7 F3, 16 §4): the opening tap's own fingers, and any contact down before the open, never quit.
        do {
            var x = Session.open()
            toMore(&x)
            let (px, py) = F.pos(F.axis(4), 25)
            let l = LiftedContact(id: 3, xMM: px, yMM: py, downAt: 9.95, liftedAt: 10.58)
            let fx = x.send(.leftMouseDown(PadSnapshot(touching: 0, active: [], lifted: l)), at: 10.6)
            t.check(fired(fx) == nil && !reResolveSent(fx) && fx.contains(.pulseHub) && x.phase == .l2Ring(.more),
                    "a tap-click on Quit by a contact down before the open: inert, no re-resolve")
        }
        do {
            var x = Session.open()
            toMore(&x)
            let fx = press(&x, sector: 4, at: 10.6, id: 3, downAt: 9.95)
            t.check(fired(fx) == nil && !reResolveSent(fx) && fx.contains(.pulseHub),
                    "a press on Quit by a contact resting since before the open: inert, no re-resolve")
        }
        do {
            var x = Session.open()
            toMore(&x)
            // Down since 9.95 (before the open at 10), held on Quit from 10.4 to its lift at 10.8.
            x.send(.pad(F.one(F.axis(4), 25, id: 3, downAt: 9.95)), at: 10.4)
            x.send(.pad(F.one(F.axis(4), 25, id: 3, downAt: 9.95)), at: 10.79)
            let litBefore = x.hud?.preview
            let fx = x.send(.pad(HoldReleaseTests.lift(F.axis(4), 25, id: 3, downAt: 9.95, liftedAt: 10.8)), at: 10.8)
            t.check(litBefore == nil && fired(fx) == nil && !reResolveSent(fx) && x.phase == .l2Ring(.more),
                    "a held lift on Quit by a contact down before the open: lights nothing, commits nothing")
        }
        // Quit exists only at level 2: no click or lift at level 1, on any sector, ever quits.
        do {
            var quits = 0
            for sector in 0..<8 {
                for how in 0..<2 {
                    var x = Session.open()
                    var fx = how == 0 ? tapClick(&x, sector: sector, at: 10.3) : press(&x, sector: sector, at: 10.3)
                    if x.pendingID != nil { fx = x.answer(F.object(), at: 10.31) }
                    if case .quit = fired(fx) { quits += 1 }
                }
            }
            t.check(quits == 0, "no level-1 tap-click or press on any sector fires Quit (11 §4.2)")
        }
        do {
            // Reversible verbs keep the tap-click (owner ruling 11 §13.2) and the release.
            var x = Session.open()
            let fx = tapClick(&x, sector: 4, at: 10.3)
            let h = x.answer(F.object(), at: 10.31)
            var y = Session.open()
            toMore(&y)
            HoldReleaseTests.holdRelease(&y, F.axis(0), id: 8, downAt: 10.4, liftAt: 10.8)
            let rv = y.answer(F.object(), at: 10.81)
            t.check(reResolveSent(fx) && fired(h) == .hide(F.app().identity)
                    && fired(rv) == .revealInFinder(F.app().identity, bundleURL: "/System/Applications/TextEdit.app"),
                    "Hide by tap-click and Reveal by release still fire")
        }
        do {
            var x = Session.open()
            toMore(&x)
            x.click(sector: 4, at: 10.6)
            let before = x.s
            let fx = x.answer(F.object(), at: 10.64)
            let p = Pick.from(before: before, effects: fx, eventTime: 10.64)
            var y = Session.open()
            toMore(&y)
            tapClick(&y, sector: 4, at: 10.6)
            let beforeY = y.s
            let fy = y.answer(F.object(), at: 10.62)
            let py = Pick.from(before: beforeY, effects: fy, eventTime: 10.62)
            t.check(p?.slot == .quit && p?.via == .click && p.map { abs($0.eventTime - 10.6) < 1e-9 } == true
                    && py?.slot == .quit && py?.via == .click,
                    "the Quit pick is logged at the click's time (not the re-resolve's), via click, for a press and a tap-click")
        }
    }

    // MARK: EffectPolicy

    static func dryBlocksEveryVerb(_ t: Checker) {
        t.section("--dry and every debug flag block every verb (EffectPolicy)")
        let id = AppIdentity(pid: 501, bundleID: "com.apple.TextEdit", launchDate: 1000)
        let verbs: [Action] = [.openPin(bundleID: "com.apple.Safari"), .raiseWindow(app: id, window: F.win(11, "One")),
                               .hide(id), .quit(id), .revealInFinder(id, bundleURL: "/System/Applications/TextEdit.app")]
        let none = DebugFlags()
        let flagSets = [DebugFlags(neverAck: true), DebugFlags(noCloseTimers: true), DebugFlags(neverAck: true, noCloseTimers: true)]
        t.check(verbs.allSatisfy { !EffectPolicy.executes($0, dry: true) && EffectPolicy.drops(.fire($0), flags: none, dry: true) },
                "--dry: openPin, raise window, hide, quit and reveal are all dropped")
        t.check(verbs.allSatisfy { a in flagSets.allSatisfy { EffectPolicy.drops(.fire(a), flags: $0, dry: false) } },
                "any debug flag, even without --dry: every verb dropped")
        t.check(verbs.allSatisfy { EffectPolicy.executes($0, dry: false) && !EffectPolicy.drops(.fire($0), flags: none, dry: false) },
                "a plain run (no --dry, no debug flag) executes the five verbs 12 §4 assigns")
        t.check([Effect.resolve(generation: 1), .reResolve(generation: 1, commit: 1)].allSatisfy { e in
                    !EffectPolicy.drops(e, flags: none, dry: true) && flagSets.allSatisfy { !EffectPolicy.drops(e, flags: $0, dry: true) } },
                "--dry still resolves and re-resolves (read-only), so the object slots behave as in a real run")
        t.check(ObjectVerb(.openPin(bundleID: "x")) == nil && ObjectVerb(.quit(id)) == .quit && ObjectVerb(.hide(id)) == .hide
                && ObjectVerb(.revealInFinder(id, bundleURL: "/x")) == .reveal
                && ObjectVerb(.raiseWindow(app: id, window: F.win(1, "a"))) == .raiseWindow,
                "the object verbs are exactly raise window, hide, quit and reveal")
    }

    // MARK: VerbRules (moved from r17probe's QuitGuard)

    static func verbRules(_ t: Checker) {
        t.section("verb guard (VerbRules): own process, relaunch, Finder, terminals, parent chain")
        let env = GuardEnvironment(ownPID: own, ancestorPIDs: [900, 800, 1], ancestorBundleIDs: ["com.example.Host"],
                                   terminalBundleIDs: ["com.example.Term"])
        func r(_ v: ObjectVerb, _ a: AppFacts?, id: AppIdentity? = nil, instances: Int = 1) -> String? {
            VerbRules.refusal(v, identity: id ?? a?.identity ?? AppIdentity(pid: 501, bundleID: nil, launchDate: nil),
                              target: a, instances: instances, env: env)
        }
        let te = app()
        t.check(ObjectVerb.allCases.allSatisfy { r($0, te) == nil }, "TextEdit: raise, hide, quit and reveal allowed")
        let finder = app(200, "com.apple.finder", name: "Finder")
        t.check(r(.quit, finder) != nil && r(.hide, finder) == nil && r(.reveal, finder) == nil, "Finder: never quit; hide and reveal allowed")
        let keep = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.microsoft.VSCode", "com.apple.dt.Xcode",
                    "dev.zed.Zed", "com.apple.dock", "com.apple.systemuiserver"]
        t.check(keep.allSatisfy { r(.quit, app(600, $0, name: "x")) != nil }, "terminals, editors and system UI are never quit")
        t.check(r(.quit, app(601, "com.example.Term", name: "Term")) != nil && r(.hide, app(601, "com.example.Term", name: "Term")) == nil,
                "the terminal this process runs in (environment) is never quit")
        t.check(r(.quit, app(900, "com.example.Shell", name: "Shell")) != nil && r(.quit, app(602, "com.example.Host", name: "Host")) != nil,
                "a process in the parent chain, or the app it was started from, is never quit")
        t.check(ObjectVerb.allCases.allSatisfy { r($0, app(own, "com.example.tacquin", name: "tacquin")) != nil },
                "this process: every verb refused")
        t.check(ObjectVerb.allCases.allSatisfy { r($0, app(1, "com.apple.launchd", name: "launchd")) != nil && r($0, app(0, "k", name: "k")) != nil },
                "pid 0 or 1: every verb refused")
        t.check(ObjectVerb.allCases.allSatisfy { r($0, nil) != nil && r($0, app(terminated: true)) != nil },
                "gone or terminated: every verb refused")
        let relaunched = app(launch: 2000), otherBundle = app(501, "com.example.Other")
        t.check(ObjectVerb.allCases.allSatisfy { r($0, relaunched, id: te.identity) != nil && r($0, otherBundle, id: te.identity) != nil },
                "relaunched (launch date differs) or another app at that pid: every verb refused (12 §1)")
        t.check(VerbRules.sameApp(AppIdentity(pid: 5, bundleID: "a", launchDate: nil), app(5, "a", launch: nil))
                && !VerbRules.sameApp(AppIdentity(pid: 5, bundleID: "a", launchDate: nil), app(5, "a", launch: 7))
                && VerbRules.sameApp(AppIdentity(pid: 5, bundleID: "a", launchDate: 7.0004), app(5, "a", launch: 7)),
                "same app: same pid and bundle id, launch dates both missing or within 1 ms")
        t.check(ObjectVerb.allCases.allSatisfy { r($0, app(regular: false)) != nil }, "a non-regular process: every verb refused")
        t.check(r(.quit, te, instances: 2) != nil && r(.hide, te, instances: 2) == nil && r(.quit, app(501, nil)) != nil,
                "quit refuses an ambiguous bundle (two instances) and an app with no bundle id")
        let envIDs = VerbRules.terminalBundleIDs(environment: ["TERM_PROGRAM": "iTerm.app", "__CFBundleIdentifier": "com.apple.Terminal"])
        t.check(envIDs == ["com.googlecode.iterm2", "com.apple.Terminal"]
                && VerbRules.terminalBundleIDs(environment: ["TERM_PROGRAM": "unknown", "__CFBundleIdentifier": ""]).isEmpty,
                "the terminal is read from TERM_PROGRAM and __CFBundleIdentifier")
        t.check(VerbRules.neverQuit.contains("com.apple.finder") && VerbRules.neverQuit.count >= 23 && VerbRules.neverQuit.contains("com.jetbrains.intellij"),
                "the never-quit list keeps r17probe's 23 ids and adds more editors and IDEs")
    }

    // MARK: labels

    static func labels(_ t: Checker) {
        t.section("ring labels (minimal): window titles on N ▸, hub captions")
        var x = Session.open()
        x.click(sector: 0, at: 10.3)
        x.answer(F.object(), at: 10.31)
        let m = RingModel.make(x.s, pinNames: PrototypeTests.names())
        t.check(m?.slots.prefix(3).map(\.title) == ["One", "Two", "Three"] && m?.slots[3].title == "Window 4"
                && m?.slots[3].liveness == .dimmed && m?.caption == "Windows",
                "N ▸ slots show window titles in creation order; slots past the list are dimmed in place")
        let untitled = F.object(windows: [F.win(1, ""), F.win(2, "Two")])
        var y = Session.open(object: untitled)
        y.click(sector: 0, at: 10.3)
        y.answer(untitled, at: 10.31)
        t.check(RingModel.make(y.s, pinNames: [])?.slots[0].title == "Window 1", "an untitled window reads 'Window k'")
        let many = (1...11).map { F.win(UInt32($0), "W\($0)", x: Double($0)) }
        let big = ObjectSnapshot(noun: .window, app: F.app(), window: many[0], windows: many, windowTotal: 11)
        var z = Session.open(object: big)
        z.click(sector: 0, at: 10.3)
        z.answer(big, at: 10.31)
        t.check(RingModel.make(z.s, pinNames: [])?.caption == "8 of 11", "more windows than slots: the hub reads '8 of 11' (11 §4.3)")
        let o = Session.open()
        t.check(RingModel.make(o.s, pinNames: [])?.caption == "TextEdit", "at level 1 the hub names the app under the cursor")
        var w = Session.open()
        w.click(sector: 6, at: 10.3)
        w.answer(F.object(), at: 10.31)
        let more = RingModel.make(w.s, pinNames: [])
        t.check(more?.slots[4].title == "Quit" && more?.slots[0].title == "Reveal" && more?.caption == "More",
                "W ▸: Quit at S, Reveal at N")
        // CHANGED by D13: a finger held 300 ms on Quit now shows the "fires on release" cue (a lift there quits), as on
        // Reveal. It used to show none (D12: a lift never fired Quit).
        w.send(.pad(F.one(F.axis(4), 25, id: 3, downAt: 10.4)), at: 10.44)
        w.send(.pad(F.one(F.axis(4), 25, id: 3, downAt: 10.4)), at: 10.70)
        let q = RingModel.make(w.s, pinNames: [])
        var v = w
        v.send(.pad(F.one(F.axis(0), 25, id: 4, downAt: 10.75)), at: 10.79)
        v.send(.pad(F.one(F.axis(0), 25, id: 4, downAt: 10.75)), at: 11.05)
        let rv = RingModel.make(v.s, pinNames: [])
        t.check(q?.slots[4].lit == true && q?.slots[4].armed == true && w.s.hud?.preview?.held == true
                && rv?.slots[0].lit == true && rv?.slots[0].armed == true,
                "held on Quit: lit with the release cue (a lift quits, D13); held on Reveal: the cue shows")
    }
}

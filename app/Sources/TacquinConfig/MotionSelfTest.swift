// The `--selftest` checks of how the page moves (Motion.swift): on a clock of their own, and off everywhere else in the run. What is checked
// is what the page may rely on: frames that are final at once, moves that go on from where a thing is seen, and nothing moving for the
// keyboard or with Reduce Motion. How it looks on a screen is not (`--render` draws a few moments of it).
import AppKit
import ConfigCore
import ShellCore

extension SelfTest {
    /// Motion on, answering the pointer, with a clock that only `body` moves.
    func moving(_ body: @MainActor (Clock) -> Void) {
        let kept = (Motion.byPointer, Motion.reduced, Motion.now), clock = Clock()
        (Motion.on, Motion.byPointer, Motion.reduced, Motion.now) = (true, { true }, { false }, { clock.now })
        body(clock)
        Motion.on = false
        (Motion.byPointer, Motion.reduced, Motion.now) = kept
    }
    final class Clock { var now = 100.0 }

    private func near(_ a: CGRect, _ b: CGRect, _ by: Double = 0.01) -> Bool { a.offset(to: b).max() < by && b.offset(to: a).max() < by }
    private func shown(_ c: Controller) -> [Orb] { Array(c.simple.ring.orbs.prefix(c.simple.ring.count)) }
    private func moves(_ v: NSView, _ key: String = "tacquin") -> CAAnimation? { v.layer?.animation(forKey: key) }
    private func still(_ c: Controller) -> Bool {
        c.simple.ring.orbs.allSatisfy { moves($0) == nil && moves($0, "born") == nil && $0.seen.frame == $0.frame } && moves(c.simple.menuRows.glow) == nil && c.simple.ring.ghosts.layer?.sublayers?.isEmpty != false
    }
    /// Where the items must be: as a page that never moves has them.
    private func final(_ c: Controller) -> Bool {
        let d = make("motion-twin-\(checks.count)", disk(c)), kept = Motion.on
        Motion.on = false
        d.window.setContentSize(c.window.contentLayoutRect.size == .zero ? SimplePage.size : c.simple.view.frame.size)
        if e(c).place == .dial { press(d.simple.dialRow) } else { rows(d).first { $0.key == e(c).place.menu }.map(press); e(c).place.steps.forEach { open(d, $0) } }
        d.window.contentView?.layoutSubtreeIfNeeded()
        Motion.on = kept
        return shown(c).map(\.frame) == shown(d).map(\.frame) && titles(c) == titles(d) && !shown(c).isEmpty
    }

    func motion() {
        // The one function all of it runs on.
        let from = Offset(80, -40, 10), path = (0...60).map { Motion.spring(from, .zero, Double($0) / 100).left }
        check(path[0] == from && path.last == .zero && zip(path, path.dropFirst()).allSatisfy { abs($1.x) <= abs($0.x) && abs($1.y) <= abs($0.y) } && path.allSatisfy { $0.x >= 0 && $0.y <= 0 }, "motion", "a move starts where it is, only ever gets nearer, never swings past, and ends")
        check(abs(Motion.spring(from, .zero, 0.26).left.x) < 80 * 0.03 && abs(Motion.spring(from, .zero, Motion.settle - 0.001).left.x) < 0.2, "motion", "nearly there in about a quarter of a second, and nothing left to see at its end")
        check([Motion.touch, Motion.enter, Motion.leave, Motion.back, Motion.wait + Motion.enter].allSatisfy { $0 < 0.3 } && Motion.pressed == 0.97 && Motion.small >= 0.95, "motion", "everything else is under a third of a second")

        moving { t in
            let c = make("motion", Self.four), s = c.simple
            check(still(c), "motion", "nothing moves when the window opens")
            orb(c, 1)
            check(still(c) && moves(s.form, kCATransition) != nil, "motion", "choosing an item moves nothing; the right side fades to its question")
            s.form.layer?.removeAllAnimations()
            orb(c, 0)
            check(moves(s.form, kCATransition) == nil, "motion", "the same question about another item: no fade")

            // One place on, stopped halfway by Undo, and to its end.
            let before = shown(c).map(\.frame)
            press(s.rightButton)
            let a = shown(c)
            check(final(c) && nodes(c).map(\.id) == ["b", "a", "c", "d"] && a.map(\.frame) == before, "motion", "an item moved: everything is in its place at once, on screen and in the file")
            check(near(a[1].seen.frame, before[0]) && near(a[0].seen.frame, before[1]) && moves(a[0]) != nil && moves(a[1]) != nil && moves(a[2]) == nil && moves(a[3]) == nil, "motion",
                  "it is seen leaving the place it had, and so is the one it changes places with; the others stay")
            let values = (moves(a[1]) as? CAKeyframeAnimation)?.values?.compactMap { ($0 as? NSValue)?.caTransform3DValue } ?? []
            let first = values.first.map { CGRect(origin: a[1].frame.origin, size: a[1].frame.size).applying(CGAffineTransform(translationX: $0.m41, y: $0.m42)) }
            check(first.map { near($0, before[0], 1) } == true && values.last.map(CATransform3DIsIdentity) == true && a[1].layer.map { CATransform3DIsIdentity($0.transform) && $0.opacity == 1 } == true, "motion",
                  "what Core Animation is given runs from there to nothing; the layer itself never changes")
            t.now += 0.07
            let mid = a[1].seen, other = a[0].seen
            check(!near(mid.frame, before[0], 5) && !near(mid.frame, before[1], 5), "motion", "a moment later it is between the two")
            press(s.undoButton)
            let b = shown(c)
            check(nodes(c).map(\.id) == ["a", "b", "c", "d"] && near(b[0].seen.frame, mid.frame) && near(b[1].seen.frame, other.frame) && (b[0].seen.speed - mid.speed).max() < 0.01 && mid.speed.max() > 10, "motion",
                  "Undo in the middle of it: each goes on from where it is seen, with the speed it has")
            t.now += 0.05
            press(s.redoButton)
            t.now += 0.03
            orb(c, 1)
            press(s.rightButton)
            check(shown(c).map(\.frame) == before && final(c), "motion", "changed twice more on the way: the places are those of the last change")
            t.now += 1
            check(shown(c).allSatisfy { $0.seen.frame == $0.frame }, "motion", "and that is where all of it ends")

            // A click in the middle of a move means what is in that place now.
            orb(c, 3)
            press(s.leftButton)
            let want = titles(c)
            orb(c, 0)
            check(e(c).selected == 0 && s.ring.orbs[0].item?.title == want[0] && s.ring.orbs[0].chosen, "motion", "a click never waits for a move")

            // Added, removed.
            t.now += 1
            press(s.addButton)
            let n = shown(c)
            check(n.count == 5 && final(c) && n[1].seen.born == t.now && moves(n[1], "born") != nil && n[1].seen.frame.width < n[1].frame.width && n[1].seen.frame.width >= 0.95 * n[1].frame.width - 0.01 && moves(n[2]) != nil && moves(n[2], "born") == nil,
                  "motion", "an item added fades in where it belongs, hardly smaller; the others make room")
            t.now += 0.05
            orb(c, 0)
            press(s.rightButton)
            check(shown(c)[0].seen.born == t.now - 0.05 && moves(shown(c)[1], "born") == nil, "motion", "moved while it fades in, it goes on fading where it is now")
            t.now += 1
            press(s.removeButton)
            check(s.ring.count == 4 && s.ring.ghosts.layer?.sublayers?.count == 1 && s.ring.ghosts.layer?.sublayers?.first?.opacity == 0 && s.ring.orbs[4].isHidden && still4(c), "motion", "one removed fades out behind the others, and is gone for clicks at once")
            s.ring.ghosts.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }

            // Into a folder and back; another menu.
            t.now += 1
            let folder = (0..<s.ring.count).first { s.ring.orbs[$0].item?.opens == true } ?? 0
            orb(c, folder)
            let opener = s.ring.orbs[folder].frame
            orb(c, folder, clicks: 2)
            check(e(c).place.steps == [folder] && final(c) && shown(c).allSatisfy { abs($0.seen.frame.midX - opener.midX) < 0.1 && abs($0.seen.frame.midY - opener.midY) < 0.1 && $0.seen.frame.width > 0.6 * opener.width }, "motion", "a folder opens out of the item clicked")
            t.now += 1
            press(s.backButton)
            check(e(c).place.steps.isEmpty && s.ring.ghosts.layer?.sublayers?.count == 3 && s.ring.ghosts.layer?.sublayers?.allSatisfy { abs($0.frame.midX - opener.midX) < 0.1 && abs($0.frame.midY - opener.midY) < 0.1 } == true, "motion", "and Back closes it into that item")
            s.ring.ghosts.layer?.sublayers?.forEach { $0.removeFromSuperlayer() }

            // The keyboard: nothing moves, and what was moving is there.
            press(s.addButton)
            Motion.byPointer = { false }
            c.undoChange(nil)
            check(still(c) && final(c) && moves(s.status, "say") == nil, "motion", "from the keyboard nothing moves, and a move under way is done")
            s.form.layer?.removeAllAnimations()
            choose(c, s.choicePopup, "Quit this app")
            check(refused(c) && moves(s.status, "nudge") == nil && moves(s.status, "say") == nil && moves(s.form, kCATransition) == nil, "motion", "a refusal just says so")
        }

        moving { t in
            let c = make("motion-menus", perApp), s = c.simple, list = s.menuRows
            @MainActor func place(_ r: CGRect) -> CGRect { list.convert(r, to: s.view) }
            let top = place(list.glow.frame)
            press(rows(c)[2])
            let middle = CGPoint(x: s.ring.bounds.midX, y: s.ring.bounds.midY)
            check(final(c) && shown(c).allSatisfy { abs($0.seen.frame.midX - middle.x) < 0.1 && abs($0.seen.frame.midY - middle.y) < 0.1 && $0.seen.frame.width > 0.6 * $0.frame.width && $0.seen.born == t.now }, "motion", "another menu opens out of the middle")
            check(list.glow.frame == rows(c)[2].frame && near(place(list.glow.seen.frame), top) && moves(list.glow) != nil, "motion", "the light under the chosen menu slides over from the one before")
            t.now += 0.06
            let on = place(list.glow.seen.frame)
            choose(c, s.addMenu, "My Notes")
            check(near(place(list.glow.seen.frame), on, 0.5) && list.glow.frame == rows(c).first { $0.chosen }?.frame, "motion", "with a menu added meanwhile it goes on from where it is seen", "\(place(list.glow.seen.frame)) \(on)")
            t.now += 1
            press(s.dialRow)
            check(list.glow.isHidden && final(c), "motion", "on the dial no menu is lit")
            t.now += 1
            orb(c, 2)
            let spot = s.ring.orbs[2].frame
            press(s.openButton)
            check(e(c).fromDial && shown(c).allSatisfy { abs($0.seen.frame.midX - spot.midX) < 0.1 }, "motion", "a menu on the dial opens out of its place there")
            t.now += 1
            press(s.backButton)
            check(e(c).place == .dial && s.ring.ghosts.layer?.sublayers?.isEmpty == false, "motion", "and goes back into it")
            t.now += 1
            choose(c, s.dialPopup, "Everywhere else")
            check(final(c) && near(s.ring.orbs[0].seen.frame, s.ring.orbs[2].frame) && near(s.ring.orbs[2].seen.frame, s.ring.orbs[0].frame), "motion", "two menus that swap change places in sight")
        }

        moving { t in
            let c = make("motion-reduced", Self.four), s = c.simple
            Motion.reduced = { true }
            @MainActor func unmoved() -> Bool { s.ring.orbs.allSatisfy { self.moves($0) == nil && $0.seen.frame == $0.frame } && self.moves(s.menuRows.glow) == nil && self.moves(s.status, "nudge") == nil }
            orb(c, 0)
            press(s.rightButton)
            check(unmoved() && moves(s.ring.orbs[1], "born") != nil && moves(s.ring.orbs[2], "born") == nil, "Reduce Motion", "an item moved fades in at its new place; nothing travels")
            open(c, 3)
            check(unmoved() && shown(c).allSatisfy { moves($0, "born") != nil }, "Reduce Motion", "a folder fades in")
            press(s.backButton)
            check(unmoved() && s.ring.ghosts.layer?.sublayers?.isEmpty != false, "Reduce Motion", "and out, with nothing left behind that moves")
            choose(c, s.choicePopup, "Nothing")
            choose(c, s.choicePopup, "Quit this app")
            check(refused(c) && unmoved() && moves(s.status, "say") != nil, "Reduce Motion", "a refusal fades in without its nudge")
            s.addButton.layer?.removeAllAnimations()
            (s.addButton as? PressButton)?.press(true)
            check(moves(s.addButton, "press") == nil, "Reduce Motion", "a button does not give")
            t.now += 1
        }

        moving { t in
            let c = make("motion-words", Self.four), s = c.simple
            orb(c, 0)
            choose(c, s.choicePopup, "Quit this app")
            check(refused(c) && moves(s.status, "nudge") != nil && moves(s.status, "say") != nil, "motion", "a refusal nudges once")
            orb(c, 0)
            check(moves(s.status, "nudge") == nil, "motion", "and no more")
            choose(c, s.choicePopup, "Go back")
            @MainActor func start() -> Double? { ((moves(s.status, "say") as? CAKeyframeAnimation)?.values?.first as? NSNumber)?.doubleValue }
            check(said(c) == "Saved" && start() == 0 && moves(s.status, "nudge") == nil, "motion", "“Saved” fades in, and out")
            t.now += 1
            choose(c, s.optionPopup, "Show the app I just hid")
            check(start() == 1, "motion", "saved again meanwhile, it stays and does not blink")
            orb(c, 0)
            choose(c, s.choicePopup, "Quit this app")
            check(moves(s.status, "say") is CABasicAnimation && s.status.layer?.opacity == 1, "motion", "a refusal after it is there to stay")

            // Press and hover.
            let o = s.ring.orbs[0], b = s.addButton as? PressButton
            for v in [o, b, rows(c)[0], s.dialRow] as [PressButton?] {
                v?.press(true)
                let down = v?.layer?.animation(forKey: "press") as? CABasicAnimation
                let held = down?.isRemovedOnCompletion == false && abs((down?.toValue as? NSValue)?.caTransform3DValue.m11 ?? 0) - 0.97 < 1e-9 && v?.isDown == true
                v?.press(false)
                let up = v?.layer?.animation(forKey: "press") as? CABasicAnimation
                check(held && up?.isRemovedOnCompletion == true && (up?.toValue as? NSValue).map { CATransform3DIsIdentity($0.caTransform3DValue) } == true && v?.isDown == false, "motion", "\(v?.title.isEmpty == false ? v!.title : "an item") gives while it is pressed, and comes back")
            }
            let sharp = c.window.backingScaleFactor
            check(o.layer?.contentsScale == sharp && s.status.layer?.contentsScale == sharp && s.form.layer != nil, "motion", "the text in the layers that move is drawn at the screen's own sharpness", "\(String(describing: o.layer?.contentsScale)) \(sharp)")
        }
        check(!Motion.on, "motion", "off again for the rest of the run")
    }

    /// The four that are left are the orbs in use, each in its place.
    private func still4(_ c: Controller) -> Bool { shown(c).allSatisfy { !$0.isHidden && $0.item != nil } && final(c) }

    // MARK: --render

    /// Moments of a few moves, side by side: the orbs where `seen` says they are, at 0, 40, 80, 130, 200 and 450 ms.
    func film(_ apps: [InstalledApp], write: @MainActor (NSImage, String) -> Void) {
        moving { t in
            let c = make("film", perApp, apps: apps), s = c.simple, smooth: (Double) -> Double = { x in let y = min(1, x); return y * y * (3 - 2 * y) }, times = [0.0, 0.04, 0.08, 0.13, 0.2, 0.45]
            @MainActor func strip(_ name: String) {
                let start = t.now, size = s.ring.bounds.size, ring = s.ring
                let ghosts = ring.ghosts.layer?.sublayers ?? []
                write(NSImage(size: NSSize(width: size.width * CGFloat(times.count), height: size.height), flipped: false) { all in
                    NSColor(white: 0.12, alpha: 1).setFill()
                    all.fill()
                    for (k, ms) in times.enumerated() {
                        let x = CGFloat(k) * size.width
                        func put(_ picture: CGImage?, _ r: CGRect, _ alpha: Double) {
                            guard let picture else { return }
                            NSImage(cgImage: picture, size: r.size).draw(in: r.offsetBy(dx: x, dy: 0), from: .zero, operation: .sourceOver, fraction: min(1, max(0, alpha)))
                        }
                        MainActor.assumeIsolated {
                            for g in ghosts {
                                let end = g.frame, v = (g.animation(forKey: "tacquin") as? CAKeyframeAnimation)?.values?.compactMap { ($0 as? NSValue)?.caTransform3DValue } ?? [], m = v.isEmpty ? CATransform3DIdentity : v[Int(Double(v.count - 1) * ms / Motion.settle)]
                                // A plain layer turns about its middle.
                                put(g.contents.map { $0 as! CGImage }, end.scaled(m.m11).offsetBy(dx: m.m41, dy: m.m42), ghosts.count > 1 ? 1 - smooth(ms / Motion.back) : pow(1 - min(1, ms / Motion.leave), 4))
                            }
                            t.now = start + ms
                            for o in ring.orbs.prefix(ring.count) { put(o.portrait, o.seen.frame, o.seen.born.map { 1 - pow(1 - min(1, max(0, t.now - $0) / Motion.enter), 4) } ?? 1) }
                            t.now = start
                        }
                    }
                    return true
                }, name)
                ghosts.forEach { $0.removeFromSuperlayer() }
            }
            press(rows(c)[2])
            strip("26-motion-a-menu-opens")
            t.now += 1
            open(c, 0)
            strip("27-motion-a-folder-opens")
            t.now += 1
            press(s.backButton)
            strip("28-motion-back")
            t.now += 1
            orb(c, 1)
            press(s.addButton)
            strip("29-motion-an-item-added")
            t.now += 1
            press(s.removeButton)
            strip("30-motion-an-item-removed")
            t.now += 1
            press(s.dialRow)
            t.now += 1
            orb(c, 0)
            choose(c, s.dialPopup, "The open app's commands")
            strip("31-motion-two-menus-swap")
            t.now += 0.08
            press(s.undoButton)
            strip("32-motion-undone-halfway")
        }
    }
}

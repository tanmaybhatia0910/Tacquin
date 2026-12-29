// HUD motion — the metaball split (owner, 2026-11-16). On open, one orb at the centre splits into the ring: the dots
// travel out from under it with a slight overshoot (dots fused at rest go out as one orb, then split in two), held to the shrinking orb and to their neighbours by goo necks
// that stretch and pinch off; the fused necks of the rest shape stay. On a descend or step back, the new ring splits
// out of the dot that was picked. Both themes draw it (an animated InkPlates). Input is live throughout: the split
// only changes geometry, never the model. Reduce Motion: no split.
// Close: the same split run backwards into the lit dot (the one fired) or the centre, with a slight outward
// anticipation from the overshoot, then the orb fades. The panel stays up only for the close; a new open cancels it.
import AppKit
import QuartzCore
import ShellCore

extension InkPlates {
    /// The ring `rest` for N, at split progress t (0 = one orb at `origin`, 1 = rest).
    static func split(_ rest: InkPlates, n: Int, from origin: CGPoint, t: CGFloat) -> InkPlates {
        let r = Ink.dotR
        func back(_ x: CGFloat) -> CGFloat { let u = x - 1; return 1 + 2 * u * u * u + u * u }   // ease-out, ~4% overshoot
        func out(_ x: CGFloat) -> CGFloat { 1 - pow(1 - x, 3) }
        func lerp(_ a: CGPoint, _ b: CGPoint, _ f: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f) }
        let (pairs, s) = fusion(n)
        // Dots joined by a rest neck travel as one orb to the middle of their group in the first half, then split
        // apart along the neck. A group centred on the origin (N = 2, 4, 8: the whole ring) and a lone dot go straight.
        var root = Array(0..<n)
        func find(_ i: Int) -> Int { var i = i; while root[i] != i { i = root[i] }; return i }
        for (a, b) in pairs { root[find(a)] = find(b) }
        let groups = Dictionary(grouping: 0..<n, by: find)
        let c = (0..<n).map { k -> CGPoint in
            let group = groups[find(k)]!, end = rest.centres[k]
            let mid = CGPoint(x: group.map { rest.centres[$0].x }.reduce(0, +) / CGFloat(group.count),
                              y: group.map { rest.centres[$0].y }.reduce(0, +) / CGFloat(group.count))
            guard group.count > 1, hypot(mid.x - origin.x, mid.y - origin.y) > 1 else { return lerp(origin, end, back(t)) }
            return t < 0.5 ? lerp(origin, mid, out(t / 0.5)) : lerp(mid, end, back((t - 0.5) / 0.5))
        }
        var necks = pairs.compactMap { neck(c[$0.0], c[$0.1], s: s * Ink.S) }
        // Temporary goo between neighbours that the rest shape does not fuse: thins as t grows, gone by t = 1.
        let fused = Set(pairs.map { [min($0.0, $0.1), max($0.0, $0.1)] })
        for k in 0..<n where n > 2 {
            let pair = [min(k, (k + 1) % n), max(k, (k + 1) % n)]
            if !fused.contains(pair), let p = neck(c[pair[0]], c[pair[1]], s: 0.6 * r * (1 - t) * (1 - t)) { necks.append(p) }
        }
        // The orb they leave: shrinks to nothing, with a neck to each dot until it pinches.
        let orb = r * max(0, 1 - 2 * t)                                             // gone by mid-split, never a stray drop
        guard orb > 1 else { return InkPlates(centres: c, necks: necks, blobs: []) }
        let bridges = c.compactMap { neck(origin, $0, s: 0.9 * r, r1: orb, r2: r) }
        // Once every bridge has pinched, the orb goes too (no lone drop), unless the dots still sit on top of it.
        let covered = c.contains { hypot($0.x - origin.x, $0.y - origin.y) + orb < r }
        guard !bridges.isEmpty || covered else { return InkPlates(centres: c, necks: necks, blobs: []) }
        return InkPlates(centres: c, necks: necks + bridges, blobs: [(origin, orb)])
    }
}

extension InkRingView {
    /// Split progress 0…1, or nil at rest.
    var splitT: CGFloat? { splitRaw.map { closing == nil ? $0 : 1 - $0 } }

    /// Time through the running split or close, 0…1.
    var splitRaw: CGFloat? {
        split.map {
            CGFloat(min(1, max(0, (CACurrentMediaTime() - $0.start) / (closing == nil ? Ink.splitDuration : Ink.closeDuration))))
        }
    }

    /// Labels and icons stay hidden until fused pairs have mostly parted (t 0.65), then fade in (NSImage ignores the context alpha).
    var labelAlpha: CGFloat { splitT.map { max(0, ($0 - 0.65) / 0.35) } ?? 1 }

    func splitPlate(_ rest: InkPlates, n: Int) -> InkPlates? {
        guard let s = split, let t = splitT else { return nil }
        return InkPlates.split(rest, n: n, from: s.origin, t: t)
    }

    func startSplit(from origin: CGPoint) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        split = (origin, CACurrentMediaTime())
        startLink()
    }

    /// Plays the close, then calls `done`. False (nothing started) under Reduce Motion or when nothing is on screen.
    func startClose(then done: @escaping () -> Void) -> Bool {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, window?.isVisible == true, let m = model,
              let rest = plates[m.slots.count] else { return false }
        let lit = m.slots.first { $0.lit }?.sector
        stopSplit()
        closing = done
        let start = CACurrentMediaTime()
        split = (lit.map { rest.centres[$0] } ?? Ink.C, start)
        startLink()
        // Backstop: the display link pauses when the display sleeps; finish this close anyway (not a newer one).
        DispatchQueue.main.asyncAfter(deadline: .now() + Ink.closeDuration + 0.1) { [weak self] in
            guard let self, let done = self.closing, self.split?.start == start else { return }
            self.stopSplit(); done()
        }
        return true
    }

    func startLink() {
        if splitLink == nil {
            let link = displayLink(target: self, selector: #selector(splitTick))
            link.add(to: .main, forMode: .common)
            splitLink = link
        }
        needsDisplay = true
    }

    /// Ends any split or close at once, without calling the close's `done`.
    func stopSplit() {
        splitLink?.invalidate()
        splitLink = nil
        split = nil
        closing = nil
        window?.alphaValue = 1
        trailPts.removeAll(); inkLast = nil
        attached = nil; absFrom = []; absTo = []
    }

    @objc func splitTick() {
        let raw = splitRaw ?? 1
        if let done = closing {
            window?.alphaValue = min(1, (1 - raw) / 0.35)                          // the merged orb fades at the end
            if raw >= 1 { stopSplit(); done(); return }                            // hidden now: a redraw would restart the link
        } else if split != nil, raw >= 1 { split = nil }
        if split == nil, growP >= 1, trailPts.isEmpty, popP >= 1, absP >= 1, dialP >= 1 { splitLink?.invalidate(); splitLink = nil }   // idle
        needsDisplay = true
    }

    /// Called with each new model: appends the stroke's new points, timed, so the trail can thin away after them.
    func noteInk(_ ink: [Point]?) {
        guard let ink, let last = ink.last else { inkLast = nil; return }        // stroke over: what is drawn ages out
        // New points follow the last one seen (the stroke drops its oldest once full, so counts cannot tell).
        let seen = inkLast.flatMap { ink.lastIndex(of: $0) }
        if seen == nil { trailPts.removeAll() }                                     // a new stroke starts clean
        let now = CACurrentMediaTime()
        for p in ink[(seen.map { $0 + 1 } ?? 0)...] { trailPts.append((p, now)) }
        inkLast = last
        trailPts.removeAll { now - $0.t > Ink.trailLife }
        if !trailPts.isEmpty { startLink() }
    }

    /// Cursor pop progress 0…1 (1 = settled, or no finger).
    var popP: CGFloat { fingerBorn.map { CGFloat(min(1, max(0, (CACurrentMediaTime() - $0) / Ink.popDuration))) } ?? 1 }

    /// Called before the model changes: the finger dot appearing starts its pop.
    func noteFinger(_ next: RingModel?) {
        if next?.dotOnPad == nil { fingerBorn = nil; setAttached(nil, n: absTo.count); return }
        guard model?.dotOnPad == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        fingerBorn = CACurrentMediaTime()
        startLink()
    }

    /// The cursor drop at the finger `f` (no lag: `at` is `f`): popping in with a ~10% overshoot, with a goo neck to
    /// each dot near enough (pinching off as it pulls away, as in the owner's sketch). The dot it is inside holds it and
    /// swells. Display only: selection follows the finger.
    func cursorParts(_ f: CGPoint, _ plate: InkPlates) -> (parts: [CGPath], at: CGPoint) {
        let n = plate.centres.count
        func R(_ k: Int) -> CGFloat { Ink.dotR * dotScale(k) }
        func dist(_ k: Int) -> CGFloat { hypot(f.x - plate.centres[k].x, f.y - plate.centres[k].y) }
        // The swell itself is the hysteresis: a held drop leaves at the swollen edge, so the boundary never flickers.
        setAttached((0..<n).filter { dist($0) < R($0) }.min { dist($0) / R($0) < dist($1) / R($1) }, n: n)
        let u = popP - 1, rf = Ink.cursorR * (1 + 2.70158 * u * u * u + 1.70158 * u * u)
        guard rf > 0.3 else { return ([], f) }
        var parts: [CGPath] = [CGPath(ellipseIn: Self.disc(f, rf), transform: nil)]
        for (k, c) in plate.centres.enumerated() {
            // A wide fillet on a drop that overlaps the dot reads as pinched; narrower ones still join it then.
            let s = Ink.cursorNeck, overlaps = dist(k) < R(k) + rf
            if let p = InkPlates.neck(c, f, s: s, r1: R(k), r2: rf)
                ?? (overlaps ? InkPlates.neck(c, f, s: s * 0.35, r1: R(k), r2: rf) ?? InkPlates.neck(c, f, s: s * 0.12, r1: R(k), r2: rf) : nil) {
                parts.append(p)
            }
        }
        return (parts, f)
    }

    /// Dot k's drawn scale: hover (+12%) plus a swallowed drop's swell.
    func dotScale(_ k: Int) -> CGFloat { 1 + 0.12 * growth(k) + Ink.absorbVol * absorb(k) }

    /// Swell progress 0…1, and dot k's swell now: a damped spring, so it wobbles like jelly as it fills and empties.
    var absP: CGFloat { CGFloat(min(1, max(0, (CACurrentMediaTime() - absStart) / Ink.absorbDuration))) }
    func absorb(_ k: Int) -> CGFloat {
        guard k < absTo.count, k < absFrom.count else { return 0 }
        let p = absP, e = p >= 1 ? 1 : 1 - exp(-6 * p) * cos(9 * p)
        return absFrom[k] + (absTo[k] - absFrom[k]) * e
    }

    /// Which dot holds the drop: it swells, the one let go settles back, each from where it is now.
    func setAttached(_ k: Int?, n: Int) {
        guard k != attached || absTo.count != n else { return }
        attached = k
        let target = (0..<n).map { $0 == k ? CGFloat(1) : 0 }
        if absTo.count != n { absFrom = Array(repeating: 0, count: n); absTo = absFrom }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { absFrom = target; absTo = target; return }
        absFrom = (0..<n).map(absorb)
        absTo = target
        absStart = CACurrentMediaTime()
        startLink()
    }

    /// Hover progress 0…1 (1 = settled).
    var growP: CGFloat { CGFloat(min(1, max(0, (CACurrentMediaTime() - growStart) / Ink.growDuration))) }

    /// How grown dot k is now, 0…1.
    func growth(_ k: Int) -> CGFloat {
        guard k < growTo.count, k < growFrom.count else { return 0 }
        let e = 1 - pow(1 - growP, 3)
        return growFrom[k] + (growTo[k] - growFrom[k]) * e
    }

    /// Called with each new model: a new lit dot eases up and the old one eases back, from wherever they are now.
    /// A new ring (other N), a hidden panel or Reduce Motion sets the sizes at once.
    func noteLit(_ next: RingModel?) {
        let n = next?.slots.count ?? 0
        let target: [CGFloat] = (0..<n).map { k in next?.slots.contains { $0.sector == k && $0.lit } == true ? 1 : 0 }
        guard target != growTo else { return }
        if growTo.count == n, window?.isVisible == true, closing == nil,
           !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            growFrom = (0..<n).map(growth)
            growStart = CACurrentMediaTime()
            growTo = target
            startLink()
        } else {
            growFrom = target; growTo = target
        }
    }

    /// Called with each new state, before the model changes: a level change while shown splits the new ring out of
    /// the dot that was lit (the opener), or out of the centre when none was. So does another menu, opened from the dial.
    func noteLevel(_ level: Level?, menu: String?) {
        defer { shownLevel = level; shownMenu = menu }
        guard let level, let old = shownLevel, level != old || menu != shownMenu, window?.isVisible == true, let m = model else { return }
        let lit = m.slots.first { $0.lit }?.sector
        startSplit(from: lit.flatMap { plates[m.slots.count]?.centres[$0] } ?? Ink.C)
    }
}

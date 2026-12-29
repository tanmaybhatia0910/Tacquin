// HUD — the dot ring, theme 1 "minimal metaball" (theme 2 "glassmorphism metaball" is GlassRing.swift; Ink.theme
// picks). Owner's Illustrator concepts, design/concepts; study design/dots/DotStudy.swift). No surface:
// black dots, with a slight drop shadow, float over whatever is on screen. Node k is a dot centred on its sector centre (k·360/N
// clockwise from north, RingLayout's equal sectors); some neighbours are fused by a neck as drawn per N. The selected
// dot grows 12%; dimmed dots turn grey; an empty node is a hollow dot. No accent colour, no armed cue (owner,
// 2026-11-15). Display only: InkDisc maps the finger and trail to the reducer's sector, including maps A/B.
// Speed: dot and neck paths are built once per N at launch; a draw fills them and sets text. The one motion is the
// metaball split (SplitMotion.swift).
import AppKit
import ShellCore
import TapCore

enum Ink {
    /// The HUD theme (owner, 2026-11-15). One constant until a theme setting exists.
    static let theme: HUDTheme = .glassMetaball
    static let side: CGFloat = 480
    static let C = CGPoint(x: side / 2, y: side / 2)
    static let S: CGFloat = 2                    // concept units (223.74 artboard) → points
    static let orbit = 65 * S, dotR = 26.87 * S
    static let R = orbit + dotR                  // the finger's disc: pad edge → outer edge of the dots
    static let hub: CGFloat = 0.25               // dead zone, in R (display only)
    /// The open / descend split (owner, 2026-11-16). Longer than docs/11 §9's 120 ms ceiling; it gates no input.
    static let splitDuration: CFTimeInterval = 0.28
    /// The close: the split run backwards, then the last orb fades (owner, 2026-11-16). Holds no state.
    static let closeDuration: CFTimeInterval = 0.18
    /// Hover: the lit dot eases up to +12% (and the one left eases back) instead of jumping (owner, 2026-11-16).
    static let growDuration: CFTimeInterval = 0.1
    /// Trail: each point thins away over `trailLife`, and at most `trailMax` pt is drawn behind the finger (owner, 2026-11-16).
    static let trailLife: CFTimeInterval = 0.5
    static let trailMax: CGFloat = 220
    /// Cursor: a small metaball drop that pops in and gets a goo neck to any dot it nears (owner's sketch, 2026-11-16).
    static let cursorR: CGFloat = 10, cursorNeck: CGFloat = 20
    static let popDuration: CFTimeInterval = 0.14
    /// Merge (owner, 2026-11-21): the dot the drop is inside swells by `absorbVol` with a jelly wobble and settles
    /// back when it leaves. No resistance: the drop always sits at the finger.
    static let absorbVol: CGFloat = 0.06
    static let absorbDuration: CFTimeInterval = 0.32
    static let ink = NSColor(white: 0.04, alpha: 1)
    static let paper = NSColor(srgbRed: 0.965, green: 0.955, blue: 0.935, alpha: 1)
    static let text = paper
    static let grey = NSColor(srgbRed: 0.62, green: 0.62, blue: 0.64, alpha: 1)
    static func pt(_ r: CGFloat, _ a: CGFloat) -> CGPoint { CGPoint(x: C.x + r * sin(a), y: C.y + r * cos(a)) }

    static func attrs(_ size: CGFloat, _ colour: NSColor) -> [NSAttributedString.Key: Any] {
        [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: colour, .kern: size * 0.09]
    }
    /// Centred single line, shrunk (down to 7 pt) to fit `width`.
    static func label(_ s: String, at p: CGPoint, width: CGFloat, size: CGFloat, colour: NSColor) {
        var sz = size, a = NSAttributedString(string: s, attributes: attrs(sz, colour))
        while a.size().width > width && sz > 7 { sz -= 0.5; a = NSAttributedString(string: s, attributes: attrs(sz, colour)) }
        let w = a.size()
        a.draw(at: CGPoint(x: p.x - w.width / 2, y: p.y - w.height / 2))
    }
}

/// Dot centres and the neck paths for N, as the concepts draw them (N = 5 mirrors 7; N = 2 is vertical because the
/// pad reads it as top/bottom halves).
struct InkPlates {
    let centres: [CGPoint]
    let necks: [CGPath]
    /// Extra round blobs (the split's shrinking centre orb); none at rest.
    var blobs: [(c: CGPoint, r: CGFloat)] = []

    init(centres: [CGPoint], necks: [CGPath], blobs: [(c: CGPoint, r: CGFloat)]) {
        self.centres = centres; self.necks = necks; self.blobs = blobs
    }

    static func fusion(_ n: Int) -> (pairs: [(Int, Int)], s: CGFloat) {
        switch n {
        case 2: return ([(0, 1)], 99.2)
        case 3: return ([(0, 1)], 59.5)
        case 4: return ([(1, 3)], 99.2)
        case 5: return ([(1, 2), (3, 4)], 20)
        case 6: return ([(0, 1), (3, 4)], 14.16)
        case 7: return ([(1, 2), (3, 4), (5, 6)], 11.36)
        default: return ((0..<n).map { ($0, ($0 + 1) % n) }, 4.24)
        }
    }

    init(n: Int) {
        let c = (0..<n).map { Ink.pt(Ink.orbit, CGFloat($0) * 2 * .pi / CGFloat(n)) }
        let (pairs, s) = Self.fusion(n)
        centres = c
        necks = pairs.compactMap { Self.neck(c[$0.0], c[$0.1], s: s * Ink.S) }
    }

    /// Two dots (radii r1 at p, r2 at q) joined by the short arcs of the two fillet circles tangent to both (one
    /// closed subpath). Nil once the waist has pinched to nothing (the fillets meet) or the dots coincide.
    static func neck(_ p: CGPoint, _ q: CGPoint, s: CGFloat, r1: CGFloat = Ink.dotR, r2: CGFloat = Ink.dotR) -> CGPath? {
        let dx = q.x - p.x, dy = q.y - p.y, d = hypot(dx, dy)
        guard d > 0.5, s > 0 else { return nil }
        let a = r1 + s, b = r2 + s, x = (d * d + a * a - b * b) / (2 * d), h2 = a * a - x * x
        guard h2 > s * s else { return nil }
        let h = sqrt(h2), ux = dx / d, uy = dy / d
        let m = CGPoint(x: p.x + ux * x, y: p.y + uy * x), nx = -uy, ny = ux
        let path = CGMutablePath()
        for (i, sign) in [CGFloat(1), -1].enumerated() {
            let f = CGPoint(x: m.x + nx * h * sign, y: m.y + ny * h * sign)
            let a0 = atan2(p.y - f.y, p.x - f.x)
            var sweep = atan2(q.y - f.y, q.x - f.x) - a0
            while sweep > .pi { sweep -= 2 * .pi }
            while sweep < -.pi { sweep += 2 * .pi }
            let pts = (0...32).map { j -> CGPoint in
                let a = a0 + sweep * CGFloat(j) / 32
                return CGPoint(x: f.x + s * cos(a), y: f.y + s * sin(a))
            }
            if i == 0 { path.addLines(between: pts) } else { pts.reversed().forEach { path.addLine(to: $0) } }
        }
        path.closeSubpath()
        return path
    }
}

final class InkRingView: NSView {
    let config: ShellConfig
    var model: RingModel?
    var locationCaption: String?
    /// Pin icons 1–12 (index k-1).
    var icons: [NSImage?] = []
    /// docs/19 §4: the recent files' names and icons, by file id. The only place in Tacquin that shows a file's name.
    var recents = RecentNames<NSImage>()
    var plates: [Int: InkPlates]
    /// By SF Symbol name: Tacquin's own, loaded at launch, and those the menus name (`load`). Never loaded at open.
    var symbols: [String: NSImage] = [:]
    /// Theme 2 only (GlassRing.swift): the glass and the layers over it, built once.
    let glass: GlassRing? = Ink.theme == .glassMetaball ? GlassRing() : nil
    /// The running split (SplitMotion.swift): where it starts and when; nil at rest.
    var split: (origin: CGPoint, start: CFTimeInterval)?
    var splitLink: CADisplayLink?
    /// Hover growth per sector (0 rest, 1 lit), eased from `growFrom` to `growTo` since `growStart`.
    var growFrom: [CGFloat] = [], growTo: [CGFloat] = []
    var growStart: CFTimeInterval = 0
    /// The trail as drawn: the stroke's points with when each arrived, kept after the stroke ends so it thins away.
    var trailPts: [(p: Point, t: CFTimeInterval)] = []
    var inkLast: Point?
    /// When the finger dot appeared (its pop), nil when there is none.
    var fingerBorn: CFTimeInterval?
    /// The dot that holds the drop (nil: free) and each dot's swell 0…1 (eased like `grow`).
    var attached: Int?
    var absFrom: [CGFloat] = [], absTo: [CGFloat] = []
    var absStart: CFTimeInterval = 0
    /// Non-nil while the close plays: what to do when it ends (order the panel out).
    var closing: (() -> Void)?
    var shownLevel: Level?
    var shownMenu: String?
    /// When the menu dial appeared (its growth); nil when there is none, or under Reduce Motion.
    var dialBorn: CFTimeInterval?
    /// docs/11 §15: the icon of an app each menu is for, by menu name.
    var menuIcons: [String: NSImage] = [:]
    static let symbolNames = ["macwindow.on.rectangle", "macwindow", "square.grid.2x2", "ellipsis.circle",
                              "eye.slash", "xmark.circle", "folder", "app", "globe", "doc", "doc.on.clipboard", "rectangle.3.group",
                              "camera.viewfinder", "arrow.uturn.backward", "eye", "arrow.counterclockwise", "link", "circle.grid.cross", "tray.full"] + SnapPlace.allCases.map(\.symbol)

    init(frame: NSRect, config: ShellConfig) {
        self.config = config
        plates = Dictionary(uniqueKeysWithValues: (2...8).map { ($0, InkPlates(n: $0)) })
        super.init(frame: frame)
        load(symbols: Self.symbolNames)
        if let glass { wantsLayer = true; layer?.addSublayer(glass.root) }
        setAccessibilityElement(false)
        setAccessibilityChildren([])
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isOpaque: Bool { false }

    /// A name macOS does not have is left out: its node shows the icon it would show without one.
    func load(symbols names: some Sequence<String>) {
        let cfg = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)
            .applying(Ink.theme == .glassMetaball ? .init(paletteColors: [.white]) : .init(hierarchicalColor: Ink.text))
        for name in names where symbols[name] == nil {
            symbols[name] = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
        }
    }

    /// Preserve the location even while RingModel.caption names the lit item. No reducer mutation or effects.
    func update(_ state: ShellState, names: [String?]) {
        guard closing == nil else { return }                                        // the close keeps the last ring
        var resting = state
        resting.hud?.preview = nil
        var caption = RingModel.make(resting, pinNames: names)?.caption
        if let level = state.hud?.level, level != .clipboard, let last = level.path.last {
            let opener = SlotMap.slot(sector: last, level: Level(path: level.path.dropLast()), menu: state.menu)
            caption = RingModel.truncate(opener.label ?? opener.nodeID, 12)
        }
        let next = RingModel.make(state, pinNames: names)
        if next?.dial != nil { caption = next?.caption }                            // the menu a release opens, on every level
        noteLevel(state.hud?.level, menu: state.hud?.menuKey)
        noteDial(next)
        noteLit(next)
        noteInk(next?.ink)
        noteFinger(next)
        guard next != model || caption != locationCaption else { return }
        model = next
        locationCaption = caption
        needsDisplay = true
    }

    static func symbol(_ id: SlotID) -> String? {
        switch id {
        case .windows: return "macwindow.on.rectangle"
        case .window: return "macwindow"
        case .apps: return "square.grid.2x2"
        case .more: return "ellipsis.circle"
        case .hide: return "eye.slash"
        case .quit: return "xmark.circle"
        case .reveal: return "folder"
        case .url: return "globe"
        case .file: return "doc"
        case .clip: return "doc.on.clipboard"
        case .pin, .app: return "app"
        case .empty: return nil
        }
    }

    /// What dot `i` shows: its title, its icon and whether that is drawn at app-icon size (else at the symbol's own).
    func face(_ m: RingModel, _ i: Int) -> (title: String, icon: NSImage?, large: Bool) {
        let v = m.slots[i], title = recents.name(m.faces[i]) ?? v.title
        if let own = m.faces[i].icon.flatMap({ symbols[$0] }) { return (title, own, false) }
        if let pin = v.pin, pin > 0, pin <= icons.count, let image = icons[pin - 1] { return (title, image, true) }
        if let image = recents.icon(m.faces[i]) { return (title, image, true) }
        return (title, (m.faces[i].symbol ?? Self.symbol(v.slot)).flatMap { symbols[$0] }, v.pin != nil)
    }

    /// The Recent files switch went off: no name stays, in the table or in a drawn bitmap.
    func forgetRecents() {
        recents.clear()
        glass?.forget()
        locationCaption = nil
        needsDisplay = true
    }

    /// This frame for either theme: the plate (mid-split or at rest), the finger's drop and the live trail.
    func frameNow() -> (model: RingModel, plate: InkPlates, cursor: (parts: [CGPath], at: CGPoint)?, trail: (pts: [CGPoint], life: [CGFloat])?)? {
        guard let m = model, let rest = plates[m.slots.count] else { return nil }
        let n = m.slots.count
        let plate = splitPlate(rest, n: n) ?? rest
        let ring = RingLayout(count: n, config)
        func onDisc(_ fraction: Point) -> CGPoint {
            let d = InkDisc.place(fraction: fraction, ring, hub: Double(Ink.hub))
            return Ink.pt(Ink.R * CGFloat(d.r), CGFloat(d.theta) * .pi / 180)
        }
        let cursor = m.dotOnPad.map { cursorParts(onDisc($0), plate) }              // part of the shape, under the trail
        // The trail: the last trailMax pt, each point thinning away over trailLife.
        let now = CACurrentMediaTime()
        trailPts.removeAll { now - $0.t > Ink.trailLife }
        guard trailPts.count > 1 else { return (m, plate, cursor, nil) }
        let pts = trailPts.map { onDisc($0.p) }
        var start = 0, run: CGFloat = 0
        for i in stride(from: pts.count - 1, to: 0, by: -1) {
            run += hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
            if run > Ink.trailMax { start = i - 1; break }
        }
        return (m, plate, cursor, (Array(pts[start...]), trailPts[start...].map { CGFloat(1 - (now - $0.t) / Ink.trailLife) }))
    }

    /// Theme 1 only; theme 2 sets layers instead (`updateLayer`, GlassRing.swift).
    override func draw(_ dirtyRect: NSRect) {
        guard let (m, plate, cursor, trail) = frameNow(), let g = NSGraphicsContext.current?.cgContext else { return }
        g.saveGState()
        defer { g.restoreGState() }
        drawMinimal(m, plate, g, drop: cursor?.parts ?? [])
        if let trail { Self.drawTrail(trail.pts, life: trail.life, g) }
        // The drop is the cursor; a small pip marks it where it would vanish, over a dot.
        if let p = cursor?.at, plate.centres.indices.contains(where: { hypot(plate.centres[$0].x - p.x, plate.centres[$0].y - p.y) < Ink.dotR * dotScale($0) - 1 }) {
            let pip: CGFloat = 2.5
            g.setFillColor(Ink.paper.cgColor)
            g.fillEllipse(in: Self.disc(p, pip))
        }
    }

    /// The drawing trail as a brush stroke (owner's reference, 2026-11-16): a black ribbon, thick and soft at the
    /// finger, thinning out to a sharp tip at the oldest point, smoothed through the points, with a faint drop shadow.
    /// `life` (1 fresh … 0 gone) per point sets the width, so a resting finger's trail thins away rather than vanishing.
    static func drawTrail(_ pts: [CGPoint], life: [CGFloat], _ g: CGContext) {
        guard let (ribbon, head, hw) = trailRibbon(pts, life: life, width: 9) else { return }
        g.saveGState()
        g.setShadow(offset: CGSize(width: 3, height: -9), blur: 7, color: NSColor.black.withAlphaComponent(0.18).cgColor)
        g.beginTransparencyLayer(auxiliaryInfo: nil)
        // Theme 1's dots are black, so there the stroke is paper with an ink hairline; on glass it is ink.
        let minimal = Ink.theme == .minimalMetaball, fill = minimal ? Ink.paper : Ink.ink
        g.setFillColor(fill.cgColor)
        g.addPath(ribbon); g.fillPath(using: .winding)
        if minimal { g.setStrokeColor(Ink.ink.cgColor); g.setLineWidth(0.75); g.addPath(ribbon); g.strokePath() }
        g.endTransparencyLayer()
        g.restoreGState()
        // The soft head: a blurred blob of ink at the finger.
        g.saveGState()
        g.setShadow(offset: .zero, blur: 7, color: fill.withAlphaComponent(0.85).cgColor)
        g.setFillColor(fill.cgColor)
        let b = hw * 0.65
        g.fillEllipse(in: CGRect(x: head.x - b, y: head.y - b, width: 2 * b, height: 2 * b))
        g.restoreGState()
    }

    /// The trail's shape: a ribbon smoothed through `pts`, `width` wide where fresh, thinning with age (`life`) and to a
    /// sharp tip at the tail, with a round head. Nil when too short. Glass uses it as part of the glass shape (a tail).
    static func trailRibbon(_ pts: [CGPoint], life: [CGFloat], width: CGFloat) -> (CGPath, CGPoint, CGFloat)? {
        // Catmull-Rom through the points, 8 samples a segment, so a sparse track still draws as one smooth curve.
        var c: [CGPoint] = [pts[0]], cl: [CGFloat] = [life[0]]
        for i in 0..<(pts.count - 1) {
            let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, pts.count - 1)]
            for j in 1...8 {
                let t = CGFloat(j) / 8, t2 = t * t, t3 = t2 * t
                func f(_ a: CGFloat, _ b: CGFloat, _ cc: CGFloat, _ d: CGFloat) -> CGFloat {
                    0.5 * (2 * b + (cc - a) * t + (2 * a - 5 * b + 4 * cc - d) * t2 + (3 * b - a - 3 * cc + d) * t3)
                }
                c.append(CGPoint(x: f(p0.x, p1.x, p2.x, p3.x), y: f(p0.y, p1.y, p2.y, p3.y)))
                cl.append(life[i] + (life[i + 1] - life[i]) * t)
            }
        }
        var len: [CGFloat] = [0]
        for i in 1..<c.count { len.append(len[i - 1] + hypot(c[i].x - c[i - 1].x, c[i].y - c[i - 1].y)) }
        guard let total = len.last, total > 1 else { return nil }
        let w0 = width                                                               // a fresh point's width
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in c.indices {
            let a = c[max(i - 1, 0)], b = c[min(i + 1, c.count - 1)]
            let dx = b.x - a.x, dy = b.y - a.y, d = max(hypot(dx, dy), 0.001)
            let w = w0 * pow(max(cl[i], 0), 0.8) * min(1, len[i] / 25) / 2         // age, plus a sharp tail tip
            left.append(CGPoint(x: c[i].x - dy / d * w, y: c[i].y + dx / d * w))
            right.append(CGPoint(x: c[i].x + dy / d * w, y: c[i].y - dx / d * w))
        }
        let ribbon = CGMutablePath()
        ribbon.addLines(between: left)
        right.reversed().forEach { ribbon.addLine(to: $0) }
        ribbon.closeSubpath()
        let head = c[c.count - 1], hw = w0 * pow(max(cl[cl.count - 1], 0), 0.8)
        ribbon.addEllipse(in: CGRect(x: head.x - hw / 2, y: head.y - hw / 2, width: hw, height: hw))   // round head
        return (ribbon, head, hw)
    }

    /// Theme 1 — minimal metaball.
    func drawMinimal(_ m: RingModel, _ plate: InkPlates, _ g: CGContext, drop: [CGPath]) {
        let r = Ink.dotR
        func disc(_ c: CGPoint, _ radius: CGFloat) -> CGRect {
            CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)
        }
        // Dots and necks (opaque fills, drawn one by one so overlaps never cancel), in one layer so the slight drop
        // shadow is cast once by the whole shape, not stacked where dots and necks overlap.
        g.saveGState()
        g.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        g.beginTransparencyLayer(auxiliaryInfo: nil)
        g.setFillColor(Ink.ink.cgColor)
        for c in plate.centres { g.fillEllipse(in: disc(c, r)) }
        for b in plate.blobs { g.fillEllipse(in: disc(b.c, b.r)) }
        for neck in plate.necks { g.addPath(neck); g.fillPath() }
        for part in drop { g.addPath(part); g.fillPath() }
        // Selected: 12% larger, drawn before any grey/hollow overlay so it never covers a neighbour.
        for k in plate.centres.indices where dotScale(k) > 1 { g.fillEllipse(in: disc(plate.centres[k], r * dotScale(k))) }
        g.endTransparencyLayer()
        g.restoreGState()
        g.saveGState(); defer { g.restoreGState() }
        g.setAlpha(ringAlpha)                                                      // labels fade in late in a split
        for v in m.slots {
            let c = plate.centres[v.sector]
            let empty = v.slot == .empty, live = v.liveness == .live
            if empty {
                g.setFillColor(Ink.paper.cgColor); g.fillEllipse(in: disc(c, r - 2.5))
                Ink.label("—", at: c, width: 2 * r, size: 16, colour: Ink.grey)
                continue
            }
            if !live { g.setFillColor(Ink.paper.withAlphaComponent(0.62).cgColor); g.fillEllipse(in: disc(c, r + 0.5)) }
            let shown = face(m, v.sector)
            if let icon = shown.icon {
                let w: CGFloat = shown.large ? 30 : icon.size.width, h: CGFloat = shown.large ? 30 : icon.size.height
                icon.draw(in: CGRect(x: c.x - w / 2, y: c.y + 2, width: w, height: h), from: .zero,
                          operation: .sourceOver, fraction: (live ? 1 : 0.55) * ringAlpha)
            }
            let title = shown.title.isEmpty ? "Unavailable" : shown.title, key = m.faces[v.sector].key
            if !key.isEmpty { Ink.label(key, at: CGPoint(x: c.x, y: c.y + 12), width: 2 * r - 20, size: 17, colour: live ? Ink.text : Ink.text.withAlphaComponent(0.5)) }
            Ink.label(RingModel.truncate(title, 12).uppercased(), at: CGPoint(x: c.x, y: shown.icon == nil && key.isEmpty ? c.y : c.y - 12), width: 2 * r - 12,
                      size: 9.5, colour: live ? Ink.text : Ink.text.withAlphaComponent(0.5))
        }
        g.setAlpha(1)
        for o in dialNow(m) where o.r > 1 {                                         // grown about its own centre
            g.saveGState()
            g.translateBy(x: o.at.x, y: o.at.y); g.scaleBy(x: o.r / o.option.radius, y: o.r / o.option.radius)
            Self.draw(o.option, at: .zero, body: Ink.ink, picked: Ink.paper, g)
            g.restoreGState()
        }
        g.setAlpha(labelAlpha)
        // Caption below the dots, with a soft light halo so black text still reads over dark screens.
        g.saveGState()
        g.setShadow(offset: .zero, blur: 4, color: NSColor.white.withAlphaComponent(0.9).cgColor)
        Ink.label((locationCaption ?? m.caption).uppercased(), at: CGPoint(x: Ink.C.x, y: Ink.C.y - 206), width: 400,
                  size: 10, colour: Ink.ink)
        g.restoreGState()
    }
}

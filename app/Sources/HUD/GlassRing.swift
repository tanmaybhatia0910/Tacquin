// HUD theme 2 — glass lens metaball (owner, 2026-11-15; redesigned to his "Liquid glass" reference, 2026-12-23). Same
// geometry as theme 1 (InkPlates). One outline per frame (dots, necks, caption capsule, finger drop, tail) drives it all:
// the body is Apple Liquid Glass in exactly that outline (SwiftUI glassEffect in a custom shape), drawn live by the
// window server; layers over it draw the rim light, shadow, labels and drop.
// Speed: every layer is built once at launch; a frame only sets paths, positions and opacity. Bitmaps (labels and
// caption) are cached and redrawn only when their text or icon changes.
import AppKit
import ShellCore
import SwiftUI

enum HUDTheme { case minimalMetaball, glassMetaball }

/// The glass itself. Light, because the dark one is a grey disc; dark under Reduce Transparency, where glass turns
/// near opaque and the labels are white.
struct GlassBody: View {
    /// The system blurs by a fixed radius, so glass laid out this much larger and scaled back down blurs this much less:
    /// a clear lens instead of frost. (`.clear`: `.regular` turns to milk when the owner's Liquid Glass slider is high.)
    /// The cost of a frame grows with its square: 4 is a little clearer and costs nearly twice as much.
    nonisolated static let zoom: CGFloat = 3
    var outline = Path(), dark = false, size = CGSize(width: Ink.side, height: Ink.side)
    var body: some View {
        Color.clear.frame(width: size.width * Self.zoom, height: size.height * Self.zoom)
            .glassEffect(.clear, in: Outline(path: outline, height: size.height))
            .scaleEffect(1 / Self.zoom).frame(width: size.width, height: size.height)
            .environment(\.colorScheme, dark ? .dark : .light)
            .accessibilityHidden(true)
    }
    struct Outline: Shape {
        let path: Path, height: CGFloat
        func path(in rect: CGRect) -> Path { path.applying(CGAffineTransform(a: zoom, b: 0, c: 0, d: -zoom, tx: 0, ty: height * zoom)) }   // SwiftUI is y-down
    }
}

@MainActor final class GlassRing {
    nonisolated static let scale: CGFloat = 2
    static let box = CGRect(x: 0, y: 0, width: Ink.side, height: Ink.side)

    /// Light along an outline, inside it only. Each stroke is shifted, so it shows where the edge faces its light and
    /// runs out where the edge turns away.
    @MainActor struct Rim {
        let layer = CALayer(), clip = CAShapeLayer(), strokes: [CAShapeLayer]
        init(_ lines: [(width: CGFloat, dx: CGFloat, dy: CGFloat, colour: NSColor)]) {
            strokes = lines.map { l in
                let s = CAShapeLayer()
                s.fillColor = nil; s.strokeColor = l.colour.cgColor; s.lineWidth = l.width
                s.position = CGPoint(x: l.dx, y: l.dy); s.contentsScale = GlassRing.scale
                return s
            }
            clip.contentsScale = GlassRing.scale
            layer.mask = clip
            strokes.forEach(layer.addSublayer)
        }
        func set(_ p: CGPath) { clip.path = p; strokes.forEach { $0.path = p } }
    }

    let body = NSHostingView(rootView: GlassBody())
    let root = CALayer()
    let shadow = CAShapeLayer(), shadowCut = CAShapeLayer(), glow = CAShapeLayer()
    let rim = bodyRim()
    static func bodyRim() -> Rim {
        Rim([(1.2, 1.6, -1.8, NSColor(white: 0, alpha: 0.20)), (1.2, -1.3, 1.4, NSColor(white: 0, alpha: 0.16)),
             (1.1, 0.7, -0.8, NSColor(white: 1, alpha: 1)), (0.9, -0.5, 0.6, NSColor(white: 1, alpha: 0.85)),
             (0.8, 0, 0, NSColor(white: 1, alpha: 0.30))])
    }
    let drop = Rim([(1.2, 1.3, -1.4, NSColor(white: 0, alpha: 0.30)), (1.2, -1.1, 1.2, NSColor(white: 0, alpha: 0.22)),
                    (1.3, 0.6, -0.7, NSColor(white: 1, alpha: 1)), (1.1, -0.5, 0.6, NSColor(white: 1, alpha: 0.8))])
    let dots = (0..<8).map { _ in CALayer() }, labels = (0..<8).map { _ in CALayer() }, caption = CALayer()
    /// The menu dial's options (MenuDial.swift), above the ring's labels.
    let options = (0..<WheelParams.menus.upperBound).map { _ in CALayer() }
    var optionsDrawn = [DialOption?](repeating: nil, count: WheelParams.menus.upperBound)

    /// What a label's bitmap shows; it is drawn again when any of it changes.
    struct Label: Equatable { let empty: Bool, title: String, icon: NSImage?, large: Bool, live: Bool, key: String }
    var drawn = [Label?](repeating: nil, count: 8)
    var captionText: String?, captionWidth: CGFloat = 0
    /// The outline at rest (no finger, no hover), kept until the ring, its empty dots or the caption width change.
    struct RestKey: Equatable { let n: Int, empty: [Int], width: CGFloat }
    var restKey: RestKey?, rest: CGPath = CGMutablePath()

    init() {
        body.sizingOptions = []
        body.frame = Self.box
        body.setAccessibilityElement(false)
        body.setAccessibilityChildren([])
        for s in [shadow, shadowCut, glow] { s.contentsScale = Self.scale }
        shadowCut.fillRule = .evenOdd                                               // everywhere but the glass, which stays clear
        shadow.fillColor = nil; shadow.shadowColor = .black; shadow.shadowOpacity = 0.2; shadow.shadowRadius = 14
        shadow.shadowOffset = CGSize(width: 0, height: -11)
        let under = CALayer(); under.mask = shadowCut; under.addSublayer(shadow)
        glow.fillRule = .evenOdd                                                    // the outside, casting light into the glass
        glow.shadowColor = .white; glow.shadowOpacity = 0.6; glow.shadowRadius = 6; glow.shadowOffset = CGSize(width: -1, height: 2.5)
        rim.layer.insertSublayer(glow, at: 0)
        for d in dots {
            d.bounds.size = CGSize(width: 2 * Ink.dotR, height: 2 * Ink.dotR); d.cornerRadius = Ink.dotR
            rim.layer.insertSublayer(d, at: 0)
        }
        drop.layer.backgroundColor = NSColor(white: 1, alpha: 0.10).cgColor
        for l in [under, rim.layer, drop.layer] { l.frame = Self.box; root.addSublayer(l) }
        for l in labels + options + [caption] { l.contentsScale = Self.scale; root.addSublayer(l) }
        root.frame = Self.box
    }

    /// Draws one frame. `necks`: the finger drop's necks to the dots; `embed`: the drop and its tail, which keep a rim of
    /// their own inside a dot (same glass there).
    func update(_ m: RingModel, _ plate: InkPlates, caption text: String, face: (RingModel, Int) -> (title: String, icon: NSImage?, large: Bool),
                necks: [CGPath], embed: [CGPath], moving: Bool, scale: (Int) -> CGFloat, labelAlpha: CGFloat, ringAlpha: CGFloat,
                dial: [(at: CGPoint, r: CGFloat, option: DialOption)]) {
        CATransaction.begin(); defer { CATransaction.commit() }
        CATransaction.setDisableActions(true)
        if text != captionText { drawCaption(text) }
        let shape = outline(m, plate, necks: necks, embed: embed, moving: moving, scale: scale,
                            dial: dial.filter { $0.r > 1 }.map { CGPath(ellipseIn: InkRingView.disc($0.at, $0.r), transform: nil) })
        body.rootView = GlassBody(outline: Path(shape), dark: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        body.layoutSubtreeIfNeeded()                                                // the glass moves in the same frame as its rim
        let outside = CGMutablePath(); outside.addRect(Self.box.insetBy(dx: -40, dy: -40)); outside.addPath(shape)
        shadow.shadowPath = shape; shadowCut.path = outside; glow.path = outside
        rim.set(shape)
        drop.layer.isHidden = embed.isEmpty
        if let first = embed.first { drop.set(embed.dropFirst().reduce(first) { $0.union($1) }) }
        for k in 0..<8 {
            let v = m.slots.first { $0.sector == k }
            dots[k].isHidden = v == nil || v?.slot == .empty
            labels[k].isHidden = v == nil
            guard let v, k < plate.centres.count else { continue }
            dots[k].position = plate.centres[k]
            dots[k].backgroundColor = v.liveness == .live ? nil : NSColor(white: 1, alpha: 0.28).cgColor   // dimmed: frosted over
            let shown = face(m, k)
            let label = Label(empty: v.slot == .empty, title: shown.title, icon: shown.icon, large: shown.large, live: v.liveness == .live, key: m.faces[k].key)
            if label != drawn[k] { drawn[k] = label; draw(label, on: labels[k]) }
            place(labels[k], plate.centres[k])
            labels[k].opacity = Float(ringAlpha)                                   // labels fade in late in a split
        }
        for (k, l) in options.enumerated() {
            l.isHidden = k >= dial.count
            guard k < dial.count else { continue }
            let o = dial[k]
            if o.option != optionsDrawn[k] { optionsDrawn[k] = o.option; draw(o.option, on: l) }
            l.bounds.size = CGSize(width: 2 * o.r, height: 2 * o.r)                 // the bitmap scales with it
            place(l, o.at)
        }
        place(caption, CGPoint(x: Ink.C.x, y: Ink.C.y - 206))
        caption.opacity = Float(labelAlpha)
    }

    /// Everything that is glass, as one outline. Parts are joined one by one: as one path, overlapping parts of opposite
    /// winding would cancel. An empty dot is no glass, and nothing reaches out to it.
    private func outline(_ m: RingModel, _ plate: InkPlates, necks: [CGPath], embed: [CGPath], moving: Bool, scale: (Int) -> CGFloat, dial: [CGPath]) -> CGPath {
        func disc(_ c: CGPoint, _ r: CGFloat) -> CGPath { CGPath(ellipseIn: InkRingView.disc(c, r), transform: nil) }
        let empty = m.slots.filter { $0.slot == .empty }.map(\.sector)
        func join(_ p: CGPath, _ necks: [CGPath]) -> CGPath {
            necks.filter { n in !empty.contains { n.intersects(disc(plate.centres[$0], Ink.dotR)) } }.reduce(p) { $0.union($1) }
        }
        let key = RestKey(n: plate.centres.count, empty: empty, width: captionWidth)
        var p = rest
        if moving || key != restKey {
            p = captionWidth == 0 ? CGMutablePath() : CGPath(roundedRect: CGRect(x: Ink.C.x - captionWidth / 2, y: Ink.C.y - 221, width: captionWidth, height: 30),
                                                             cornerWidth: 15, cornerHeight: 15, transform: nil)
            for k in plate.centres.indices where !empty.contains(k) { p = p.union(disc(plate.centres[k], Ink.dotR)) }
            for b in plate.blobs { p = p.union(disc(b.c, b.r)) }
            p = join(p, plate.necks)
            if !moving { rest = p; restKey = key }
        }
        for k in plate.centres.indices where scale(k) > 1 && !empty.contains(k) { p = p.union(disc(plate.centres[k], Ink.dotR * scale(k))) }
        return (embed + dial).reduce(join(p, necks)) { $0.union($1) }
    }

    /// Centres `l` on `c`, on whole pixels so text stays sharp.
    private func place(_ l: CALayer, _ c: CGPoint) {
        let s = Self.scale
        l.frame.origin = CGPoint(x: ((c.x - l.bounds.width / 2) * s).rounded() / s, y: ((c.y - l.bounds.height / 2) * s).rounded() / s)
    }

    // MARK: Cached bitmaps

    /// Drops every bitmap with text in it (a recent file's name may be in one); the next frame draws them again.
    func forget() {
        drawn = Array(repeating: nil, count: 8)
        for l in labels { l.contents = nil }
        captionText = nil
        caption.contents = nil
    }

    static func image(_ size: CGSize, _ draw: (CGContext) -> Void) -> CGImage? {
        guard let g = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        g.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: false)
        draw(g)
        return g.makeImage()
    }

    nonisolated static func text(_ s: String, _ size: CGFloat, _ alpha: CGFloat) -> NSAttributedString {
        let shade = NSShadow(); shade.shadowColor = NSColor.black.withAlphaComponent(0.8); shade.shadowBlurRadius = 2.5
        shade.shadowOffset = NSSize(width: 0, height: -0.5)
        return NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold),
                                                          .foregroundColor: NSColor(white: 1, alpha: alpha), .shadow: shade])
    }

    /// A soft dark pool under a label, so white text reads on white too.
    nonisolated static func shade(_ g: CGContext, _ r: CGRect, _ alpha: CGFloat = 0.5) {
        g.saveGState(); defer { g.restoreGState() }
        let away = CGFloat(500), h = r.height * 0.45
        g.setShadow(offset: CGSize(width: -away * scale, height: 0), blur: 11 * scale, color: NSColor(white: 0, alpha: alpha).cgColor)
        g.addPath(CGPath(roundedRect: CGRect(x: r.minX + 2 + away, y: r.midY - h / 2, width: max(r.width - 4, h), height: h), cornerWidth: h / 2, cornerHeight: h / 2, transform: nil))
        g.fillPath()
    }

    private func draw(_ v: Label, on layer: CALayer) {
        let side: CGFloat = 112, c = CGPoint(x: side / 2, y: side / 2), r = Ink.dotR
        layer.bounds.size = CGSize(width: side, height: side)
        layer.contents = Self.image(layer.bounds.size) { g in
            func label(_ s: String, y: CGFloat, width: CGFloat, size: CGFloat, alpha: CGFloat) {
                var size = size, a = Self.text(s, size, alpha)
                while a.size().width > width && size > 8 { size -= 0.5; a = Self.text(s, size, alpha) }
                Self.shade(g, CGRect(x: c.x - a.size().width / 2, y: y - a.size().height / 2, width: a.size().width, height: a.size().height), 0.5 * alpha)
                a.draw(at: CGPoint(x: c.x - a.size().width / 2, y: y - a.size().height / 2))
            }
            if v.empty {                                                            // no glass: an outline only
                g.setShadow(offset: .zero, blur: 4, color: NSColor.black.withAlphaComponent(0.7).cgColor)
                g.setStrokeColor(NSColor(white: 1, alpha: 0.85).cgColor); g.setLineWidth(1.2)
                g.strokeEllipse(in: InkRingView.disc(c, r - 1.5))
                return label("—", y: c.y, width: 2 * r, size: 16, alpha: 0.7)
            }
            if let icon = v.icon {
                let size = v.large ? CGSize(width: 30, height: 30) : icon.size
                g.saveGState()
                g.setShadow(offset: CGSize(width: 0, height: -0.5), blur: 5, color: NSColor.black.withAlphaComponent(0.6).cgColor)
                icon.draw(in: CGRect(x: c.x - size.width / 2, y: c.y + 1, width: size.width, height: size.height), from: .zero,
                          operation: .sourceOver, fraction: v.live ? 1 : 0.5)
                g.restoreGState()
            }
            if !v.key.isEmpty { label(v.key, y: c.y + 12, width: 2 * r - 20, size: 19, alpha: v.live ? 1 : 0.6) }
            label(RingModel.truncate(v.title.isEmpty ? "Unavailable" : v.title, 12), y: v.icon == nil && v.key.isEmpty ? c.y : c.y - 14, width: 2 * r - 14, size: 12, alpha: v.live ? 1 : 0.6)
        }
    }

    private func draw(_ o: DialOption, on layer: CALayer) {
        layer.contents = Self.image(CGSize(width: 2 * o.radius, height: 2 * o.radius)) { g in
            if !o.picked { g.setShadow(offset: CGSize(width: 0, height: -0.5), blur: 5, color: NSColor.black.withAlphaComponent(0.8).cgColor) }
            InkRingView.draw(o, at: CGPoint(x: o.radius, y: o.radius), body: nil, picked: NSColor(white: 1, alpha: 0.92), g)
        }
    }

    private func drawCaption(_ s: String) {
        captionText = s
        let a = Self.text(s, 12, 1), w = min(a.size().width.rounded(.up), 366)
        captionWidth = s.isEmpty ? 0 : w + 34
        caption.bounds.size = CGSize(width: w + 8, height: 24)
        caption.contents = Self.image(caption.bounds.size) { g in
            Self.shade(g, CGRect(x: 4, y: 12 - a.size().height / 2, width: w, height: a.size().height))
            a.draw(at: CGPoint(x: 4, y: 12 - a.size().height / 2))
        }
    }
}

extension InkRingView {
    static func disc(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }

    override var wantsUpdateLayer: Bool { glass != nil }

    override func updateLayer() {
        guard let glass, let f = frameNow() else { return }
        // Glass tail (owner, 2026-11-21): the trail is part of the glass, a tapered tail out of the drop. Its head is the
        // drop itself, so the tail always leaves the drop (the stroke's newest point lags the finger).
        let head = f.cursor.map { [$0.at] } ?? []
        let tail = f.trail.flatMap { Self.trailRibbon($0.pts + head, life: $0.life + head.map { _ in 1 }, width: Ink.cursorR * 1.6) }.map { [$0.0] } ?? []
        glass.update(f.model, f.plate, caption: locationCaption ?? f.model.caption, face: face,
                     necks: Array(f.cursor?.parts.dropFirst() ?? []), embed: Array(f.cursor?.parts.prefix(1) ?? []) + tail,
                     moving: split != nil, scale: dotScale, labelAlpha: labelAlpha, ringAlpha: ringAlpha, dial: dialNow(f.model))
    }
}

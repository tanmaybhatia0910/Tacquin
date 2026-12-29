// TacquinConfig — the page's own views (the round items, the menu rows) and the list of installed apps. Drawing and clicks only.
import AppKit
import ConfigCore
import ShellCore

/// An app to pick from a list: read from its bundle, never opened. Tacquin's own folders and the person's files are not touched.
struct InstalledApp: Sendable {
    let name: String
    let id: String
    /// Drawn once, small, off the main thread: a list of a hundred apps must not decode a hundred icon files when it opens.
    let icon: CGImage?

    static func read(_ url: URL) -> InstalledApp? {
        guard let b = Bundle(url: url), let id = b.bundleIdentifier else { return nil }
        var name = FileManager.default.displayName(atPath: url.path)
        if name.hasSuffix(".app") { name.removeLast(4) }
        let file = (b.object(forInfoDictionaryKey: "CFBundleIconFile") as? String).flatMap { f in
            b.url(forResource: f, withExtension: f.hasSuffix(".icns") ? nil : "icns")
        }
        // Some apps keep their icon in an asset catalogue only.
        let image = file.flatMap(NSImage.init(contentsOf:)) ?? (b.object(forInfoDictionaryKey: "CFBundleIconName") as? String).flatMap { b.image(forResource: $0) }
        let side = 96
        var r = NSRect(x: 0, y: 0, width: side, height: side)
        guard let cg = image?.cgImage(forProposedRect: &r, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return InstalledApp(name: name, id: id, icon: nil) }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        return InstalledApp(name: name, id: id, icon: ctx.makeImage())
    }

    static let folders = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
    static let finder = "/System/Library/CoreServices/Finder.app"

    /// The apps in `folders` and one folder down (Utilities, a vendor's own folder), by name; the first of two with one id.
    static func all(in folders: [String] = folders, and more: [String] = [finder]) -> [InstalledApp] {
        func inside(_ d: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).filter { !$0.hasPrefix(".") }.sorted().map { d + "/" + $0 }
        }
        var ids = Set<String>()
        return (more + folders.flatMap(inside).flatMap { $0.hasSuffix(".app") ? [$0] : inside($0).filter { $0.hasSuffix(".app") } })
            .compactMap { read(URL(fileURLWithPath: $0)) }.filter { ids.insert($0.id.lowercased()).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// `s` centred at `p` (its middle), cut with "…" at `width`.
@MainActor
func centred(_ s: String, at p: NSPoint, width: CGFloat, size: CGFloat, _ colour: NSColor) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineBreakMode = .byTruncatingTail
    let h = ceil(size * 1.3)
    (s as NSString).draw(in: NSRect(x: p.x - width / 2, y: p.y - h / 2, width: width, height: h),
                         withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: colour, .paragraphStyle: style])
}

extension NSControl {
    /// What VoiceOver says for this control. Its cell is the element VoiceOver reads; a label on the view alone is not heard.
    func says(_ s: String) { cell?.setAccessibilityLabel(s) }
}

/// A button this page draws itself: it takes the keyboard's focus with Tab, whatever the system's keyboard setting, and lights up a little
/// under the pointer.
class DrawnButton: PressButton {
    private let light = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        light.backgroundColor = Look.hover.cgColor
        light.opacity = 0
        layer?.addSublayer(light)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { nil }

    override func setFrameSize(_ s: NSSize) {
        super.setFrameSize(s)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        light.frame = outline.bounds
        light.cornerRadius = corner
        CATransaction.commit()
    }

    private func hover(_ inside: Bool) {
        let from = light.presentation()?.opacity ?? light.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        light.opacity = inside && isEnabled ? 1 : 0
        CATransaction.commit()
        if Motion.on, from != light.opacity { Motion.fade(light, from: from, Motion.touch, key: "hover") }
    }

    override func mouseEntered(with e: NSEvent) { hover(true) }
    override func mouseExited(with e: NSEvent) { hover(false) }
    /// Hidden under the pointer, it is told nothing when that leaves.
    override func viewDidHide() { super.viewDidHide(); hover(false) }

    /// The system's own button would keep room for its bezel, now more, now less, and the rows would not be one height.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    /// The roundness of `outline`'s corners.
    var corner: CGFloat { outline.bounds.width / 2 }
    /// Selected, for the drawing and for VoiceOver.
    var chosen = false { didSet { needsDisplay = true; cell?.setAccessibilitySelected(chosen) } }
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { !isHiddenOrHasHiddenAncestor && isEnabled }
    override var wantsUpdateLayer: Bool { false }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { outline.fill() }
    var outline: NSBezierPath { NSBezierPath(ovalIn: bounds) }
}

/// One item: a round piece of glass with its icon and name, as in the real menu.
final class Orb: DrawnButton, Gliding {
    var flight: Flight?
    var item: SimpleItem?
    /// The app's own icon; nil: the item's symbol.
    var picture: NSImage?
    var onOpen: () -> Void = {}

    override var outline: NSBezierPath { NSBezierPath(ovalIn: bounds.insetBy(dx: 1.5, dy: 1.5)) }

    /// The corners outside the circle belong to whatever is there.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return !isHidden && outline.contains(p) ? self : nil
    }

    /// It answers the press itself, not the release: nothing here is worth taking back.
    override func mouseDown(with e: NSEvent) {
        press(true)
        if e.clickCount == 2, item?.opens == true { onOpen() } else { sendAction(action, to: target) }
        if NSEvent.pressedMouseButtons & 1 == 0 { press(false) }   // let go meanwhile, over a dialog that kept it to itself
    }

    override func mouseUp(with e: NSEvent) { press(false) }
    override var letsGoFirst: Bool { false }

    /// As it is drawn now, for the one that stays behind while it fades.
    var portrait: CGImage? {
        bitmapImageRepForCachingDisplay(in: bounds).flatMap { rep in
            cacheDisplay(in: bounds, to: rep)
            return rep.cgImage
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let item else { return }
        let path = outline, side = bounds.width
        let top = item.empty ? 0.03 : chosen ? 0.26 : 0.17, bottom = item.empty ? 0.02 : chosen ? 0.12 : 0.05
        NSGradient(starting: .white.withAlphaComponent(top), ending: .white.withAlphaComponent(bottom))?.draw(in: path, angle: -90)
        rim(path, item.empty ? Look.rimLight : Look.wedgeRimLight, item.empty ? Look.rimDim : Look.wedgeRimDim)
        if chosen {
            Look.accent.setStroke()
            path.lineWidth = 2
            path.stroke()
        }
        let c = NSPoint(x: bounds.midX, y: bounds.midY), up: CGFloat = isFlipped ? -1 : 1
        if item.empty {
            draw(Look.symbol("plus", side * 0.22, Look.hint), at: c, side: nil)
            return
        }
        let at = NSPoint(x: c.x, y: c.y + up * side * 0.10)
        if let own = item.icon.flatMap({ Look.symbol($0, side * 0.21) }) { draw(own, at: at, side: nil) }
        else if let picture { draw(picture, at: at, side: side * 0.38) }
        else { draw(Look.symbol(item.symbol, side * 0.21), at: at, side: nil) }
        // The name sits low in the circle, where it is narrower.
        centred(item.title + (item.choice == .folder ? " ▸" : ""), at: NSPoint(x: c.x, y: c.y - up * side * 0.20), width: side * 0.80, size: side < 84 ? 10 : 11,
                item.off ? Look.offText : Look.text)
    }

    private func draw(_ i: NSImage?, at p: NSPoint, side: CGFloat?) {
        guard let i else { return }
        let z = side.map { NSSize(width: $0, height: $0) } ?? i.size
        i.draw(in: NSRect(x: p.x - z.width / 2, y: p.y - z.height / 2, width: z.width, height: z.height), from: .zero, operation: .sourceOver,
               fraction: 1, respectFlipped: true, hints: nil)
    }
}

/// The menu, drawn like the real one: 2 to 8 orbs round a middle, the first at the top, the rest clockwise. Eight orbs are made once
/// and reused, so none disappears while a click on it is being handled.
final class OrbRing: NSView {
    let orbs = (0..<8).map { _ in Orb(frame: .zero) }
    private(set) var count = 0
    /// The items on show, by id: what tacquins is the item, whichever orb draws it.
    private(set) var ids: [String] = []
    /// Orbs that are gone and still fading, behind the others.
    let ghosts = NSView()
    /// The icon of the app whose menu this is, in the middle.
    let middle = NSImageView()
    // Tacquin's HUD (Ink.orbit, Ink.dotR).
    static let orbit: CGFloat = 130, radius: CGFloat = 53.7

    init() {
        super.init(frame: .zero)
        ghosts.wantsLayer = true
        ghosts.autoresizingMask = [.width, .height]
        addSubview(ghosts)
        addSubview(middle)
        middle.imageScaling = .scaleProportionallyUpOrDown
        middle.setAccessibilityElement(false)
        for o in orbs {
            o.title = ""
            o.isBordered = false
            addSubview(o)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    required init?(coder: NSCoder) { nil }

    enum Change: Equatable {
        /// The same menu, perhaps with other items.
        case same
        /// Another one, out of the orb that opens it; nil: out of the middle.
        case out(of: Int?)
        /// Back to the one it was opened from, into that orb.
        case into(Int)
    }

    /// `set` gives the orbs their items, whose ids are `new`. Everything is in its place when this returns.
    func show(_ new: [String], _ change: Change, _ set: () -> Void) {
        let other = new != ids || change != .same, moves = other && Motion.live && !ids.isEmpty
        if moves { layoutSubtreeIfNeeded() }
        let was = zip(ids, orbs).map { (id: $0, place: $1.frame, seen: $1.seen) }
        var gone: [(picture: CGImage?, at: CGRect)] = [], source = CGRect(x: bounds.midX, y: bounds.midY, width: 0, height: 0).insetBy(dx: -orbs[0].frame.width / 2, dy: -orbs[0].frame.width / 2)
        if moves {
            switch change {
            case .same: gone = was.indices.filter { !new.contains(was[$0].id) }.map { (orbs[$0].portrait, was[$0].seen.frame) }
            case .into: gone = Motion.reduced() ? [] : was.indices.map { (orbs[$0].portrait, was[$0].seen.frame) }
            case .out(let i): if let i, was.indices.contains(i) { source = was[i].seen.frame }
            }
        }
        set()
        guard other else { return }
        (ids, count) = (new, new.count)
        needsLayout = true
        layoutSubtreeIfNeeded()
        guard moves else { orbs.forEach { $0.land() }; return }
        let now = Motion.now()
        for (i, (id, o)) in zip(new, orbs).enumerated() {
            switch change {
            case .same:
                guard let k = was.firstIndex(where: { $0.id == id }) else { o.tacquin(from: Seen(frame: o.frame.scaled(Motion.small), born: now)); continue }
                if k != i || was[k].place != o.frame { o.tacquin(from: was[k].seen) }
            case .out: o.tacquin(from: Seen(frame: source.scaled(Motion.seed), born: now))
            case .into: o.tacquin(from: Seen(frame: o.frame, born: now + (Motion.reduced() ? 0 : Motion.wait)))
            }
        }
        orbs.dropFirst(new.count).forEach { $0.land() }
        var end: CGRect?
        if case .into(let i) = change, i < min(new.count, orbs.count) { end = orbs[i].frame.scaled(Motion.seed) }
        leave(gone.map { ($0.picture, $0.at, end ?? $0.at.scaled(Motion.small)) }, back: end != nil)
    }

    private func leave(_ gone: [(picture: CGImage?, at: CGRect, end: CGRect)], back: Bool) {
        guard !gone.isEmpty, let stage = ghosts.layer else { return }
        let layers = gone.map { g in
            let l = CALayer()
            l.contents = g.picture
            l.frame = g.end
            l.opacity = 0
            return l
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated { layers.forEach { $0.removeFromSuperlayer() } } }
        for (l, g) in zip(layers, gone) {
            stage.addSublayer(l)
            // On its way back it stays in sight long enough to be followed.
            Motion.fade(l, from: 1, back ? Motion.back : Motion.leave, back ? CAMediaTimingFunction(name: .easeInEaseOut) : Motion.out, key: "leave")
            if !Motion.reduced() { Motion.run(l, g.at.offset(to: g.end), .zero, key: "tacquin") }
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        let s = min((min(bounds.width, bounds.height) - 2) / (2 * (Self.orbit + Self.radius)), 1.15), c = NSPoint(x: bounds.midX, y: bounds.midY)
        // From seven on they would touch: a little smaller, with a gap.
        let r = s * min(Self.radius, Self.orbit * sin(.pi / CGFloat(max(count, 2))) - 2.5)
        for (i, o) in orbs.enumerated() {
            o.isHidden = i >= count
            let p = RingGeometry.point(degrees: Double(i) * 360 / Double(max(count, 1)), radius: Self.orbit * s)
            o.frame = NSRect(x: c.x + p.x - r, y: c.y + p.y - r, width: 2 * r, height: 2 * r)
        }
        middle.frame = NSRect(x: c.x - 22 * s, y: c.y - 22 * s, width: 44 * s, height: 44 * s)
    }
}

/// The light under the chosen menu.
final class Glow: NSView, Gliding {
    var flight: Flight?
    override func draw(_ dirtyRect: NSRect) {
        Look.wedgeOn.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: MenuRow.round, yRadius: MenuRow.round).fill()
    }
}

/// The list of menus. The light under the chosen one slides from row to row.
final class MenuList: NSStackView {
    let glow = Glow()
    private weak var lit: NSView?

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        spacing = 2
        glow.wantsLayer = true
        glow.isHidden = true
        addSubview(glow)
    }

    required init?(coder: NSCoder) { nil }

    /// nil: none of them is chosen. The rows must be in their places.
    func light(_ row: NSView?) {
        // In the list's own coordinates a row's place changes with the number of rows; in what holds the list it does not.
        let was = glow.isHidden ? nil : Seen(frame: convert(glow.seen.frame, to: superview), speed: glow.seen.speed), place = convert(glow.frame, to: superview)
        lit = row
        follow()
        if !glow.isHidden, was != nil, convert(glow.frame, to: superview) == place { return }
        guard Motion.live, !glow.isHidden else { glow.land(); return }
        glow.tacquin(from: was.map { Seen(frame: convert($0.frame, from: superview), speed: $0.speed) } ?? Seen(frame: glow.frame, born: Motion.now()))
    }

    private func follow() {
        glow.isHidden = lit == nil
        if let lit, glow.frame != lit.frame { glow.frame = lit.frame }
    }

    override func layout() { super.layout(); follow() }
}

/// One menu in the list: an icon and a name.
final class MenuRow: DrawnButton {
    static let round: CGFloat = 10
    var key = ""
    /// Tab reaches it; a click does not take the keyboard, or a name being typed would be entered, and the rows sorted again, under the pointer.
    override var acceptsFirstResponder: Bool { NSApp.currentEvent?.type != .leftMouseDown }
    /// Outside the list there is no light to slide under it.
    var lightsItself = false
    override var outline: NSBezierPath { NSBezierPath(roundedRect: bounds, xRadius: Self.round, yRadius: Self.round) }
    override var corner: CGFloat { Self.round }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 36) }

    override func draw(_ dirtyRect: NSRect) {
        if chosen, lightsItself {
            Look.wedgeOn.setFill()
            outline.fill()
        }
        if let image {
            let k = 20 / max(image.size.width, image.size.height, 1), z = NSSize(width: image.size.width * k, height: image.size.height * k)
            image.draw(in: NSRect(x: 20 - z.width / 2, y: bounds.midY - z.height / 2, width: z.width, height: z.height), from: .zero,
                       operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        (title as NSString).draw(in: NSRect(x: 40, y: bounds.midY - 9, width: bounds.width - 50, height: 18),
                                 withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: chosen ? .medium : .regular),
                                                  .foregroundColor: chosen ? Look.text : Look.text2, .paragraphStyle: style])
    }
}

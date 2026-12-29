// App — the guided setup's own views: its two buttons, the progress dots and the picture, drawn in code. What they say comes from
// InputCore (SetupScreen). Colours are the system's, resolved as they are drawn, so light and dark both follow.
import AppKit
import InputCore

/// The icon's own indigo, not the Mac's accent: with the Graphite accent a switch that is on looks off, and macOS greys its own big
/// button in a window that is not the active app's, which this one never is.
private let tint = NSColor(srgbRed: 0.36, green: 0.33, blue: 0.93, alpha: 1)

/// The big button (tag 0, a filled capsule), or the quiet one in the corner. The first click counts: Tacquin is never the active app.
final class SetupButton: NSButton {
    init(_ b: SetupScreen.Button, tag: Int, target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        title = b.title
        self.tag = tag
        self.target = target
        self.action = action
        isBordered = false
        setAccessibilityLabel(b.title)
        setAccessibilityHelp(b.help)
        if tag == 0 {
            isTransparent = true                     // drawn below
            widthAnchor.constraint(greaterThanOrEqualToConstant: max(220, name.size().width + 56)).isActive = true
            heightAnchor.constraint(equalToConstant: 40).isActive = true
        } else {
            attributedTitle = NSAttributedString(string: b.title, attributes: [.font: NSFont.systemFont(ofSize: 12.5), .foregroundColor: NSColor.secondaryLabelColor])
        }
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var name: NSAttributedString { NSAttributedString(string: title, attributes: [.font: NSFont.systemFont(ofSize: 14.5, weight: .semibold), .foregroundColor: NSColor.white]) }
    private var capsule: NSBezierPath { NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2) }
    override func draw(_ dirtyRect: NSRect) {
        guard tag == 0 else { super.draw(dirtyRect); return }
        (isHighlighted ? tint.blended(withFraction: 0.2, of: .black) ?? tint : tint).setFill()
        capsule.fill()
        let s = name.size()
        name.draw(at: NSPoint(x: bounds.midX - s.width / 2, y: bounds.midY - s.height / 2))
    }
    override var focusRingMaskBounds: NSRect { tag == 0 ? bounds : super.focusRingMaskBounds }
    override func drawFocusRingMask() { if tag == 0 { capsule.fill() } else { super.drawFocusRingMask() } }
}

/// "Step 2 of 4".
final class SetupDots: NSView {
    private let position: Int, count: Int
    init(position: Int, count: Int) {
        (self.position, self.count) = (position, count)
        super.init(frame: .zero)
        setAccessibilityElement(count > 0)
        setAccessibilityRole(.staticText)
        setAccessibilityValue("Step \(position) of \(count)")
    }
    required init?(coder: NSCoder) { fatalError("not used") }
    override var intrinsicContentSize: NSSize { NSSize(width: max(0, count * 14 - 8), height: 6) }
    override func draw(_ dirtyRect: NSRect) {
        for i in 0..<count {
            (i == position - 1 ? tint : i < position ? .secondaryLabelColor : .tertiaryLabelColor).setFill()
            NSBezierPath(ovalIn: NSRect(x: i * 14, y: 0, width: 6, height: 6)).fill()
        }
    }
}

/// The picture of a step. The switch and the tap move gently while the window is on screen, never under Reduce Motion. The app to drag
/// is a plain file drag of Tacquin.app, a copy, and only out of Tacquin.
final class SetupPicture: NSView, NSDraggingSource {
    static let size = NSSize(width: 392, height: 112)
    private let screen: SetupScreen, appIcon: NSImage, dragged: () -> Void
    private var link: CADisplayLink?, start: CFTimeInterval?
    /// 1: the switch is on, the fingers are down. What stands still shows that.
    private var phase: CGFloat = 1 { didSet { if phase != oldValue { needsDisplay = true } } }
    private var press: NSEvent?

    init(_ screen: SetupScreen, appIcon: NSImage, dragged: @escaping () -> Void) {
        (self.screen, self.appIcon, self.dragged) = (screen, appIcon, dragged)
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(Self.words(screen.picture))
        if case .drag = screen.picture { toolTip = Setup.dragText }
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private static func words(_ p: SetupScreen.Picture) -> String {
        switch p {
        case .move: return "Tacquin goes into the Applications folder"
        case .toggle(_, let name, _): return "In System Settings, the switch next to \(name) is on"
        case .choice(_, let name, let value): return "In System Settings, \(name) is set to \(value)"
        case .drag: return "\(Setup.dragTitle) \(Setup.dragText)"
        case .trackpad: return "Three fingers tap the trackpad"
        }
    }

    // MARK: Motion

    private var moves: Bool {
        switch screen.picture {
        case .toggle(_, _, let on): return !on
        case .trackpad: return !screen.ticked
        default: return false
        }
    }

    /// The link holds this view, so it goes with the window. It is paused while the window is out of sight.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil, moves, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let l = displayLink(target: self, selector: #selector(step(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func step(_ l: CADisplayLink) {
        let t0 = start ?? l.timestamp
        start = t0
        /// Up over `a`, down over `b`, eased; seconds into a round of `length`.
        func wave(_ length: Double, _ a: ClosedRange<Double>, _ b: ClosedRange<Double>) -> CGFloat {
            let t = (l.timestamp - t0).truncatingRemainder(dividingBy: length)
            func ease(_ r: ClosedRange<Double>) -> Double { let x = min(1, max(0, (t - r.lowerBound) / (r.upperBound - r.lowerBound))); return x * x * (3 - 2 * x) }
            return ease(a) - ease(b)
        }
        if case .trackpad = screen.picture { phase = wave(2.4, 0.7...0.95, 1.15...1.6) } else { phase = wave(3.6, 0.9...1.25, 3.1...3.5) }
    }

    // MARK: Drawing

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { if case .drag = screen.picture { return false } else { return true } }

    override func draw(_ dirtyRect: NSRect) {
        switch screen.picture {
        case .move: drawMove()
        case .toggle(let setting, let name, _):
            let row = drawRow(setting)
            icon(appIcon, NSRect(x: row.minX + 14, y: row.midY - 16, width: 32, height: 32))
            text(name, 13.5, .regular, .labelColor, at: NSPoint(x: row.minX + 56, y: row.midY))
            drawSwitch(NSRect(x: row.maxX - 16 - 46, y: row.midY - 12, width: 46, height: 24))
        case .choice(let setting, let name, let value):
            let row = drawRow(setting)
            text(name, 13.5, .regular, .labelColor, at: NSPoint(x: row.minX + 16, y: row.midY))
            symbol("chevron.up.chevron.down", 10, .secondaryLabelColor, in: NSRect(x: row.maxX - 28, y: row.midY - 8, width: 14, height: 16))
            text(value, 13.5, .regular, .secondaryLabelColor, at: NSPoint(x: row.maxX - 34, y: row.midY), right: true)
        case .drag: drawTile()
        case .trackpad: drawTrackpad()
        }
    }

    private func drawMove() {
        let side: CGFloat = 76, y = (bounds.height - side) / 2
        icon(appIcon, NSRect(x: bounds.midX - 128, y: y, width: side, height: side))
        icon(NSWorkspace.shared.icon(forFile: "/Applications"), NSRect(x: bounds.midX + 52, y: y, width: side, height: side))
        symbol("arrow.right", 24, .secondaryLabelColor, in: NSRect(x: bounds.midX - 20, y: bounds.midY - 16, width: 40, height: 32))
    }

    /// The setting's place in System Settings, and an empty row under it.
    private func drawRow(_ setting: String) -> NSRect {
        text(setting, 11.5, .medium, .secondaryLabelColor, at: NSPoint(x: 6, y: 22))
        let row = NSRect(x: 0, y: 40, width: bounds.width, height: 56)
        card(row, 14)
        return row
    }

    private func card(_ r: NSRect, _ radius: CGFloat) {
        let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        NSColor.quaternarySystemFill.setFill()
        p.fill()
        NSColor.separatorColor.setStroke()
        p.stroke()
    }

    private func drawSwitch(_ r: NSRect) {
        let track = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        NSColor.tertiarySystemFill.setFill()
        track.fill()
        tint.withAlphaComponent(phase).setFill()
        track.fill()
        let knob = NSRect(x: r.minX + 2 + (r.width - 30) * phase, y: r.minY + 2, width: 26, height: r.height - 4)
        NSGraphicsContext.saveGraphicsState()
        let s = NSShadow()
        s.shadowColor = NSColor.black.withAlphaComponent(0.22)
        s.shadowBlurRadius = 2.5
        s.shadowOffset = NSSize(width: 0, height: -1)
        s.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: knob, xRadius: knob.height / 2, yRadius: knob.height / 2).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    private var tileIcon: NSRect { NSRect(x: 24, y: bounds.midY - 36, width: 72, height: 72) }

    private func drawTile() {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 18, yRadius: 18)
        tint.withAlphaComponent(0.08).setFill()
        p.fill()
        p.lineWidth = 1.5
        p.setLineDash([6, 5], count: 2, phase: 0)
        tint.withAlphaComponent(0.7).setStroke()
        p.stroke()
        icon(appIcon, tileIcon)
        text(Setup.dragTitle, 14, .semibold, .labelColor, at: NSPoint(x: 114, y: bounds.midY - 11))
        text(Setup.dragText, 13.5, .regular, .secondaryLabelColor, at: NSPoint(x: 114, y: bounds.midY + 11))
        symbol("arrow.right", 20, tint, in: NSRect(x: bounds.maxX - 52, y: bounds.midY - 14, width: 30, height: 28))
    }

    private func drawTrackpad() {
        let pad = NSRect(x: bounds.midX - 84, y: 1, width: 168, height: 110)
        card(pad, 16)
        for (dx, dy) in [(-34.0, 5.0), (0, -7), (34, 3)] {
            let c = NSPoint(x: pad.midX + dx, y: pad.midY + dy)
            func disc(_ r: CGFloat, _ a: CGFloat) {
                tint.withAlphaComponent(a).setFill()
                NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill()
            }
            disc(9 + 7 * phase, 0.18 * phase)
            disc(10 - phase, 0.3 + 0.7 * phase)
        }
    }

    private func icon(_ image: NSImage, _ r: NSRect) { image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue]) }

    private func symbol(_ name: String, _ size: CGFloat, _ colour: NSColor, in r: NSRect) {
        guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium).applying(.init(paletteColors: [colour]))) else { return }
        icon(i, NSRect(x: r.midX - i.size.width / 2, y: r.midY - i.size.height / 2, width: i.size.width, height: i.size.height))
    }

    /// One line, centred on `at.y`.
    private func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ colour: NSColor, at p: NSPoint, right: Bool = false) {
        let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: colour]), b = a.size()
        a.draw(at: NSPoint(x: right ? p.x - b.width : p.x, y: p.y - b.height / 2))
    }

    // MARK: Dragging the app into System Settings

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { if case .drag = screen.picture { addCursorRect(bounds, cursor: .openHand) } }

    override func mouseDown(with e: NSEvent) { if case .drag = screen.picture { press = e } else { super.mouseDown(with: e) } }
    override func mouseUp(with e: NSEvent) { press = nil }
    override func mouseDragged(with e: NSEvent) {
        guard let p = press, let item = dragItem(), hypot(e.locationInWindow.x - p.locationInWindow.x, e.locationInWindow.y - p.locationInWindow.y) >= 4 else { return }
        press = nil
        beginDraggingSession(with: [item], event: p, source: self)
    }

    /// The app itself, as Finder would hand it over; nil where there is nothing to drag.
    func dragItem() -> NSDraggingItem? {
        guard case .drag(let path) = screen.picture else { return nil }
        let i = NSDraggingItem(pasteboardWriter: URL(fileURLWithPath: path) as NSURL)
        i.setDraggingFrame(tileIcon, contents: appIcon)
        return i
    }

    static func offers(_ context: NSDraggingContext) -> NSDragOperation { context == .outsideApplication ? .copy : [] }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { Self.offers(context) }
    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { dragged() }
}

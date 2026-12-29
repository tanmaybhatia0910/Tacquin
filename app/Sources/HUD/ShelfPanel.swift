// HUD — the shelf's panel (ShellCore/Shelf): a small tile of the ring's glass that holds files until they are dragged out together. It
// takes the mouse in its own rectangle and nowhere else, never becomes key and never activates Tacquin. What it says and what happens
// to the files is App's (DropShelf), through the callbacks.
import AppKit
import ShellCore
import SwiftUI

@MainActor
public final class ShelfPanel {
    let panel: NSPanel
    let view = ShelfView()
    private let glass = NSHostingView(rootView: GlassBody())

    /// Files are held over it, and what their source allows; returns the answer.
    public var over: (DropOps) -> DropOps = { _ in [] }
    /// Let go on it, of this pasteboard count; returns whether they were taken.
    public var drop: (Int) -> Bool = { _ in false }
    /// The files are being pulled off it: App looks at them again and answers with `drag`.
    public var pulled: () -> Void = {}
    /// The drag off it has ended, with what the place it was dropped on did (none: nothing).
    public var ended: (DropOps) -> Void = { _ in }
    /// A click on the files: another way out of it, for an app that takes no drag.
    public var clicked: () -> Void = {}
    /// The x.
    public var away: () -> Void = {}

    public var isShown: Bool { panel.isVisible }
    /// Files are held over it.
    public var isLit: Bool { view.lit }

    public init() {
        panel = NonActivatingPanel(contentRect: NSRect(origin: .zero, size: ShelfView.tile), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true                 // below the rings, so one that opens over it is whole
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        panel.allowsToolTipsWhenApplicationIsInactive = true
        let host = NSView(frame: NSRect(origin: .zero, size: ShelfView.tile))
        host.wantsLayer = true
        glass.sizingOptions = []
        glass.setAccessibilityElement(false)
        glass.setAccessibilityChildren([])
        for v in [glass, view] as [NSView] {
            v.frame = host.bounds
            v.autoresizingMask = [.width, .height]
            host.addSubview(v)
        }
        view.owner = self
        panel.contentView = host
    }

    /// `icons`: of the files on top, the newest last; none: only words. `at`: opens beside this point of a screen; nil: where it stands.
    public func show(_ words: String, icons: [CGImage], at: (Point, Rect)?) {
        let size = view.set(words, icons)
        let f = panel.frame, old = Rect(x: f.minX, y: f.minY, width: f.width, height: f.height)
        var o = Point(x: old.x, y: old.y)
        if let (p, screen) = at {
            o = Shelf.place(width: size.width, height: size.height, at: p, in: screen)
        } else if size != f.size, let s = (panel.screen ?? NSScreen.main)?.visibleFrame {
            o = Shelf.turn(old, width: size.width, height: size.height, in: Rect(x: s.minX, y: s.minY, width: s.width, height: s.height))
        }
        glass.rootView = GlassBody(outline: Path(view.outline), dark: NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency, size: size)
        panel.setFrame(NSRect(x: o.x, y: o.y, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
    }

    public func hide() { panel.orderOut(nil) }

    /// Whether it stands wholly on this screen.
    public func stands(on screen: Rect) -> Bool {
        let f = panel.frame
        return isShown && screen.contains(Rect(x: f.minX, y: f.minY, width: f.width, height: f.height))
    }

    /// All of them in one drag, if the button that pulled them is still down.
    public func drag(_ files: [(url: URL, icon: CGImage?)]) -> Bool {
        guard let press = view.pull, NSEvent.pressedMouseButtons & 1 == 1 else { return false }
        view.pull = nil
        view.beginDraggingSession(with: view.items(files), event: press, source: view).draggingFormation = .pile
        return true
    }
}

final class ShelfView: NSView, NSDraggingSource {
    static let tile = CGSize(width: 132, height: 132), bar: CGFloat = 28, icon: CGFloat = 54
    weak var owner: ShelfPanel?
    private(set) var outline: CGPath = CGMutablePath()
    private(set) var lit = false { didSet { layer?.backgroundColor = lit ? NSColor(white: 1, alpha: 0.28).cgColor : nil } }
    private var holds = false
    /// The press that may become a drag, and the one that has: it waits for `ShelfPanel.drag`.
    private var press: NSEvent?
    var pull: NSEvent?
    private let rim = GlassRing.bodyRim(), close = CloseButton()

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.tile))
        wantsLayer = true
        layer?.contentsScale = GlassRing.scale
        layer?.addSublayer(rim.layer)
        layer?.masksToBounds = true
        registerForDraggedTypes([.fileURL])
        close.isTransparent = true                   // the tile's own drawing has the x
        close.toolTip = "Put the shelf away. The files stay on it."
        close.setAccessibilityLabel("Put the shelf away")
        close.target = self
        close.action = #selector(putAway)
        addSubview(close)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    @objc private func putAway() { owner?.away() }

    // MARK: Drawing

    /// Draws it anew; returns its size: the tile, or one line of words.
    func set(_ words: String, _ icons: [CGImage]) -> CGSize {
        holds = !icons.isEmpty
        let text = GlassRing.text(words, 12, 1), wide = text.size()
        let size = holds ? Self.tile : CGSize(width: (wide.width + 56).rounded(.up), height: 40)
        let radius = holds ? 30 : size.height / 2, x = CGPoint(x: 20, y: size.height - 20)
        outline = CGPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1), cornerWidth: radius, cornerHeight: radius, transform: nil)
        toolTip = holds ? "Drag the files out, all at once. Or click to copy them, then press ⌘V in the other app." : nil
        setAccessibilityLabel("Shelf. \(words)")
        CATransaction.begin(); defer { CATransaction.commit() }
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = radius
        rim.layer.frame = CGRect(origin: .zero, size: size)
        rim.set(outline)
        close.frame = CGRect(x: x.x - 14, y: x.y - 14, width: 28, height: 28)
        layer?.contents = GlassRing.image(size) { g in
            for (icon, (box, angle)) in zip(icons, Self.stack(icons.count)) {
                g.saveGState()
                g.setShadow(offset: CGSize(width: 0, height: -1), blur: 6, color: NSColor.black.withAlphaComponent(0.5).cgColor)
                g.translateBy(x: box.midX, y: box.midY); g.rotate(by: angle * .pi / 180)
                g.draw(icon, in: CGRect(x: -box.width / 2, y: -box.height / 2, width: box.width, height: box.height))
                g.restoreGState()
            }
            let at = self.holds ? CGPoint(x: (size.width - wide.width) / 2, y: 13) : CGPoint(x: 38, y: (size.height - wide.height) / 2)
            GlassRing.shade(g, CGRect(origin: at, size: wide))
            text.draw(at: at)
            if self.holds {                          // the bar that moves it
                GlassRing.shade(g, CGRect(x: size.width / 2 - 16, y: size.height - 16, width: 32, height: 8))
                g.setFillColor(NSColor(white: 1, alpha: 0.75).cgColor)
                g.addPath(CGPath(roundedRect: CGRect(x: size.width / 2 - 13, y: size.height - 13, width: 26, height: 3), cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
                g.fillPath()
            }
            GlassRing.shade(g, CGRect(x: x.x - 8, y: x.y - 14, width: 16, height: 28), 0.65)
            g.setStrokeColor(NSColor(white: 1, alpha: 0.95).cgColor); g.setLineWidth(1.6); g.setLineCap(.round)
            for s in [CGFloat(1), -1] { g.move(to: CGPoint(x: x.x - 3.5, y: x.y - 3.5 * s)); g.addLine(to: CGPoint(x: x.x + 3.5, y: x.y + 3.5 * s)) }
            g.strokePath()
        }
        return size
    }

    /// The icons' places, the newest on top and straight; the ones below it look out at the sides.
    static func stack(_ n: Int) -> [(box: CGRect, angle: CGFloat)] {
        [(-13.0, 3.0, 9.0), (13, 3, -9), (0, 0, 0)].suffix(n).map { (CGRect(x: tile.width / 2 - icon / 2 + $0, y: 40 + $1, width: icon, height: icon), $2) }
    }

    // MARK: The mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// The bar moves the tile, the rest of it pulls the files off; the line of words only moves.
    override func mouseDown(with e: NSEvent) {
        (press, pull) = (nil, nil)
        if holds, convert(e.locationInWindow, from: nil).y < bounds.height - Self.bar { press = e } else { window?.performDrag(with: e) }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let p = press, hypot(e.locationInWindow.x - p.locationInWindow.x, e.locationInWindow.y - p.locationInWindow.y) >= 4 else { return }
        (press, pull) = (nil, p)
        owner?.pulled()
    }
    override func mouseUp(with e: NSEvent) {
        let click = press != nil
        (press, pull) = (nil, nil)
        if click { owner?.clicked() }
    }

    // MARK: Out

    func items(_ files: [(url: URL, icon: CGImage?)]) -> [NSDraggingItem] {
        let box = Self.stack(1)[0].box
        return files.map { f in
            let i = NSDraggingItem(pasteboardWriter: f.url as NSURL)
            i.setDraggingFrame(box, contents: f.icon.map { NSImage(cgImage: $0, size: box.size) })
            return i
        }
    }
    /// Nothing of Tacquin's own takes them: dropped back on the shelf they would count as handed over.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? NSDragOperation(rawValue: Shelf.offers.rawValue) : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) { owner?.ended(DropOps(rawValue: operation.rawValue)) }

    // MARK: In

    private func over(_ i: NSDraggingInfo) -> NSDragOperation {
        let a = owner?.over(DropOps(rawValue: i.draggingSourceOperationMask.rawValue)) ?? []
        lit = !a.isEmpty
        return NSDragOperation(rawValue: a.rawValue)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { over(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { over(sender) }
    override func draggingExited(_ sender: NSDraggingInfo?) { lit = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { lit = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { lit = false; return owner?.drop(sender.draggingPasteboard.changeCount) ?? false }
}

/// Tacquin is never the active app, so the first click is the only one.
private final class CloseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

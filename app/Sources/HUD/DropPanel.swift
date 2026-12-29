// HUD — the drop ring's panel (ShellCore/DropRing): the ring's own panel and glass once more, with a view on top that takes drags
// of files. It takes the mouse only while a drag is under way (`takesMouse`), never becomes key and never activates Tacquin.
// Everything it says is App's (DropRing), through the callbacks.
import AppKit
import ShellCore

@MainActor
public final class DropPanel {
    let hud: HUDPanel
    private let taker: DropTaker
    private var targets: [DropTarget] = []
    private var lit: Int?

    /// The status item's "Haptic feedback" switch, as the ring's.
    public var haptics = true
    /// The file is over place k (nil: none), and what its source allows; returns the answer.
    public var over: (Int?, DropOps) -> DropOps = { _, _ in [] }
    /// Let go over place k, of this pasteboard count; returns whether it was taken.
    public var drop: (Int?, Int) -> Bool = { _, _ in false }
    /// The drag ended, here or anywhere.
    public var ended: () -> Void = {}

    public var takesMouse: Bool {
        get { !hud.panel.ignoresMouseEvents }
        set { hud.panel.ignoresMouseEvents = !newValue }
    }

    public init(config: ShellConfig) {
        hud = HUDPanel(config: config)               // ignores the mouse until told otherwise
        taker = DropTaker(frame: NSRect(origin: .zero, size: hud.size))
        taker.owner = self
        hud.panel.contentView?.addSubview(taker)
    }

    /// `icons`: an app's icon for each target that is one.
    public func show(_ p: Placement, _ targets: [DropTarget], icons: [NSImage?], caption: String) {
        self.targets = targets
        lit = nil
        let ring = hud.mirror
        if ring.plates[targets.count] == nil { ring.plates[targets.count] = InkPlates(n: targets.count) }   // a ring of one: never a menu's
        let model = RingModel.drop(targets, lit: nil, caption: caption)
        ring.load(symbols: model.faces.compactMap(\.icon))
        ring.icons = icons
        hud.show(p)
        ring.show(model)
        ring.needsDisplay = true                     // other icons under the same names
    }

    public func light(_ k: Int?, caption: String) {
        if haptics, let k, k != lit { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
        lit = k
        if hud.isShown { hud.mirror.show(RingModel.drop(targets, lit: k, caption: caption)) }   // a close keeps the last ring
    }

    public func say(_ words: String) { light(lit, caption: words) }

    public func hide() {
        takesMouse = false
        if hud.isShown { hud.hide() }
    }

    /// The place under a point given from the ring's centre.
    public func hit(_ at: Point) -> Int? {
        guard let centres = hud.mirror.plates[targets.count]?.centres else { return nil }
        return DropRules.hit(at, centres: centres.map { Point(x: $0.x - Ink.C.x, y: $0.y - Ink.C.y) }, radius: Ink.dotR)
    }
}

extension InkRingView {
    /// A ring that is no menu's: `update` without the reducer's state.
    func show(_ next: RingModel) {
        guard next != model || next.caption != locationCaption else { return }
        noteLit(next)
        model = next
        locationCaption = next.caption
        needsDisplay = true
    }
}

final class DropTaker: NSView {
    weak var owner: DropPanel?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func place(_ i: NSDraggingInfo) -> Int? {
        let p = convert(i.draggingLocation, from: nil)
        return owner?.hit(Point(x: p.x - bounds.midX, y: p.y - bounds.midY))
    }
    private func over(_ i: NSDraggingInfo) -> NSDragOperation {
        NSDragOperation(rawValue: owner?.over(place(i), DropOps(rawValue: i.draggingSourceOperationMask.rawValue)).rawValue ?? 0)
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { over(sender) }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { over(sender) }   // also while it is held still
    override func draggingExited(_ sender: NSDraggingInfo?) { _ = owner?.over(nil, []) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { owner?.drop(place(sender), sender.draggingPasteboard.changeCount) ?? false }
    override func draggingEnded(_ sender: NSDraggingInfo) { owner?.ended() }
}

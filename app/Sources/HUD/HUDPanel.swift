// HUD — one non-activating, mouse-transparent panel drawing the dot ring (InkRing.swift). Paths and symbols are cached at launch.
import AppKit
import QuartzCore
import ShellCore
import TapCore

final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
public final class HUDPanel {
    let panel: NSPanel
    let mirror: InkRingView
    /// Display names of pins 1–12 (index k-1). Set when the pins are read, never at open.
    var pinNames: [String?] = []
    public private(set) var isShown = false
    /// The recent-file ids of the last ring drawn: frozen in the name table while it is up.
    private var openRecents: [UInt64] = []

    /// The status item's "Haptic feedback" switch: a tick each time another live item lights.
    public var haptics = true
    private var lit: LitItem?

    /// A square round the disc; inside Placement's 520 x 536 pt reservation, centred on the placement centre.
    var size: NSSize { NSSize(width: Ink.side, height: Ink.side) }

    public init(config: ShellConfig) {
        let w = Ink.side, h = Ink.side
        panel = NonActivatingPanel(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.animationBehavior = .none
        mirror = InkRingView(frame: NSRect(x: 0, y: 0, width: w, height: h), config: config)
        if let body = mirror.glass?.body {
            let host = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))       // theme 2: Liquid Glass behind the drawing
            host.wantsLayer = true
            host.addSubview(body)
            host.addSubview(mirror)
            host.setAccessibilityElement(false)
            host.setAccessibilityChildren([])
            panel.contentView = host
        } else {
            panel.contentView = mirror
        }
        panel.setAccessibilityElement(false)
        panel.setAccessibilityChildren([])
    }

    /// Pin names and icons, loaded here (at launch and on a Dock change) so an open constructs nothing (13 §8).
    public func setPins(names: [String?], iconPaths: [String?]) {
        pinNames = names
        mirror.icons = iconPaths.map { p -> NSImage? in
            guard let p else { return nil }
            let img = NSWorkspace.shared.icon(forFile: p)
            img.size = NSSize(width: 32, height: 32)
            return img
        }
        mirror.needsDisplay = true
    }

    /// docs/19 §4: the recent files' names and icons for a new list, on Main in the turn that gives the reducer its ids (never
    /// at open). The open ring keeps what it shows, to the end of its close.
    public func setRecents(_ list: [(id: UInt64, name: String, icon: CGImage?)]) {
        let open = isShown || mirror.closing != nil ? openRecents : []
        mirror.recents.take(list.map { ($0.id, $0.name, $0.icon.map { NSImage(cgImage: $0, size: NSSize(width: 30, height: 30)) }) }, open: open)
    }

    /// The Recent files switch went off: every name goes at once.
    public func clearRecents() { mirror.forgetRecents() }

    /// Orders the panel front with the card's centre at `p.centre` (AppKit global coordinates, the space of the
    /// `visibleFrame` the placement was clamped to). Never activates anything.
    public func show(_ p: Placement) {
        let s = size
        panel.setFrameOrigin(NSPoint(x: p.centre.x - Double(s.width) / 2, y: p.centre.y - Double(s.height) / 2))
        mirror.stopSplit()                              // cancels a close still playing; alpha back to 1
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        mirror.startSplit(from: Ink.C)                  // one orb splits into the ring; after orderFront so the link fires
        isShown = true
    }

    public func hide() {
        mirror.shownLevel = nil
        isShown = false
        // The ring merges back and fades, then the panel goes; it ignores the mouse, so the close blocks nothing.
        if !mirror.startClose(then: { [weak self] in self?.panel.orderOut(nil) }) {
            mirror.stopSplit()
            panel.orderOut(nil)
        }
    }

    /// Re-reads the state. Draws only when what is shown changed.
    public func render(_ s: ShellState) {
        if s.hud != nil { openRecents = s.recent }
        mirror.update(s, names: pinNames)
        let now = LitItem(RingModel.make(s, pinNames: pinNames), level: s.hud?.level)
        if haptics, LitItem.ticks(from: lit, to: now) {
            // `.now`, not after a draw: Tacquin is never the active app. macOS drops it with no finger on a Force Touch trackpad,
            // or when the user has haptics off.
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        lit = now
    }

    /// docs/11 §15: the menu dial's icons: for each menu an app row names, that app's icon. Loaded when the menu applies, never at open.
    public func setMenuIcons(_ apps: [String: String]) {
        let app = mirror.menuIcons[MenuSet.appKey]
        defer { mirror.menuIcons[MenuSet.appKey] = app }
        mirror.menuIcons = apps.compactMapValues { id in
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
    }

    /// The adaptive menu's icon on the dial: the app in front's own.
    public func setAppIcon(_ icon: NSImage?) { mirror.menuIcons[MenuSet.appKey] = icon }

    /// docs/18 M6: warms the ring paths for each node count of a menu that has just applied, so no open renders
    /// them, and loads the symbols its nodes name. Main, while the HUD is closed (a menu applies only then).
    public func warm(counts: Set<Int>, symbols: Set<String>) {
        mirror.load(symbols: symbols)
        for n in counts where (2...8).contains(n) && mirror.plates[n] == nil { mirror.plates[n] = InkPlates(n: n) }
    }

    /// No timed pulse or animation in the dot ring, including with Reduce Motion enabled.
    public func pulse() {}
}

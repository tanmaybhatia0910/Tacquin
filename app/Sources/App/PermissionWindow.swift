// App — slice 8, 13 §7 PermissionWindow (12 §7); since 2026-12-29 the guided setup, one step per screen (docs/19 §6). It draws
// InputCore's SetupFlow: which step, its words and what a press does are decided there. RunMode's 1 s poll re-reads things while it
// is up, so a switch turned on in System Settings goes on by itself.
// - macOS is asked for a permission only when "Open Settings" is pressed (SetupAct.ask), never as the window appears or is redrawn.
// - A panel that never activates Tacquin: the app in front stays in front, so the ring tried from here shows that app's menu. It is ordered
//   front only when it appears. Once System Settings was opened from here it waits at the side of the screen, above Settings, until the
//   permissions are given: the app is dragged from here into its list, and a next step behind it would not be found (no Dock icon).
// - It cannot be closed while a permission is missing (without them nothing opens), but Quit Tacquin is in sight.
// - Ring open: a click cannot reach the window (the tap swallows it). Where the ring would open over it, the window is out of sight until the
//   ring closes, so the ring stands over, and works on, what is behind it. Its place among the windows does not change.
import AppKit
import InputCore
import ShellCore

@MainActor
final class PermissionWindow: NSObject, NSWindowDelegate {
    private static let width: CGFloat = 480, height: CGFloat = 520, text: CGFloat = 392
    private(set) var window: SetupPanel?
    private(set) var shown: SetupScreen?
    private var flow: SetupFlow
    private var last: SetupNow?
    /// Whose switch it is.
    private let owner: NSImage
    private let missing: () -> [Permission]
    private let perform: (SetupAct) -> Void
    private let dragged: () -> Void

    /// `appPath`: Tacquin.app's path; nil for `tacquin run`, whose grants go to the terminal. `missing` reads the grants at a press; `perform`
    /// carries out an act (`dismiss`: Done or the close button); `dragged`: a drag of the app from here has ended.
    init(appPath: String?, missing: @escaping () -> [Permission], dragged: @escaping () -> Void, perform: @escaping (SetupAct) -> Void) {
        flow = SetupFlow(appPath: appPath)
        let terminal = appPath == nil ? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") : nil
        owner = terminal.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSApplication.shared.applicationIconImage     // not NSApp: nil this early in a launch
        (self.missing, self.dragged, self.perform) = (missing, dragged, perform)
        super.init()
    }

    var isVisible: Bool { window?.isVisible == true }

    func show(_ now: SetupNow) {
        guard let w = build(now) else { window?.orderOut(nil); return }
        ringClosed()
        guard !w.isVisible else { return }
        w.center()
        w.orderFrontRegardless()
    }

    /// The window as `now` wants it, redrawn only when the screen changed; nil: none is wanted. Never shows it (`tacquin check first-run`).
    func build(_ now: SetupNow) -> NSWindow? {
        last = now
        guard let screen = flow.screen(now) else { shown = nil; return nil }
        if let window, screen == shown { return window }
        shown = screen
        let w = window ?? SetupPanel()
        window = w
        w.delegate = self
        w.styleMask = SetupPanel.base.union(screen.closable ? .closable : [])
        for b in [NSWindow.ButtonType.miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        w.title = Setup.title(missing: now.missing)
        let level: NSWindow.Level = screen.floats ? .floating : .normal
        if w.level != level {
            w.level = level
            if level == .normal, w.isVisible { w.orderFrontRegardless() }     // the step in System Settings is done: not left behind it
        }
        w.collectionBehavior = screen.floats ? [.canJoinAllSpaces, .fullScreenAuxiliary] : []   // System Settings may be on another Space
        w.becomesKeyOnlyIfNeeded = screen.floats     // a drag from here must not take the keyboard from System Settings
        let top = NSPoint(x: w.frame.minX, y: w.frame.maxY), v = content(screen)
        w.contentView = v.view
        w.initialFirstResponder = v.first
        let size = NSSize(width: Self.width, height: max(Self.height, v.view.fittingSize.height))
        if w.frame.size != size {
            w.setContentSize(size)
            w.setFrameTopLeftPoint(top)
        }
        return w
    }

    // MARK: The ring

    /// `ring`: where it has just opened. Nothing is built here (13 §8): "That's it" is drawn once it has closed.
    func ringOpened(over ring: NSRect) {
        flow.ringOpened()
        guard let window, window.frame.intersects(ring) else { return }
        window.alphaValue = 0
        window.ignoresMouseEvents = true
    }

    func ringClosed() {
        window?.alphaValue = 1
        window?.ignoresMouseEvents = false
    }

    // MARK: Presses

    @objc private func pressed(_ sender: NSButton) {
        guard let b = sender.tag == 0 ? shown?.main : shown?.second else { return }
        let acts = flow.press(b, missing: missing())
        if let last { _ = build(last) }              // the next step after Skip, or the app to drag, at once
        for act in acts {
            if act == .dismiss { window?.close(); continue }
            if case .open = act { standBeside() }
            perform(act)
        }
    }

    /// Done or the close button (hidden by Tacquin does not come here).
    func windowWillClose(_ notification: Notification) {
        flow.dismissed()
        (shown, last) = (nil, nil)
        perform(.dismiss)
    }

    private func standBeside() {
        guard let w = window, let s = (w.screen ?? NSScreen.main)?.visibleFrame else { return }
        let p = Setup.beside(width: w.frame.width, height: w.frame.height, in: Rect(x: s.minX, y: s.minY, width: s.width, height: s.height))
        let f = NSRect(origin: NSPoint(x: p.x, y: p.y), size: w.frame.size)
        guard w.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { w.setFrame(f, display: true); return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.3; w.animator().setFrame(f, display: true) }
    }

    // MARK: Drawing

    private func content(_ s: SetupScreen) -> (view: NSView, first: NSView?) {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.setAccessibilityElement(false)
        let title = label(s.title, .systemFont(ofSize: 21, weight: .semibold), .labelColor)
        let text = label(s.text, .systemFont(ofSize: 13.5), .secondaryLabelColor)
        let picture = SetupPicture(s, appIcon: owner, dragged: dragged)
        let stack = NSStackView(views: [icon, title, text, picture])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(16, after: icon)
        stack.setCustomSpacing(16, after: text)
        text.heightAnchor.constraint(greaterThanOrEqualToConstant: 50).isActive = true   // three lines: nothing jumps as a tick shortens it
        stack.setCustomSpacing(24, after: picture)
        let main = s.main.map { SetupButton($0, tag: 0, target: self, action: #selector(pressed(_:))) }
        if let main {
            main.keyEquivalent = "\r"
            stack.addArrangedSubview(main)
            stack.setCustomSpacing(12, after: main)
        }
        if let note = s.note { stack.addArrangedSubview(label(note, .systemFont(ofSize: 11.5), .secondaryLabelColor)) }

        let v = NSView()
        let second = s.second.map { SetupButton($0, tag: 1, target: self, action: #selector(pressed(_:))) }
        let dots = SetupDots(position: s.position, count: s.count)
        var views: [NSView] = [stack, dots]
        if let second { views.append(second) }
        var tick: NSImageView?
        if s.ticked, let image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: "Done")?
            .withSymbolConfiguration(.init(pointSize: 25, weight: .semibold).applying(.init(paletteColors: [.white, .systemGreen]))) {
            let t = NSImageView(image: image)
            views.append(t)
            tick = t
        }
        for x in views {
            x.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(x)
        }
        var rules = [
            v.widthAnchor.constraint(equalToConstant: Self.width), v.heightAnchor.constraint(greaterThanOrEqualToConstant: Self.height),
            icon.widthAnchor.constraint(equalToConstant: 76), icon.heightAnchor.constraint(equalToConstant: 76),
            picture.widthAnchor.constraint(equalToConstant: SetupPicture.size.width), picture.heightAnchor.constraint(equalToConstant: SetupPicture.size.height),
            stack.topAnchor.constraint(equalTo: v.topAnchor, constant: 48), stack.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: dots.topAnchor, constant: -20),
            dots.centerXAnchor.constraint(equalTo: v.centerXAnchor), dots.centerYAnchor.constraint(equalTo: v.bottomAnchor, constant: -32),
        ]
        if let second { rules += [second.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 22), second.centerYAnchor.constraint(equalTo: dots.centerYAnchor)] }
        if let tick { rules += [tick.centerXAnchor.constraint(equalTo: icon.trailingAnchor, constant: -8), tick.centerYAnchor.constraint(equalTo: icon.bottomAnchor, constant: -8)] }
        NSLayoutConstraint.activate(rules)
        return (v, main ?? second)
    }

    private func label(_ s: String, _ font: NSFont, _ colour: NSColor) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = font
        l.textColor = colour
        l.alignment = .center
        l.isSelectable = false                       // plain text: Tab goes from button to button
        l.preferredMaxLayoutWidth = Self.text
        l.widthAnchor.constraint(lessThanOrEqualToConstant: Self.text).isActive = true
        return l
    }
}

/// Never makes Tacquin the active app. `nonactivatingPanel` counts only from the start, so every later style keeps it.
final class SetupPanel: NSPanel {
    static let base: NSWindow.StyleMask = [.titled, .fullSizeContentView, .nonactivatingPanel]
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 480, height: 520), styleMask: Self.base, backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isMovableByWindowBackground = true
        autorecalculatesKeyViewLoop = true
    }

    /// Escape leaves the ring, and reaches this window too: it must not close setup for good.
    override func cancelOperation(_ sender: Any?) {}
}

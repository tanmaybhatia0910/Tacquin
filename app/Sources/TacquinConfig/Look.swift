// Tacquin Config look: dark glass tokens, mirroring `Ink` in HUD/InkRing.swift (values from HUD/GlassRing.swift; no code shared,
// TacquinConfig may not import the HUD). Gradients and fonts are made at draw time.
import AppKit

enum Look {
    static let card = NSColor.white.withAlphaComponent(0.045)
    static let rimLight = NSColor.white.withAlphaComponent(0.22)
    static let rimDim = NSColor.white.withAlphaComponent(0.04)
    static let hover = NSColor.white.withAlphaComponent(0.06)
    static let wedgeOn = NSColor.white.withAlphaComponent(0.16)
    static let wedgeRimLight = NSColor.white.withAlphaComponent(0.50)
    static let wedgeRimDim = NSColor.white.withAlphaComponent(0.10)
    static let accent = NSColor(srgbRed: 0.80, green: 0.66, blue: 0.45, alpha: 1)
    static let text = NSColor.white.withAlphaComponent(0.92)
    static let text2 = NSColor.white.withAlphaComponent(0.66)
    static let hint = NSColor.white.withAlphaComponent(0.55)      // floor for readable text
    static let offText = NSColor.white.withAlphaComponent(0.40)   // an item Tacquin loads dead
    static let refused = NSColor(srgbRed: 1, green: 0.50, blue: 0.45, alpha: 1)   // readable on dark glass

    /// The frosted window background: the page's root view.
    @MainActor static func backdrop() -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active
        return v
    }

    static func symbol(_ name: String, _ size: CGFloat, _ colour: NSColor = Look.text) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .regular).applying(.init(paletteColors: [colour])))
    }
}

/// Gradient hairline along a path (HUD glass rim), from the top left to the bottom right.
func rim(_ p: NSBezierPath, _ from: NSColor, _ to: NSColor) {
    guard let ctx = NSGraphicsContext.current?.cgContext else { return }
    ctx.saveGState()
    ctx.addPath(p.cgPath.copy(strokingWithWidth: 1, lineCap: .butt, lineJoin: .round, miterLimit: 10))
    ctx.clip()
    NSGradient(starting: from, ending: to)?.draw(in: p.bounds.insetBy(dx: -1, dy: -1), angle: -45)
    ctx.restoreGState()
}

/// A glass card drawn behind its content. A plain NSView: the content is its only subview and stays the controls' ancestor.
final class GlassCard: NSView {
    init(_ content: NSView, inset: CGFloat) {
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: inset),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -inset),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 18, yRadius: 18)
        Look.card.setFill()
        path.fill()
        rim(path, Look.rimLight, Look.rimDim)
    }
}

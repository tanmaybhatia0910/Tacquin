// HUD — the menu dial (docs/11 §15, owner 2026-12-27): two swiping fingers open an inner circle of 2-8 menus inside the ring,
// each a whole ring of its own, and point at one. It grows out of the centre while the ring's own labels step back; the menu a
// release opens is the solid disc. Both themes draw it. Display only.
import AppKit
import ShellCore

extension Ink {
    /// The dial's outer edge: inside the ring's dots, which reach in to `orbit - dotR`, a hovered one a little more.
    static let dialR = orbit - dotR - 7, dialGap: CGFloat = 4
    static let dialDuration: CFTimeInterval = 0.18
}

/// One option as drawn: what its bitmap shows.
struct DialOption: Equatable {
    let name: String, icon: NSImage?, picked: Bool, radius: CGFloat
}

extension InkRingView {
    /// The symbol of a menu that is no app's, on the solid disc (`symbols` has the light one).
    static let pickedMenu = NSImage(systemSymbolName: "circle.grid.cross", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 20, weight: .regular).applying(.init(paletteColors: [Ink.ink])))

    /// How far open the dial is, 0...1 (1 = settled, or Reduce Motion).
    var dialP: CGFloat {
        guard let t = dialBorn else { return 1 }
        let u = 1 - min(1, max(0, (CACurrentMediaTime() - t) / Ink.dialDuration))
        return CGFloat(1 - u * u * u)
    }

    /// Called before the model changes: the dial appearing starts its growth.
    func noteDial(_ next: RingModel?) {
        guard next?.dial != nil else { dialBorn = nil; return }
        guard model?.dial == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        dialBorn = CACurrentMediaTime()
        startLink()
    }

    /// The options now: where, how large, and what each shows. Empty with no dial open.
    func dialNow(_ m: RingModel) -> [(at: CGPoint, r: CGFloat, option: DialOption)] {
        guard let d = m.dial else { return [] }
        let l = DialLayout(count: d.menus.count, within: Double(Ink.dialR), gap: Double(Ink.dialGap)), p = dialP
        return d.menus.indices.map { k in
            let c = l.centres[k], name = d.menus[k]
            return (CGPoint(x: Ink.C.x + CGFloat(c.x) * p, y: Ink.C.y + CGFloat(c.y) * p), CGFloat(l.radius) * p,
                    DialOption(name: DialView.title(name), icon: menuIcons[name] ?? (k == d.index ? Self.pickedMenu : symbols["circle.grid.cross"]), picked: k == d.index, radius: CGFloat(l.radius)))
        }
    }

    /// The ring's own labels while the dial is over it: they are not what a release picks.
    var ringAlpha: CGFloat { model?.dial == nil ? labelAlpha : labelAlpha * (1 - 0.7 * dialP) }

    /// One option's disc and label, centred on `c`, at full size. `body`: the disc's own colour; nil on glass, which is the disc.
    static func draw(_ o: DialOption, at c: CGPoint, body: NSColor?, picked: NSColor, _ g: CGContext) {
        if let fill = o.picked ? picked : body {
            g.setFillColor(fill.cgColor)
            g.fillEllipse(in: disc(c, o.radius - (body == nil ? 2 : 0)))
        }
        // Seven or eight discs are too small for a name: the icon alone, and the caption under the ring says the one picked.
        let named = o.radius >= 20, side = o.radius * (named ? 0.72 : 1.1)
        if let icon = o.icon {
            let fit = min(side / max(icon.size.width, icon.size.height), 1.5), w = icon.size.width * fit, h = icon.size.height * fit
            icon.draw(in: CGRect(x: c.x - w / 2, y: c.y + (named ? o.radius * 0.24 : 0) - h / 2, width: w, height: h))
        }
        guard named else { return }
        let y = c.y - o.radius * 0.36, colour = o.picked ? Ink.ink : NSColor.white
        let width = 2 * (o.radius * o.radius - pow(o.radius * 0.36 + 4, 2)).squareRoot() - 4       // the chord at the name's foot
        var size = min(11, max(8, o.radius * 0.36)), a = name(o.name, size, colour)
        while a.size().width > width, size > 8 { size -= 0.5; a = name(o.name, size, colour) }
        var cut = o.name
        while a.size().width > width, cut.count > 2 { cut.removeLast(); a = name(cut + "…", size, colour) }
        a.draw(at: CGPoint(x: c.x - a.size().width / 2, y: y - a.size().height / 2))
    }

    private static func name(_ s: String, _ size: CGFloat, _ colour: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: colour])
    }
}

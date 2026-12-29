// App — the owner's mark (2026-12-29; design/icon/make-icon.swift draws the large one) for the menu bar: the same orbit and stroke in a
// heavier cut, since the real one's hairlines vanish at 18 points. A template image, so macOS colours it.
import AppKit

enum MenuBarMark {
    static func image(_ description: String) -> NSImage {
        let side: CGFloat = 18, i = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            let c = side / 2, r: CGFloat = 5.7, k = r / 100
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: c + x * k, y: c + y * k) }
            NSColor.black.set()
            for (from, to) in [(CGFloat(-176), CGFloat(-30)), (0, 160)] {
                let a = NSBezierPath()
                a.lineWidth = 1.1
                a.lineCapStyle = .round
                a.appendArc(withCenter: at(0, 0), radius: r, startAngle: from, endAngle: to)
                a.stroke()
            }
            // The stroke: pointed at both ends, widest where it crosses the orbit.
            let u = CGPoint(x: 0.696, y: 0.718), half: [(at: CGFloat, w: CGFloat)] = [(-11.8, 0.12), (-5.4, 0.95), (0, 0.55), (5.4, 0.95), (11.8, 0.12)], line = NSBezierPath()
            for (n, h) in half.enumerated() {
                let q = CGPoint(x: c + u.x * h.at + u.y * h.w, y: c + u.y * h.at - u.x * h.w)
                if n == 0 { line.move(to: q) } else { line.line(to: q) }
            }
            for h in half.reversed() { line.line(to: CGPoint(x: c + u.x * h.at - u.y * h.w, y: c + u.y * h.at + u.x * h.w)) }
            line.close(); line.fill()
            for s in [CGFloat(-5.4), 5.4] { NSBezierPath(ovalIn: CGRect(x: c + u.x * s - 1.35, y: c + u.y * s - 1.35, width: 2.7, height: 2.7)).fill() }
            return true
        }
        i.isTemplate = true
        i.accessibilityDescription = description
        return i
    }
}

// Draws the disk image's background and the "Open Anyway" picture guide. No window, no input.
// Run: swift design/dmg/make-art.swift <AppIcon.icns> <output folder>   -> background.png, background@2x.png, guide.png
import AppKit

let icon = NSImage(contentsOfFile: CommandLine.arguments[1])!, out = CommandLine.arguments[2]
let ink = NSColor(srgbRed: 0.09, green: 0.08, blue: 0.16, alpha: 1), soft = NSColor(srgbRed: 0.33, green: 0.32, blue: 0.42, alpha: 1)
let blue = NSColor(srgbRed: 0.04, green: 0.42, blue: 0.95, alpha: 1), violet = NSColor(srgbRed: 0.36, green: 0.29, blue: 0.86, alpha: 1)

/// Top-left origin, as one reads.
func save(_ name: String, _ size: NSSize, _ scale: CGFloat, _ draw: () -> Void) {
    let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                             hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    r.size = size
    let g = NSGraphicsContext(bitmapImageRep: r)!.cgContext
    g.translateBy(x: 0, y: size.height); g.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: g, flipped: true)
    draw()
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
}
func text(_ s: String, _ box: NSRect, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ colour: NSColor = ink, _ align: NSTextAlignment = .left) {
    let p = NSMutableParagraphStyle(); p.alignment = align; p.lineSpacing = 2
    let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: colour, .paragraphStyle: p])
    let need = a.boundingRect(with: NSSize(width: box.width, height: 10_000), options: [.usesLineFragmentOrigin]).height
    precondition(need <= box.height + 1, "does not fit: \(s)")
    a.draw(with: box, options: [.usesLineFragmentOrigin])
}
func fill(_ r: NSRect, _ radius: CGFloat, _ c: NSColor, shadow: Bool = false) {
    NSGraphicsContext.saveGraphicsState()
    if shadow { let s = NSShadow(); s.shadowColor = NSColor(white: 0, alpha: 0.22); s.shadowBlurRadius = 18; s.shadowOffset = NSSize(width: 0, height: -6); s.set() }
    c.setFill(); NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
    NSGraphicsContext.restoreGraphicsState()
}
func button(_ s: String, _ r: NSRect, main: Bool) {
    fill(r, r.height / 2, main ? blue : NSColor(white: 0.88, alpha: 1))
    text(s, NSRect(x: r.minX, y: r.midY - 9, width: r.width, height: 20), 13, .medium, main ? .white : ink, .center)
}
func ring(_ r: NSRect) {
    violet.setStroke(); let p = NSBezierPath(roundedRect: r.insetBy(dx: -6, dy: -6), xRadius: r.height / 2 + 6, yRadius: r.height / 2 + 6); p.lineWidth = 3; p.stroke()
}

// The disk image's window: Tacquin.app is put at (170, 190), Applications at (470, 190) by scripts/make-dmg.py.
let win = NSSize(width: 640, height: 440)
for (name, scale) in [("background.png", CGFloat(1)), ("background@2x.png", 2)] {
    save(name, win, scale) {
        // A middle tone: Finder writes the names under the icons in black or in white, as the Mac's appearance has it.
        NSGradient(colors: [NSColor(srgbRed: 0.76, green: 0.765, blue: 0.79, alpha: 1), NSColor(srgbRed: 0.62, green: 0.625, blue: 0.66, alpha: 1)])!.draw(in: NSRect(origin: .zero, size: win), angle: 90)
        text("Drag Tacquin onto Applications", NSRect(x: 0, y: 36, width: 640, height: 32), 23, .semibold, ink, .center)
        let y: CGFloat = 190, a = NSBezierPath()
        a.move(to: NSPoint(x: 262, y: y)); a.line(to: NSPoint(x: 374, y: y)); a.move(to: NSPoint(x: 354, y: y - 18)); a.line(to: NSPoint(x: 376, y: y)); a.line(to: NSPoint(x: 354, y: y + 18))
        a.lineWidth = 6; a.lineCapStyle = .round; a.lineJoinStyle = .round; ink.withAlphaComponent(0.75).setStroke(); a.stroke()
        fill(NSRect(x: 40, y: 292, width: 560, height: 128), 18, NSColor(white: 1, alpha: 0.42))
        text("Then open Tacquin from Applications.", NSRect(x: 62, y: 322, width: 400, height: 20), 14, .semibold)
        text("The first time, macOS blocks it. That is expected:\nopen the picture on the right to see what to click.", NSRect(x: 62, y: 346, width: 400, height: 44), 13)
    }
}

// The guide: what macOS shows and what to click, drawn, not copied.
save("guide.png", NSSize(width: 1120, height: 640), 2) {
    fill(NSRect(x: 0, y: 0, width: 1120, height: 640), 0, NSColor(srgbRed: 0.93, green: 0.93, blue: 0.97, alpha: 1))
    text("If macOS blocks Tacquin", NSRect(x: 40, y: 34, width: 1040, height: 44), 32, .bold)
    text("Once only. macOS does this for every app whose maker has no paid Apple account. Only do it for a copy from Tacquin's own page.", NSRect(x: 40, y: 82, width: 1040, height: 24), 15, .regular, soft)
    let steps = [("1", "Click Done", "Not “Move to Trash”."), ("2", "Click Open Anyway", "In System Settings, open Privacy & Security\nand scroll to the bottom."), ("3", "Click Open Anyway again", "macOS asks for your password or Touch ID.\nThen Tacquin opens.")]
    for (k, s) in steps.enumerated() {
        let x = 40 + CGFloat(k) * 353, w: CGFloat = 334
        fill(NSRect(x: x, y: 132, width: w, height: 468), 22, .white)
        fill(NSRect(x: x + 22, y: 154, width: 32, height: 32), 16, violet)
        text(s.0, NSRect(x: x + 22, y: 160, width: 32, height: 22), 16, .bold, .white, .center)
        text(s.1, NSRect(x: x + 66, y: 158, width: w - 80, height: 26), 19, .semibold)
        text(s.2, NSRect(x: x + 22, y: 200, width: w - 40, height: 44), 14, .regular, soft)
        let c = NSRect(x: x + 22, y: 268, width: w - 44, height: 304)
        fill(c, 16, NSColor(white: 0.965, alpha: 1), shadow: true)
        if k == 1 {
            text("Privacy & Security", NSRect(x: c.minX + 18, y: c.minY + 18, width: 250, height: 20), 14, .bold)
            for i in 0..<3 { fill(NSRect(x: c.minX + 18, y: c.minY + 50 + CGFloat(i) * 30, width: c.width - 36, height: 22), 6, NSColor(white: 0.9, alpha: 1)) }
            text("Security", NSRect(x: c.minX + 18, y: c.minY + 150, width: 200, height: 18), 13, .bold)
            fill(NSRect(x: c.minX + 12, y: c.minY + 176, width: c.width - 24, height: 108), 10, .white)
            text("“Tacquin” was blocked to protect your Mac.", NSRect(x: c.minX + 24, y: c.minY + 188, width: c.width - 48, height: 36), 13)
            let b = NSRect(x: c.maxX - 142, y: c.minY + 240, width: 118, height: 28); button("Open Anyway", b, main: false); ring(b)
        } else {
            icon.draw(in: NSRect(x: c.midX - 32, y: c.minY + 18, width: 64, height: 64), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            text(k == 0 ? "“Tacquin” Not Opened" : "Open “Tacquin”?", NSRect(x: c.minX + 16, y: c.minY + 94, width: c.width - 32, height: 20), 14, .bold, ink, .center)
            text("Apple could not verify “Tacquin” is free of malware that may harm your Mac…", NSRect(x: c.minX + 20, y: c.minY + 120, width: c.width - 40, height: 54), 12, .regular, soft, .center)
            let top = NSRect(x: c.minX + 20, y: c.minY + 192, width: c.width - 40, height: 32), low = top.offsetBy(dx: 0, dy: 44)
            button(k == 0 ? "Done" : "Open Anyway", k == 0 ? top : low, main: k == 0); button("Move to Trash", k == 0 ? low : top, main: false); ring(k == 0 ? top : low)
        }
    }
}

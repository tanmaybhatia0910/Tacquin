// Draws the app icon: three fused glass orbs (three fingers) on a soft tile. No window, no input.
// Run: swift design/icon/make-icon.swift <output folder>   -> icon-1024.png and AppIcon.icns
import AppKit

let S: CGFloat = 1024
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }
func disc(_ c: CGPoint, _ r: CGFloat) -> CGPath { CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil) }

/// The concave bridge between two equal discs: a waist cut by the two circles (radius `f`) that touch both.
func neck(_ p: CGPoint, _ q: CGPoint, _ r: CGFloat, _ f: CGFloat) -> CGPath {
    let d = hypot(q.x - p.x, q.y - p.y), u = CGVector(dx: (q.x - p.x) / d, dy: (q.y - p.y) / d), v = CGVector(dx: -u.dy, dy: u.dx)
    let m = CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2), h = ((r + f) * (r + f) - d * d / 4).squareRoot()
    func touch(_ c: CGPoint, _ s: CGFloat) -> CGPoint {
        let o = CGPoint(x: m.x + v.dx * h * s, y: m.y + v.dy * h * s)
        return CGPoint(x: c.x + (o.x - c.x) * r / (r + f), y: c.y + (o.y - c.y) * r / (r + f))
    }
    let quad = CGMutablePath()
    quad.addLines(between: [touch(p, 1), touch(q, 1), touch(q, -1), touch(p, -1)]); quad.closeSubpath()
    return [CGFloat(1), -1].reduce(quad as CGPath) { $0.subtracting(disc(CGPoint(x: m.x + v.dx * h * $1, y: m.y + v.dy * h * $1), f)) }
}

func gradient(_ g: CGContext, _ colours: [CGColor], _ stops: [CGFloat], from: CGPoint, to: CGPoint) {
    g.drawLinearGradient(CGGradient(colorsSpace: space, colors: colours as CFArray, locations: stops)!, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func render(_ px: Int) -> CGImage {
    let g = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(px) / S
    g.scaleBy(x: k, y: k); g.interpolationQuality = .high
    func shadow(_ dy: CGFloat, _ blur: CGFloat, _ c: CGColor) { g.setShadow(offset: CGSize(width: 0, height: dy * k), blur: blur * k, color: c) }   // shadows ignore the scale
    let tileRect = CGRect(x: 100, y: 100, width: 824, height: 824)
    let tile = CGPath(roundedRect: tileRect, cornerWidth: 186, cornerHeight: 186, transform: nil)
    g.saveGState(); shadow(-10, 24, rgb(0, 0, 0, 0.30)); g.addPath(tile); g.setFillColor(rgb(0.4, 0.4, 0.9)); g.fillPath(); g.restoreGState()
    g.addPath(tile); g.clip()
    gradient(g, [rgb(0.55, 0.72, 1), rgb(0.42, 0.40, 0.98), rgb(0.27, 0.16, 0.66)], [0, 0.5, 1], from: CGPoint(x: 250, y: 924), to: CGPoint(x: 780, y: 100))
    g.drawRadialGradient(CGGradient(colorsSpace: space, colors: [rgb(1, 0.72, 0.86, 0.75), rgb(1, 0.72, 0.86, 0)] as CFArray, locations: [0, 1])!,
                         startCenter: CGPoint(x: 820, y: 800), startRadius: 0, endCenter: CGPoint(x: 820, y: 800), endRadius: 520, options: [])

    let r: CGFloat = 120
    let c = [CGPoint(x: 325, y: 442), CGPoint(x: 512, y: 600), CGPoint(x: 699, y: 442)]      // index, middle, ring finger
    let shape = c.map { disc($0, r) }.reduce(neck(c[0], c[1], r, 60).union(neck(c[1], c[2], r, 60))) { $0.union($1) }
    g.saveGState(); shadow(-26, 60, rgb(0.08, 0.03, 0.30, 0.55)); g.addPath(shape); g.setFillColor(rgb(1, 1, 1, 0.9)); g.fillPath(); g.restoreGState()

    g.saveGState(); g.addPath(shape); g.clip()
    gradient(g, [rgb(0.98, 0.99, 1), rgb(0.80, 0.85, 1), rgb(0.66, 0.68, 1)], [0, 0.55, 1], from: CGPoint(x: 420, y: 790), to: CGPoint(x: 600, y: 300))
    let outside = CGMutablePath(); outside.addRect(CGRect(x: -200, y: -200, width: 1424, height: 1424)); outside.addPath(shape)
    func inner(_ dx: CGFloat, _ dy: CGFloat, _ blur: CGFloat, _ colour: CGColor) {           // light or shade falling in from the edge
        g.saveGState(); g.setShadow(offset: CGSize(width: dx * k, height: dy * k), blur: blur * k, color: colour)
        g.addPath(outside); g.setFillColor(rgb(1, 1, 1)); g.fillPath(using: .evenOdd); g.restoreGState()
    }
    inner(-10, 26, 54, rgb(0.30, 0.24, 0.85, 0.55))
    inner(8, -14, 26, rgb(1, 1, 1, 0.95))
    g.addPath(shape); g.setStrokeColor(rgb(1, 1, 1, 0.95)); g.setLineWidth(9); g.strokePath()
    g.restoreGState()
    return g.makeImage()!
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "design/icon")
let set = out.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
func save(_ i: CGImage, _ u: URL) throws { try NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: u) }
for p in [16, 32, 128, 256, 512] {
    try save(render(p), set.appendingPathComponent("icon_\(p)x\(p).png"))
    try save(render(p * 2), set.appendingPathComponent("icon_\(p)x\(p)@2x.png"))
}
try save(render(1024), out.appendingPathComponent("icon-1024.png"))
let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out.appendingPathComponent("AppIcon.icns").path]
try p.run(); p.waitUntilExit()
precondition(p.terminationStatus == 0, "iconutil failed")

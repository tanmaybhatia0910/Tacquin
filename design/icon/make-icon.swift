// Draws the app icon: the owner's mark (2026-12-29), an orbit crossed by one stroke, on a dark tile. No window, no input.
// Run: swift design/icon/make-icon.swift <output folder>   -> icon-1024.png and AppIcon.icns
import AppKit

typealias V = SIMD2<Double>
func len(_ v: V) -> Double { (v * v).sum().squareRoot() }
func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
/// Distance to a tapered line.
func cap(_ p: V, _ a: V, _ b: V, _ ra: Double, _ rb: Double) -> Double { let d = b - a, t = clamp(((p - a) * d).sum() / (d * d).sum()); return len(p - a - d * t) - (ra + (rb - ra) * t) }
func join(_ a: Double, _ b: Double, _ k: Double) -> Double { let h = max(k - abs(a - b), 0) / k; return min(a, b) - h * h * k / 4 }

/// The mark in units of its own: the orbit's radius is 100, its middle (0, 0), y down. `heavy`: 1 for large sizes, more for small ones.
struct Mark {
    let heavy: Double
    static let nodes = [V(-64, -71), V(64, 67)], tips = [V(-134, -145), V(134, 144)]
    /// Each half of the orbit starts thick at its node (degrees on the screen, clockwise from the right) and thins out both ways.
    static let arcs: [(node: Double, ends: [Double])] = [(-132, [-27, -174.7]), (46.3, [-3.5, 163.4])]
    let lines: [(V, V, Double, Double)], stroke: [(V, V, Double, Double)]
    init(heavy: Double) {
        self.heavy = heavy
        let (n, t) = (Mark.nodes, Mark.tips), w = { (x: Double) in x * heavy }
        stroke = [(t[0], n[0], 0.2 * heavy, w(4.0)), (n[0], V(0, 0), w(4.0), w(2.5)), (V(0, 0), n[1], w(2.5), w(4.0)), (n[1], t[1], w(4.0), 0.2 * heavy)]
        var l: [(V, V, Double, Double)] = []
        for a in Mark.arcs { for e in a.ends {
            let N = 40
            func at(_ i: Int) -> (V, Double) { let u = Double(i) / Double(N), d = (a.node + (e - a.node) * u) * .pi / 180, r = 100 - 5 * pow(1 - u, 6); return (V(r * cos(d), r * sin(d)), w(0.9 + 4.0 * pow(1 - u, 2.4))) }
            for i in 0..<N { let (p, q) = (at(i), at(i + 1)); l.append((p.0, q.0, p.1, q.1)) }
        } }
        lines = l
    }
    func distance(_ p: V) -> Double {
        let s = stroke.reduce(1e9) { min($0, cap(p, $1.0, $1.1, $1.2, $1.3)) }, o = lines.reduce(1e9) { min($0, cap(p, $1.0, $1.1, $1.2, $1.3)) }
        return join(s, o, 18 + 4 * heavy)
    }
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: space, components: [r, g, b, a])! }

func render(_ px: Int) -> CGImage {
    let g = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let k = CGFloat(px) / 1024
    g.scaleBy(x: k, y: k)
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 24 * k, color: rgb(0, 0, 0, 0.35)); g.addPath(tile); g.setFillColor(rgb(0.05, 0.05, 0.07)); g.fillPath(); g.restoreGState()
    g.saveGState(); g.addPath(tile); g.clip()
    g.drawLinearGradient(CGGradient(colorsSpace: space, colors: [rgb(0.15, 0.15, 0.17), rgb(0.045, 0.045, 0.06), rgb(0.075, 0.07, 0.125)] as CFArray, locations: [0, 0.5, 1])!, start: CGPoint(x: 260, y: 924), end: CGPoint(x: 700, y: 100), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    g.addPath(tile); g.setStrokeColor(rgb(1, 1, 1, 0.20)); g.setLineWidth(6); g.strokePath()
    g.restoreGState()

    // The mark, by distance: soft light round the two crossings, then the shape itself, white running into a cool grey.
    let small = px <= 32 ? 3.0 : px <= 64 ? 1.9 : px <= 128 ? 1.35 : 1, m = Mark(heavy: small), unit = 2.10 * (px <= 64 ? 1.12 : 1)      // tile points per unit
    var data = [UInt8](repeating: 0, count: px * px * 4)
    data.withUnsafeMutableBufferPointer { b in let base = UInt(bitPattern: b.baseAddress!)
        DispatchQueue.concurrentPerform(iterations: px) { y in let q = UnsafeMutablePointer<UInt8>(bitPattern: base)!
            for x in 0..<px {
                let p = V((Double(x) + 0.5) / Double(k) - 512, (Double(y) + 0.5) / Double(k) - 512) / unit
                guard abs(p.x) < 185, abs(p.y) < 185 else { continue }
                let d = m.distance(p) * unit * Double(k), cover = clamp(0.5 - d)
                let near = Mark.nodes.map { len(p - $0) }.min()!, glow = px < 128 ? 0 : 0.42 * exp(-near / 17) * exp(-max(0, d / Double(k)) / 26)
                let along = clamp((p.x + p.y + 200) / 400), bright = 1 - 0.20 * clamp((near - 26) / 90) * (px <= 64 ? 0.3 : 1)
                let c = [bright * (1 - 0.06 * along), bright * (1 - 0.055 * along), bright], a = max(cover, glow), o = (y * px + x) * 4
                for i in 0..<3 { q[o + i] = UInt8(255 * min(a, (cover >= glow ? c[i] : [0.86, 0.86, 1][i]) * a)) }
                q[o + 3] = UInt8(255 * a)
            } } }
    let mark = CGImage(width: px, height: px, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: px * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: CGDataProvider(data: Data(data) as CFData)!,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
    g.draw(mark, in: CGRect(x: 0, y: 0, width: 1024, height: 1024))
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

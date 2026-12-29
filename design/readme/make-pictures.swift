// Draws the pictures of the README. The rings and the shelf are the app's own drawing (app/Sources/HUD), offscreen: no window, no tap,
// nothing read of this Mac but Apple's own app icons. Only the glass is imitated, since the real one needs a screen behind it.
// Run from the repository, after `cd app && swift build -c release`: scripts/make-pictures.sh
import AppKit
import CoreImage
import UniformTypeIdentifiers
import ShellCore
import TapCore

let S: CGFloat = 1.5         // 1800 px wide: GitHub shows them about 880 points wide

@MainActor var g: CGContext { NSGraphicsContext.current!.cgContext }

// MARK: Canvas (origin top left, as one reads)

@MainActor func picture(_ name: String, _ w: CGFloat, _ h: CGFloat, _ draw: () -> Void) {
    let img = canvas(w, h, draw)
    let r = NSBitmapImageRep(cgImage: img)
    try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + "/" + name))
    print(name, Int(w), Int(h))
}
@MainActor func canvas(_ w: CGFloat, _ h: CGFloat, _ draw: () -> Void) -> CGImage {
    let c = CGContext(data: nil, width: Int(w * S), height: Int(h * S), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.translateBy(x: 0, y: h * S); c.scaleBy(x: S, y: -S)
    NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
    draw()
    return c.makeImage()!
}
@MainActor func put(_ i: CGImage, _ r: CGRect) { g.saveGState(); g.translateBy(x: r.minX, y: r.maxY); g.scaleBy(x: 1, y: -1); g.interpolationQuality = .high; g.draw(i, in: CGRect(origin: .zero, size: r.size)); g.restoreGState() }
@MainActor func put(_ i: NSImage, _ r: CGRect, _ a: CGFloat = 1) { i.draw(in: r, from: .zero, operation: .sourceOver, fraction: a, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue]) }

@MainActor @discardableResult
func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight = .regular, _ c: NSColor = .white, w: CGFloat = 1000, _ al: NSTextAlignment = .left) -> CGFloat {
    let p = NSMutableParagraphStyle(); p.alignment = al; p.lineSpacing = 2
    let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: c, .paragraphStyle: p, .kern: size > 28 ? -size * 0.018 : 0])
    let b = a.boundingRect(with: CGSize(width: w, height: 4000), options: .usesLineFragmentOrigin)
    a.draw(with: CGRect(x: x, y: y, width: w, height: b.height + 4), options: .usesLineFragmentOrigin)
    return b.height
}
@MainActor func box(_ r: CGRect, _ radius: CGFloat, _ c: NSColor, shadow: CGFloat = 0, line: NSColor? = nil, _ lw: CGFloat = 1) {
    g.saveGState()
    if shadow > 0 { g.setShadow(offset: CGSize(width: 0, height: -shadow * 0.35 * S), blur: shadow * S, color: NSColor(srgbRed: 0.1, green: 0.07, blue: 0.3, alpha: 0.26).cgColor) }
    c.setFill(); let p = NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius); p.fill()
    g.restoreGState()
    if let line { line.setStroke(); let q = NSBezierPath(roundedRect: r.insetBy(dx: lw / 2, dy: lw / 2), xRadius: radius, yRadius: radius); q.lineWidth = lw; q.stroke() }
}
@MainActor func symbol(_ n: String, _ at: CGPoint, _ size: CGFloat, _ c: NSColor, _ w: NSFont.Weight = .medium) {
    guard let i = NSImage(systemSymbolName: n, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: size, weight: w).applying(.init(paletteColors: [c]))) else { fatalError(n) }
    put(i, CGRect(x: at.x - i.size.width / 2, y: at.y - i.size.height / 2, width: i.size.width, height: i.size.height))
}
@MainActor func arrow(_ pts: [CGPoint], _ c: NSColor, _ lw: CGFloat = 5, both: Bool = false, curve: Bool = false) {
    c.setStroke()
    let p = NSBezierPath(); p.lineWidth = lw; p.lineCapStyle = .round; p.lineJoinStyle = .round
    if curve, pts.count == 3 { p.move(to: pts[0]); p.curve(to: pts[2], controlPoint1: pts[1], controlPoint2: pts[1]) } else { p.move(to: pts[0]); pts.dropFirst().forEach { p.line(to: $0) } }
    func head(_ tip: CGPoint, _ from: CGPoint) {
        let a = atan2(tip.y - from.y, tip.x - from.x), l = lw * 2.6
        for s in [CGFloat(0.72), -0.72] { p.move(to: tip); p.line(to: CGPoint(x: tip.x - l * cos(a + s), y: tip.y - l * sin(a + s))) }
    }
    head(pts.last!, pts[pts.count - 2]); if both { head(pts[0], pts[1]) }
    p.stroke()
}

// MARK: Pieces

/// The sheet every picture stands on.
@MainActor func sheet(_ w: CGFloat, _ h: CGFloat, columns: Int = 1) {
    box(CGRect(x: 0, y: 0, width: w, height: h), 24, night); hair.setFill()
    for k in 1..<max(columns, 1) where columns > 1 { CGRect(x: w / CGFloat(columns) * CGFloat(k), y: 0, width: 1, height: h).fill(using: .sourceOver) }
}
@MainActor func cursor(_ p: CGPoint, _ s: CGFloat = 1) {
    let q: [(CGFloat, CGFloat)] = [(0, 0), (0, 17), (4, 13.4), (6.6, 19.4), (9.4, 18.2), (6.8, 12.4), (12, 12)], b = NSBezierPath()
    b.move(to: p); q.dropFirst().forEach { b.line(to: CGPoint(x: p.x + $0.0 * s, y: p.y + $0.1 * s)) }; b.close()
    g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: NSColor(white: 0, alpha: 0.4).cgColor)
    NSColor.black.setFill(); b.fill(); g.restoreGState(); NSColor.white.setStroke(); b.lineWidth = 1.3 * s; b.lineJoinStyle = .round; b.stroke()
}

// MARK: Hands (our own: tapered capsules joined as one soft shape, lit from the rim and the fingertips, fading out along the arm)

typealias V = SIMD2<Double>
func len(_ v: V) -> Double { (v * v).sum().squareRoot() }
func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
func smooth(_ a: Double, _ b: Double, _ x: Double) -> Double { let t = min(1, max(0, (x - a) / (b - a))); return t * t * (3 - 2 * t) }
/// Distance to a tapered capsule, and how far along it.
func cap(_ p: V, _ a: V, _ b: V, _ ra: Double, _ rb: Double) -> (Double, Double) { let d = b - a, t = min(1, max(0, ((p - a) * d).sum() / (d * d).sum())); return (len(p - a - d * t) - mix(ra, rb, t), t) }
func smin(_ a: Double, _ b: Double, _ k: Double) -> Double { let h = max(k - abs(a - b), 0) / k; return min(a, b) - h * h * k / 4 }

struct Finger: Sendable { var pts: [V], r: [Double], lit: Double }       // lit: how white its tip is
struct Hand: Sendable {
    var fingers: [Finger] = [], turn = 0.0, scale = 1.0, at = V(0, 0)       // `at`: where local (0,0), the wrist, stands
    static let knuckles = [V(-31, -94), V(-10, -103), V(12, -98), V(32, -84)], spread = [-9.0, -2.5, 4.5, 14.0], length = [80.0, 90, 82, 62], thick = [11.2, 11.6, 11, 9.6]
    /// up: which of index, middle, ring, little are out; the rest are folded under. bend: how far each leans in.
    init(up: Set<Int>, spread extra: Double = 0, thumb: Double = 1) {
        for k in 0..<4 {
            let b = Hand.knuckles[k], a = (Hand.spread[k] + extra * (Double(k) - 1)) * .pi / 180, dir = V(sin(a), -cos(a))
            if up.contains(k) { let L = Hand.length[k], m = b + dir * (L * 0.5), side = V(dir.y, -dir.x) * (k < 2 ? -1.8 : 1.8)
                fingers.append(Finger(pts: [b, m + side, b + dir * L], r: [Hand.thick[k] + 1.6, Hand.thick[k], Hand.thick[k] - 2], lit: 1)) }
            else { fingers.append(Finger(pts: [b, b + dir * 13, b + dir * 21], r: [Hand.thick[k] + 1.5, Hand.thick[k] + 1, Hand.thick[k]], lit: 0.30)) }
        }
        fingers.append(Finger(pts: [V(-21, -34), V(-50 - 8 * thumb, -62), V(-62 - 14 * thumb, -98)], r: [16, 12.5, 9.5], lit: 0.75))
    }
    func world(_ p: V) -> V { let c = cos(turn), s = sin(turn), q = p * scale; return at + V(q.x * c - q.y * s, q.x * s + q.y * c) }
    func local(_ p: V) -> V { let c = cos(-turn), s = sin(-turn), q = p - at; return V(q.x * c - q.y * s, q.x * s + q.y * c) / scale }
    func tip(_ k: Int) -> V { world(fingers[k].pts[2]) }
    mutating func put(tip k: Int, at p: V) { at += p - tip(k) }
    /// Light (0...1) and how much of what is behind it hides.
    func look(_ w: V) -> (Double, Double) {
        let p = local(w)
        var palm = 1e9
        for (k, c) in Hand.knuckles.enumerated() { palm = smin(palm, cap(p, V(-8 + Double(k) * 6, 2), c, 18, 14).0, 30) }
        palm = smin(palm, cap(p, V(0, 6), V(16, 230), 21, 33).0, 26)
        var all = palm, glow = 0.0, inside = 0.0
        for f in fingers {
            var d = 1e9, t = 0.0
            for i in 0..<2 { let c = cap(p, f.pts[i], f.pts[i + 1], f.r[i], f.r[i + 1]); if c.0 < d { d = c.0; t = (Double(i) + c.1) / 2 } }
            all = smin(all, d, 9)
            let cover = smooth(0.7, -0.7, d), body = pow(smooth(0.05, 1, t), 1.15) * f.lit, rim = exp(min(0, d) / 3.2)
            glow = max(glow, cover * (body * (0.62 + 0.36 * rim) + 0.30 * rim * smooth(0.0, 0.35, t) * f.lit))
            glow = max(glow, 0.20 * body * exp(-max(0, d) / 7))                                          // a breath of light round the tip
            inside = max(inside, cover)
        }
        let fade = smooth(175, -70, p.y), cover = smooth(0.8, -0.8, all)
        let edge = cover * (0.62 * exp(min(0, all) / 3.0) + 0.20 * exp(min(0, all) / 11)) * (0.10 + 0.90 * smooth(60, -110, p.y))
        return (min(1, max(glow, edge * fade)), max(inside, cover) * smooth(200, 20, p.y))
    }
}

let night = NSColor(srgbRed: 0.094, green: 0.098, blue: 0.118, alpha: 1), hair = NSColor(white: 1, alpha: 0.11), quiet = NSColor(white: 1, alpha: 0.56)
let mark = NSColor(srgbRed: 0.53, green: 0.60, blue: 1, alpha: 1)

/// The hand, inside `r`; it fades out towards the foot of it.
@MainActor func draw(_ h: Hand, _ r: CGRect) {
    let k = Double(S), w = Int(r.width * S), n = Int(r.height * S), x0 = Double(r.minX), y0 = Double(r.minY); var px = [UInt8](repeating: 0, count: w * n * 4)
    px.withUnsafeMutableBufferPointer { b in let base = UInt(bitPattern: b.baseAddress!)
        DispatchQueue.concurrentPerform(iterations: n) { y in let q = UnsafeMutablePointer<UInt8>(bitPattern: base)!, foot = smooth(Double(n), Double(n) - 64 * k, Double(y))
            for x in 0..<w { let (l, cover) = h.look(V(x0 + (Double(x) + 0.5) / k, y0 + (Double(y) + 0.5) / k)), o = (y * w + x) * 4, v = l * foot, a = max(l, cover * 0.86) * foot
                for (c, dark) in [(0, 0.062), (1, 0.066), (2, 0.084)] { q[o + c] = UInt8(255 * min(a, v + dark * max(0, a - v))) }
                q[o + 3] = UInt8(255 * a) } } }
    put(CGImage(width: w, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: CGDataProvider(data: Data(px) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!, r)
}
@MainActor func outline(_ r: CGRect, _ radius: CGFloat, _ c: NSColor = NSColor(white: 1, alpha: 0.32), fill: NSColor = NSColor(white: 1, alpha: 0.035), _ lw: CGFloat = 1.5, dash: Bool = false) {
    let b = NSBezierPath(roundedRect: r.insetBy(dx: lw / 2, dy: lw / 2), xRadius: radius, yRadius: radius); fill.setFill(); b.fill(); b.lineWidth = lw
    if dash { b.setLineDash([5, 5], count: 2, phase: 0) }; c.setStroke(); b.stroke()
}
@MainActor func circle(_ p: CGPoint, _ r: CGFloat, _ c: NSColor, _ lw: CGFloat = 2, fill: Bool = false, dash: Bool = false) {
    let b = NSBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)); if fill { c.setFill(); b.fill(); return }
    b.lineWidth = lw; if dash { b.setLineDash([4, 4], count: 2, phase: 0) }; c.setStroke(); b.stroke()
}
/// A window as a line drawing.
@MainActor func sketch(_ r: CGRect, bar: CGFloat = 18, lines: Int = 0, lit: Bool = false) {
    outline(r, 8, NSColor(white: 1, alpha: 0.5), fill: NSColor(srgbRed: 0.15, green: 0.155, blue: 0.18, alpha: 1))
    if lit { g.saveGState(); NSBezierPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), xRadius: 7, yRadius: 7).addClip(); mark.withAlphaComponent(0.55).setFill(); CGRect(x: r.minX, y: r.minY, width: r.width, height: bar).fill(using: .sourceOver); g.restoreGState() }
    NSColor(white: 1, alpha: 0.25).setFill(); CGRect(x: r.minX + 1, y: r.minY + bar, width: r.width - 2, height: 1).fill(using: .sourceOver)
    for i in 0..<3 { circle(CGPoint(x: r.minX + 12 + CGFloat(i) * 10, y: r.minY + bar / 2), 2.8, NSColor(white: 1, alpha: 0.55), fill: true) }
    for i in 0..<lines { box(CGRect(x: r.minX + 14, y: r.minY + bar + 16 + CGFloat(i) * 17, width: (r.width - 28) * [0.55, 1, 0.9, 0.96, 0.62][i % 5], height: 5), 2.5, NSColor(white: 1, alpha: i % 5 == 0 ? 0.34 : 0.16)) }
}

// MARK: The app's own ring

struct Item { var title: String, symbol = "", app: String? = nil }
@MainActor func icon(_ path: String) -> NSImage { let i = NSWorkspace.shared.icon(forFile: path); i.size = NSSize(width: 64, height: 64); return i }
let apple: [String: String] = ["Finder": "/System/Library/CoreServices/Finder.app", "Safari": "/System/Cryptexes/App/System/Applications/Safari.app"]
func path(_ app: String) -> String { apple[app] ?? "/System/Applications/\(app).app" }

@MainActor func view(_ m: RingModel, icons: [NSImage?] = [], menus: [String: NSImage] = [:]) -> InkRingView {
    let v = InkRingView(frame: NSRect(x: 0, y: 0, width: Ink.side, height: Ink.side), config: ShellConfig())
    v.load(symbols: m.faces.compactMap(\.icon)); v.icons = icons; v.menuIcons = menus
    v.show(m)
    return v
}
@MainActor func ring(_ items: [Item], lit: Int? = nil, _ caption: String) -> InkRingView {
    let t: [DropTarget] = items.map { $0.app != nil ? .app(DropApp(id: $0.title, name: $0.title, path: "")) : .folder(DropPlace(name: $0.title, path: "", symbol: $0.symbol, sameVolume: true, holdsAll: false)) }
    return view(RingModel.drop(t, lit: lit, caption: caption), icons: items.map { $0.app.map { icon(path($0)) } })
}
/// The ring round `c`, `side` points wide (480 is its real size), over what is drawn there already.
@MainActor func put(_ v: InkRingView, _ c: CGPoint, _ side: CGFloat = 480) {
    v.updateLayer()
    if v.fingerBorn != nil || v.dialBorn != nil || v.attached != nil { Thread.sleep(forTimeInterval: 0.45); v.updateLayer() }     // its pop and swell have settled
    let k = side / Ink.side, glass = v.glass!, shape = glass.rim.clip.path!
    var up = CGAffineTransform(a: k, b: 0, c: 0, d: -k, tx: c.x - side / 2, ty: c.y + side / 2)
    let here = shape.copy(using: &up)!, b = here.boundingBox.insetBy(dx: -30, dy: -30), behind = g.makeImage()!, H = CGFloat(behind.height) / S
    let crop = behind.cropping(to: CGRect(x: b.minX * S, y: b.minY * S, width: b.width * S, height: b.height * S).integral)!, ci = CIImage(cgImage: crop)
    let blur = ci.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 5 * S]).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.2, kCIInputBrightnessKey: -0.05]).cropped(to: ci.extent)
    let f = CIContext().createCGImage(blur, from: ci.extent)!; _ = H
    g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -7 * S), blur: 20 * S, color: NSColor(srgbRed: 0.05, green: 0.02, blue: 0.2, alpha: 0.30).cgColor)
    g.addPath(here); g.setFillColor(NSColor(white: 0.5, alpha: 1).cgColor); g.fillPath(); g.restoreGState()
    g.saveGState(); g.addPath(here); g.clip()
    let o = CGRect(x: b.minX, y: b.minY, width: CGFloat(crop.width) / S, height: CGFloat(crop.height) / S); put(f, o)
    g.setFillColor(NSColor(srgbRed: 0.16, green: 0.14, blue: 0.30, alpha: 0.24).cgColor); g.fill(b)
    g.drawLinearGradient(CGGradient(colorsSpace: nil, colors: [NSColor(white: 1, alpha: 0.20).cgColor, NSColor(white: 1, alpha: 0.02).cgColor] as CFArray, locations: [0, 1])!, start: CGPoint(x: b.minX, y: b.minY), end: CGPoint(x: b.maxX, y: b.maxY), options: [])
    g.restoreGState()
    let big = CGContext(data: nil, width: Int(side * S), height: Int(side * S), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    big.interpolationQuality = .high; big.scaleBy(x: k * S, y: k * S); glass.shadow.isHidden = true; glass.root.render(in: big)
    put(big.makeImage()!, CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side))
}

let places: [SnapPlace] = [.maximize, .topRight, .right, .bottomRight, .restore, .bottomLeft, .left, .topLeft]
let windows = places.map { Item(title: $0 == .maximize ? "Fill screen" : $0 == .restore ? "Put back" : $0.title, symbol: $0.symbol) }

/// The adaptive ring through the app's own reducer: `parts` as Tacquin would read them from a menu bar.
@MainActor func adaptive(_ app: String, _ parts: [(String, [(String, String)])], open: Int?) -> InkRingView {
    var s = ShellState(config: ShellConfig()), id: UInt64 = 0
    func send(_ e: ShellEvent, _ t: Double) { s = ShellReducer.reduce(s, e, now: t).0 }
    send(.accessibilityChanged(granted: true), 8)
    send(.pinsChanged(.list([])), 8.5)
    send(.appMenuChanged(parts.map { p in AppMenuPart(title: p.0, commands: p.1.map { id += 1; return AppCommand(id: id, title: $0.0, shortcut: !$0.1.isEmpty, key: $0.1) }) }), 9)
    send(.threeFingerTap(TapContext(generation: 1, cursor: Point(x: 700, y: 500), visibleFrame: Rect(x: 0, y: 0, width: 1512, height: 944))), 10)
    let a = AppRef(identity: AppIdentity(pid: 501, bundleID: "preview.app", launchDate: 1000), name: app, bundleURL: "", isRegular: true, isOwnProcess: false)
    let w = WindowRef(id: 1, title: "Document", frame: Rect(x: 100, y: 100, width: 600, height: 400), minimised: false)
    send(.objectResolved(generation: 1, ObjectSnapshot(noun: .window, app: a, window: w, windows: [w])), 10.02)
    if let open { s.hud?.level = Level(path: [open]) }
    let v = InkRingView(frame: NSRect(x: 0, y: 0, width: Ink.side, height: Ink.side), config: ShellConfig())
    v.update(s, names: [])
    precondition(v.model != nil, "no ring for \(app)")
    return v
}

/// One of the starting rings through the app's own reducer: `turned`, two fingers swiped this way (degrees from the top); `side`, one finger resting towards that place.
@MainActor func starter(_ menu: String, turned: Double? = nil, side: Double? = nil) -> InkRingView {
    var s = ShellState(config: ShellConfig())
    s.menuSet = ValidatedMenu.starter(home: "/Users/someone").set
    func send(_ e: ShellEvent, _ t: Double) { s = ShellReducer.reduce(s, e, now: t).0 }
    let c = s.config
    func at(_ id: Int32, _ mm: Double, _ degrees: Double, _ aside: Double = 0) -> ActiveContact { ActiveContact(id: id, xMM: c.padWidthMM / 2 + aside + mm * sin(degrees * .pi / 180), yMM: c.padHeightMM / 2 + mm * cos(degrees * .pi / 180), downAt: 10.1) }
    send(.accessibilityChanged(granted: true), 8)
    send(.pinsChanged(.list((0..<8).map { PinEntry(bundleID: "preview.app.\($0)", installed: true, running: false) })), 8.5)
    if turned != nil { send(.appMenuChanged([AppMenuPart(title: "File", commands: (1...4).map { AppCommand(id: $0, title: "Command \($0)", shortcut: true, key: "⌘\($0)") })]), 9) }
    send(.threeFingerTap(TapContext(generation: 1, cursor: Point(x: 700, y: 500), visibleFrame: Rect(x: 0, y: 0, width: 1512, height: 944))), 10)
    s.hud?.menuKey = menu
    let app = AppRef(identity: AppIdentity(pid: 501, bundleID: "preview.app", launchDate: 1000), name: "Notes", bundleURL: "", isRegular: true, isOwnProcess: false)
    let w = WindowRef(id: 1, title: "Document", frame: Rect(x: 100, y: 100, width: 600, height: 400), minimised: false)
    send(.objectResolved(generation: 1, ObjectSnapshot(noun: .window, app: app, window: w, windows: [w])), 10.02)
    let v = InkRingView(frame: NSRect(x: 0, y: 0, width: Ink.side, height: Ink.side), config: ShellConfig())
    v.load(symbols: ["macwindow.on.rectangle", "square.grid.2x2", "folder", "app", "tray.and.arrow.down"])
    v.menuIcons = [MenuSet.appKey: icon(path("Notes"))]
    if let turned {
        for k in 0...14 { send(.pad(PadSnapshot(touching: 2, active: [at(1, Double(k), turned, -9), at(2, Double(k), turned, 9)])), 10.2 + Double(k) * 0.008) }
    } else if let side {
        v.update(s, names: [])
        send(.pad(PadSnapshot(touching: 1, active: [at(1, 24, side)])), 10.2)
    }
    v.update(s, names: [])
    precondition((v.model?.dial != nil) == (turned != nil) && (v.model?.litSector != nil) == (side != nil), "not the ring that was asked for")
    return v
}

// MARK: The pictures

@MainActor func file(_ c: CGPoint, _ kind: String, _ s: CGFloat = 1, picked: Bool = false) {
    let r = CGRect(x: c.x - 20 * s, y: c.y - 26 * s, width: 40 * s, height: 52 * s)
    outline(r, 6 * s, picked ? mark : NSColor(white: 1, alpha: 0.6), fill: NSColor(srgbRed: 0.17, green: 0.175, blue: 0.205, alpha: 1)); symbol(kind, CGPoint(x: c.x, y: c.y), 16 * s, .white)
}

@main struct Pictures {
    @MainActor static func main() {
        _ = NSApplication.shared
        hero(); how(); gestures(); fits(); shelf(); config(); setup()
    }

    @MainActor static func hero() {
        picture("hero.png", 1200, 640) {
            sheet(1200, 640)
            g.saveGState(); NSBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 1200, height: 640), xRadius: 24, yRadius: 24).addClip()
            put(NSImage(contentsOfFile: "design/icon/AppIcon.icns")!, CGRect(x: 50, y: 48, width: 92, height: 92))
            text("Tacquin", 152, 54, 60, .semibold, .white)
            text("Tap three fingers.\nYour tools open at the cursor.", 60, 162, 25, .regular, NSColor(white: 1, alpha: 0.78), w: 460)
            let p = CGRect(x: 60, y: 268, width: 420, height: 254); outline(p, 20)
            let h = hand([0, 1, 2], 1, CGPoint(x: p.midX - 4, y: p.minY + 58), 0, 1.45, spread: 2)
            for k in 0..<3 { let q = h.tip(k); for (s, a) in [(CGFloat(20), 0.95), (32, 0.4)] { circle(CGPoint(x: q.x, y: q.y + 7), s, mark.withAlphaComponent(a), 2.5) } }
            draw(h, CGRect(x: 0, y: 236, width: 540, height: 404))
            sketch(CGRect(x: 560, y: 56, width: 590, height: 528), bar: 28, lines: 28)
            // A ring anybody can make in Tacquin Config: every kind of thing it does, and two apps.
            put(ring([Item(title: "Fill screen", symbol: SnapPlace.maximize.symbol), Item(title: "Safari", app: "Safari"), Item(title: "Right half", symbol: SnapPlace.right.symbol), Item(title: "Clipboard ▸", symbol: "doc.on.clipboard"),
                      Item(title: "Screenshot", symbol: "camera.viewfinder"), Item(title: "Shelf", symbol: MenuAction.shelf.symbol!), Item(title: "Last app", symbol: "arrow.uturn.backward"), Item(title: "Music", app: "Music")], "Notes"), CGPoint(x: 855, y: 322), 520)
            cursor(CGPoint(x: 849, y: 308), 1.6)
            g.restoreGState()
        }
    }

    /// One hand with these fingers out, its fingertip `k` at `p`.
    static func hand(_ up: Set<Int>, _ k: Int, _ p: CGPoint, _ turn: Double, _ scale: Double = 1.02, spread: Double = 1) -> Hand {
        var h = Hand(up: up, spread: spread); h.scale = scale; h.turn = turn; h.put(tip: k, at: V(p.x, p.y)); return h
    }

    @MainActor static func how() {
        picture("how-it-works.png", 1200, 690) {
            let all = CGRect(x: 0, y: 0, width: 1200, height: 690)
            box(all, 24, night); g.saveGState(); NSBezierPath(roundedRect: all, xRadius: 24, yRadius: 24).addClip()
            let steps = [("Tap three fingers", "The ring opens at the cursor."), ("Rest on a side", "Your trackpad is the ring: right is right."), ("Lift, or click", "It happens, and the ring is gone.")]
            for (i, s) in steps.enumerated() {
                let x = CGFloat(i) * 400
                if i > 0 { hair.setFill(); CGRect(x: x, y: 0, width: 1, height: 690).fill(using: .sourceOver) }
                text("\(i + 1)", x + 32, 28, 23, .semibold, mark); text(s.0, x + 56, 28, 23, .semibold, .white); text(s.1, x + 32, 62, 16.5, .regular, quiet, w: 350)
                let d = CGRect(x: x + 32, y: 104, width: 336, height: 280)
                outline(d, 12, NSColor(white: 1, alpha: 0.16), fill: NSColor(srgbRed: 0.125, green: 0.13, blue: 0.155, alpha: 1), 1)
                sketch(i == 2 ? CGRect(x: d.midX + 2, y: d.minY + 6, width: 160, height: 268) : CGRect(x: d.minX + 26, y: d.minY + 20, width: 270, height: 226), lines: i == 2 ? 13 : 11)
                if i < 2 { put(starter("windows", side: i == 1 ? 90 : nil), CGPoint(x: d.midX, y: d.midY - 6), 296) }
                let p = CGRect(x: x + 90, y: 412, width: 220, height: 134), at = CGPoint(x: p.minX + p.width * 0.8, y: p.minY + 58)
                outline(p, 14)
                let field = CGRect(x: x + 6, y: 396, width: 388, height: 294)
                switch i {
                case 0: let h = hand([0, 1, 2], 1, CGPoint(x: p.midX, y: p.minY + 34), 0, 0.98, spread: 2)
                    for k in 0..<3 { let q = h.tip(k); for (r, a) in [(CGFloat(14), 0.95), (22, 0.4)] { circle(CGPoint(x: q.x, y: q.y + 5), r, mark.withAlphaComponent(a)) } }; draw(h, field)
                case 1: circle(CGPoint(x: at.x, y: at.y + 5), 16, mark); draw(hand([0], 0, at, 0.32, 0.98), field)
                default: circle(CGPoint(x: at.x, y: at.y + 5), 16, mark, dash: true); arrow([CGPoint(x: at.x - 34, y: at.y + 24), CGPoint(x: at.x - 34, y: at.y - 24)], mark, 3.5); draw(hand([0], 0, CGPoint(x: at.x + 14, y: at.y + 52), 0.32, 0.98), field)
                }
            }
            g.restoreGState()
        }
    }

    @MainActor static func gestures() {
        let cards: [(String, String, (CGRect, CGRect) -> Void)] = [
            ("Open the ring", "Tap three fingers", { r, f in outline(r, 16); let h = hand([0, 1, 2], 1, CGPoint(x: r.midX, y: r.minY + 48), 0, spread: 2)
                for k in 0..<3 { let q = h.tip(k); for (s, a) in [(CGFloat(14), 0.95), (23, 0.4)] { circle(CGPoint(x: q.x, y: q.y + 5), s, mark.withAlphaComponent(a)) } }; draw(h, f) }),
            ("Pick", "Rest on a side and lift, or click there", { r, f in outline(r, 16)
                for k in 0..<8 { let a = CGFloat(k) * .pi / 4; circle(CGPoint(x: r.midX + cos(a) * r.width * 0.34, y: r.midY + sin(a) * r.height * 0.35), 15, k == 0 ? mark : NSColor(white: 1, alpha: 0.24), k == 0 ? 2.5 : 1.5) }
                draw(hand([0], 0, CGPoint(x: r.midX + r.width * 0.34, y: r.midY - 5), 0.34), f) }),
            ("Switch rings", "Swipe two fingers towards one, then lift", { r, f in outline(r, 16); let c = CGPoint(x: r.midX, y: r.midY - 2), q = r.height * 0.36
                for k in 0..<8 { let a = CGFloat(k) * .pi / 4 - .pi / 2, p = CGPoint(x: c.x + cos(a) * q, y: c.y + sin(a) * q); if k == 1 { circle(p, 12, mark, fill: true) } else { circle(p, 11, NSColor(white: 1, alpha: 0.24), 1.5) } }
                arrow([CGPoint(x: c.x + 3, y: c.y - 5), CGPoint(x: c.x + 25, y: c.y - 27)], mark, 3.5); draw(hand([0, 1], 1, CGPoint(x: c.x - 4, y: c.y + 6), 0.30), f) }),
            ("Clipboard history", "Draw a C while the ring is open", { r, f in outline(r, 16); let m = CGPoint(x: r.midX - 10, y: r.minY + 72), e = CGFloat(48) * .pi / 180, b = NSBezierPath()
                b.lineWidth = 6; b.lineCapStyle = .round; b.appendArc(withCenter: m, radius: 42, startAngle: -48, endAngle: 48, clockwise: true); mark.setStroke(); b.stroke(); draw(hand([0], 0, CGPoint(x: m.x + 42 * cos(e), y: m.y + 42 * sin(e) + 3), -0.05), f) }),
            ("Brightness", "Slide along the left edge", { r, f in edge(r, .minXEdge); let x = r.minX + 17; arrow([CGPoint(x: x + 38, y: r.minY + 16), CGPoint(x: x + 38, y: r.minY + 76)], mark, 3.5, both: true)
                symbol("sun.max.fill", CGPoint(x: r.midX + 40, y: r.minY + 60), 30, .white); draw(hand([0], 0, CGPoint(x: x, y: r.minY + 74), -0.16), f) }),
            ("Volume", "Slide along the right edge", { r, f in edge(r, .maxXEdge); let x = r.maxX - 17; arrow([CGPoint(x: x - 40, y: r.minY + 26), CGPoint(x: x - 40, y: r.minY + 112)], mark, 3.5, both: true)
                symbol("speaker.wave.2.fill", CGPoint(x: r.midX - 40, y: r.minY + 60), 28, .white); draw(hand([0], 0, CGPoint(x: x, y: r.minY + 66), 0.46), f) }),
            ("Tabs or zoom", "Slide along the bottom edge", { r, f in edge(r, .maxYEdge)
                for k in 0..<3 { let b = CGRect(x: r.midX - 87 + CGFloat(k) * 60, y: r.minY + 28, width: 54, height: 24); if k == 1 { box(b, 7, mark) } else { outline(b, 7, NSColor(white: 1, alpha: 0.3)) } }
                arrow([CGPoint(x: r.midX - 78, y: r.minY + 88), CGPoint(x: r.midX + 78, y: r.minY + 88)], mark, 3.5, both: true); draw(hand([0], 0, CGPoint(x: r.midX - 2, y: r.maxY - 30), 0.02, 0.92), f) }),
            ("Place a window", "Pointer on its title bar, swipe two fingers", { r, f in outline(r, 10, NSColor(white: 1, alpha: 0.22))
                outline(CGRect(x: r.minX + 7, y: r.minY + 7, width: r.width / 2 - 10, height: r.height - 14), 7, mark, fill: mark.withAlphaComponent(0.10), 1.5, dash: true)
                sketch(CGRect(x: r.midX - 30, y: r.minY + 18, width: 148, height: 92), lit: true); cursor(CGPoint(x: r.midX + 52, y: r.minY + 23), 1.05)
                arrow([CGPoint(x: r.midX - 42, y: r.minY + 64), CGPoint(x: r.midX - 104, y: r.minY + 64)], mark, 3.5); draw(hand([0, 1], 1, CGPoint(x: r.midX + 34, y: r.maxY - 32), -0.10, 0.92), f) }),
            ("Collect files", "Shake them as you drag", { r, f in outline(r, 16); let c = CGPoint(x: r.midX, y: r.minY + 58)
                for (d, n) in [(CGFloat(-9), "photo"), (8, "doc.text")] { let b = CGRect(x: c.x - 19 + d, y: c.y - 27 + d * 0.5, width: 38, height: 48); outline(b, 6, NSColor(white: 1, alpha: 0.7), fill: NSColor(srgbRed: 0.17, green: 0.175, blue: 0.205, alpha: 1)); symbol(n, CGPoint(x: b.midX, y: b.midY), 15, .white) }
                arrow([CGPoint(x: c.x - 46, y: c.y), CGPoint(x: c.x - 96, y: c.y)], mark, 3.5); arrow([CGPoint(x: c.x + 48, y: c.y), CGPoint(x: c.x + 98, y: c.y)], mark, 3.5); draw(hand([0], 0, CGPoint(x: c.x + 10, y: c.y + 22), 0.06), f) }),
        ]
        let H: CGFloat = 404
        picture("gestures.png", 1200, 3 * H) {
            let all = CGRect(x: 0, y: 0, width: 1200, height: 3 * H)
            box(all, 24, night); g.saveGState(); NSBezierPath(roundedRect: all, xRadius: 24, yRadius: 24).addClip(); hair.setFill()
            for k in 1...2 { CGRect(x: CGFloat(k) * 400, y: 0, width: 1, height: 3 * H).fill(using: .sourceOver); CGRect(x: 0, y: CGFloat(k) * H, width: 1200, height: 1).fill(using: .sourceOver) }
            for (i, c) in cards.enumerated() {
                let x = CGFloat(i % 3) * 400, y = CGFloat(i / 3) * H
                c.2(CGRect(x: x + 60, y: y + 36, width: 280, height: 168), CGRect(x: x + 2, y: y + 12, width: 396, height: 298))
                text(c.0, x + 32, y + 314, 22, .semibold, .white); text(c.1, x + 32, y + 344, 16, .regular, quiet, w: 360)
                if i >= 3 { let p = CGRect(x: x + 32, y: y + 372, width: 24, height: 14); outline(p, 7, NSColor(white: 1, alpha: 0.4), fill: .clear); circle(CGPoint(x: p.minX + 7, y: p.midY), 3.8, NSColor(white: 1, alpha: 0.55), fill: true); text("Off until you switch it on", x + 64, y + 371, 13, .regular, NSColor(white: 1, alpha: 0.42)) }
            }
            g.restoreGState()
        }
    }
    @MainActor static func edge(_ r: CGRect, _ e: CGRectEdge) {
        outline(r, 16); g.saveGState(); NSBezierPath(roundedRect: r.insetBy(dx: 1.5, dy: 1.5), xRadius: 15, yRadius: 15).addClip(); mark.withAlphaComponent(0.26).setFill()
        (e == .minXEdge ? CGRect(x: r.minX, y: r.minY, width: 34, height: r.height) : e == .maxXEdge ? CGRect(x: r.maxX - 34, y: r.minY, width: 34, height: r.height) : CGRect(x: r.minX, y: r.maxY - 34, width: r.width, height: 34)).fill(using: .sourceOver); g.restoreGState()
    }

    @MainActor static func fits() {
        picture("fits-the-app.png", 1200, 470) {
            let t: [(String, InkRingView)] = [
                ("In Safari: Safari's menus", adaptive("Safari", [("File", [("New Window", "⌘N"), ("New Tab", "⌘T")]), ("Edit", [("Undo", "⌘Z"), ("Copy", "⌘C")]), ("View", [("Reload", "⌘R"), ("Zoom In", "⌘+")]), ("History", [("Back", "⌘["), ("Forward", "⌘]")]),
                                                                           ("Bookmarks", [("Add", "⌘D"), ("Show", "⌃⌘1")]), ("Window", [("Minimize", "⌘M"), ("Next Tab", "⌃⇥")])], open: nil)),
                ("One step in: the commands", adaptive("Safari", [("File", [("New Window", "⌘N"), ("New Tab", "⌘T"), ("Private", "⇧⌘N"), ("Open File", "⌘O"), ("Close Tab", "⌘W"), ("Save As", "⌘S"), ("Print", "⌘P")]), ("Edit", [("Undo", "⌘Z"), ("Copy", "⌘C")])], open: 0)),
                ("Two fingers: your other rings", starter("default", turned: 90))]
            sheet(1200, 470, columns: 3)
            for (i, x) in t.enumerated() {
                let r = CGRect(x: CGFloat(i) * 400, y: 0, width: 400, height: 470)
                put(x.1, CGPoint(x: r.midX, y: 262), 392)
                text(x.0, r.minX + 32, 26, 21, .semibold, .white)
            }
        }
    }

    @MainActor static func shelf() {
        picture("shelf.png", 1200, 470) {
            sheet(1200, 470, columns: 3)
            for (i, h) in ["Drag files and shake", "Drop them on Shelf", "Drag them all out at once"].enumerated() { text("\(i + 1)", 32 + CGFloat(i) * 400, 26, 21, .semibold, mark); text(h, 54 + CGFloat(i) * 400, 26, 21, .semibold, .white, w: 340) }
            for k in 0..<2 {
                let r = CGRect(x: 64, y: 88 + CGFloat(k) * 178, width: 272, height: 160); sketch(r, bar: 22)
                for j in 0..<(3 - k) { file(CGPoint(x: r.minX + 56 + CGFloat(k) * 40 + CGFloat(j) * 80, y: r.minY + 92), k == 0 ? "photo" : ["doc.text", "tablecells"][j]) }
            }
            let v = ring([Item(title: "Shelf", symbol: MenuAction.shelf.symbol!), Item(title: "AirDrop", symbol: "dot.radiowaves.left.and.right"), Item(title: "Desktop", symbol: "menubar.dock.rectangle"), Item(title: "Documents", symbol: "doc.text"),
                          Item(title: "Downloads", symbol: "arrow.down.circle"), Item(title: "Preview", app: "Preview")], lit: 0, "Put on the shelf")
            put(v, CGPoint(x: 600, y: 262), 372)
            // The shelf's own tile.
            let tile = ShelfView(), names = ["public.jpeg", "public.plain-text", "com.adobe.pdf"].compactMap { UTTypeIcon($0) }
            let size = tile.set("5 files", names)
            let at = CGRect(x: 842, y: 92, width: size.width * 1.1, height: size.height * 1.1)
            box(at, 33, NSColor(white: 1, alpha: 0.07))
            let big = CGContext(data: nil, width: Int(at.width * S), height: Int(at.height * S), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            big.scaleBy(x: 1.1 * S, y: 1.1 * S); tile.frame = CGRect(origin: .zero, size: size); tile.layer!.render(in: big); put(big.makeImage()!, at)
            let chat = CGRect(x: 880, y: 262, width: 284, height: 184); sketch(chat, bar: 22)
            box(CGRect(x: chat.minX + 16, y: chat.minY + 38, width: 84, height: 22), 11, NSColor(white: 1, alpha: 0.16))
            box(CGRect(x: chat.maxX - 152, y: chat.minY + 40, width: 138, height: 130), 16, mark.withAlphaComponent(0.24))
            for j in 0..<5 { file(CGPoint(x: chat.maxX - 125 + CGFloat(j % 3) * 42, y: chat.minY + 74 + CGFloat(j / 3) * 60), ["photo", "photo", "photo", "doc.text", "tablecells"][j], 0.68) }
            arrow([CGPoint(x: 1000, y: 164), CGPoint(x: 1096, y: 160), CGPoint(x: 1098, y: 248)], mark, 4, curve: true)
        }
    }

    @MainActor static func config() {
        picture("config.png", 1200, 700) {
            sheet(1200, 700)
            let i = NSImage(contentsOfFile: CommandLine.arguments[2] + "/2-item.png")!, w: CGFloat = 940, h = w * i.size.height / i.size.width, r = CGRect(x: (1200 - w) / 2, y: (700 - h) / 2, width: w, height: h)
            box(r, 14, .black, shadow: 40); g.saveGState(); NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14).addClip(); put(i, r); g.restoreGState(); outline(r, 14, NSColor(white: 1, alpha: 0.2), fill: .clear, 1)
        }
    }

    @MainActor static func setup() {
        picture("setup.png", 1200, 640) {
            sheet(1200, 640)
            for (k, n) in ["1-accessibility-dark", "3-try-it-dark"].enumerated() {
                let i = NSImage(contentsOfFile: CommandLine.arguments[3] + "/\(n).png")!, w: CGFloat = 480, h = w * i.size.height / i.size.width, r = CGRect(x: 80 + CGFloat(k) * 560, y: (640 - h) / 2, width: w, height: h)
                box(r, 14, .black, shadow: 30); g.saveGState(); NSBezierPath(roundedRect: r, xRadius: 14, yRadius: 14).addClip(); put(i, r); g.restoreGState(); outline(r, 14, NSColor(white: 1, alpha: 0.2), fill: .clear, 1)
            }
            arrow([CGPoint(x: 580, y: 320), CGPoint(x: 621, y: 320)], mark, 4)
        }
    }
}
@MainActor func UTTypeIcon(_ id: String) -> CGImage? {
    let i = NSWorkspace.shared.icon(for: UTType(id)!); i.size = NSSize(width: 128, height: 128)
    return i.cgImage(forProposedRect: nil, context: nil, hints: nil)
}

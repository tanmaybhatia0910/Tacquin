// TacquinConfig — how the page moves, all of it (DESIGN-NOTES.md "Motion"). A view's frame is final at once: clicks, VoiceOver and the next
// change never wait. What moves is only what is drawn, a transform that runs out to nothing, computed by one function (`spring`) that also
// says where a thing is seen right now, so a change in the middle of a move goes on from there with the speed it has.
import AppKit

/// What is left of a move, in points: the frame's origin (x, y) and its width (z; the height goes along).
typealias Offset = SIMD3<Double>

@MainActor
enum Motion {
    /// A pressed button; where the orbs of a menu that opens come from; where one that is added or removed fades.
    static let pressed = 0.97, seed = 0.7, small = 0.95
    /// Seconds: press and hover, a thing that comes, one that goes, one that goes back into another; and how long that other one waits for it.
    static let touch = 0.12, enter = 0.18, leave = 0.12, back = 0.2, wait = 0.06
    /// How long "Saved" stays, and the way a refusal nudges, in points.
    static let saved = 1.9, nudge = 6.0
    static let out = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
    /// The spring's response: 97% of the way in 0.26 s, all of it (to a fifth of a point) by `settle`.
    nonisolated static let response = 0.3, settle = 0.45

    /// Off in `--selftest` and `--render`; the checks of it switch it on, and set the three below.
    static var on = true
    /// shortcut: the system's Reduce Motion, read from the setting itself, whose key Apple does not document (a missing one reads as off).
    /// The documented call sits on a class scripts/check-imports.sh does not let this app name; use it if that ever changes.
    static var reduced: () -> Bool = { CFPreferencesGetAppBooleanValue("reduceMotion" as CFString, "com.apple.universalaccess" as CFString, nil) }
    /// What is being answered came from the pointer. Nothing moves for the keyboard, nor for what happens by itself (the first show).
    static var byPointer: () -> Bool = { [.leftMouseDown, .leftMouseUp, .leftMouseDragged].contains(NSApp.currentEvent?.type) }
    static var now: () -> CFTimeInterval = CACurrentMediaTime
    static var live: Bool { on && byPointer() }

    /// What is left after `t` seconds of a move with `left` to go, changing by `speed` a second. Critically damped: from rest it never swings past.
    nonisolated static func spring(_ left: Offset, _ speed: Offset, _ t: Double) -> (left: Offset, speed: Offset) {
        guard t < settle else { return (.zero, .zero) }
        let w = 2 * Double.pi / response, b = speed + w * left, fade = exp(-w * t)
        return ((left + b * t) * fade, (speed - w * b * t) * fade)
    }

    /// The transform that shows `layer` `left` away from where it is.
    static func matrix(_ left: Offset, _ layer: CALayer) -> CATransform3D {
        let size = layer.bounds.size, at = layer.anchorPoint, k = left.z / max(size.width, 1)
        return CATransform3DScale(CATransform3DMakeTranslation(left.x + at.x * left.z, left.y + at.y * k * size.height, 0), 1 + k, 1 + k, 1)
    }

    /// Runs `layer` in from `left` away. Additive, so a press on it adds to it.
    static func run(_ layer: CALayer, _ left: Offset, _ speed: Offset, key: String) {
        let a = CAKeyframeAnimation(keyPath: "transform"), steps = 27   // sixty a second
        a.values = (0...steps).map { NSValue(caTransform3D: matrix(spring(left, speed, settle * Double($0) / Double(steps)).left, layer)) }
        a.duration = settle
        a.fillMode = .backwards
        a.isAdditive = true
        layer.add(a, forKey: key)
    }

    static func fade(_ layer: CALayer, from: Float, _ seconds: Double, _ curve: CAMediaTimingFunction = out, key: String, since: CFTimeInterval? = nil) {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = layer.opacity
        a.duration = seconds
        a.timingFunction = curve
        a.fillMode = .backwards
        if let since { a.beginTime = layer.convertTime(since, from: nil) }
        layer.add(a, forKey: key)
    }

    /// What `v` shows next fades over what it shows now.
    static func swap(_ v: NSView) {
        guard live else { return }
        let a = CATransition()
        a.type = .fade
        a.duration = enter
        a.timingFunction = out
        v.layer?.add(a, forKey: kCATransition)
    }

    /// The line under the menu. "Saved" comes and goes; anything else comes and stays, a refusal with one small nudge.
    static func say(_ label: NSTextField, refused: Bool, passing: Bool) {
        guard let layer = label.layer else { return }
        let shown = passing && now() - saidSaved < saved - 0.3   // saved again while it is still there: it only stays longer
        for k in ["say", "nudge"] { layer.removeAnimation(forKey: k) }
        saidSaved = passing && live ? now() : -.infinity
        guard live, !label.stringValue.isEmpty else { return }
        if passing {
            let a = CAKeyframeAnimation(keyPath: "opacity")
            a.values = [shown ? 1 : 0, 1, 1, 0]
            a.keyTimes = [0, NSNumber(value: enter / saved), NSNumber(value: 1 - 0.25 / saved), 1]
            a.duration = saved
            a.fillMode = .forwards   // gone until something else is said, which takes this away
            a.isRemovedOnCompletion = false
            layer.add(a, forKey: "say")
        } else {
            fade(layer, from: 0, enter, key: "say")
            if refused, !reduced() { run(layer, Offset(-nudge, 0, 0), .zero, key: "nudge") }
        }
    }
    private static var saidSaved = -CFTimeInterval.infinity
}

extension CGRect {
    /// `k` times the size round the same middle.
    func scaled(_ k: Double) -> CGRect { insetBy(dx: width * (1 - k) / 2, dy: height * (1 - k) / 2) }
    func offset(to r: CGRect) -> Offset { Offset(minX - r.minX, minY - r.minY, width - r.width) }
}

/// Where a thing is seen, how fast it moves, and since when it fades in (nil: it is all there).
struct Seen {
    var frame: CGRect
    var speed = Offset.zero
    var born: CFTimeInterval?
}

struct Flight {
    let start: CFTimeInterval, left: Offset, speed: Offset, born: CFTimeInterval?
}

/// A view that is seen gliding to its place.
@MainActor
protocol Gliding: NSView { var flight: Flight? { get set } }

extension Gliding {
    var seen: Seen {
        guard let f = flight else { return Seen(frame: frame) }
        let (left, speed) = Motion.spring(f.left, f.speed, Motion.now() - f.start), k = 1 + left.z / max(frame.width, 1)
        return Seen(frame: CGRect(x: frame.minX + left.x, y: frame.minY + left.y, width: frame.width * k, height: frame.height * k), speed: speed, born: f.born)
    }

    /// From there to its own frame. With Reduce Motion it does not move: it fades in where it belongs.
    func tacquin(from s: Seen) {
        land()
        guard let layer else { return }
        let now = Motion.now(), still = Motion.reduced(), left = still ? .zero : s.frame.offset(to: frame), speed = still ? .zero : s.speed, born = s.born ?? (still ? now : nil)
        flight = Flight(start: now, left: left, speed: speed, born: born)
        if left != .zero || speed != .zero { Motion.run(layer, left, speed, key: "tacquin") }
        if let born, now - born < Motion.enter { Motion.fade(layer, from: 0, Motion.enter, key: "born", since: born) }
    }

    /// At its place at once.
    func land() {
        flight = nil
        for k in ["tacquin", "born"] { layer?.removeAnimation(forKey: k) }
    }
}

/// A button that gives a little from the moment the pointer goes down on it.
class PressButton: NSButton {
    private(set) var isDown = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { nil }

    func press(_ down: Bool) {
        guard down != isDown, let layer, !down || Motion.on && isEnabled && !Motion.reduced() else { return }
        isDown = down
        func at(_ scale: Double) -> NSValue { NSValue(caTransform3D: Motion.matrix(bounds.scaled(scale).offset(to: bounds), layer)) }
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = at(min(1, layer.presentation()?.transform.m11 ?? 1))
        a.toValue = at(down ? Motion.pressed : 1)
        a.duration = Motion.touch
        a.timingFunction = Motion.out
        a.isAdditive = true
        if down {
            a.fillMode = .forwards   // until it is let go
            a.isRemovedOnCompletion = false
        }
        layer.add(a, forKey: "press")
    }

    /// Before the action: it may open a dialog, and the button would stay down behind it.
    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        if letsGoFirst { press(false) }
        return super.sendAction(action, to: target)
    }
    /// False for one that acts as it is pressed.
    var letsGoFirst: Bool { true }

    /// The button's own loop returns once the pointer is up and the action is done.
    override func mouseDown(with e: NSEvent) {
        press(true)
        super.mouseDown(with: e)
        press(false)
    }
}

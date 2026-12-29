// Platform — MultitouchSupport loading, device lifecycle, wake restart (S5 §2, §4) and the Touch thread (13 §3).
// Adapted from m0/Sources/m0/MTLoader.swift (reviewed). The framework is private: it is opened with dlopen at
// runtime and NEVER linked. No network code.
import CoreGraphics
import Darwin
import Dispatch
import Foundation
import InputCore
import ShellCore
import Synchronization
import TapCore

// MARK: - Contact record layout (S5 §2, proven by `m0 probe`)

enum MTLayout {
    static let stride = 96
    static let identifier = 16    // Int32
    static let state = 20         // Int32, 0-based state table (docs/14 §11a)
    static let normX = 32, normY = 36     // Float, 0-1, origin bottom-left
    static let size = 48                  // Float

    static let stateMakeTouch: Int32 = 3
    static let stateTouching: Int32 = 4
    /// A contact is down in state 3 (make touch) or 4 (touching); 5 (break touch) counts as lifted.
    @inline(__always) static func isDown(_ s: Int32) -> Bool { s == stateMakeTouch || s == stateTouching }
}

// MARK: - Symbols

public typealias MTDeviceRef = UnsafeMutableRawPointer
typealias MTContactCallback = @convention(c) (MTDeviceRef?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32

public struct MTSymbols: @unchecked Sendable {
    typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    typealias Register = @convention(c) (MTDeviceRef, MTContactCallback) -> Void
    typealias Start = @convention(c) (MTDeviceRef, Int32) -> Void
    typealias DeviceVoid = @convention(c) (MTDeviceRef) -> Void
    typealias DeviceBool = @convention(c) (MTDeviceRef) -> Bool
    typealias Dims = @convention(c) (MTDeviceRef, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>) -> Int32

    let createList: CreateList
    let register: Register
    let unregister: Register
    let start: Start
    let stop: DeviceVoid
    let release: DeviceVoid
    let surfaceDimensions: Dims
    let isBuiltIn: DeviceBool?
}

public struct SymbolStatus: Sendable {
    public let name: String
    public let required: Bool
    public let found: Bool
}

public enum MTLoader {
    public static let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
    static let requiredSymbols = [
        "MTDeviceCreateList", "MTRegisterContactFrameCallback", "MTUnregisterContactFrameCallback",
        "MTDeviceStart", "MTDeviceStop", "MTDeviceRelease", "MTDeviceGetSensorSurfaceDimensions",
    ]
    static let optionalSymbols = ["MTDeviceIsBuiltIn"]

    public enum Failure: Error, CustomStringConvertible {
        case dlopen(String)
        case missing([String])
        public var description: String {
            switch self {
            case .dlopen(let why): return "dlopen failed: \(why)"
            case .missing(let names): return "required symbol(s) missing: \(names.joined(separator: ", "))"
            }
        }
    }

    nonisolated(unsafe) private static var handle: UnsafeMutableRawPointer?

    /// Opens the framework (RTLD_LAZY, never closed) and resolves the symbols.
    public static func load() -> (Result<MTSymbols, Failure>, [SymbolStatus]) {
        if handle == nil { handle = dlopen(path, RTLD_LAZY) }
        guard let h = handle else {
            let why = dlerror().map { String(cString: $0) } ?? "unknown"
            return (.failure(.dlopen(why)), [])
        }
        func sym(_ n: String) -> UnsafeMutableRawPointer? { dlsym(h, n) }
        var st: [SymbolStatus] = []
        for n in requiredSymbols { st.append(SymbolStatus(name: n, required: true, found: sym(n) != nil)) }
        for n in optionalSymbols { st.append(SymbolStatus(name: n, required: false, found: sym(n) != nil)) }
        let missing = st.filter { $0.required && !$0.found }.map(\.name)
        if !missing.isEmpty { return (.failure(.missing(missing)), st) }
        func cast<T>(_ n: String, _: T.Type) -> T { unsafeBitCast(sym(n)!, to: T.self) }
        let s = MTSymbols(
            createList: cast("MTDeviceCreateList", MTSymbols.CreateList.self),
            register: cast("MTRegisterContactFrameCallback", MTSymbols.Register.self),
            unregister: cast("MTUnregisterContactFrameCallback", MTSymbols.Register.self),
            start: cast("MTDeviceStart", MTSymbols.Start.self),
            stop: cast("MTDeviceStop", MTSymbols.DeviceVoid.self),
            release: cast("MTDeviceRelease", MTSymbols.DeviceVoid.self),
            surfaceDimensions: cast("MTDeviceGetSensorSurfaceDimensions", MTSymbols.Dims.self),
            isBuiltIn: sym("MTDeviceIsBuiltIn").map { unsafeBitCast($0, to: MTSymbols.DeviceBool.self) })
        return (.success(s), st)
    }
}

// MARK: - Devices

public struct MTDeviceInfo: @unchecked Sendable {
    let ref: MTDeviceRef
    public let index: Int
    public let widthRaw: Int32
    public let heightRaw: Int32
    public let builtIn: Bool?
    /// S5 §1: the dimension unit is 0.01 mm `[inference]`.
    public var widthMM: Double { Double(widthRaw) / 100 }
    public var heightMM: Double { Double(heightRaw) / 100 }
    var scaleX: Float { Float(widthRaw) / 100 }
    var scaleY: Float { Float(heightRaw) / 100 }
}

enum MTDecode {
    @inline(__always)
    static func contact(_ p: UnsafeRawPointer, scaleX: Float, scaleY: Float) -> Contact {
        let id = p.loadUnaligned(fromByteOffset: MTLayout.identifier, as: Int32.self)
        let state = p.loadUnaligned(fromByteOffset: MTLayout.state, as: Int32.self)
        let nx = p.loadUnaligned(fromByteOffset: MTLayout.normX, as: Float.self)
        let ny = p.loadUnaligned(fromByteOffset: MTLayout.normY, as: Float.self)
        let size = p.loadUnaligned(fromByteOffset: MTLayout.size, as: Float.self)
        return Contact(id: id, down: MTLayout.isDown(state), xMM: nx * scaleX, yMM: ny * scaleY, size: size)
    }
}

/// Lists devices without starting them (read-only; `tacquin check`).
public func listDevices(_ s: MTSymbols) -> (CFArray?, [MTDeviceInfo]) {
    guard let arr = s.createList()?.takeRetainedValue() else { return (nil, []) }
    var out: [MTDeviceInfo] = []
    for i in 0..<CFArrayGetCount(arr) {
        guard let raw = CFArrayGetValueAtIndex(arr, i) else { continue }
        let ref = UnsafeMutableRawPointer(mutating: raw)
        var w: Int32 = 0, h: Int32 = 0
        _ = s.surfaceDimensions(ref, &w, &h)
        out.append(MTDeviceInfo(ref: ref, index: out.count, widthRaw: w, heightRaw: h, builtIn: s.isBuiltIn?(ref)))
    }
    return (arr, out)
}

// MARK: - Touch engine (the Touch thread of 13 §3)

/// The C callback has no context pointer, so it reaches this single shared engine.
///
/// On the framework's callback thread `onFrame` does only this (13 §3):
/// 1. stamp the arrival time;
/// 2. feed the TapRecognizer (frozen M1 params, D11) and the ContactLog;
/// 3. publish the pad state into the FrameRing (and, while the gate is open in run mode, push lifts);
/// 4. on a fire: in run mode, open the Gate in the same call if the recogniser is armed; push one record and signal
///    Main through a dispatch source (`add(data:)` does not allocate);
/// 5. while the gate is open, signal Main's pad source (coalesced);
/// 6. on the primary trackpad (never a second one or a mouse), feed the tools beside the ring, which act only while the gate is
///    closed and they are on, and signal Main while a finger slides on an edge (coalesced) or a swipe has ended.
/// No AppKit, no allocation, no disk I/O, no log.
/// SPEC NOTE: 13 §3 says the Touch thread must never lock. The reviewed m0 engine guards its device and recogniser
/// arrays with one os_unfair_lock, because several devices may call back on different threads and Main swaps the
/// arrays on wake. It is uncontended except during a device start/stop on Main and is kept unchanged here.
public final class TouchEngine: @unchecked Sendable {
    public enum Mode: Sendable { case run, observe }

    public static let shared = TouchEngine()

    public let ring = FrameRing()
    public let fires = SPSCRing<TouchFire>(capacity: 256, blank: .blank)
    public let lifts = SPSCRing<PadLift>(capacity: 1024, blank: .empty)
    public let framesSeen = Atomic<UInt64>(0)
    /// Run mode: armed only while the tap is enabled, Accessibility is granted, Secure Event Input is off and safety
    /// has not tripped (13 §4, S7 F1). Written by Main and Input; read here.
    public let armed = Atomic<Bool>(false)
    /// The edge slider is switched on (InputCore.EdgeSlide). Written by Main; read here.
    public let edgesOn = Atomic<Bool>(false)
    /// The same for the bottom edge.
    public let bottomOn = Atomic<Bool>(false)
    /// Steps not yet taken by Main (up positive), on the right edge, the left and the bottom (right positive), and whether a finger is sliding now.
    public let edgeSteps = Atomic<Int>(0), leftSteps = Atomic<Int>(0), bottomSteps = Atomic<Int>(0)
    public let edgeSliding = Atomic<Bool>(false)
    /// Window swipes are switched on (InputCore.WindowSwipe). Written by Main; read here.
    public let swipesOn = Atomic<Bool>(false)
    /// The last swipe Main has not taken: its place in SnapPlace.allCases, plus 1; 0 is none.
    public let swipe = Atomic<Int>(0)
    /// Device whose dimensions configure the reducer; frames of other devices are never read for a click (inert).
    public let primaryDevice = Atomic<Int>(0)

    private let lock: UnsafeMutablePointer<os_unfair_lock_s>
    // Guarded by `lock`:
    private var enabled = false
    private var devices: [MTDeviceInfo] = []
    private var recognizers: [TapRecognizer] = []
    private var logs: [ContactLog] = []
    private var fireSource: DispatchSourceUserDataAdd?
    private var padSource: DispatchSourceUserDataAdd?
    private var toolSource: DispatchSourceUserDataAdd?
    private var edge = EdgeSlide()
    private var swiper = WindowSwipe()
    private var gate: Gate?
    private var mode: Mode = .observe
    // Main thread only:
    private var syms: MTSymbols?
    private var list: CFArray?

    private init() {
        lock = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock_s())
    }

    private func locked<T>(_ body: () -> T) -> T {
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        return body()
    }

    /// Main thread, before `start()`. In observe mode `gate` must be nil: the engine then never opens anything.
    public func configure(symbols: MTSymbols, mode: Mode, gate: Gate?, onFires: @escaping @Sendable () -> Void,
                          onPad: (@Sendable () -> Void)?, onTool: (@Sendable () -> Void)? = nil) {
        precondition(mode == .run || gate == nil, "observe mode never holds a gate")
        syms = symbols
        let f = DispatchSource.makeUserDataAddSource(queue: .main)
        f.setEventHandler(handler: onFires)
        f.activate()
        var p: DispatchSourceUserDataAdd?
        if let onPad {
            let s = DispatchSource.makeUserDataAddSource(queue: .main)
            s.setEventHandler(handler: onPad)
            s.activate()
            p = s
        }
        var e: DispatchSourceUserDataAdd?
        if let onTool {
            let s = DispatchSource.makeUserDataAddSource(queue: .main)
            s.setEventHandler(handler: onTool)
            s.activate()
            e = s
        }
        locked {
            toolSource = e
            fireSource = f
            padSource = p
            self.gate = gate
            self.mode = mode
        }
    }

    /// Main thread. Adopts EVERY device (S5 §2), registers the callback and starts each.
    @discardableResult
    public func start() -> [MTDeviceInfo] {
        guard let s = syms else { return [] }
        let (arr, devs) = listDevices(s)
        list = arr
        // Our own +1 on each device, balanced by MTDeviceRelease in stop() (measured in m0, 2026-11-12).
        for d in devs { _ = Unmanaged<AnyObject>.fromOpaque(UnsafeRawPointer(d.ref)).retain() }
        let recs = devs.map { _ in TapRecognizer(params: .frozenM1) }
        let ls = devs.map { ContactLog(device: Int32($0.index)) }
        let primary = devs.first(where: { $0.builtIn == true })?.index ?? 0
        primaryDevice.store(primary, ordering: .releasing)
        locked {
            devices = devs
            recognizers = recs
            logs = ls
            edge = EdgeSlide()
            swiper = WindowSwipe()
            enabled = true
        }
        for d in devs {
            s.register(d.ref, mtFrameCallback)
            s.start(d.ref, 0)
        }
        return devs
    }

    /// Main thread. S5 §4 Reset order: stop, unregister, release; then drop the list.
    public func stop() {
        guard let s = syms else { return }
        let devs: [MTDeviceInfo] = locked {
            enabled = false
            return devices
        }
        for d in devs {
            s.stop(d.ref)
            s.unregister(d.ref, mtFrameCallback)
        }
        locked {
            devices = []
            recognizers = []
            logs = []
            edgeSliding.store(false, ordering: .releasing)
            edgeSteps.store(0, ordering: .releasing)
            leftSteps.store(0, ordering: .releasing)
            bottomSteps.store(0, ordering: .releasing)
            swipe.store(0, ordering: .releasing)
        }
        for d in devs { s.release(d.ref) }
        list = nil
    }

    /// S5 §4 Reset (wake, unlock): stop, release, re-create the list, start; recognisers start IDLE and disarmed.
    @discardableResult
    public func reset() -> [MTDeviceInfo] {
        stop()
        return start()
    }

    public var deviceSnapshot: [MTDeviceInfo] { locked { devices } }

    /// Main: a tap that came mid-drag and is the menu ring's after all (no files are dragged) opens the gate here, by the rules it
    /// would have met on the Touch thread. Under the lock, so the gate still has one opener at a time.
    public func openLate(_ f: TouchFire) -> TouchFire {
        locked {
            var f = f
            guard let g = gate, armed.load(ordering: .acquiring), !safetyTripped.load(ordering: .acquiring) else { f.disarmed = true; return f }
            if let n = g.openIfClosed(at: f.arrival, tapStart: f.start, midDrag: true) { (f.openedGate, f.generation) = (true, n) } else { f.stale = !g.isOpen }
            return f
        }
    }

    // MARK: Callback thread

    @inline(__always)
    func onFrame(_ device: MTDeviceRef?, _ contacts: UnsafeMutableRawPointer?, _ count: Int32, _ timestamp: Double) {
        let arrival = MachClock.now()                                          // 1. stamp
        let n = max(0, Int(count))
        let decoded = min(n, Frame.capacity + 1)
        os_unfair_lock_lock(lock)
        defer { os_unfair_lock_unlock(lock) }
        guard enabled, let device else { return }
        var di = -1
        for i in 0..<devices.count where devices[i].ref == device {
            di = i
            break
        }
        guard di >= 0 else { return }
        framesSeen.add(1, ordering: .relaxed)

        // The recogniser is fed the frame's own timestamp, exactly as in m0 (its frozen params were validated that
        // way). Frame timestamps do not share the system clock (design notes), so everything compared across
        // threads (contact down and lift times, eligibility, the gate) uses the callback arrival time instead.
        var frame = Frame(timestamp: timestamp)
        if let contacts {
            let sx = devices[di].scaleX, sy = devices[di].scaleY
            for i in 0..<decoded {
                frame.append(MTDecode.contact(UnsafeRawPointer(contacts) + i * MTLayout.stride, scaleX: sx, scaleY: sy))
            }
        }
        let rec = recognizers[di]
        let event = rec.feed(frame)                                           // 2. feed
        let open = gate?.isOpen ?? false
        let collectLifts = mode == .run && open
        let state = logs[di].update(frame, arrival: arrival, resting: { rec.tracker.isResting($0) },
                                    onLift: { l in if collectLifts { lifts.push(l) } })
        ring.publish(state)                                                   // 3. publish

        if let e = event, e.isFire {                                          // 4. fire
            var opened: UInt64? = nil
            var disarmed = false, stale = false, midDrag = false
            if mode == .run, let g = gate {
                if armed.load(ordering: .acquiring) && !safetyTripped.load(ordering: .acquiring) {
                    // The same call that recognised the tap. Its start on the arrival clock: frame-time durations
                    // are comparable across the two clocks (a few ms of slop at most, decided as "opens nothing").
                    opened = g.openIfClosed(at: arrival, tapStart: arrival - e.duration)
                    midDrag = opened == nil && !g.isOpen && g.dragging.load(ordering: .acquiring)
                    stale = opened == nil && !g.isOpen && !midDrag
                } else {
                    disarmed = true
                }
            }
            fires.push(TouchFire(device: Int32(di), arrival: arrival, openedGate: opened != nil,
                                 generation: opened ?? (gate?.generation ?? 0), disarmed: disarmed, stale: stale, midDrag: midDrag,
                                 start: arrival - e.duration))
            fireSource?.add(data: 1)
        }
        let isOpen = gate?.isOpen ?? false
        if open || isOpen { padSource?.add(data: 1) }                         // 5. pad update while open
        guard let toolSource, di == primaryDevice.load(ordering: .acquiring) else { return }   // 6. the tools beside the ring
        let ready = !isOpen && armed.load(ordering: .acquiring) && !safetyTripped.load(ordering: .acquiring)
        let was = edge.sliding
        if let steps = edge.feed(frame, width: devices[di].scaleX, armed: ready && edgesOn.load(ordering: .acquiring), bottom: ready && bottomOn.load(ordering: .acquiring)) {
            switch steps.edge {
            case .left: leftSteps.add(steps.count, ordering: .relaxed)
            case .right: edgeSteps.add(steps.count, ordering: .relaxed)
            case .bottom: bottomSteps.add(steps.count, ordering: .relaxed)
            }
        }
        if was || edge.sliding {
            edgeSliding.store(edge.sliding, ordering: .releasing)
            toolSource.add(data: 1)
        }
        if let to = swiper.feed(frame, armed: ready && swipesOn.load(ordering: .acquiring)), let i = SnapPlace.allCases.firstIndex(of: to) {
            swipe.store(i + 1, ordering: .releasing)
            toolSource.add(data: 1)
        }
    }
}

/// The C function handed to MTRegisterContactFrameCallback. It cannot capture context.
let mtFrameCallback: MTContactCallback = { device, contacts, count, timestamp, _ in
    TouchEngine.shared.onFrame(device, contacts, count, timestamp)
    return 0
}

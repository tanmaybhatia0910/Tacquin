// Platform — what an edge slide does (owner, 2026-12-28): on the left edge the brightness (BrightnessKeys), on the right the volume of
// the current sound output, a 16th per step as the volume keys,
// with a haptic tick. CoreAudio only (public); it reads and sets one number and never hears or records sound.
// The pointer goes back to where the slide found it by warping: nothing is dissociated, hidden or held, so there is nothing to
// release and nothing that can stay stuck. OWNER ONLY at run time, as every effect: reached only from `tacquin run` without `--dry`.
import AppKit
import AudioToolbox
import CoreAudio
import Synchronization

@MainActor
public final class EdgeVolume {
    private let queue = DispatchQueue(label: "tacquin.volume", qos: .userInitiated)   // a sound device can be slow to answer
    private var home: CGPoint?, last = -Double.infinity
    /// Steps the queue has not taken yet: one total, so a sound device that hangs never piles up work.
    nonisolated private static let waiting = Atomic<Int>(0)

    public init() {}

    /// A slide's steps, of the volume or of the brightness, up positive; both 0: it began, or goes on without a step. `sliding` false: the finger has lifted or turned away,
    /// so the next slide finds its own place for the pointer (the last steps may come with it).
    /// False: a button is held, and nothing is to be done.
    @discardableResult
    public func slide(_ steps: Int, bright: Int, sliding: Bool) -> Bool {
        let now = MachClock.now()
        if now - last > 0.25 { home = nil }     // the slide before never said it ended (a wake, a lost device)
        last = now
        defer { if !sliding { home = nil } }
        // A held button is a drag along the edge: leave the pointer and the volume alone.
        guard !CGEventSource.buttonState(.combinedSessionState, button: .left) else { home = nil; return false }
        if let home { CGWarpMouseCursorPosition(home) } else { home = CGEvent(source: nil)?.location }
        guard steps != 0 || bright != 0 else { return true }
        tick()
        BrightnessKeys.press(bright)
        guard steps != 0 else { return true }
        if EdgeVolume.waiting.add(steps, ordering: .acquiringAndReleasing).oldValue == 0 {
            queue.async { EdgeVolume.change(by: EdgeVolume.waiting.exchange(0, ordering: .acquiringAndReleasing)) }
        }
        return true
    }

    public func tick() { NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now) }

    /// The next value: on the 16ths grid, 0...1. A device that answers nonsense stays as it is (nil).
    nonisolated public static func next(_ v: Float32, by steps: Int) -> Float32? {
        guard v.isFinite, (0...1).contains(v) else { return nil }
        return min(max(((v * 16).rounded() + Float32(min(max(steps, -16), 16))) / 16, 0), 1)
    }

    /// No output, or one without a volume of its own (many HDMI displays): nothing.
    nonisolated static func change(by steps: Int) {
        guard steps != 0 else { return }
        var device = AudioObjectID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioObjectID>.size)
        var at = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal,
                                            mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &at, 0, nil, &size, &device) == noErr, device != kAudioObjectUnknown else { return }
        at = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput,
                                        mElement: kAudioObjectPropertyElementMain)
        var v = Float32(0)
        size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectGetPropertyData(device, &at, 0, nil, &size, &v) == noErr, var to = next(v, by: steps) else { return }
        AudioObjectSetPropertyData(device, &at, 0, nil, size, &to)
        guard steps > 0 else { return }
        at.mSelector = kAudioDevicePropertyMute                                     // turning it up unmutes, as the key does
        var mute = UInt32(0)
        AudioObjectSetPropertyData(device, &at, 0, nil, UInt32(MemoryLayout<UInt32>.size), &mute)
    }
}

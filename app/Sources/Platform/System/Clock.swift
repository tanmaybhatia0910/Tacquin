// Platform — the one clock every thread stamps with: mach_absolute_time in seconds. Touch arrival, event-tap
// arrival, Main's `now` and DispatchTime.uptimeNanoseconds all share it (design notes: use callback arrival
// time wherever two clocks meet).
import Darwin
import Dispatch

public enum MachClock {
    public static let timebase: mach_timebase_info_data_t = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return tb
    }()

    @inline(__always) public static func seconds(_ ticks: UInt64) -> Double {
        Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1e9
    }

    @inline(__always) public static func now() -> Double { seconds(mach_absolute_time()) }

    /// A DispatchTime for a time on this clock (both count mach absolute time).
    public static func dispatchTime(_ seconds: Double) -> DispatchTime {
        DispatchTime(uptimeNanoseconds: UInt64(max(0, seconds) * 1e9))
    }
}

// InputCore — summaries the slice 2 runs print: fires per hour (`--observe`, S7 F2), app activations after a
// mouse-down, the canary's R16 numbers (S7 F3) and the tap-callback budget (13 §5). PURE.
import Foundation   // String(format:) only (13 §6: pure cores import Foundation only)
import ShellCore

public enum Percentile {
    /// Nearest-rank percentile, q in (0, 1]. nil for no values.
    public static func of(_ values: [Double], _ q: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let rank = Int((q * Double(s.count)).rounded(.up))
        return s[min(max(rank, 1), s.count) - 1]
    }
}

/// Fires per hour since the start of an observe run (hour 0 = the first 60 minutes).
public struct HourlyCounter: Sendable, Equatable {
    public let start: Double
    public private(set) var buckets: [Int] = []
    public init(start: Double) { self.start = start }

    public mutating func record(at t: Double) {
        let h = max(0, Int(((t - start) / 3600).rounded(.down)))
        while buckets.count <= h { buckets.append(0) }
        buckets[h] += 1
    }

    public var total: Int { buckets.reduce(0, +) }

    /// Fires per hour over the observed time, counting only complete hours plus the running one pro rata.
    public func rate(now: Double) -> Double {
        let hours = max((now - start) / 3600, 1.0 / 60)
        return Double(total) / hours
    }

    /// docs/16 §3 change 3 stop rule `[assumption: the number]`: more than 1 fire per hour over the first 8 h.
    public func stopRule(now: Double, limitPerHour: Double = 1, window: Double = 8 * 3600) -> String {
        let observed = now - start
        let fires = buckets.prefix(8).reduce(0, +)
        if observed < window {
            return "observed \(String(format: "%.2f", observed / 3600)) h of 8: \(fires) fires so far (not yet decidable)"
        }
        let r = Double(fires) / (window / 3600)
        return r > limitPerHour
            ? "STOP RULE HIT: \(fires) fires in the first 8 h (\(String(format: "%.2f", r))/h > \(limitPerHour)/h): reopen Params by replay before slice 4"
            : "first 8 h: \(fires) fires (\(String(format: "%.2f", r))/h), within \(limitPerHour)/h"
    }
}

/// F2 change 3: for each app activation, whether a mouse-down came within 1 s before it. No app names.
public struct ActivationMatcher: Sendable, Equatable {
    public static let window: Double = 1.0
    public private(set) var lastMouseDown: Double?
    public init() {}
    public mutating func mouseDown(at t: Double) { lastMouseDown = max(lastMouseDown ?? t, t) }
    /// (mouse-down within 1 s before, its gap in seconds if any)
    public func activation(at t: Double) -> (within: Bool, gap: Double?) {
        guard let m = lastMouseDown else { return (false, nil) }
        let gap = t - m
        return (gap >= 0 && gap <= ActivationMatcher.window, gap >= 0 ? gap : nil)
    }
}

/// Slice 8 metrics (D11 "metrics count fires per hour", 15 §6 test 15): HUD opens per hour of the run, and the
/// false-open candidates, opens that closed with no pick. Counts only: no key data, no content, no times of keys.
public struct OpenTally: Sendable, Equatable {
    public private(set) var perHour: HourlyCounter
    public private(set) var noPick = 0
    public init(start: Double) { perHour = HourlyCounter(start: start) }

    public var opens: Int { perHour.total }
    public mutating func opened(at t: Double) { perHour.record(at: t) }
    /// Every close but a pick is a candidate (the log's close reason says which kind).
    public mutating func closed(_ r: CloseReason) { if r != .fired { noPick += 1 } }

    /// The status item's metrics line.
    public func line(now: Double) -> String {
        String(format: "%d opens (%.1f per hour), %d closed with no pick", opens, perHour.rate(now: now), noPick)
    }

    /// The run log summary's fields.
    public func fields(now: Double) -> [String: Any] {
        ["opens_per_hour": perHour.buckets, "opens_rate_per_hour": perHour.rate(now: now), "false_open_candidates": noPick]
    }
}

/// The slice 2 canary report (docs/15 §2 row 2; docs/16 §4 change 3).
public struct CanarySummary: Sendable, Equatable {
    public var swallowedLeftDowns = 0
    public var presses = 0
    public var tapClicks = 0
    public var noContact = 0
    public var ambiguous = 0
    public var ineligible = 0
    /// lifted / (down + lifted): the tap-click share R16 asks for.
    public var tapClickShare: Double?
    /// The shortest eligible touch (down after the gate opened) that lifted without producing a click (seconds).
    public var shortestNoClickTouch: Double?
    public var p95FrameGap: Double?
    public var maxFrameGap: Double?

    public init(clicks: [ClickProbe], lifts: [PadLift], gateOpenTimes: [Double]) {
        swallowedLeftDowns = clicks.count
        var gaps: [Double] = []
        var clicked = Set<ContactKey>()
        for c in clicks {
            switch c.contact {
            case .down: presses += 1
            case .lifted: tapClicks += 1
            case .none: noContact += 1
            case .ambiguous: ambiguous += 1
            }
            if c.eligible == false { ineligible += 1 }
            if let g = c.frameGap { gaps.append(g) }
            if let d = c.device, let id = c.contactID, let at = c.contactDownAt { clicked.insert(ContactKey(d, id, at)) }
        }
        let both = presses + tapClicks
        tapClickShare = both > 0 ? Double(tapClicks) / Double(both) : nil
        p95FrameGap = Percentile.of(gaps, 0.95)
        maxFrameGap = gaps.max()
        // A lift counts only if the contact touched down at or after the open of the gate it lifted under
        // (11 §3.3 eligibility): the opening tap's fingers and contacts resting from before never count.
        let opens = gateOpenTimes.sorted()
        var best: Double?
        for l in lifts where !clicked.contains(ContactKey(l.device, l.id, l.downAt)) {
            guard let o = opens.last(where: { $0 <= l.liftedAt + 1e-6 }), l.downAt >= o - 1e-6 else { continue }
            best = min(best ?? l.duration, l.duration)
        }
        shortestNoClickTouch = best
    }

    struct ContactKey: Hashable, Sendable {
        let device: Int32, id: Int32, downAtMicros: Int64
        init(_ d: Int32, _ i: Int32, _ at: Double) { device = d; id = i; downAtMicros = Int64((at * 1e6).rounded()) }
    }
}

/// Tap-callback durations (13 §5: p99 at most 0.5 ms). Fixed buckets of 10 µs up to 5 ms; one overflow bucket.
/// Written by one thread; read for the report.
public struct LatencyHistogram: Sendable, Equatable {
    public static let bucketWidth: Double = 10e-6
    public static let bucketCount = 500
    public private(set) var counts: [Int] = Array(repeating: 0, count: LatencyHistogram.bucketCount + 1)
    public private(set) var total = 0
    public init() {}

    public mutating func record(_ seconds: Double) {
        let i = seconds <= 0 ? 0 : min(Int(seconds / LatencyHistogram.bucketWidth), LatencyHistogram.bucketCount)
        counts[i] += 1
        total += 1
    }

    /// Upper edge of the bucket holding quantile q (seconds). The overflow bucket reports +infinity.
    public func quantile(_ q: Double) -> Double? {
        guard total > 0 else { return nil }
        let rank = max(1, Int((q * Double(total)).rounded(.up)))
        var seen = 0
        for (i, c) in counts.enumerated() {
            seen += c
            if seen >= rank {
                return i == LatencyHistogram.bucketCount ? .infinity : Double(i + 1) * LatencyHistogram.bucketWidth
            }
        }
        return .infinity
    }
}

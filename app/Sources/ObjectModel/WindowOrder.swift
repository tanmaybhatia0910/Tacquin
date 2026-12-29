// ObjectModel — N ▸'s window list in creation order (docs/12-object-model.md §2 step 10, §6; docs/11 §4.3).
// PURE. Platform/Apps/WindowList reads `kAXWindowsAttribute` and each window's attributes; this file filters,
// orders and caps.
//
// 12 §2 step 10: filter to role `AXWindow`, subrole `AXStandardWindow`; sort by `CGWindowID` ascending (the
// creation-order proxy: `kAXWindowsAttribute` is front-to-back, i.e. recency, which 11 §4.3 rejects because slots
// would hop); keep the first `capacity`; record the total. The capacity is the ring's slot count, passed in, so a
// configurable branch size (D12) needs no change here.
import ShellCore

public enum WindowOrder {
    public struct Result: Equatable, Sendable {
        /// The first `capacity` windows, creation order.
        public var shown: [WindowRef]
        /// Every standard window of the app (the hub's "8 of n").
        public var total: Int
    }

    /// SPEC NOTE: 12 is silent on a window whose `CGWindowID` cannot be read (the private symbol is present on
    /// macOS 27, `axprobe symbols` 2026-11-14, but a single call can still fail). Conservative reading: such windows
    /// follow every window that has an id, in the order AX listed them; one with neither an id nor a frame is left
    /// out, because the commit could never re-find it (12 §8: title + frame must match exactly one window). Two
    /// entries with the same id are one window (the first is kept).
    public static func order(_ windows: [WindowFacts], capacity: Int) -> Result {
        let standard = windows.filter { $0.isWindow && $0.subrole == AXNames.standardWindow }
        var seen = Set<UInt32>()
        var withID: [WindowFacts] = []
        var withoutID: [WindowFacts] = []
        for w in standard {
            if let id = w.windowID {
                if seen.insert(id).inserted { withID.append(w) }
            } else if w.frame != nil {
                withoutID.append(w)
            }
        }
        // Stable: equal ids cannot occur after the de-duplication above.
        let ordered = withID.sorted { ($0.windowID ?? 0) < ($1.windowID ?? 0) } + withoutID
        return Result(shown: Array(ordered.prefix(max(0, capacity)).map(\.ref)), total: ordered.count)
    }

    /// 12 §4 windows row, 12 §8: the commit re-finds the target by window id (title + frame fallback). Exactly one
    /// match, or nil (gone or ambiguous: inert). Used by the executor right before the raise.
    public static func refind(_ target: WindowRef, in windows: [WindowRef]) -> Int? {
        let hits = windows.indices.filter { windows[$0].matches(target) }
        return hits.count == 1 ? hits[0] : nil
    }
}

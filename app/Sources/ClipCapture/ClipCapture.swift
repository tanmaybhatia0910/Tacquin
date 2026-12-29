// ClipCapture — docs/19 §2 (slice C4): the only code that reads or writes the system clipboard. Imports AppKit,
// Foundation and ClipCore and nothing else of ours (scripts/check-imports.sh): it cannot name the gate, the event
// tap or the pointer freeze, and only the App target (and the selftest, with a fake) can name it.
//
// PRIVACY. Nothing happens until `setOn(true)` (the status item's switch; the menu file cannot reach this module).
// While off, asleep or locked there is no timer and no pasteboard call at all. Each change goes to
// `ClipStore.offer`, which reads the text only if every check passed. Text is never logged or printed: `log` gets
// reason codes and counts only, and nothing here calls print. Switching off clears the history.
import AppKit
import ClipCore

/// The system clipboard as ClipCapture uses it; the selftest passes a fake. All calls come from one queue.
public protocol ClipBoard: PasteboardReading {
    /// Metadata: no data is read.
    var changeCount: Int { get }
    /// macOS's pasteboard access setting for this process (`NSPasteboard.accessBehavior`, docs/19 R3). Metadata.
    var access: String { get }
    /// Replaces the contents with `text` as plain text only. Returns the change count after the write.
    func writePlainText(_ text: String) -> Int
}

public final class ClipCapture: @unchecked Sendable {
    /// docs/19 §2: macOS has no change notification, so the change count is polled every 500 ms.
    public static let interval = 0.5

    private let board: any ClipBoard
    private let queue: DispatchQueue
    private let frontApp: @Sendable () -> String?
    private let secureInput: @Sendable () -> Bool
    private let now: @Sendable () -> Double
    private let log: @Sendable ([String: Any]) -> Void
    private let rows: @Sendable (Bool, [ClipSummary]) -> Void
    // On `queue` only.
    private var store = ClipStore()
    /// What `rows` was last given (it starts off and empty, as the capture does).
    private var sentOn = false, sentRows: [ClipSummary] = []
    private var timer: DispatchSourceTimer?
    private var lastChange = 0
    // Under `lock`: what Main sets and reads without waiting on `queue` (a slow pasteboard read never holds Main).
    private let lock = NSLock()
    private var wantOn = false, wantSuspended = false, items = 0, polling = false

    /// `secureInput`: any thread, cheap (App passes Platform's cached flag). `now`: seconds that keep counting
    /// through sleep (the 24 h limit is wall time). `log`: any thread; it only ever gets codes and counts.
    /// `rows` (docs/19 C5): on `queue`, whenever the switch or the list changed: whether capture is on, and the summaries
    /// (ids and 24-character labels, newest first; empty while off). The only way labels leave this module.
    public init(board: any ClipBoard, secureInput: @escaping @Sendable () -> Bool,
                frontApp: @escaping @Sendable () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
                queue: DispatchQueue = DispatchQueue(label: "tacquin.clipboard", qos: .utility),
                now: @escaping @Sendable () -> Double = { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1e9 },
                log: @escaping @Sendable ([String: Any]) -> Void = { _ in },
                rows: @escaping @Sendable (Bool, [ClipSummary]) -> Void = { _, _ in }) {
        self.board = board
        self.secureInput = secureInput
        self.frontApp = frontApp
        self.queue = queue
        self.now = now
        self.log = log
        self.rows = rows
    }

    public var isOn: Bool { lock.withLock { wantOn } }
    public var count: Int { lock.withLock { items } }
    public var isPolling: Bool { lock.withLock { polling } }

    /// The status item's switch. On: polling starts from the current change count, so what was on the clipboard
    /// before is not taken. Off: polling stops and the history is cleared (nothing can show it while off).
    public func setOn(_ on: Bool) {
        guard lock.withLock({ () -> Bool in defer { wantOn = on }; return wantOn != on }) else { return }
        queue.async { [self] in
            let removed = on ? 0 : store.clear()
            update()
            log(["type": "clip_switch", "on": on, "removed": removed, "access": board.access])
        }
    }

    /// Sleep or screen lock (docs/19 §2 check 1: no polling at all). Resumes from the change count at that moment:
    /// a change made meanwhile is not taken (who made it is unknown).
    public func setSuspended(_ suspended: Bool) {
        guard lock.withLock({ () -> Bool in defer { wantSuspended = suspended }; return wantSuspended != suspended })
        else { return }
        queue.async { [self] in update() }
    }

    /// "Clear clipboard history": empties the store at once. Capture stays as it was.
    public func clear() {
        queue.async { [self] in
            let removed = store.clear()
            publish()
            log(["type": "clip_clear", "removed": removed])
        }
    }

    /// The later "copy" (C5, `Action.copyClip`): puts item `id` back on the clipboard as plain text, marked as Tacquin's
    /// own change so it is not taken again. Nothing when the id is gone (expired, cleared, switched off). `done` gets
    /// whether it was written, on `queue`.
    public func copy(_ id: UInt64, done: @escaping @Sendable (Bool) -> Void = { _ in }) {
        queue.async { [self] in
            store.expire(now: now())
            var copied = false
            if let text = store.text(id: id) {
                // shortcut: a change another app makes between this write and its count read is taken as ours and
                // skipped (missed, never leaked); fine at human copy speed, upgrade only if a missed copy is reported.
                store.noteOwnWrite(change: board.writePlainText(text))
                copied = true
            }
            publish()
            log(["type": "clip_copy", "copied": copied])
            done(copied)
        }
    }

    /// docs/19 §3 (P2): the menu file's `clipboard` tuning, on the compiled policy (`ClipPolicy.tightened`): a limit only
    /// goes down, an app is only added. A lower cap or age applies to the history at once.
    public func tune(maxItems: Int?, maxAgeHours: Double?, excludeApps: [String]?) {
        queue.async { [self] in
            store.policy = ClipPolicy().tightened(maxItems: maxItems, maxAgeHours: maxAgeHours, excludeApps: excludeApps)
            store.expire(now: now())
            publish()
        }
    }

    /// One poll now: what the timer does every 500 ms (the selftest calls it). Nothing at all unless polling.
    public func poll() { queue.async { [self] in tick() } }

    // MARK: On `queue`

    private func update() {
        let want = lock.withLock { wantOn && !wantSuspended }
        if want, timer == nil {
            lastChange = board.changeCount
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + ClipCapture.interval, repeating: ClipCapture.interval, leeway: .milliseconds(100))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            timer = t
        } else if !want, let t = timer {
            t.cancel()
            timer = nil
        }
        publish()
    }

    private func tick() {
        guard timer != nil else { return }
        let t = now()
        var changed = store.expire(now: t) > 0
        let change = board.changeCount
        if change != lastChange {
            lastChange = change
            // shortcut: the front app is read at this poll, up to 500 ms after the copy, so a copy in an excluded app
            // followed by a switch within that time is judged by the next app (markers still apply); upgrade to an
            // activation-time record if R4 shows it.
            let v = store.offer(board, change: change, frontApp: frontApp(), secureInput: secureInput(), now: t)
            log(["type": "clip", "verdict": v.rawValue, "items": store.count])
            changed = changed || v == .added || v == .movedToFront
        }
        publish(rowsMayChange: changed)
    }

    /// `rowsMayChange` false (a poll that took nothing and expired nothing) skips building the labels.
    private func publish(rowsMayChange: Bool = true) {
        let n = store.count, p = timer != nil
        let on = lock.withLock { items = n; polling = p; return wantOn }
        guard rowsMayChange else { return }
        let list = on ? store.summaries(now: now()) : []
        guard on != sentOn || list != sentRows else { return }
        sentOn = on
        sentRows = list
        rows(on, list)
    }
}

// MARK: The system clipboard, and the owner-run probe (docs/19 R3)

extension ClipCapture {
    /// NSPasteboard.general. Only the App target asks for it; the selftest never does.
    public static var systemBoard: any ClipBoard { SystemBoard() }

    /// `tacquin probe clipboard`, owner-run. Reads macOS's access setting, the change count and the type names,
    /// then the plain text once, only if every check of `ClipStore.offer` passes, into a store dropped on return.
    /// The lines say what macOS allowed: never the contents, their length or their label.
    public static func probe(_ board: any ClipBoard, frontApp: String?, secureInput: Bool) -> [String] {
        final class Watch: PasteboardReading {
            let base: any ClipBoard
            var read = false, got = false
            init(_ base: any ClipBoard) { self.base = base }
            func types() -> [String] { base.types() }
            func readPlainText() -> Data? {
                read = true
                let d = base.readPlainText()
                got = d != nil
                return d
            }
        }
        var lines = ["clipboard probe (docs/19 R3): type names and counts only, never the contents"]
        lines.append("  macOS pasteboard access for this process: \(board.access)")
        let change = board.changeCount
        let types = Set(board.types()).sorted()
        lines.append("  change count \(change); \(types.count) types: \(types.joined(separator: ", "))")
        lines.append("  access after reading the type names: \(board.access)")
        let w = Watch(board)
        var store = ClipStore()
        let v = store.offer(w, change: change, frontApp: frontApp, secureInput: secureInput, now: 0)
        if !w.read {
            lines.append("  plain text: NOT read; Tacquin skips this change (\(v.rawValue))")
        } else {
            lines.append(w.got ? "  plain text: read once; macOS allowed it (Tacquin's verdict: \(v.rawValue))"
                               : "  plain text: read once; macOS returned nothing (refused, or no text)")
            lines.append("  access after the read: \(board.access)")
            lines.append("  Write down what macOS showed during the read: an alert or not, its words and buttons.")
        }
        return lines
    }
}

private struct SystemBoard: ClipBoard {
    private var pb: NSPasteboard { NSPasteboard.general }
    var changeCount: Int { pb.changeCount }
    var access: String {
        switch pb.accessBehavior {
        case .default: return "default (macOS has not asked yet)"
        case .ask: return "ask"
        case .alwaysAllow: return "always allow"
        case .alwaysDeny: return "always deny"
        @unknown default: return "unknown"
        }
    }
    /// The pasteboard's type names and every item's (a marker may sit on one item only). Names only, no data.
    func types() -> [String] { ((pb.types ?? []) + (pb.pasteboardItems ?? []).flatMap(\.types)).map(\.rawValue) }
    func readPlainText() -> Data? { pb.data(forType: .string) }
    func writePlainText(_ text: String) -> Int {
        pb.clearContents()
        pb.setString(text, forType: .string)
        return pb.changeCount
    }
}

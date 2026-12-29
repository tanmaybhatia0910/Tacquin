// ShellCore — docs/19 §9 (owner request 2026-11-21): what the three back leaves (`BackKind`) remember. PURE: the caller
// passes the facts and the time. The app's one instance lives in Platform next to the executor (ActionExecutor's
// `backMemory`, Main only), in memory only: never in ShellState, a record, a log, the terminal or a file.
//
// SPEC NOTE: the brief's "dedupe consecutive" is read as each app once, at its newest place (a move to the front). The
// toggle between the last two apps is the same; the cap of 8 then holds 8 different apps instead of A, B, A, B, ...
// SPEC NOTE: a remembered hide or quit is gone at exactly `ttl` (600 s) after Tacquin did it ("expires after 10 minutes").

public struct BackMemory: Equatable, Sendable {
    /// The most apps the back stack holds.
    public static let capacity = 8
    /// A remembered hide or quit is gone this many seconds after Tacquin did it.
    public static let ttl = 600.0
    /// An app that ends later than this after Tacquin's quit request did not end because of it `[assumption]`: a save sheet
    /// was cancelled and the app then quit by hand (or the owner took this long over the sheet; Reopen then does nothing).
    public static let quitGrace = 20.0

    /// One remembered thing: a newer one replaces it; gone at `ttl` after it was set, or once cleared.
    public struct Slot<T: Equatable & Sendable>: Equatable, Sendable {
        var value: T?
        var at = 0.0
        public init() {}
        public mutating func set(_ v: T, now: Double) { value = v; at = now }
        public func get(now: Double) -> T? { now - at < BackMemory.ttl ? value : nil }
        public mutating func clear() { value = nil }
    }

    /// An app Tacquin quit: its bundle id, and its bundle's path (the relaunch opens that copy, once it carries that id).
    public struct Quit: Equatable, Sendable {
        public var bundleID: String
        public var bundlePath: String
        public init(bundleID: String, bundlePath: String) { self.bundleID = bundleID; self.bundlePath = bundlePath }
    }

    /// Bundle ids of the regular apps that came to the front, newest first, each once, at most `capacity`.
    public private(set) var apps: [String] = []
    /// The app Tacquin last hid (its identity: pid, bundle id, launch date).
    public var hidden = Slot<AppIdentity>()
    /// The app Tacquin last quit.
    public var quit = Slot<Quit>()

    public init() {}

    /// An app came to the front (didActivateApplication; once at launch for the app already in front). A regular app
    /// that is not Tacquin goes to the top of the stack. The app Tacquin hid coming to the front ends that memory: shown
    /// again some other way, a later hide is not Tacquin's to undo.
    public mutating func activated(bundleID: String?, pid: Int32?, regular: Bool, own: Bool) {
        if let pid, hidden.value?.pid == pid { hidden.clear() }
        guard let id = bundleID, !id.isEmpty, regular, !own else { return }
        apps.removeAll { $0 == id }
        apps.insert(id, at: 0)
        if apps.count > BackMemory.capacity { apps.removeLast(apps.count - BackMemory.capacity) }
    }

    /// An app launched: if it is the one Tacquin quit, it was opened again some other way, so a later quit is not Tacquin's.
    public mutating func launched(bundleID: String?) {
        if let id = bundleID, quit.value?.bundleID == id { quit.clear() }
    }

    /// An app ended: if it is the one Tacquin quit, but later than `quitGrace` after the request, something else ended it,
    /// so it is not Tacquin's to reopen.
    public mutating func terminated(bundleID: String?, now: Double) {
        if let id = bundleID, quit.value?.bundleID == id, now - quit.at > BackMemory.quitGrace { quit.clear() }
    }

    /// Back's app: the newest on the stack that is not `front` and still runs; nil if none.
    public func previous(front: String?, isRunning: (String) -> Bool) -> String? {
        apps.first { $0 != front && isRunning($0) }
    }

    /// Tacquin's own hide or quit verb ran; `requested`: `hide()` or `terminate()` returned true. Only then is it
    /// remembered, replacing the last one. A quit needs the app's bundle id and an absolute bundle path; without them
    /// it still ends the older memory (only the last quit is ever reopened). Any other action changes nothing.
    public mutating func did(_ a: Action, requested: Bool, bundlePath: String?, now: Double) {
        guard requested else { return }
        switch a {
        case .hide(let id): hidden.set(id, now: now)
        case .quit(let id):
            if let b = id.bundleID, !b.isEmpty, let p = bundlePath, p.hasPrefix("/") {
                quit.set(Quit(bundleID: b, bundlePath: p), now: now)
            } else {
                quit.clear()
            }
        default: return
        }
    }
}

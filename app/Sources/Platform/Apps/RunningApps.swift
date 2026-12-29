// Platform — the `running` source of dynamic nodes (docs/19 §4, slice D1): the running regular apps by bundle id, in
// launch order, oldest first, Tacquin excluded. READ-ONLY: NSWorkspace's in-memory list; it activates, launches and reads
// nothing else, and needs no permission. Read when an app launches or quits (App's existing workspace notifications)
// and once at launch, never at open; the reducer holds the list while the ring is open (`ShellState.running`).
// PRIVACY: bundle ids go to the reducer only, never to the log.
// SPEC NOTE: 19 §4 says "one event from a background reader". This reads on Main, inside the launch and quit
// notifications, as `refreshRunning` already read the pins' running flags: NSWorkspace's list is in memory and is
// updated on the main run loop, and the read is never on the open path (the open reads only the held snapshot).
import AppKit
import Foundation
import ShellCore

public enum RunningApps {
    /// One running app as the order needs it: its bundle id (nil: never listed, nothing could open it), its launch time
    /// (nil: not started through LaunchServices), its pid.
    public typealias Entry = (bundleID: String?, launched: Double?, pid: Int32)

    /// Launch order, oldest first; no launch date sorts before every dated one; equal or missing dates by pid. One slot
    /// per bundle id (the oldest instance): two would show the same app twice and both open the first. At most
    /// `CompiledMenu.maxRunning`. Pure.
    public static func order(_ apps: [Entry]) -> [String] {
        var seen = Set<String>()
        let sorted = apps.sorted { ($0.launched ?? -.infinity, $0.pid) < ($1.launched ?? -.infinity, $1.pid) }
        let ids = sorted.compactMap { a in a.bundleID.flatMap { seen.insert($0.lowercased()).inserted ? $0 : nil } }
        return Array(ids.prefix(CompiledMenu.maxRunning))
    }

    /// Main thread (NSWorkspace). Regular apps only, not terminated (a quitting app can still be listed while its own
    /// terminate notification runs), never this process.
    /// shortcut: an app that turns regular after its launch notification shows at the next launch or quit; observe
    /// `activationPolicy` if a slot is ever seen to lag.
    public static func read() -> [String] {
        let own = getpid()
        return order(NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != own }
            .map { ($0.bundleIdentifier, $0.launchDate?.timeIntervalSinceReferenceDate, $0.processIdentifier) })
    }
}

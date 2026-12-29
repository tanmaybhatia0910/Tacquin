// Platform — pinned apps 1–12 from the Dock (docs/12-object-model.md §5) and their running state (RunningApps,
// 12 §5 row "Running state"). READ-ONLY: one preference read, LaunchServices lookups and file existence checks.
// It activates, launches and writes nothing. Order, gaps, Finder and "unreadable" are decided by ObjectModel.
//
// 12 §5: read at launch and when the Dock's preference file changes, never at open (the open path does no I/O).
import AppKit
import Foundation
import ObjectModel
import ShellCore

public enum DockPins {
    public static var domain: CFString { "com.apple.dock" as CFString }

    /// The Dock's preference file, whose modification date the App polls (12 §5 "file watch").
    public static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/com.apple.dock.plist")
    }

    public static func plistModificationDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: plistURL.path))?[.modificationDate] as? Date
    }

    /// Reads `persistent-apps` and resolves every pin. Main thread (NSWorkspace).
    public static func read() -> (PinSet, DockList) {
        CFPreferencesAppSynchronize(domain)
        let value = CFPreferencesCopyAppValue("persistent-apps" as CFString, domain)
        let list = DockParse.parse(value)
        return (PinBuilder.build(list, resolve: resolve), list)
    }

    /// 12 §5 "Uninstalled": the bundle must exist and the workspace must know the bundle id; otherwise the pin is
    /// kept, dimmed in place. A tile whose bundle id cannot be found at all is a gap.
    static func resolve(_ t: DockTile) -> PinInfo? {
        guard let bid = t.bundleID ?? t.path.flatMap({ Bundle(path: $0)?.bundleIdentifier }) else { return nil }
        let known = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)
        let path = t.path ?? known?.path
        let exists = path.map { FileManager.default.fileExists(atPath: $0) } ?? false
        return PinInfo(bundleID: bid, path: path, name: t.displayName, installed: exists && known != nil,
                       running: isRunning(bid))
    }

    /// docs/18 §5: the fixed apps a menu names (`{"bundleID":...}`), read with the pins, never at open. Installed: the
    /// workspace knows the id and its bundle exists (the pins' rule, 12 §5).
    public static func apps(_ ids: [String]) -> [String: PinEntry] {
        var out: [String: PinEntry] = [:]
        for id in ids {
            let installed = AppLookup.url(id)
                .map { FileManager.default.fileExists(atPath: $0.path) } ?? false
            out[id] = PinEntry(bundleID: id, installed: installed, running: isRunning(id))
        }
        return out
    }

    public static func isRunning(_ bundleID: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).contains { !$0.isTerminated }
    }

    /// Corner and ring position of pin k, for the terminal (1 NE, 2 SE, 3 SW, 4 NW; 5–12 on E's ring from N).
    public static func position(_ k: Int) -> String {
        switch k {
        case 1: return "NE"
        case 2: return "SE"
        case 3: return "SW"
        case 4: return "NW"
        default:
            let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
            return k >= 5 && k <= 12 ? "E▸\(names[k - 5])" : "-"
        }
    }

    /// The pin table, for `check` and the start of `run` (docs/15 row 4: print it and compare with the Dock).
    public static func describe(_ set: PinSet) -> String {
        if let why = set.unreadableReason { return "Dock pins: UNREADABLE (\(why)); every pin slot is dimmed." }
        var lines = ["Dock pins (Finder first, then the Dock's own order; compare with your Dock):"]
        for (i, info) in set.infos.enumerated() {
            let k = i + 1
            let pos = position(k).padding(toLength: 5, withPad: " ", startingAt: 0)
            guard let info else {
                lines.append("  \(String(format: "%2d", k)) \(pos) (unreadable tile: dimmed in place)")
                continue
            }
            let state = !info.installed ? "NOT INSTALLED (dimmed)" : info.running ? "running" : "not running (launch)"
            lines.append("  \(String(format: "%2d", k)) \(pos) \(info.name.padding(toLength: 22, withPad: " ", startingAt: 0)) \(state)")
        }
        if set.infos.count <= 4 { lines.append("  E ▸ is dimmed: no pins 5-12.") }
        return lines.joined(separator: "\n")
    }
}

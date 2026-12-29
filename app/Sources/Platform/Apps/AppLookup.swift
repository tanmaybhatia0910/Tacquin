// Platform — where an app is, by bundle id: what macOS knows (LaunchServices), but Tacquin Config is first looked for inside this very
// Tacquin.app, so Edit Menu… and a menu item that names it open the copy that came with it, whether macOS has listed that one or not.
import AppKit
import InputCore

public enum AppLookup {
    public static func url(_ bundleID: String) -> URL? {
        if bundleID == EditorApp.bundleID, let path = EditorApp.path(in: Bundle.main.bundlePath, idAt: { Bundle(path: $0)?.bundleIdentifier }) {
            return URL(fileURLWithPath: path)
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }
}

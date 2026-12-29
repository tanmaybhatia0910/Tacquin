// InputCore — docs/18 §6: Tacquin Config travels inside Tacquin.app (since 2026-12-29), so there is one app to install. PURE:
// Platform.AppLookup reads the bundle.

public enum EditorApp {
    /// scripts/build-app.sh CONFIG_ID: change both together.
    public static let bundleID = "dev.tacquin.TacquinConfig"

    /// The editor inside the app at `bundle`; nil when it is not there or is something else. `idAt`: the bundle id of the app at a path.
    public static func path(in bundle: String, idAt: (String) -> String?) -> String? {
        let path = bundle + "/Contents/Helpers/TacquinConfig.app"
        return idAt(path) == bundleID ? path : nil
    }
}

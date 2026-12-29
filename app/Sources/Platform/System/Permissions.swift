// Platform — slice 8, 12 §7: the one place that reads the grant a run needs (Accessibility, the only one) and opens its System
// Settings pane. The read never prompts: `AXIsProcessTrusted`, not the prompting variant. `ask` is the one place that does (owner,
// 2026-12-29): macOS then lists the app itself.
import AppKit
import ApplicationServices
import InputCore

public enum Permissions {
    /// Main thread; cheap enough for the 1 s poll.
    public static func read() -> Grants {
        Grants(accessibility: AXIsProcessTrusted())
    }

    /// macOS's own request, which also puts the app in the pane's list. Only for a `SetupAct.ask` (InputCore.SetupFlow.press): the setup
    /// window's button, for a permission that is missing; never at launch or from the poll.
    @MainActor
    public static func ask(_ p: Permission) {
        switch p {
        // kAXTrustedCheckOptionPrompt's value: the constant itself is a global `var`, which Swift 6 refuses.
        case .accessibility: _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
    }

    /// Opens a System Settings pane (`Permission.settingsURL`, `GestureConflict.settingsURL`). Only from a button the owner clicked.
    @MainActor
    public static func openSettings(_ link: String) {
        guard let url = URL(string: link), url.scheme == "x-apple.systempreferences" else { return }
        NSWorkspace.shared.open(url)
    }
}

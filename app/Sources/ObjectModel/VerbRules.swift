// ObjectModel — who an object verb may act on (docs/12-object-model.md §4, §8; design notes). PURE.
// Moved from the throwaway r17probe's QuitGuard (slice 0) so the kept app and the probe share one list. The facts
// (pids, the parent chain, the terminal) are gathered by Platform/Act/VerbGuard; the decision is here, selftested.
//
// Every verb (raise window, hide, quit, reveal) refuses: a process that is gone, this process, pid 0 or 1, a pid
// whose app is no longer the one the commit compared (a relaunch: bundle id or launch date differs, 12 §1), and a
// process that is not `.regular`. Quit also refuses Finder, terminals and editors that host terminals, system UI,
// the terminal this process runs in and every process in its parent chain, and an ambiguous bundle (two or more
// instances). Quit is only ever a request (`terminate()`), never a force quit; that is the executor's rule.
import ShellCore

public enum ObjectVerb: String, Sendable, CaseIterable {
    /// `snapWindow` (docs/19 §9) meets the same rules as raise and hide: Tacquin's own windows are refused here.
    case raiseWindow, hide, quit, reveal, snapWindow

    public init?(_ a: Action) {
        switch a {
        case .openPin, .openURL, .openFile, .copyClip, .openRecent, .openSet, .screenshotArea, .back, .appCommand, .shelf: return nil
        case .raiseWindow: self = .raiseWindow
        case .snapWindow: self = .snapWindow
        case .hide: self = .hide
        case .quit: self = .quit
        case .revealInFinder: self = .reveal
        }
    }
}

/// Where this process sits, for the quit guard. Gathered by Platform at the moment of the verb.
public struct GuardEnvironment: Equatable, Sendable {
    public var ownPID: Int32
    /// Parent, grandparent, ... up to launchd.
    public var ancestorPIDs: [Int32]
    /// Bundle ids of those ancestors that are apps (the terminal or editor this process was started from).
    public var ancestorBundleIDs: Set<String>
    /// Bundle ids the environment names as this process's terminal (`TERM_PROGRAM`, `__CFBundleIdentifier`).
    public var terminalBundleIDs: Set<String>

    public init(ownPID: Int32, ancestorPIDs: [Int32] = [], ancestorBundleIDs: Set<String> = [],
                terminalBundleIDs: Set<String> = []) {
        self.ownPID = ownPID; self.ancestorPIDs = ancestorPIDs
        self.ancestorBundleIDs = ancestorBundleIDs; self.terminalBundleIDs = terminalBundleIDs
    }
}

public enum VerbRules {
    /// Never quit, whatever is clicked: Finder, terminals and editors that host terminals, and system UI.
    public static let neverQuit: Set<String> = [
        "com.apple.finder", "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "com.github.wez.wezterm",
        "io.alacritty", "org.alacritty", "net.kovidgoyal.kitty", "dev.warp.Warp-Stable", "dev.warp.Warp", "co.zeit.hyper",
        "org.tabby", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.apple.dt.Xcode", "dev.zed.Zed",
        "com.sublimetext.4", "com.sublimetext.3", "com.panic.Nova", "com.barebones.bbedit", "org.gnu.Emacs", "com.neovide.neovide",
        "com.exafunction.windsurf", "com.jetbrains.intellij", "com.jetbrains.pycharm", "com.jetbrains.WebStorm", "com.jetbrains.CLion",
        "com.jetbrains.goland", "com.jetbrains.rider", "com.google.android.studio",
        "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver", "com.apple.controlcenter",
        "com.apple.WindowManager", "com.apple.notificationcenterui", "com.apple.Spotlight",
    ]

    /// `TERM_PROGRAM` values of common terminals, mapped to their bundle ids.
    public static let termPrograms: [String: String] = [
        "Apple_Terminal": "com.apple.Terminal", "iTerm.app": "com.googlecode.iterm2", "ghostty": "com.mitchellh.ghostty",
        "WezTerm": "com.github.wez.wezterm", "vscode": "com.microsoft.VSCode", "WarpTerminal": "dev.warp.Warp-Stable",
        "Hyper": "co.zeit.hyper", "Tabby": "org.tabby", "zed": "dev.zed.Zed",
    ]

    /// Bundle ids an environment says belong to this process's terminal.
    public static func terminalBundleIDs(environment env: [String: String]) -> Set<String> {
        var out = Set<String>()
        if let tp = env["TERM_PROGRAM"], let id = termPrograms[tp] { out.insert(id) }
        // Set by LaunchServices for processes started from an app (Terminal sets it to com.apple.Terminal).
        if let id = env["__CFBundleIdentifier"], !id.isEmpty { out.insert(id) }
        return out
    }

    /// 12 §1: a relaunched app is a different app. Same bundle id, and the same launch date (both missing, or within
    /// 1 ms; the values come from the same `NSRunningApplication` property, so any real relaunch differs by more).
    public static func sameApp(_ identity: AppIdentity, _ app: AppFacts) -> Bool {
        guard identity.pid == app.pid, identity.bundleID == app.bundleID else { return false }
        switch (identity.launchDate, app.launchDate) {
        case (nil, nil): return true
        case (let a?, let b?): return abs(a - b) <= 0.001
        default: return false
        }
    }

    /// nil = allowed. Otherwise the reason `verb` on `identity` is refused. `target` is the process at
    /// `identity.pid` as it is now (nil: no such process). `instances` counts running apps with its bundle id.
    public static func refusal(_ verb: ObjectVerb, identity: AppIdentity, target: AppFacts?, instances: Int,
                               env: GuardEnvironment) -> String? {
        guard let t = target, !t.terminated else { return "the app is no longer running" }
        if t.pid <= 1 { return "pid \(t.pid) is a system process" }
        if t.pid == env.ownPID { return "that is tacquin itself" }
        guard sameApp(identity, t) else { return "the app at that pid is not the one the commit compared (relaunched?)" }
        guard t.regular else { return "not a regular app" }
        guard verb == .quit else { return nil }
        guard let bundle = t.bundleID, !bundle.isEmpty else { return "the app has no bundle id" }
        if neverQuit.contains(bundle) { return "\(bundle) is on the never-quit list (Finder, terminals, editors, system UI)" }
        if env.terminalBundleIDs.contains(bundle) { return "\(bundle) is the terminal tacquin runs in" }
        if env.ancestorPIDs.contains(t.pid) { return "pid \(t.pid) is in tacquin's parent chain" }
        if env.ancestorBundleIDs.contains(bundle) { return "\(bundle) is the app tacquin was started from" }
        if instances != 1 { return "\(instances) instances of \(bundle) are running; refusing an ambiguous quit" }
        return nil
    }
}

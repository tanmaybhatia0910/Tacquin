// InputCore — docs/19 §6 "First run" (2026-12-25; one step per screen since 2026-12-29): the two trackpad settings that compete
// with the three-finger tap, and the guided setup (App/PermissionWindow): which step, its words, what is skipped, what a press
// does. PURE: Platform reads the settings (TrackpadSettings, never writes them) and App draws the screen. Nothing here arms,
// disarms or closes anything: a conflict is only ever told.
import ShellCore

/// A macOS trackpad setting that takes three fingers too.
public enum GestureConflict: String, CaseIterable, Sendable {
    /// "Look up & data detectors" set to "Tap with Three Fingers".
    case lookUp = "look_up"
    /// Pointer Control's dragging style "Three Finger Drag".
    case threeFingerDrag = "three_finger_drag"

    public static let builtInDomain = "com.apple.AppleMultitouchTrackpad"
    public static let bluetoothDomain = "com.apple.driver.AppleBluetoothMultitouch.trackpad"

    /// The same key in both domains; 0 or absent = off.
    public var key: String { self == .lookUp ? "TrackpadThreeFingerTapGesture" : "TrackpadThreeFingerDrag" }

    /// `external`: a trackpad other than the built-in one may be connected. Its setting counts only then: with none
    /// connected, System Settings shows nothing that would clear it.
    public static func found(external: Bool, read: (_ domain: String, _ key: String) -> Int?) -> [GestureConflict] {
        let domains = [builtInDomain] + (external ? [bluetoothDomain] : [])
        return allCases.filter { c in domains.contains { (read($0, c.key) ?? 0) != 0 } }
    }

    /// The setup window's text: what clashes, what to change and where.
    public var sentence: String {
        switch self {
        case .lookUp:
            return "\u{201C}Look up & data detectors\u{201D} uses a three-finger tap, the same tap that opens the ring. Set it to Off or "
                + "Force Click in System Settings > Trackpad > Point & Click."
        case .threeFingerDrag:
            return "Three-finger drag is on, so macOS may take the tap that opens the ring. Choose another dragging style in "
                + "System Settings > Accessibility > Pointer Control > Trackpad Options."
        }
    }

    /// The status item's line.
    public var menuLine: String {
        switch self {
        case .lookUp: return "Trackpad: Look up also uses the three-finger tap. Change it in Trackpad \u{25B8} Point & Click"
        case .threeFingerDrag: return "Trackpad: three-finger drag is on. Change it in Accessibility \u{25B8} Pointer Control \u{25B8} Trackpad Options"
        }
    }

    public var button: String { self == .lookUp ? "Open Trackpad Settings" : "Open Pointer Control Settings" }

    /// The pane only: no anchor inside it is known to work, so the texts say the rest of the way.
    public var settingsURL: String {
        self == .lookUp ? "x-apple.systempreferences:com.apple.preference.trackpad" : "x-apple.systempreferences:com.apple.preference.universalaccess"
    }
}

public enum SetupStep: Hashable, Sendable {
    /// Tacquin runs from a disk image or macOS's translocated copy: nothing else can be set up from there.
    case move
    case permission(Permission)
    case conflict(GestureConflict)
    case tryIt
}

/// What App carries out after a press. `ask` is the only way macOS is ever asked for a permission (12 §7), and only `SetupFlow.press`
/// makes one.
public enum SetupAct: Equatable, Sendable {
    case ask(Permission), open(String), quit, dismiss
}

/// Things as they stand, read by RunMode at launch and on each poll while the window is up.
public struct SetupNow: Equatable, Sendable {
    /// The window has not been dismissed on this Mac yet.
    public var first: Bool
    public var missing: [Permission]
    public var conflicts: [GestureConflict]
    /// In `missing` although it reads as given: macOS refused the tap all the same.
    public var refused: Permission?
    /// Seconds, the run's clock.
    public var now: Double
    public init(first: Bool, missing: [Permission], conflicts: [GestureConflict] = [], refused: Permission? = nil, now: Double) {
        self.first = first; self.missing = missing; self.conflicts = conflicts; self.refused = refused; self.now = now
    }
}

/// One screen of the setup window, everything on it.
public struct SetupScreen: Equatable, Sendable {
    /// Drawn in code by App.
    public enum Picture: Equatable, Sendable {
        case move
        /// System Settings' row: a name and its switch, turning on, or `on` for good.
        case toggle(setting: String, name: String, on: Bool)
        /// System Settings' row: a name and what to choose.
        case choice(setting: String, name: String, value: String)
        /// The app itself (its path), to drag into System Settings' list.
        case drag(path: String)
        case trackpad
    }
    public struct Button: Equatable, Sendable {
        public enum Does: Sendable { case openSettings, skip, quit, done }
        public var title: String
        /// VoiceOver's second sentence.
        public var help: String
        public var does: Does
    }
    public var step: SetupStep
    /// Just done: a tick.
    public var ticked = false
    public var title: String
    public var text: String
    public var picture: Picture
    /// `main` is the big one, and Return.
    public var main: Button?
    public var second: Button?
    public var note: String?
    /// "Step `position` of `count`"; not said when there is only one.
    public var position = 0, count = 0
    public var closable = false
    /// Above System Settings, so the app can be dragged from here into its list.
    public var floats = false
}

public enum Setup {
    /// `first`: the window has not been dismissed on this Mac yet.
    public static func isWanted(first: Bool, missing: [Permission]) -> Bool { first || !missing.isEmpty }

    /// The window's own title (Mission Control, VoiceOver).
    public static func title(missing: [Permission]) -> String { missing.isEmpty ? "Welcome to Tacquin" : "Tacquin needs permission" }

    /// On the app's tile (`SetupScreen.Picture.drag`).
    public static let dragTitle = "Tacquin isn\u{2019}t in the list?", dragText = "Drag this icon into it."

    /// Permissions given to a copy on a disk image, or to the hidden copy macOS runs of a quarantined app, do not last. The image has the app
    /// at its top; one kept in a folder of another drive (/Volumes/Drive/Applications) is installed.
    public static func isMisplaced(_ appPath: String?) -> Bool {
        guard let appPath else { return false }
        return (appPath.hasPrefix("/Volumes/") && appPath.split(separator: "/").count == 3) || appPath.contains("/AppTranslocation/")
    }

    /// Where the window waits beside System Settings (its lower left corner): the left edge, half way up. The lists and switches are on the
    /// right of that window, so where the two overlap only its sidebar is covered.
    public static func beside(width: Double, height: Double, in screen: Rect) -> Point {
        Point(x: screen.minX + 16, y: screen.minY + max(0, (screen.height - height) / 2))
    }

    /// The steps still to do, in order. The first is the one shown.
    public static func steps(_ s: SetupNow, appPath: String?, skipped: Set<GestureConflict> = []) -> [SetupStep] {
        if isMisplaced(appPath) { return [.move] }       // set up already or not: an update opened from its disk image too
        guard isWanted(first: s.first, missing: s.missing) else { return [] }
        return s.missing.map(SetupStep.permission) + (s.first ? s.conflicts.filter { !skipped.contains($0) }.map(SetupStep.conflict) + [.tryIt] : [])
    }
}

/// The guided setup: one step at a time, whatever is done already left out.
public struct SetupFlow: Sendable {
    /// Under one poll (1 s), so the next poll goes on.
    public static let tick = 0.9

    /// Tacquin.app's own path; nil for `tacquin run`, whose permissions belong to the terminal app.
    private let appPath: String?
    private var shown: SetupStep?
    private var ticking: (step: SetupStep, until: Double)?
    /// Every step of this round, the done ones too.
    private var round: [SetupStep] = []
    private var skipped: Set<GestureConflict> = []
    /// The permissions whose System Settings pane was opened from here in this round.
    private var opened: Set<Permission> = []
    /// Likewise the pane of the conflict on show.
    private var conflictOpened: GestureConflict?
    private var ringSeen = false

    public init(appPath: String?) { self.appPath = appPath }

    /// What to show now; nil: no window.
    public mutating func screen(_ s: SetupNow) -> SetupScreen? {
        let left = Setup.steps(s, appPath: appPath, skipped: skipped)
        if round.isEmpty, s.first { round = Permission.allCases.map(SetupStep.permission) + [.tryIt] }
        round += left.filter { !round.contains($0) }
        if let t = ticking, s.now >= t.until || left.contains(t.step) { ticking = nil }
        if ticking == nil, let done = shown, done != .move, !left.contains(done) {
            ticking = (done, s.now + SetupFlow.tick)       // done outside this window: say so, then go on
            shown = nil
        }
        guard let step = ticking?.step ?? left.first else {
            (round, opened) = ([], [])
            return nil
        }
        if ticking == nil { shown = step }
        var screen = make(step, s, ticked: ticking != nil, last: left.isEmpty)
        if step != .move, round.count > 1 { (screen.position, screen.count) = (round.count - left.count + (ticking == nil ? 1 : 0), round.count) }
        screen.closable = s.missing.isEmpty && step != .move
        switch step {
        case .permission: screen.floats = !opened.isEmpty
        case .conflict(let c): screen.floats = conflictOpened == c      // else System Settings covers it, and Tacquin has no Dock icon to bring it back
        default: break
        }
        return screen
    }

    /// `missing`: read again at the press, so macOS is never asked for a permission it has given meanwhile.
    public mutating func press(_ b: SetupScreen.Button, missing: [Permission]) -> [SetupAct] {
        switch (b.does, shown) {
        case (.openSettings, .permission(let p)?):
            opened.insert(p)
            return (missing.contains(p) ? [.ask(p)] : []) + [.open(p.settingsURL)]
        case (.openSettings, .conflict(let c)?):
            conflictOpened = c
            return [.open(c.settingsURL)]
        case (.skip, .conflict(let c)?):
            skipped.insert(c)
            shown = nil
            return []
        case (.quit, _): return [.quit]
        case (.done, _): return [.dismiss]
        default: return []
        }
    }

    /// The ring has opened: the last step is done if it is the one on show.
    public mutating func ringOpened() { if shown == .tryIt { ringSeen = true } }

    /// Done or the close button. What was skipped stays skipped.
    public mutating func dismissed() { (shown, ticking, round, opened, conflictOpened, ringSeen) = (nil, nil, [], [], nil, false) }

    // MARK: Words

    private static let quit = SetupScreen.Button(title: "Quit Tacquin", help: "Quits Tacquin. Setup carries on when you open it again.", does: .quit)

    private func make(_ step: SetupStep, _ s: SetupNow, ticked: Bool, last: Bool) -> SetupScreen {
        let next = last ? "Tacquin is ready again." : "Next step coming up."
        switch step {
        case .move:
            return SetupScreen(step: step, title: "Move Tacquin to Applications",
                               text: "Drag Tacquin into your Applications folder, then open it from there. Setup starts by itself.", picture: .move, main: Self.quit)
        case .permission(let p):
            let who = appPath == nil ? "your terminal app" : "Tacquin", name = appPath == nil ? "Your terminal app" : "Tacquin"
            let row = SetupScreen.Picture.toggle(setting: "Privacy & Security  \u{203A}  \(p.name)", name: name, on: ticked)
            if ticked {
                return SetupScreen(step: step, ticked: true, title: "\(p.name) is on", text: next, picture: row, second: s.missing.isEmpty ? nil : Self.quit)
            }
            // The switch is still off with Settings open: the usual reason is that the app is not in the list.
            let waiting = opened.contains(p) && s.refused != p
            var note: [String] = []
            if s.refused == p {
                note = ["Already on? Quit \(who) and open it again."]
            } else {
                if waiting { note.append(appPath.map { "Or click + under the list and choose \(Self.place($0))." } ?? "Not in the list? Click + and choose your terminal app.") }
                if waiting {                     // macOS can go on reading an old answer until the app starts anew
                    note.append("Already on? Switch it off and on, or quit \(who) and open it again.")
                } else if p == .inputMonitoring {
                    note.append("Only used so that Escape, any key or a scroll closes the ring.\nIt never records what you type.")
                }
            }
            return SetupScreen(step: step, title: s.first ? p.setupTitle : "Tacquin needs \(p.name) again",
                               text: s.first ? p.setupText(who) : "macOS no longer allows it, so the ring can\u{2019}t open. Switch \(who) back on under \(p.name)." + (p == .inputMonitoring ? " " + p.quits(who) : ""),
                               picture: waiting ? appPath.map { .drag(path: $0) } ?? row : row,
                               main: .init(title: "Open Settings", help: p.sentence, does: .openSettings), second: Self.quit,
                               note: note.isEmpty ? nil : note.joined(separator: "\n"))
        case .conflict(let c):
            return SetupScreen(step: step, ticked: ticked, title: ticked ? "That setting is changed" : c.setupTitle, text: ticked ? next : c.sentence, picture: c.picture,
                               main: ticked ? nil : .init(title: c.button, help: c.sentence, does: .openSettings),
                               second: ticked ? nil : .init(title: "Skip", help: "Leaves this setting as it is.", does: .skip))
        case .tryIt:
            return SetupScreen(step: step, ticked: ringSeen, title: ringSeen ? "That\u{2019}s it" : "Try it: tap three fingers",
                               text: "The ring opens at your pointer.\nClick a side of the trackpad to pick. Press Escape to leave.",
                               picture: .trackpad, main: .init(title: "Done", help: "Closes this window. Tacquin keeps running in the menu bar.", does: .done),
                               note: "More in the menu-bar icon: Edge controls, Window swipes, Drop ring\nand Clipboard history are off until you switch them on there.")
        }
    }

    /// "/Applications/Tacquin.app": "Tacquin in Applications".
    private static func place(_ path: String) -> String {
        let parts = path.split(separator: "/"), app = parts.last.map { $0.hasSuffix(".app") ? $0.dropLast(4) : $0 } ?? "Tacquin"
        return parts.count > 1 ? "\(app) in \(parts[parts.count - 2])" : String(app)
    }
}

extension Permission {
    var setupTitle: String { self == .accessibility ? "Let Tacquin see which app you point at" : "Let a key press close the ring" }

    func setupText(_ who: String) -> String {
        switch self {
        case .accessibility: return "Switch on \(who) under Accessibility, so the ring knows which app is under your pointer and your click picks an item."
        case .inputMonitoring: return "Switch on \(who) under Input Monitoring.\n" + quits(who)
        }
    }

    /// System Settings asks "Quit & Reopen" for this one, quits the app and opens it again some 3 s later (the owner's install, 2026-12-29).
    func quits(_ who: String) -> String {
        who == "Tacquin" ? "The app will then quit. Click Quit & Reopen,\nand it comes back by itself."
            : "It will then quit. Click Quit & Reopen,\nand start tacquin run again."
    }
}

extension GestureConflict {
    var setupTitle: String { self == .lookUp ? "Look up uses the same tap" : "Three-finger drag is in the way" }

    var picture: SetupScreen.Picture {
        switch self {
        case .lookUp: return .choice(setting: "Trackpad  \u{203A}  Point & Click", name: "Look up & data detectors", value: "Off")
        case .threeFingerDrag: return .choice(setting: "Accessibility  \u{203A}  Pointer Control  \u{203A}  Trackpad Options", name: "Dragging style", value: "Without Drag Lock")
        }
    }
}

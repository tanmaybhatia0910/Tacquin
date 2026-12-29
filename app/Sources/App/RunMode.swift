// `tacquin run` — OWNER ONLY (design notes). Slices 2 to 5 of docs/15 §2: the Touch thread opens the Gate on
// a three-finger tap; while it is open the Input thread swallows every mouse button event and Main freezes the
// pointer; Main runs ShellCore's reducer and executes its effects on the ring. Slice 3: the pad picks a sector and
// the preview lights it (what is lit is what fires). Slice 4: the corners are Dock pins 1-4 (Finder first), E ▸
// opens pins 5-12, and a pick switches to the app or launches it (ActionExecutor). Slice 5: the object under the
// frozen cursor is resolved by Accessibility on the Resolve queue (AXResolver, 150 ms) and re-resolved on every
// object commit; N ▸ raises a window of that app, S hides it, W ▸ S quits it (any click or held lift, D13) and
// W ▸ N reveals it in Finder. `--dry` (and every debug flag) runs everything except the verb: resolution still runs
// (it only reads), the pick is logged, no app or window is touched (EffectPolicy, checked again in ActionExecutor).
//
// Fail open (13 §1): the safety timeout (default 60 s, at most 1 h, never off), any key while open (keyCheck),
// Escape / q / Ctrl-C in this terminal, Ctrl-Z, every signal, the Input watchdog (250 ms un-acked, 12 s since the
// last ack), tap-disabled handling, Secure Event Input, Accessibility revocation, sleep and lock.
// D13: while the pointer is frozen the system cursor is hidden too (unless --keep-cursor; --dry still hides it). It is
// hidden inside PointerFreeze.freeze and shown by every release and restore path (Platform.CursorVisibility).
// Slice 8: a missing grant no longer exits: the PermissionWindow guides through it (12 §7: macOS is asked only on its button), the 1 s poll
// re-checks, and the taps are created the first time the grant reads true (12 §7, no relaunch). The status item
// shows the state, the open tally, Pause/Resume and Quit. Sleep and lock are tracked apart (a wake on the lock
// screen stays off), every wake and unlock restarts the touch devices, re-checks the tap and is logged.
// Slice 9: as Tacquin.app (`installed`, no command) the same run with no flags and no terminal; the stuck-state timeout
// replaces the whole-process one (SPEC NOTE, InputCore.StuckState), and the menu adds Launch at login.
import AppKit
import ApplicationServices
import ClipCapture
import CoreGraphics
import Foundation
import HUD
import InputCore
import ObjectModel
import Platform
import ShellCore
import TapCore

@MainActor
final class RunMode {
    /// A fired pick waiting to be confirmed frontmost (R17 evidence; terminal and log only).
    struct Confirm {
        var token: Int
        var bundleID: String
        var name: String
        var pin: Int
        var requestedAt: Double
    }

    static var current: RunMode?

    let gate = Gate()
    let engine = TouchEngine.shared
    let flags: DebugFlags
    /// No verb executes: `--dry`, or any debug flag (test 12 runs never switch apps).
    let dry: Bool
    let axCheck: Bool
    /// `--keep-cursor` (D13): never hide the system cursor.
    let keepCursor: Bool
    /// Slice 9: started as Tacquin.app (InputCore.InstalledApp).
    let installed: Bool
    var cursorMode = CursorMode.unavailable
    let log: LogWriter
    let keys = KeyReader()
    var input: EventTapThread!
    var panel: HUDPanel!
    var state = ShellState()
    var timers: [TimerID: DispatchSourceTimer] = [:]
    /// docs/19 C2: the one pending stand-still tick of a drawing touch (Effect.strokeTick). A stale tick is harmless.
    var strokeTimer: DispatchSourceTimer?
    var finished = false
    /// Slice 8: grants, Pause, sleep and lock, Secure Event Input and the tap, as one value (InputCore.RunConditions).
    var conditions = RunConditions()
    /// The taps exist (created the first time the grant reads true, 12 §7).
    var inputStarted = false
    /// The grant macOS refused when the taps were last tried, although the read said granted.
    var tapRefused: Permission?
    var statusItem: StatusItem?
    /// docs/19 C4: clipboard history, off until switched on in the status item; no polling while asleep or locked.
    /// C5: its ids and labels reach the reducer as `clipsChanged` (on Main); a clipboard pick asks it to copy an id back.
    var clips: ClipCapture?
    /// docs/19 §4: the recent-files reader; nil while the status item's Recent files switch is off (`setRecent`).
    var recent: RecentFiles?
    /// Which reader's ids are current: a new one starts at id 1 again, so a late message of an old one must not count.
    var recentToken = 0
    /// The last folder codes (RecentFiles.folderAccess).
    var recentCodes: [String: String] = [:]
    /// docs/11 §15 ruling 1: the status item's Two-finger wheel switch. It enters `state.wheelMode` only while the ring
    /// is closed (reduce): flipped mid-open, an engaged or armed wheel would stay held, every click inert, until the close.
    var wheelSetting = true
    let edgeVolume = EdgeVolume()
    /// The drop ring (DropRing.swift); made at launch, before the status item sets its switch.
    var dropRing: DropRing?
    let appMenus = AppMenus()
    /// The bottom edge's jobs in the app last read (docs/19 "Edges that fit the app"), and how many presses have not come back.
    var edgeJobs: [EdgeJob] = [], edgePresses = 0, bottomEdge = false, edgePID: pid_t = 0
    /// The slide under way: which, the job it has got to, and whether that one has worked.
    var edgeSlide = (number: 0, job: 0, worked: false)
    var adaptive = false            // the status item sets it as it is made
    var edgeWas = false
    let permissionWindow: PermissionWindow
    /// docs/19 §6: the setup window has not been dismissed yet. Only its Done or close button writes the preference, so setup carries on after a quit.
    static let setupKey = "setupDismissed"
    var firstRun = !UserDefaults.standard.bool(forKey: RunMode.setupKey)
    var lastPad: PadSnapshot?
    var lastTapDisabled = 0
    var pollTimer: Timer?
    var observers: [NSObjectProtocol] = []

    // Report data (no app names, titles, key data or screen content).
    var clicks: [ClickProbe] = []
    var lifts: [PadLift] = []
    var gateOpens: [Double] = []
    /// Slice 8 metrics: opens per hour and opens closed with no pick (InputCore.OpenTally).
    var tally = OpenTally(start: MachClock.now())
    var droppedFires = 0
    var freezeAt: CGPoint?
    /// The Input thread's dropped-move count at this open's freeze (each close logs the difference).
    var movesAtFreeze = 0
    var scrollsAtFreeze = 0
    var drifts: [Double] = []
    var axOwn = 0, axOther = 0, axFailed = 0
    var axPids: [Int32: Int] = [:]
    /// The Resolve thread (13 §3): every Accessibility call of this process runs here, never on Main.
    let resolveQueue = DispatchQueue(label: "tacquin.resolve", qos: .userInitiated)

    // Slice 5: the cursor at gate open in CG space, reused by the commit re-resolve (the pointer is frozen, 12 §3).
    var openPoint: (generation: UInt64, point: CGPoint?)?
    var resolves = 0, resolveTimeouts = 0, resolveLate = 0, reResolves = 0, reResolveTimeouts = 0
    var resolveMS: [Double] = []
    var objectRequested = 0, objectRefused = 0, objectDeclined = 0, objectOther = 0

    // Slice 4: pins (read at launch and on a Dock change, never at open, 12 §5) and picks.
    // docs/18 M6: the menu file (read on its own queue; applied by the reducer only while the HUD is closed).
    var menuStore: MenuStore?
    var pinSet = PinSet.unreadable
    var dockModified: Date?
    var confirm: Confirm?
    var confirmToken = 0
    var picks = 0, requested = 0, confirmedFront = 0, notConfirmed = 0
    var openToRequest: [Double] = []
    var downToRequest: [Double] = []

    init(flags: DebugFlags, dry: Bool, axCheck: Bool, keepCursor: Bool, installed: Bool, log: LogWriter) {
        self.flags = flags
        self.dry = dry || flags.any
        self.axCheck = axCheck
        self.keepCursor = keepCursor
        self.installed = installed
        self.log = log
        permissionWindow = PermissionWindow(appPath: installed ? Bundle.main.bundlePath : nil, missing: { Permissions.read().missing },
                                            dragged: { RunMode.current?.dropRing?.dragEnded() }) { act in   // or the next plain drag would pass for one of files
            switch act {
            case .ask(let p): Permissions.ask(p)
            case .open(let link): Permissions.openSettings(link)
            case .quit: RunMode.current?.finish("setup window quit", code: 0)
            case .dismiss:
                RunMode.current?.firstRun = false
                UserDefaults.standard.set(true, forKey: RunMode.setupKey)
            }
        }
    }

    /// `safetySeconds` nil = Tacquin.app (slice 9): no whole-process timeout; the stuck-state timeout instead.
    static func start(safetySeconds: Double?, flags: DebugFlags, dry: Bool, axCheck: Bool, keepCursor: Bool) -> Never {
        Safety.installCrashHandlers()
        // Slice 8: no grant, no HUD (11 §10) is now the PermissionWindow, not an exit: launch installs no tap until
        // the grant reads true.
        let (loaded, _) = MTLoader.load()
        guard case .success(let syms) = loaded else {
            print("tacquin: could not load MultitouchSupport; nothing installed. Run `tacquin check`.")
            exit(1)
        }
        let log: LogWriter
        do { log = try LogWriter(command: "run") } catch {
            print("tacquin: cannot create the log in \(LogWriter.directory.path): \(error)")
            exit(1)
        }
        // One instance only: two copies would install two taps (Platform.RunLock, which also holds a pre-rename binary's lock).
        let lockPath = LogWriter.directory.deletingLastPathComponent().appendingPathComponent("run.lock").path
        guard RunLock.acquire(lockPath, ifPresent: [RunLock.preRenamePath]) else {
            print("tacquin: another Tacquin / tacquin run (or a test build from before the rename, Glide) is already running; nothing installed. Quit it first (menu bar item, or `go fix`).")
            exit(1)
        }
        let m = RunMode(flags: flags, dry: dry, axCheck: axCheck, keepCursor: keepCursor, installed: safetySeconds == nil, log: log)
        current = m
        m.launch(symbols: syms, safetySeconds: safetySeconds)
    }

    func launch(symbols: MTSymbols, safetySeconds: Double?) -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)          // no Dock icon; this process never activates
        Safety.installTerminationHandlers { _ in MainActor.assumeIsolated { RunMode.current?.finish("signal", code: 0) } }
        safetyGate = gate

        // The Touch side: the gate opens on the Touch thread, in the same call that recognises the tap.
        // The safety timeout runs before any tap exists, so even a hang while installing them is bounded.
        if let safetySeconds {
            Safety.armTimeout(seconds: safetySeconds) { MainActor.assumeIsolated { RunMode.current?.finish("safety timeout", code: 5) } }
        } else {
            // Tacquin.app runs for days: the timeout bounds a stuck state, not the process (InputCore.StuckState).
            Safety.armStuckStateTimeout(onTrip: { [log] held in
                log.log(["type": "stuck_state_timeout", "held": held, "limit_s": StuckState.limit])
            }, onMain: { MainActor.assumeIsolated { RunMode.current?.finish("stuck-state timeout", code: 5) } })
        }
        // D13: before any open. Fail open: unavailable = the cursor simply stays visible.
        cursorMode = CursorVisibility.configure(hide: CursorPolicy.wantsHide(keepCursor: keepCursor))

        engine.configure(symbols: symbols, mode: .run, gate: gate,
                         onFires: { MainActor.assumeIsolated { RunMode.current?.drainFires() } },
                         onPad: { MainActor.assumeIsolated { RunMode.current?.padChanged() } },
                         onTool: { MainActor.assumeIsolated { RunMode.current?.toolUsed() } })

        // The Input side: its taps (clicks, scroll, moves; no keys) created once (13 §4), by the front door the first time
        // the grant reads true (startInputIfGranted, 12 §7). One refused = nothing installed.
        input = EventTapThread(gate: gate, ring: engine.ring, engine: engine, posts: .init(
            mouseDown: { button, arrival, pad in
                DispatchQueue.main.async { MainActor.assumeIsolated { RunMode.current?.mouseDown(button, arrival, pad) } }
            },
            listened: { e in
                DispatchQueue.main.async { MainActor.assumeIsolated { RunMode.current?.listened(e) } }
            },
            forcedClose: { r in
                DispatchQueue.main.async { MainActor.assumeIsolated { RunMode.current?.forcedClose(r) } }
            },
            dragEnded: {
                DispatchQueue.main.async { MainActor.assumeIsolated { RunMode.current?.dropRing?.dragEnded() } }
            }))
        // The touch devices need no grant; the recogniser stays disarmed until updateArming says otherwise.
        let devs = engine.start()
        guard !devs.isEmpty else {
            finish("no multitouch device", code: 1)
        }
        let primary = devs.first { $0.index == engine.primaryDevice.load(ordering: .acquiring) } ?? devs[0]
        let config = ShellConfig(padWidthMM: primary.widthMM, padHeightMM: primary.heightMM)
        // 12 §7: without it a tap never opens the HUD.
        let grants = Permissions.read()
        conditions.missing = grants.missing
        // The corners and E ▸ need no object (12 §4) and are live from the pins; N, S and W go live when the resolver
        // answers within 150 ms (11 §4.4).
        state = ShellState(config: config, accessibility: grants.missing.isEmpty, pins: .unreadable)
        panel = HUDPanel(config: config)              // created once at launch; nothing is built at open (13 §8)
        dropRing = DropRing(run: self)
        loadPins(reason: "launch")
        print(DockPins.describe(pinSet))
        // docs/19 C5: the capture starts off, and so does the ring; every later change arrives on Main through the reducer.
        // Ids and labels only: neither is ever logged or printed.
        reduce(.clipsChanged(ClipList(on: false)), now: MachClock.now())
        // docs/19 §3 (P2): the app already in front gets no activation notification, so it is read once here (bundle id
        // only). Every later change comes from didActivateApplication (observe); there is no polling.
        reduce(.frontAppChanged(NSWorkspace.shared.frontmostApplication?.bundleIdentifier), now: MachClock.now())
        // docs/19 §9: and the back stack starts with it (bundle id only, in memory).
        let front = NSWorkspace.shared.frontmostApplication
        ActionExecutor.appActivated(bundleID: front?.bundleIdentifier, pid: front?.processIdentifier, regular: front?.activationPolicy == .regular)
        // docs/19 §4 (D1): the running apps, once here; later on each launch and quit (refreshRunning). No polling.
        reduce(.runningChanged(RunningApps.read()), now: MachClock.now())
        let clips = ClipCapture(board: ClipCapture.systemBoard, secureInput: { SecureInput.isOn },
                                log: { [log] in log.log($0) },
                                rows: { on, summaries in
                                    let list = ClipList(on: on, rows: summaries.compactMap { ClipRow(id: $0.id, label: $0.label) })
                                    DispatchQueue.main.async {
                                        MainActor.assumeIsolated { RunMode.current?.reduce(.clipsChanged(list), now: MachClock.now()) }
                                    }
                                })
        self.clips = clips
        // docs/19 §4: recent files only after a recorded pass (the switch, or `tacquin probe recent`); then ids reach the
        // reducer as `recentChanged` (on Main), refreshed here and after each close (reduce). No polling.
        if RecentFiles.probePassed() {
            let r = recentReader()
            recent = r
            // Owner's instruction, 2026-11-18: the three Files & Folders prompts, ahead of the first query on the reader's
            // queue (never Main).
            checkRecentAccess(r)
            r.refresh()
        }
        log.log(["type": "recent_gate", "on": recent != nil])
        statusItem = StatusItem(launchAtLogin: installed, log: log, clips: clips,
                                onPause: { [weak self] on in self?.setPaused(on) },
                                onReloadMenu: { [weak self] in self?.menuStore?.reload() },
                                onWheel: { [weak self] on in self?.wheelSetting = on },
                                onHaptic: { [weak self] on in self?.panel.haptics = on; self?.dropRing?.haptics = on },
                                onAdaptive: { [weak self] on in self?.setAdaptive(on) },
                                onEdges: { [weak self] on in self?.engine.edgesOn.store(on, ordering: .releasing) },
                                onBottom: { [weak self] on in self?.setBottomEdge(on) },
                                onSwipes: { [weak self] on in self?.engine.swipesOn.store(on, ordering: .releasing) },
                                onDrop: { [weak self] on in self?.dropRing?.set(on) },
                                onShelf: { [weak self] in self?.dropRing?.shelf.open("menu") },
                                onClearShelf: { [weak self] in self?.dropRing?.shelf.clear() },
                                onRecent: { [weak self] on in self?.setRecent(on) },
                                onOpen: { [weak self] in self?.statusMenuOpens() },
                                onQuit: { [weak self] in
                                    guard let self else { return }
                                    self.finish("status item quit", code: 0)
                                })
        statusItem?.setRecent(on: recent != nil)
        startMenu()
        updateArming()
        refreshSetup()
        if !grants.missing.isEmpty {
            print("  status: needs permission (\(grants.missing.map(\.name).joined(separator: ", "))): nothing is installed "
                  + "and the ring does not open. The window has the Settings button; the ring comes on by itself once granted.")
        }

        observe()
        poll()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { RunMode.current?.poll() }
        }
        keys.onKey = { [weak self] _ in self?.finish("terminal key", code: 0) }
        keys.start()                                  // no terminal (Tacquin.app): does nothing, Quit is in the menu

        var ttc = "unknown"
        CFPreferencesAppSynchronize("com.apple.AppleMultitouchTrackpad" as CFString)
        if let v = CFPreferencesCopyAppValue("Clicking" as CFString, "com.apple.AppleMultitouchTrackpad" as CFString) as? NSNumber {
            ttc = v.intValue != 0 ? "on" : "off"
        }
        log.log(["type": "header", "command": "run", "product": "Tacquin", "installed": installed,
                 "safety_seconds": safetySeconds ?? NSNull(), "stuck_limit_s": installed ? StuckState.limit : NSNull(),
                 "pad_mm": [primary.widthMM, primary.heightMM],
                 "devices": devs.count, "tap_to_click": ttc, "trackpad_conflicts": trackpadConflicts().map(\.rawValue), "dry": dry, "debug_never_ack": flags.neverAck,
                 "debug_no_close_timers": flags.noCloseTimers, "ax_check": axCheck, "cursor_hide": cursorMode.rawValue,
                 "missing_permissions": grants.missing.map(\.rawValue), "taps_installed": inputStarted])
        cursorNotice()
        print("""
            tacquin run — slices 3 to 5 prototype\(dry ? " — DRY: picks are logged, no app or window is touched" : ""). Tap to click is \(ttc).
            Three-finger tap opens the ring at the cursor. Rest one finger on the pad to light a sector, click to pick:
            corners = pins 1-4 (NE, SE, SW, NW), E = pins 5-12 on a second ring. On the app under the cursor:
            N = its windows (second ring, creation order), S = Hide, W = More (S = Quit, N = Reveal in Finder).
            Quit (W, then S) fires on a click or a hold-and-lift, like every other slot. It never touches Finder,
            terminals or editors, and only asks the app to quit.
            While the ring is open every click is swallowed and the pointer is frozen\(cursorMode == .on ? " and hidden (the ring's dot is your finger)" : "").
            Cursor hiding: \(RunMode.cursorModeText(cursorMode)). The ring closes on a pick, Escape
            (which still reaches the app), any key, a scroll, a three-finger tap, 4 s with no new finger on the pad,
            or 10 s since the last state change.
            SAFETY: \(safetySeconds.map { "auto-off after \(Int($0)) s" } ?? "Tacquin.app: restored and quit if anything stays held over \(Int(StuckState.limit)) s"). Escape / q / Ctrl-C in this terminal quits at once.
            Menu bar item (hand icon): state, opens per hour, Pause / Resume, Quit.
            Recovery from another terminal: pkill -f '.build/.*/tacquin' ; then tacquin restore
            (a hidden cursor comes back when tacquin ends; the pkill does that)
            \(flags.any ? "DEBUG FLAGS: \(flags.neverAck ? "never-ack " : "")\(flags.noCloseTimers ? "no-close-timers" : "")\n" : "")\
            log: \(log.url.path)
            """)
        NSApp.run()
        finish("run loop ended", code: 0)
    }

    // MARK: Arming (13 §4: no tap, no HUD; S7 F1: off under Secure Event Input; slice 8: grants, Pause, sleep/lock)

    func updateArming() {
        conditions.ending = finished || Safety.tripped
        conditions.tapEnabled = inputStarted && input.isActiveTapEnabled
        conditions.capturing = ActionExecutor.capturing(now: MachClock.now())
        engine.armed.store(conditions.armed && state.accessibility, ordering: .releasing)
        if !conditions.armed { dropRing?.close("off") }
        clips?.setSuspended(conditions.asleep || conditions.locked)
        statusItem?.update(conditions.status, paused: conditions.paused, metrics: tally.line(now: MachClock.now()))
    }

    func poll() {
        guard !finished else { return }
        let now = MachClock.now()
        let read = Permissions.read()
        startInputIfGranted(read)
        let missing = Permission.allCases.filter { read.missing.contains($0) || $0 == tapRefused }
        if missing != conditions.missing { grantsChanged(missing) }
        if permissionWindow.isVisible, state.hud == nil { refreshSetup() }   // a trackpad setting changed while it is up; never while the ring is open
        let sec = SecureInput.refresh()
        if sec != conditions.secureInput {
            conditions.secureInput = sec
            print(sec ? "  status: off while a password field has the keyboard (Secure Event Input)" : "  status: armed again (Secure Event Input off)")
            log.log(["type": "secure_input", "on": sec])
        }
        if sec, state.hud != nil {
            reduce(.gateForcedClosed(.secureInput), now: MachClock.now())
        }
        let td = input.tapDisabledCount.load(ordering: .relaxed)
        if td != lastTapDisabled {
            print("  active tap was disabled by macOS (\(td) so far): gate closed, tap re-enabled, counted")
            log.log(["type": "tap_disabled", "count": td])
            lastTapDisabled = td
        }
        // Slice 8 backstops, so the trigger is never left dead (R1): a tap macOS left off without telling the callback
        // (sleep, a re-grant), a missed unlock notification, and touch devices that did not come back after a wake.
        // shortcut: a tap macOS will not turn back on after a revoke and re-grant is not recreated (the status reads
        // "the event tap is not running"; quit and run again); recreate the taps here if the owner ever sees that.
        if inputStarted, missing.isEmpty, !input.isActiveTapEnabled, input.reenableActiveTap() {
            print("  active tap was off: re-enabled")
            log.log(["type": "tap_reenabled", "by": "poll"])
        }
        if conditions.lockIsStale(now: now, sessionLocked: conditions.locked ? Lifecycle.sessionLocked() : nil) {
            log.log(["type": "unlock_backstop", "locked_s": now - conditions.lockedAt])
            system(.unlock, restartTouch: true)
            return                             // system() polled again
        }
        if inputStarted, !conditions.asleep, !conditions.locked, state.hud == nil, engine.deviceSnapshot.isEmpty {
            // shortcut: retried every second while no device answers (no back-off); add one if a detached pad makes it busy
            let n = engine.reset().count
            if n > 0 { log.log(["type": "touch_reset", "after": "no_devices", "devices": n]) }
        }
        // 12 §5: re-read the pins when the Dock's preference file changes, never at open. SPEC NOTE: the "file
        // watch" is this 1 s check of the file's modification date, and only while the ring is closed.
        if state.hud == nil, let m = DockPins.plistModificationDate(), m != dockModified {
            let old = pinSet
            loadPins(reason: "dock_changed")
            let ids = { (p: PinSet) in p.infos.map { "\($0?.bundleID ?? "-")/\($0?.installed ?? false)" } }
            if ids(pinSet) != ids(old) || pinSet.names != old.names { print("  Dock changed: pins re-read.\n" + DockPins.describe(pinSet)) }
        }
        updateArming()
    }

    // MARK: Front door (slice 8, 12 §7) and Pause (13 §5 row 8)

    /// The setup window as things stand: up on a first launch until dismissed and while a grant is missing, else hidden.
    func refreshSetup() {
        let refused = tapRefused.flatMap { Permissions.read().missing.contains($0) ? nil : $0 }
        permissionWindow.show(SetupNow(first: firstRun, missing: conditions.missing, conflicts: trackpadConflicts(), refused: refused, now: MachClock.now()))
    }

    /// Read-only. A device macOS does not call built-in may be a Bluetooth trackpad.
    func trackpadConflicts() -> [GestureConflict] {
        TrackpadSettings.conflicts(external: engine.deviceSnapshot.contains { $0.builtIn != true })
    }

    /// The status item's menu opens: what may have changed in System Settings since.
    func statusMenuOpens() {
        statusItem?.setConflicts(trackpadConflicts())
        if let s = dropRing?.shelf { statusItem?.setShelf(s.count, usable: s.isUsable) }
        // Only after a refusal: macOS remembers that answer, so opening the folders again raises no prompt.
        if let r = recent, recentCodes.values.contains("denied") { checkRecentAccess(r) }
    }

    /// 12 §7 "Grant arrives": the taps are created the first time the grant reads true, never before (so making
    /// them never raises macOS's own prompt; only the setup window's button does). Retried on every poll while macOS refuses them.
    func startInputIfGranted(_ read: Grants) {
        guard !inputStarted, read.missing.isEmpty else { return }
        inputStarted = input.start()
        if inputStarted {
            log.log(["type": "taps_installed", "move_tap": input.hasMoveTap])
            print("  event taps installed")
        } else if tapRefused == nil {
            log.log(["type": "tap_refused", "permission": Permission.accessibility.rawValue])
            print("  macOS refused an event tap (Accessibility): nothing installed, retrying every second")
        }
        tapRefused = inputStarted ? nil : .accessibility
    }

    /// 12 §7 "Revoked while running" and "Grant arrives". Revoked: close the gate and the HUD at once, release the
    /// pointer, disarm, show the window. Granted: hide the window; the ring comes back with no relaunch.
    func grantsChanged(_ missing: [Permission]) {
        conditions.missing = missing
        log.log(["type": "permissions", "missing": missing.map(\.rawValue)])
        if missing.isEmpty {
            refreshSetup()
            print("  status: permissions granted: the ring is available")
            reduce(.accessibilityChanged(granted: true), now: MachClock.now())
            readAppMenus()
        } else {
            engine.armed.store(false, ordering: .releasing)
            gate.close()
            input.setListening(false)
            reduce(.accessibilityChanged(granted: false), now: MachClock.now())
            PointerFreeze.release()            // fail open even if Main had not seen an open; also shows the cursor
            refreshSetup()
            print("  status: needs permission (\(missing.map(\.name).joined(separator: ", "))): disarmed; the ring comes back once granted")
        }
        // No updateArming here: poll() (the only caller) arms once at its end, after Secure Event Input is re-read.
    }

    /// 13 §5 row 8: Pause closes any open HUD, disarms the recogniser and frees the pointer and cursor. Resume re-arms
    /// through the same checks as every poll (grants, sleep and lock, Secure Event Input, the tap).
    func setPaused(_ on: Bool) {
        guard !finished, on != conditions.paused else { return }
        conditions.paused = on
        if on {
            engine.armed.store(false, ordering: .releasing)
            gate.close()
            input.setListening(false)
            if state.hud != nil { reduce(.gateForcedClosed(.paused), now: MachClock.now()) }
            PointerFreeze.release()
            dropRing?.shelf.putAway()
        }
        log.log(["type": "pause", "on": on])
        print(on ? "  status: paused from the menu bar (Resume there)" : "  status: resumed from the menu bar")
        poll()
    }

    // MARK: The adaptive menu (AppMenu.swift)

    /// Reads the menus of the app in front, now and, while it has none to show, twice more: an app that is starting fills its menu
    /// bar late. One read per call, never a loop; a newer call replaces an older one.
    func readAppMenus(_ tries: [Double] = [0.4, 2, 6]) {
        guard adaptive || bottomEdge, !finished, state.accessibility, let delay = tries.first, let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != getpid() else { return }
        let pid = app.processIdentifier
        if pid != edgePID { setEdgeJobs([]); edgePID = pid }   // not the last app's
        appMenus.read(pid, after: delay) { parts, seconds in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let m = RunMode.current, !m.finished else { return }
                    guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier == pid else { return }
                    let commands = parts.reduce(0) { $0 + $1.commands.count }
                    m.log.log(["type": "app_menu", "menus": parts.count, "commands": commands, "ms": seconds * 1000])   // counts only
                    m.setEdgeJobs(EdgeJob.all(in: parts, app: front.bundleIdentifier))
                    if m.adaptive {
                        m.panel.setAppIcon(front.icon)
                        m.reduce(.appMenuChanged(parts), now: MachClock.now())
                    }
                    if commands == 0 { m.readAppMenus(Array(tries.dropFirst())) }
                }
            }
        }
    }

    func setAdaptive(_ on: Bool) {
        adaptive = on
        if on { readAppMenus() } else {
            appMenus.stop()
            reduce(.appMenuChanged([]), now: MachClock.now())
            readAppMenus()                          // the bottom edge may still want them
        }
    }

    func setBottomEdge(_ on: Bool) {
        bottomEdge = on
        setEdgeJobs([])
        readAppMenus()
    }

    /// The edge is live only in an app that has a job for it: elsewhere a finger there just points.
    func setEdgeJobs(_ jobs: [EdgeJob]) {
        edgeJobs = jobs
        engine.bottomOn.store(bottomEdge && !jobs.isEmpty, ordering: .releasing)
    }

    /// Read before every press: a press can come back after the ring has opened, a pause or a switch.
    var bottomReady: Bool {
        !finished && !dry && state.hud == nil && !gate.isOpen && engine.armed.load(ordering: .acquiring) && engine.bottomOn.load(ordering: .acquiring)
    }

    /// One step along the bottom edge: the app's own command, or the next job's where that one is off. A slide that has done one job keeps
    /// to it: past the last tab it does not begin to zoom. `press` checks the app and the command.
    func edgeStep(right: Bool, slide: Int) {
        guard bottomReady, slide == edgeSlide.number, edgeJobs.indices.contains(edgeSlide.job) else { return }
        let job = edgeJobs[edgeSlide.job]
        edgePresses += 1
        appMenus.press(.appCommand(id: right ? job.right : job.left), dry: dry) { [weak self] r in
            guard let self else { return }
            edgePresses -= 1
            guard !finished else { return }
            log.log(["type": "edge_job", "job": job.kind.rawValue, "result": r.rawValue])   // codes only
            switch r {
            case .done, .unanswered:
                edgeVolume.tick()
                if slide == edgeSlide.number { edgeSlide.worked = true }
            case .disabled where slide == edgeSlide.number && !edgeSlide.worked:
                if edgeJobs.indices.contains(edgeSlide.job), edgeJobs[edgeSlide.job] == job { edgeSlide.job += 1 }   // once, of several steps
                edgeStep(right: right, slide: slide)
            case .gone: readAppMenus()                  // the app has built its menus anew
            default: break
            }
        }
    }

    // MARK: Recent files (docs/19 §4)

    func recentReader() -> RecentFiles {
        recentToken += 1
        let token = recentToken
        return RecentFiles(note: { [log] ran, found, offered, checked, denied, age in
            log.log(["type": "recent_refresh", "ran": ran, "found": found, "offered": offered, "checked": checked, "denied": denied, "newest_age_s": age])
        }, onShown: { files in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let m = RunMode.current, m.recent != nil, m.recentToken == token else { return }   // switched off meanwhile
                    // Names to the HUD's table only, ids to the reducer, in one turn: no open can come between them.
                    m.panel.setRecents(files.map { ($0.id, $0.name, $0.icon) })
                    m.reduce(.recentChanged(files.map(\.id)), now: MachClock.now())
                }
            }
        })
    }

    /// Opens the three folders on the reader's queue (`folderAccess`): at launch, and again from the status menu after a
    /// refusal, so its line goes once the folder is allowed.
    func checkRecentAccess(_ r: RecentFiles) {
        r.requestFolderAccess { codes in
            DispatchQueue.main.async { MainActor.assumeIsolated { RunMode.current?.recentAccess(codes, of: r) } }
        }
    }

    func recentAccess(_ codes: [String: String], of r: RecentFiles) {
        guard !finished, recent === r, codes != recentCodes else { return }
        recentCodes = codes
        log.log(codes.merging(["type": "recent_access"]) { _, b in b })
        statusItem?.setRecent(on: true, problem: RecentFiles.accessProblem(codes))
        r.refresh()                                  // a folder just allowed has files to offer
    }

    /// The status item's switch. On: the check on the new reader's queue, and nothing changes until it passes. Off: the
    /// reader stops, its ids go, the marker goes, and the menu's recent nodes load disabled.
    func setRecent(_ on: Bool) {
        guard !finished else { return }
        if on {
            let r = recentReader()
            statusItem?.setRecent(on: false, checking: true)
            r.switchOn { s in DispatchQueue.main.async { MainActor.assumeIsolated { RunMode.current?.recentSwitched(s, r) } } }
            return
        }
        recent?.stop()
        recent = nil
        recentCodes = [:]
        let problem = RecentFiles.switchOff()
        panel.clearRecents()
        reduce(.recentChanged([]), now: MachClock.now())
        menuStore?.setRecent(false)
        log.log(["type": "recent_switch", "on": false, "code": problem == nil ? "off" : "marker_not_removed"])
        statusItem?.setRecent(on: false, problem: problem)
    }

    func recentSwitched(_ s: RecentFiles.Switched, _ r: RecentFiles) {
        guard !finished else { return }
        var record: [String: Any] = s.access
        record.merge(["type": "recent_switch", "on": s.on, "code": s.code]) { _, b in b }
        log.log(record)
        if s.on {
            recent = r
            recentCodes = s.access
            menuStore?.setRecent(true)
            r.refresh()
        }
        statusItem?.setRecent(on: s.on, problem: s.problem ?? RecentFiles.accessProblem(s.access))
    }

    // MARK: Pins (slice 4)

    func loadPins(reason: String) {
        dockModified = DockPins.plistModificationDate()
        let (set, _) = DockPins.read()
        applyPins(set, reason: reason)
    }

    /// RunningApps (12 §5): running flags only; order and gaps never change. docs/19 §4: and the `running` source.
    func refreshRunning() {
        reduce(.runningChanged(RunningApps.read()), now: MachClock.now())
        let next = pinSet.withRunning(DockPins.isRunning)
        if next != pinSet { applyPins(next, reason: nil) } else { refreshApps() }
    }

    /// docs/18 §5: the fixed apps the menu names, in the same refresh as the pins (the reducer ignores no change).
    func refreshApps() {
        reduce(.appsChanged(DockPins.apps(state.menuSet.fixedAppIDs)), now: MachClock.now())   // every menu's (docs/19 §3)
    }

    func applyPins(_ set: PinSet, reason: String?) {
        let namesChanged = set.names != pinSet.names || set.paths != pinSet.paths
        pinSet = set
        if namesChanged || reason == "launch" { panel.setPins(names: set.names, iconPaths: set.paths) }
        if let reason {
            // No app names or bundle ids in the log (13 §9): counts only.
            let infos = set.infos
            log.log(["type": "pins", "reason": reason, "readable": set.unreadableReason == nil, "slots": infos.count,
                     "gaps": infos.filter { $0 == nil }.count, "installed": infos.filter { $0?.installed == true }.count,
                     "running": infos.filter { $0?.running == true }.count])
        }
        reduce(.pinsChanged(set.pins), now: MachClock.now())
        refreshApps()
    }

    // MARK: System changes (11 §2 row "App switch, Space change, sleep, screen lock"; 13 §5 row 6)

    func observe() {
        let ws = NSWorkspace.shared.notificationCenter
        func on(_ c: NotificationCenter, _ n: Notification.Name, _ body: @escaping @MainActor () -> Void) {
            observers.append(c.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { body() } })
        }
        on(ws, NSWorkspace.willSleepNotification) { [weak self] in self?.system(.sleep) }
        on(ws, NSWorkspace.didWakeNotification) { [weak self] in self?.system(.wake, restartTouch: true) }
        on(ws, NSWorkspace.sessionDidResignActiveNotification) { [weak self] in self?.system(.screenLock) }
        on(ws, NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] in self?.system(.unlock, restartTouch: true) }
        on(ws, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in self?.system(.spaceChange) }
        observers.append(ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let pid = app?.processIdentifier
            let bundle = app?.bundleIdentifier
            let regular = app?.activationPolicy == .regular
            MainActor.assumeIsolated {
                ActionExecutor.appActivated(bundleID: bundle, pid: pid, regular: regular)   // docs/19 §9: the back stack (in memory)
                RunMode.current?.poll()        // S7 F1: Secure Event Input is re-read on every app activation
                if pid != getpid() { RunMode.current?.system(.appSwitch) }   // never our own (it never activates)
                RunMode.current?.reduce(.frontAppChanged(bundle), now: MachClock.now())   // docs/19 §3: picks the next open's menu
                RunMode.current?.activated(bundleID: bundle)
                RunMode.current?.readAppMenus()
                // docs/19 D3: opening a document usually activates its app: look again once Spotlight has had a moment (event-driven, off Main, no polling).
                // Spotlight can record the last-used date many seconds after the open: look again at 2, 12 and 40 s (bounded, one-shot, no polling).
                if let r = RunMode.current?.recent { for s in [2.0, 12.0, 40.0] { DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + s) { r.refresh() } } }
            }
        })
        // RunningApps (12 §5): launch and terminate update the running dots.
        observers.append(ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { n in
            let bundle = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                ActionExecutor.appLaunched(bundleID: bundle)   // docs/19 §9: a quit app opened again is not Tacquin's to reopen
                RunMode.current?.refreshRunning()
            }
        })
        observers.append(ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { n in
            let bundle = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated {
                ActionExecutor.appTerminated(bundleID: bundle)   // docs/19 §9: a quit done by hand later is not Tacquin's to reopen
                RunMode.current?.refreshRunning()
            }
        })
        let dn = DistributedNotificationCenter.default()
        on(dn, Notification.Name("com.apple.screenIsLocked")) { [weak self] in self?.system(.screenLock) }
        on(dn, Notification.Name("com.apple.screenIsUnlocked")) { [weak self] in self?.system(.unlock, restartTouch: true) }
        on(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification) { [weak self] in
            self?.system(.displayChange)
        }
    }

    func system(_ c: SystemChange, restartTouch: Bool = false) {
        guard !finished else { return }
        engine.armed.store(false, ordering: .releasing)   // first: no tap opens a gate while this runs
        conditions.apply(c, at: MachClock.now())           // sleep and lock disarm until wake and unlock (slice 8)
        // Close the gate even if Main has not seen the open yet (13 §5 row 6).
        gate.close()
        input.setListening(false)
        if state.hud != nil {
            // `front`: a class code only (never a bundle id), so a log can say whether the Dock ever became the active app.
            let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.dock" ? "dock" : "other"
            log.log(["type": "system", "change": c.rawValue, "front": front])
            reduce(.system(c), now: MachClock.now())
        }
        // D13 and row 6: every system change leaves the pointer free and the cursor visible, whether or not Main had
        // seen an open. Idempotent; the reducer's close has normally done both already.
        PointerFreeze.release()
        dropRing?.close("system")
        if restartTouch {
            // R1 sleep/wake (slice 8): the trigger must not be dead or stuck after wake. Restart the devices (S5 §4
            // Reset: recognisers IDLE), check the tap and turn it back on if macOS left it off, and log each one.
            let devs = engine.reset()
            let wasOn = input.isActiveTapEnabled
            let on = wasOn || (inputStarted && conditions.missing.isEmpty && input.reenableActiveTap())
            log.log(["type": "touch_reset", "after": c.rawValue, "devices": devs.count, "taps_installed": inputStarted,
                     "tap_was_enabled": wasOn, "tap_enabled": on, "still_locked": conditions.locked])
            print("  \(c.rawValue): touch devices restarted (\(devs.count)), tap \(on ? "on" : inputStarted ? "OFF" : "not installed")"
                  + (conditions.locked ? "; off until unlock" : ""))
            poll()                             // re-reads grants and Secure Event Input (a lock screen field), re-arms
        } else {
            updateArming()
        }
    }

    // MARK: Inputs from the Touch and Input threads

    func drainFires() {
        engine.fires.drain { f in fire(f) }
    }

    func fire(_ f: TouchFire) {
        guard !finished else { return }
        if let h = state.hud {
            // The tap belongs to the open HUD: close at level 1, step back at level 2. If it opened a second gate
            // (Input had closed the first one and its message is still queued), that gate is refused: fail open.
            if f.openedGate { gate.close(generation: f.generation) }
            let ctx = TapContext(generation: h.generation, cursor: h.placement.cursor, visibleFrame: h.placement.box)
            log.log(["type": "tap", "while_open": true, "t_since_open_ms": (f.arrival - h.openedAt) * 1000])
            reduce(.threeFingerTap(ctx), now: f.arrival)
            return
        }
        var f = f
        if f.midDrag {
            // Files on their way: this tap never opens the menu ring, whether the drop ring is switched on or not.
            if dropRing?.tapped() == true {
                droppedFires += 1
                log.log(["type": "tap_dropped", "reason": "file_drag"])
                return
            }
            f = engine.openLate(f)                 // a selection or a window: the ring opens as it always has
        }
        // A frame can pass the armed check just before Pause, sleep or lock; fail open if so (slice 8 verifier, low).
        if f.openedGate, !conditions.armed { gate.close(generation: f.generation) }
        guard f.openedGate, gate.isOpen(generation: f.generation) else {
            droppedFires += 1
            log.log(["type": "tap_dropped", "reason": f.disarmed ? "disarmed" : f.stale ? "began_before_close" : "gate_not_open"])
            return
        }
        guard let (cursor, vf) = cursorAndScreen() else {
            // 13 §5 row 4: a failed precondition in the open path: close the gate, show nothing.
            gate.close(generation: f.generation)
            log.log(["type": "open_path_error", "reason": "no screen under the cursor"])
            return
        }
        tally.opened(at: f.arrival)
        gateOpens.append(gate.openedAt)
        lastPad = nil
        // 12 §2 step 1: the cursor at gate open, in CG global space (the space AX takes). The pointer is frozen from
        // here until close, so the commit re-resolve reuses this point.
        openPoint = (f.generation, PointerFreeze.cursorCG())
        log.log(["type": "open", "n": tally.opens, "generation": Int(f.generation),
                 "main_hop_ms": (MachClock.now() - f.arrival) * 1000])
        // `now` = the gate's open time (Touch callback arrival): the reducer's openedAt is then the moment the
        // eligibility rule of 11 §3.3 names, and every timer counts from the open.
        reduce(.threeFingerTap(TapContext(generation: f.generation, cursor: cursor, visibleFrame: vf)), now: f.arrival)
    }

    func cursorAndScreen() -> (Point, ShellCore.Rect)? {
        let loc = NSEvent.mouseLocation                         // AppKit global: origin bottom-left, y up
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(loc, $0.frame, false) }) ?? NSScreen.main else { return nil }
        let v = screen.visibleFrame
        return (Point(x: loc.x, y: loc.y), ShellCore.Rect(x: v.minX, y: v.minY, width: v.width, height: v.height))
    }

    /// While the gate is open the Touch thread signals here (coalesced): drives the idleClose pause (S7 F2).
    func padChanged() {
        engine.lifts.drain { l in
            lifts.append(l)
            let eligible = state.hud.map { l.downAt >= $0.openedAt - 1e-6 }
            log.log(["type": "lift", "touch_ms": l.duration * 1000, "travel_mm": Double(l.travelMM),
                     "eligible": eligible.map { $0 as Any } ?? NSNull()])
        }
        guard let h = state.hud, let st = engine.ring.read() else { return }
        // 12 §8: a key pressed before this lift wins. With the gate closed, that close is on its way here and nothing may pick.
        input.keyCheck()
        guard gate.isOpen(generation: h.generation) else { return }
        // 11 §2 SPEC NOTE (SystemChange.systemSwipe): Mission Control and App Exposé tell Tacquin nothing, so three fingers
        // sliding close the ring through the system-change path (gate, pointer, cursor, HUD) before macOS takes the screen.
        // Any device: closing is the safe side. shortcut: read on Main's coalesced frames only, so a swipe that lifts before
        // Main reads a frame with all three down is missed (idleClose and the cap then apply); read the drained lifts if seen.
        if PadRead.systemSwipe(st, openedAt: h.openedAt) {
            system(.systemSwipe)
            return
        }
        let snap = st.device == Int32(engine.primaryDevice.load(ordering: .acquiring))
            ? PadRead.snapshot(st, openedAt: state.hud?.openedAt) : .empty
        // 11 §3.4: a still finger can repeat the same snapshot; it is re-applied until its 30 ms onset lights it, and
        // then until it has been down `holdCommit` (the "fires on release" cue, owner ruling 2026-11-15).
        guard snap != lastPad || (snap.active.count == 1 && state.hud?.preview?.held != true) else { return }
        lastPad = snap
        reduce(.pad(snap), now: st.arrival)
    }

    /// The tools beside the ring (docs/19): a finger slides on an edge, or a two-finger swipe has ended (coalesced).
    func toolUsed() {
        let steps = engine.edgeSteps.exchange(0, ordering: .acquiringAndReleasing), bright = engine.leftSteps.exchange(0, ordering: .acquiringAndReleasing), along = engine.bottomSteps.exchange(0, ordering: .acquiringAndReleasing), place = engine.swipe.exchange(0, ordering: .acquiringAndReleasing)
        // Read again: switched off, paused or opened since the finger moved.
        let ready = !finished && !dry && state.hud == nil && !gate.isOpen && engine.armed.load(ordering: .acquiring)
        let edges = ready && engine.edgesOn.load(ordering: .acquiring), bottom = bottomReady
        let sliding = engine.edgeSliding.load(ordering: .acquiring)
        if steps != 0 || bright != 0 || along != 0 || sliding || edgeWas {
            let free = edgeVolume.slide(edges ? steps : 0, bright: edges ? bright : 0, sliding: (edges || bottom) && sliding)
            // An app that is slow to answer gets no more than 3 at a time; the rest are dropped.
            if free, bottom, along != 0 { for _ in 0..<min(abs(along), max(0, 3 - edgePresses)) { edgeStep(right: along > 0, slide: edgeSlide.number) } }
        }
        if !sliding, edgeWas || along != 0 { edgeSlide = (edgeSlide.number + 1, 0, false) }
        edgeWas = sliding
        if place > 0, ready, engine.swipesOn.load(ordering: .acquiring) { swiped(to: SnapPlace.allCases[place - 1]) }
    }

    /// Snaps the window whose title bar the pointer is on, through the ring's own snap (its checks, its log); anywhere else the
    /// swipe was a scroll and nothing happens.
    func swiped(to place: SnapPlace) {
        guard let at = PointerFreeze.cursorCG() else { return }
        resolveQueue.async {
            let o = AXResolver.resolveNow(at: at, deadline: MachClock.now() + 0.15)
            guard o.noun == .window, let app = o.app?.identity, let w = o.window, WindowSwipe.onTitleBar(Point(x: at.x, y: at.y), w.frame)
            else { return }                                          // a scroll, as most are: not logged
            let under = AXResolver.under(at, deadline: MachClock.now() + 0.15)
            let takes = WindowSwipe.takes(place, at: Point(x: at.x, y: at.y), w.frame, over: under)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let m = RunMode.current, !m.finished else { return }
                    m.log.log(["type": "swipe", "to": place.rawValue, "over": "\(under)", "taken": takes])   // codes only
                    guard takes, m.state.hud == nil, !m.gate.isOpen, m.engine.armed.load(ordering: .acquiring),
                          m.engine.swipesOn.load(ordering: .acquiring) else { return }
                    m.fire(.snapWindow(app: app, window: w, to: place), pick: nil)
                }
            }
        }
    }

    func mouseDown(_ button: Int, _ arrival: Double, _ pad: PadFrameState?) {
        guard !finished else { return }
        let openedAt = state.hud?.openedAt ?? gate.openedAt
        // Codes only (a distance, no position): how far the hidden cursor is from where the open froze it at this click,
        // to tell a pointer that moves during the open (and can reach the Dock) from one that only jumps at release.
        let drift: Any = freezeAt.flatMap { a in PointerFreeze.cursorCG().map { Double(hypot($0.x - a.x, $0.y - a.y)) } } ?? NSNull()
        if button == 0 {
            let primary = Int32(engine.primaryDevice.load(ordering: .acquiring))
            let usable = pad.flatMap { $0.device == primary ? $0 : nil }
            // R16 (S7 F3): per swallowed mouse-down, eligible contact down or lifted, touch duration, travel in mm.
            let probe = ClickProbe.probe(usable, eventArrival: arrival, gateOpenedAt: openedAt, map: state.config.padMap)
            clicks.append(probe)
            var rec = probe.fields
            rec["type"] = "swallowed_down"
            rec["button"] = 0
            rec["t_since_open_ms"] = (arrival - openedAt) * 1000
            rec["hud_open"] = state.hud != nil
            rec["drift_px"] = drift
            log.log(rec)
            print("  swallowed left click: \(probe.contact.rawValue)\(probe.eligible == false ? " (ineligible)" : "")"
                  + "\(probe.sector.map { " sector \(PadMap.sectorNames[$0])" } ?? (probe.deadZone ? " dead zone" : ""))"
                  + "\(probe.frameGap.map { String(format: " gap %.1f ms", $0 * 1000) } ?? " no frame")")
            reduce(.leftMouseDown(usable.map { PadRead.snapshot($0, openedAt: state.hud?.openedAt) } ?? .empty), now: arrival)
        } else {
            log.log(["type": "swallowed_down", "button": button, "t_since_open_ms": (arrival - openedAt) * 1000, "drift_px": drift])
            reduce(.otherMouseDown, now: arrival)
        }
    }

    /// A key press or a scroll while the ring was open. The gate is already closed and the key or scroll already went to the app.
    func listened(_ e: ShellEvent) {
        guard !finished else { return }
        // Key privacy (13 §4): no time is logged for a key; only that the HUD closed and why (at close).
        // A scroll is not a key: its codes, time since the open and contact count find what closes the HUD under a tap.
        if e == .scroll, let input {
            log.log(["type": "scroll_close", "phase": input.lastScrollPhase.load(ordering: .relaxed),
                     "momentum": input.lastScrollMomentum.load(ordering: .relaxed),
                     "moved": input.lastScrollMoved.load(ordering: .relaxed),
                     "ms_since_open": state.hud.map { (MachClock.now() - $0.openedAt) * 1000 as Any } ?? NSNull(),
                     "contacts": engine.ring.read()?.count ?? -1])
        }
        reduce(e, now: MachClock.now())
    }

    func forcedClose(_ r: GateForceReason) {
        guard !finished else { return }
        print("  gate closed by the Input thread: \(r.rawValue)")
        log.log(["type": "gate_forced_closed", "reason": r.rawValue])
        reduce(.gateForcedClosed(r), now: MachClock.now())
    }

    // MARK: Cursor hiding (D13)

    static func cursorModeText(_ m: CursorMode) -> String {
        switch m {
        case .on: return "on (--keep-cursor turns it off)"
        case .keepCursor: return "off (--keep-cursor)"
        case .unavailable: return "unavailable, the cursor stays visible"
        case .failed: return "failed, the cursor stays visible"
        }
    }

    /// Logs and prints a cursor-hiding failure once (fail open: the run carries on with the visible cursor).
    func cursorNotice() {
        guard let n = CursorVisibility.takeNotice() else { return }
        switch n {
        case .unavailable(let why): log.log(["type": "cursor_hide_unavailable", "why": why])
        case .hideFailed(let code): log.log(["type": "cursor_hide_failed", "cg_error": Int(code)])
        }
        print("  status: \(n.text)")
    }

    // MARK: Reducer and effects

    func reduce(_ e: ShellEvent, now: Double) {
        guard !finished else { return }
        if state.hud == nil { state.wheelMode = wheelSetting }
        let before = state
        let (s, fx) = ShellReducer.reduce(state, e, now: now)
        state = s
        // Owner ruling A: before the effects, so .ackOpen never enables the scroll rule on an older value.
        input?.wheelRing.store(state.wheelRing, ordering: .releasing)
        // docs/11 §15 (2026-11-26): every engage and pair end on a wheel ring. Codes and numbers only (no menu name).
        let n = state.wheelNote
        if !n.event.isEmpty {
            log.log(["type": "wheel", "event": n.event, "engaged": n.engaged, "items": n.items,
                     "index": n.index.map { $0 as Any } ?? NSNull(), "deg": n.degrees, "far_mm": n.farMM, "gap_mm": n.gapMM])
        }
        let via: Pick.Via
        if case .pad = e { via = .release } else { via = .click }
        let pick = Pick.from(before: before, effects: fx, eventTime: now, via: via)
        if let b = before.hud?.level, let a = s.hud?.level, b != a {
            let cause: String
            switch e {
            case .pad: cause = a == .clipboard ? "stroke" : "release"
            case .threeFingerTap: cause = "tap"
            default: cause = "click"
            }
            log.log(["type": "level", "from": b.number, "to": a.number, "via": cause])
            let ring: String
            switch a {
            case .one: ring = "back to the first ring"
            case .two(.apps): ring = "E ▸ apps ring (pins 5-12)"
            case .two(.windows): ring = "N ▸ windows ring (creation order)"
            case .two(.more): ring = "W ▸ more ring (S = Quit; N = Reveal in Finder)"
            case .clipboard:
                let n = s.clips?.on == true ? min(s.clips?.rows.count ?? 0, ClipList.shown) : nil
                ring = "clipboard ring, by a C (\(n.map { "\($0) item\($0 == 1 ? "" : "s")" } ?? "history off"))"
            default: ring = "level \(a.number) ring"
            }
            print("  \(ring)\(cause == "release" ? ", on release" : "")")
        }
        for f in fx {
            if case .fire(let a) = f { fire(a, pick: pick) } else { execute(f) }
        }
        // docs/19 D3: after the close's fire has looked its id up; at most every RecentFiles.minInterval, off Main.
        if before.hud != nil, state.hud == nil {
            recent?.refresh()
            readAppMenus()                          // its commands change with what is open in it
        }
        // docs/18 M6: a menu applied in this step (at once while closed, or at the close that ends an open).
        var menuEvent = false
        if case .menuChanged = e { menuEvent = true }
        // docs/19 §3: the whole file, so a reload that changes only an app's menu applies too.
        if menuEvent || before.pendingMenuSet != nil, state.pendingMenuSet == nil, state.menuSet != before.menuSet { menuApplied() }
    }

    // MARK: Menu file (docs/18 M6)

    func startMenu() {
        let store = MenuStore(recent: recent != nil, starter: .starter(home: NSHomeDirectory()), starterRecent: .starter(home: NSHomeDirectory(), recent: true))
        menuStore = store
        store.start { load in
            DispatchQueue.main.async { MainActor.assumeIsolated { RunMode.current?.menuLoaded(load) } }
        }
    }

    /// Every load: the log (codes and counts only), the status lines, and `menuChanged` when the active menu changed.
    func menuLoaded(_ l: MenuLoad) {
        guard !finished else { return }
        let m = l.menu.compiled, set = l.menu.set
        // Counts only: menu names and bundle ids never reach the log (13 §9).
        log.log(["type": "menu_load", "source": l.source.rawValue, "changed": l.changed, "nodes": m.nodeCount,
                 "rings": m.rings.count, "disabled": m.disabledCount, "problem": l.problem?.code ?? NSNull(),
                 "problems": l.problem?.count ?? 0, "wrote_last_good": l.wroteLastGood,
                 "menus": set.menus.count, "dropped": set.dropped.count])
        let disabled = (m.disabledCount > 0 ? ", \(m.disabledCount) disabled" : "") + (set.menus.count > 1 ? ", \(set.menus.count) menus" : "")
        // docs/19 §3 menu grade: the status item names a dropped menu and why (its apps get default).
        let dropped = set.dropped.min { $0.key < $1.key }.map { "menu \($0.key) not loaded, its apps get default: \($0.value.first ?? "?")" }
        statusItem?.setMenu("Menu: \(l.source.rawValue), \(m.nodeCount) nodes\(disabled)", problem: l.problem?.text ?? dropped)
        if let p = l.problem { print("  menu: \(p.text); kept the \(l.source.rawValue) menu") }
        guard l.changed else { return }
        print("  menu: \(l.source.rawValue), \(m.nodeCount) nodes\(disabled)\(state.hud != nil ? " (applies when the ring closes)" : "")")
        if let d = dropped { print("  \(d)") }
        // docs/19 §3: the file's clipboard tuning, on the compiled limits each time (it only ever lowers them).
        let c = set.clipboard
        clips?.tune(maxItems: c?.maxItems, maxAgeHours: c?.maxAgeHours, excludeApps: c?.excludeApps)
        reduce(.menuChanged(l.menu), now: MachClock.now())
    }

    /// The new menu is the one every ring reads now (the HUD is closed): warm its ring bitmaps off the open path and
    /// read the fixed apps it names.
    func menuApplied() {
        panel.warm(counts: state.menuSet.ringCounts, symbols: state.menuSet.iconSymbols)
        panel.setMenuIcons(state.menuSet.menuApps)   // every menu's counts: an app's menu opens with no build either
        log.log(["type": "menu_applied", "nodes": state.menu.nodeCount, "menus": state.menuSet.menus.count,
                 "ring_counts": state.menuSet.ringCounts.sorted()])
        refreshApps()
    }

    // MARK: Picks (slices 4 and 5)

    /// Reached after the reducer has closed the gate, released the pointer and hidden the ring (Effect order).
    func fire(_ a: Action, pick: Pick?) {
        picks += 1
        var rec = pick?.fields ?? ["type": "pick", "verb": Pick.verbName(a)]
        let ringName: String
        switch pick?.level {
        case .two(.apps): ringName = " on the E ring"
        case .two(.windows): ringName = " on the N ring"
        case .two(.more): ringName = " on the W ring"
        default: ringName = ""
        }
        let where_ = pick.map { "\($0.sectorName)\(ringName)\($0.pin.map { ", pin \($0)" } ?? "")\($0.lit ? ", lit" : "")\($0.via == .release ? ", on release" : "")" } ?? "?"
        guard !EffectPolicy.drops(.fire(a), flags: flags, dry: dry) else {
            rec["executed"] = false
            rec["why"] = "dry"
            log.log(rec)
            print("  DRY pick: \(name(for: a)) (\(where_)) — nothing done")
            return
        }
        switch a {
        case .openURL, .openFile, .openRecent:
            fireOpen(a, pick: pick, rec: rec, where_: where_)
            return
        case .raiseWindow, .hide, .quit, .revealInFinder, .snapWindow:
            fireObjectVerb(a, pick: pick, rec: rec, where_: where_)
            return
        case .copyClip:
            fireCopy(a, rec: rec, where_: where_)
            return
        case .openSet:
            fireSet(a, rec: rec, where_: where_)
            return
        case .screenshotArea:
            fireShot(a, rec: rec, where_: where_)
            return
        case .back:
            fireBack(a, rec: rec, where_: where_)
            return
        case .appCommand:
            appMenus.press(a, dry: dry) { [weak self] r in
                guard let self, !self.finished else { return }
                rec["executed"] = r == .done || r == .unanswered
                rec["request"] = r.rawValue
                self.log.log(rec)
                print("  \(r == .done || r == .unanswered ? "▶" : "✕") a menu command: \(r.rawValue)  (\(where_))")
            }
            return
        case .shelf:
            rec["executed"] = true
            rec["request"] = "requested"
            log.log(rec)
            print("  ▶ \(name(for: a))  (\(where_))")
            // Once the ring's close has played: the tile stands where the ring was.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { MainActor.assumeIsolated { RunMode.current?.dropRing?.shelf.open("ring") } }
            return
        case .openPin:
            break
        }
        guard case .openPin(let bundleID) = a else { return }
        let name = name(for: a)
        let pin = pick?.pin ?? 0
        let t0 = MachClock.now()
        let request = ActionExecutor.openPin(bundleID: bundleID) { [weak self] err in
            print("  launch of \(name) failed: \(err)")
            self?.log.log(["type": "pick_error", "pin": pin])
        }
        let t1 = MachClock.now()
        rec["executed"] = true
        rec["request"] = request.name
        rec["call_ms"] = (t1 - t0) * 1000
        if let p = pick {
            let down = (t0 - p.eventTime) * 1000, open = (t0 - p.openedAt) * 1000
            rec["down_to_request_ms"] = down
            rec["open_to_request_ms"] = open
            downToRequest.append(down / 1000)
            openToRequest.append(open / 1000)
        }
        log.log(rec)
        let ms = pick.map { String(format: "click→request %.1f ms, tap→request %.0f ms", (t0 - $0.eventTime) * 1000, (t0 - $0.openedAt) * 1000) } ?? ""
        switch request {
        case .activated, .activateRefusedOpened, .launching:
            requested += 1
            let verb = request == .launching ? "LAUNCHING" : "SWITCHED to"
            print("  ▶ \(verb) \(name)  (\(where_); \(ms))\(request == .activateRefusedOpened ? " [activate refused, used workspace open]" : "")")
            confirmToken += 1
            let c = Confirm(token: confirmToken, bundleID: bundleID, name: name, pin: pin, requestedAt: t0)
            confirm = c
            let wait = request == .launching ? 5.0 : 2.0
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                MainActor.assumeIsolated { self?.confirmTimeout(c.token, wait: wait) }
            }
        case .alreadyFrontmost:
            print("  ▶ \(name) is already in front  (\(where_); \(ms))")
        case .notInstalled:
            print("  ✕ \(name) is no longer installed: nothing done  (\(where_))")
        case .ownProcess:
            print("  ✕ refused: that pin is tacquin itself")
        }
    }

    func name(for a: Action) -> String {
        func app(_ id: AppIdentity) -> String {
            NSRunningApplication(processIdentifier: id.pid)?.localizedName ?? id.bundleID ?? "pid \(id.pid)"
        }
        switch a {
        case .openPin(let b): return pinSet.infos.first { $0?.bundleID == b }??.name ?? b
        case .raiseWindow(let id, let w): return "raise window '\(RingModel.truncate(w.title, 24))' of \(app(id))"
        case .hide(let id): return "hide \(app(id))"
        case .quit(let id): return "quit \(app(id))"
        case .revealInFinder(let id, _): return "reveal \(app(id)) in Finder"
        // Terminal only: the host, or the file's name; never the whole URL or path.
        case .openURL(let u): return "open a web page on \(URL(string: u)?.host() ?? "?")"
        case .openFile(let p): return "open \(RingModel.truncate((p as NSString).lastPathComponent, 32))"
        // Never the text or its label.
        case .copyClip: return "copy a clipboard item"
        // docs/19 D3: never the file's name or path.
        case .openRecent: return "open a recent file"
        case .appCommand: return "run a menu command"
        // Terminal only (as raise names its window): the app, never the window's title.
        case .snapWindow(let id, _, let to): return "snap a window of \(app(id)) to \(to.title.lowercased())"
        // docs/19 §9: the count only, never an item.
        case .openSet(let items): return "open a set (\(items.count) items)"
        // docs/19 §9: where it goes, never the file's path or name.
        case .screenshotArea(let to): return "screenshot (\(to.rawValue))"
        // docs/19 §9: the verb's words, never the app's name.
        case .back(let k): return k.words
        case .shelf: return "open the shelf"
        }
    }

    /// docs/19 §9: back to the previous app, unhide the last hide, reopen the last quit; on Main, at once. The log gets the
    /// pick record, then `back` with codes only (never a bundle id, name or path); the terminal the verb's words and the
    /// result. SPEC NOTE: a relaunch macOS reports failed later logs a second `back` record, result `failed`.
    func fireBack(_ a: Action, rec: [String: Any], where_: String) {
        guard case .back(let kind) = a else { return }
        let label = name(for: a)
        let result = ActionExecutor.back(a, dry: dry) { [weak self] in
            guard let self, !self.finished else { return }
            self.log.log(BackRun.record(kind, .failed))
            print("  ✕ \(label): failed")
        }
        var r = rec
        r["executed"] = result != nil
        r["request"] = result?.rawValue ?? "not_executed"
        log.log(r)
        guard let result else { print("  DRY pick: \(label) (\(where_)) — nothing done"); return }
        log.log(BackRun.record(kind, result))
        switch result {
        case .done: objectRequested += 1
        case .refused: objectRefused += 1
        case .failed: objectOther += 1
        case .nothing: break
        }
        print("  ▶ \(label): \(result.rawValue)  (\(where_))")
    }

    /// docs/19 §9: screenshot an area. The ring is closed and the pointer released (Effect order) before this runs; the
    /// selector starts Screenshot.startDelay later, off Main. The log gets the pick record, then `screenshot` with codes
    /// only (never the path, the name or a pixel); the terminal says "screenshot (clipboard|file)" and the result.
    func fireShot(_ a: Action, rec: [String: Any], where_: String) {
        guard case .screenshotArea(let to) = a else { return }
        let label = name(for: a)
        let outcome = ActionExecutor.screenshot(a, dry: dry) { [weak self] result in
            guard let self, !self.finished else { return }
            self.updateArming()                // the capture ended: the ring is back at once
            self.log.log(Screenshot.record(to, result))
            // Shown while macOS refuses the permission; a later pick that passes the check hides it (busy says nothing).
            if result != .busy { self.statusItem?.setScreenshotProblem(result == .notDone ? Screenshot.permissionLine : nil) }
            print("  ▶ \(label): \(result.rawValue)")
        }
        var r = rec
        r["executed"] = outcome != .notExecuted
        r["request"] = outcome.name
        log.log(r)
        if outcome == .requested {
            objectRequested += 1
            updateArming()                     // from the pick on, not from the next poll (the crosshair starts in 0.3 s)
            print("  ▶ \(label)  (\(where_))")
        } else {
            print("  DRY pick: \(label) (\(where_)) — nothing done")
        }
    }

    /// docs/19 §9: open a set. The log carries counts only (the pick record, then `open_set` with items and opened); the
    /// terminal names the count, and an item's failure prints fixed words (macOS's error text can name the file or URL).
    func fireSet(_ a: Action, rec: [String: Any], where_: String) {
        guard case .openSet(let items) = a else { return }
        let label = name(for: a)
        let outcome = ActionExecutor.openSet(a, dry: dry, live: { [weak self] in self?.finished == false }, onError: { [weak self] in
            print("  an item of the set failed to open")
            self?.log.log(["type": "pick_error", "verb": Pick.verbName(a)])
        }) { [weak self] opened in
            guard let self, !self.finished else { return }
            self.log.log(ActionExecutor.setRecord(items: items.count, opened: opened))
            print("  ▶ \(label): \(opened) opened")
        }
        var r = rec
        r["executed"] = outcome != .notExecuted
        r["request"] = outcome.name
        log.log(r)
        switch outcome {
        case .requested:
            objectRequested += 1
            print("  ▶ \(label)  (\(where_))")
        case .refused(let why):
            objectRefused += 1
            print("  ✕ refused: \(label): \(why)")
        default: print("  DRY pick: \(label) (\(where_)) — nothing done")
        }
    }

    /// docs/19 §2 (C5): Tacquin copies, the owner presses ⌘V. The HUD is already hidden (Effect order). The log and the
    /// terminal get the outcome only: never the text or its label. ClipCapture logs `clip_copy` with whether it wrote.
    /// SPEC NOTE: §2's "Copied · ⌘V" afterimage on the hub is not drawn (the panel hides at once and draws no afterimage
    /// for any verb); the terminal line says it instead.
    func fireCopy(_ a: Action, rec: [String: Any], where_: String) {
        let outcome = ActionExecutor.copyClip(a, dry: dry) { [clips] id in
            clips?.copy(id) { copied in
                DispatchQueue.main.async { MainActor.assumeIsolated { RunMode.current?.copyDone(copied, where_: where_) } }
            }
        }
        var r = rec
        r["executed"] = outcome != .notExecuted
        r["request"] = outcome.name
        log.log(r)
        if outcome == .notExecuted { print("  DRY pick: \(name(for: a)) (\(where_)) — nothing done") }
    }

    func copyDone(_ copied: Bool, where_: String) {
        guard !finished else { return }
        print(copied ? "  ▶ Copied · ⌘V  (\(where_))"
                     : "  ✕ that clipboard item is gone (expired, cleared or history switched off): nothing copied")
    }

    /// docs/18 M5: open a URL or a file. The log carries the verb and the outcome only (no URL, path or host).
    /// docs/19 D3: a recent file's failure and refusal print fixed words only (macOS's error text can name the file).
    func fireOpen(_ a: Action, pick: Pick?, rec: [String: Any], where_: String) {
        let label = name(for: a)
        var isRecent = false
        if case .openRecent = a { isRecent = true }
        let t0 = MachClock.now()
        let outcome = ActionExecutor.open(a, dry: dry, recent: { [recent] in recent?.path($0) }) { [weak self] err in
            print("  \(label) failed\(isRecent ? "" : ": \(err)")")
            self?.log.log(["type": "pick_error", "verb": Pick.verbName(a)])
        }
        var r = rec
        r["executed"] = outcome != .notExecuted
        r["request"] = outcome.name
        r["call_ms"] = (MachClock.now() - t0) * 1000
        log.log(r)
        switch outcome {
        case .requested:
            objectRequested += 1
            print("  ▶ \(label)  (\(where_))")
        case .refused(let why):
            objectRefused += 1
            print("  ✕ refused: \(label)\(isRecent ? " (gone, or not a document)" : ": \(why)")")
        case .notExecuted:
            print("  DRY pick: \(label) (\(where_)) — nothing done")
        case .declinedByApp, .raisedNotActivated, .windowGone, .axError:
            objectOther += 1
        }
    }

    /// Slice 5: raise window, hide, quit, reveal. The log carries the verb and the outcome only (13 §9: no app name,
    /// bundle id or title, and no refusal text, which names the app); the terminal line names the app.
    func fireObjectVerb(_ a: Action, pick: Pick?, rec: [String: Any], where_: String) {
        let label = name(for: a)
        let t0 = MachClock.now()
        ActionExecutor.perform(a, dry: dry, axQueue: resolveQueue) { [weak self] outcome in
            guard let self, !self.finished else { return }
            var r = rec
            r["executed"] = outcome != .notExecuted
            r["request"] = outcome.name
            r["call_ms"] = (MachClock.now() - t0) * 1000
            if let p = pick {
                r["down_to_request_ms"] = (t0 - p.eventTime) * 1000
                r["open_to_request_ms"] = (t0 - p.openedAt) * 1000
            }
            if case .axError(let e) = outcome { r["ax_error"] = Int(e) }
            self.log.log(r)
            if case .snapWindow(_, _, let to) = a { self.log.log(ActionExecutor.snapRecord(to, outcome)) }
            let ms = pick.map { String(format: "click→request %.1f ms, tap→request %.0f ms", (t0 - $0.eventTime) * 1000, (t0 - $0.openedAt) * 1000) } ?? ""
            switch outcome {
            case .requested:
                self.objectRequested += 1
                print("  ▶ \(label.uppercased(with: nil).prefix(1))\(label.dropFirst())  (\(where_); \(ms))")
            case .declinedByApp:
                self.objectDeclined += 1
                print("  ✕ \(label): the app declined (it may be showing a dialog)  (\(where_))")
            case .raisedNotActivated:
                self.objectOther += 1
                print("  ▶ \(label): raised, but activation was refused (R17)  (\(where_))")
            case .refused(let why):
                self.objectRefused += 1
                print("  ✕ refused: \(label): \(why)")
            case .windowGone:
                self.objectOther += 1
                print("  ✕ \(label): that window is gone (or no longer unique): nothing done")
            case .axError(let e):
                self.objectOther += 1
                print("  ✕ \(label): Accessibility error \(e): nothing more done")
            case .notExecuted:
                print("  DRY pick: \(label) (\(where_)) — nothing done")
            }
        }
    }

    // MARK: Object resolution (slice 5, 12 §2)

    /// Open-time resolution (`commit` nil) or a commit's re-resolve. On the Resolve queue, at the frozen point, with
    /// the reducer's own deadline; the answer goes back to Main tagged with the generation (and commit id).
    func resolveObject(generation g: UInt64, commit: Int?) {
        guard let h = state.hud, h.generation == g else { return }
        let timing = state.config.timing
        let deadline = commit == nil ? h.openedAt + timing.resolveDeadline : (h.pending?.deadline ?? MachClock.now() + timing.resolveDeadline)
        let point = openPoint?.generation == g ? openPoint?.point : nil
        let t0 = MachClock.now()
        resolveQueue.async {
            let o = AXResolver.resolveNow(at: point, deadline: deadline)
            let ms = (MachClock.now() - t0) * 1000
            DispatchQueue.main.async { MainActor.assumeIsolated { RunMode.current?.resolved(g, commit, o, ms: ms) } }
        }
    }

    func resolved(_ g: UInt64, _ commit: Int?, _ o: ObjectSnapshot, ms: Double) {
        guard !finished else { return }
        let timedOut = o.unreadableReason == .timeout
        if commit == nil {
            resolves += 1
            resolveMS.append(ms / 1000)
            if timedOut { resolveTimeouts += 1 }
            if let h = state.hud, h.generation == g, h.resolution != .resolving { resolveLate += 1 }
        } else {
            reResolves += 1
            if timedOut { reResolveTimeouts += 1 }
        }
        // 13 §9: the noun, where it came from, and counts. No app name, bundle id or title.
        log.log(["type": commit == nil ? "resolve" : "re_resolve", "generation": Int(g), "noun": o.noun.rawValue,
                 "source": o.source?.rawValue ?? NSNull(), "reason": o.unreadableReason?.rawValue ?? NSNull(),
                 "windows": o.windows.count, "window_total": o.windowTotal, "ms": ms])
        if commit == nil {
            let what: String
            switch o.noun {
            case .unreadable: what = "unreadable (\(o.unreadableReason?.rawValue ?? "?"))"
            case .empty: what = o.source == .dockBackground ? "empty (Dock)" : "empty (desktop)"
            case .app, .window:
                what = "\(o.noun.rawValue) of \(o.app?.name ?? "?")\(o.source == .dockItem ? " (Dock icon)" : ""), "
                    + "\(o.windowTotal) window\(o.windowTotal == 1 ? "" : "s")"
            }
            print(String(format: "  object: %@  (%.0f ms)", what, ms))
        }
        if commit != nil {                             // 12 §8: a key pressed while the pick waited wins; the gate is open while one waits
            input.keyCheck()
            guard gate.isOpen(generation: g) else { return }
        }
        let e: ShellEvent = commit.map { .reResolved(generation: g, commit: $0, o) } ?? .objectResolved(generation: g, o)
        reduce(e, now: MachClock.now())
    }

    /// An app came to the front: was it the one just picked? (R17: does a background process get to activate?)
    func activated(bundleID: String?) {
        guard let c = confirm, let b = bundleID, b == c.bundleID else { return }
        confirm = nil
        confirmedFront += 1
        let ms = (MachClock.now() - c.requestedAt) * 1000
        log.log(["type": "pick_confirmed", "pin": c.pin, "request_to_front_ms": ms])
        print(String(format: "    %@ is in front %.0f ms after the request", c.name, ms))
    }

    func confirmTimeout(_ token: Int, wait: Double) {
        guard let c = confirm, c.token == token else { return }
        confirm = nil
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == c.bundleID {
            confirmedFront += 1
            log.log(["type": "pick_confirmed", "pin": c.pin, "request_to_front_ms": NSNull(), "note": "front at timeout"])
            return
        }
        notConfirmed += 1
        log.log(["type": "pick_not_confirmed", "pin": c.pin, "wait_s": wait])
        print("    \(c.name) did NOT come to the front within \(Int(wait)) s (R17: activation refused? see app/README.md)")
    }

    func execute(_ e: Effect) {
        if EffectPolicy.drops(e, flags: flags, dry: dry) {
            // A dropped cap timer still re-acknowledges (13 §5 row 2 counts from Main's last acknowledgement).
            if let at = EffectPolicy.reAckTime(e, timing: state.config.timing, flags: flags), let g = state.hud?.generation {
                gate.acknowledge(generation: g, at: at)
            }
            return
        }
        switch e {
        case .showHUD(let p):
            dropRing?.close("ring")                // a drop's last words may still be up
            panel.show(p)
            panel.render(state)
            if permissionWindow.isVisible {        // 200 pt: the dots' outer edge, grown (HUD Ink.R)
                permissionWindow.ringOpened(over: NSRect(x: p.centre.x - 200, y: p.centre.y - 200, width: 400, height: 400))
            }
        case .freezePointer:
            // Never freeze for a gate that is no longer open (the watchdog or a key already closed it).
            guard let g = state.hud?.generation, gate.isOpen(generation: g) else {
                log.log(["type": "freeze_skipped", "reason": "gate_closed"])
                return
            }
            PointerFreeze.freeze()             // D13: also hides the system cursor (CursorVisibility)
            // The point the Input thread holds the cursor at, so drift reads 0 px when the hold works.
            freezeAt = PointerFreeze.frozenAt ?? PointerFreeze.cursorCG()
            movesAtFreeze = input.movesDropped.load(ordering: .relaxed)
            scrollsAtFreeze = input.scrollsDropped.load(ordering: .relaxed)
            cursorNotice()
        case .ackOpen(let g):
            if gate.acknowledge(generation: g, at: MachClock.now()) {
                input.setListening(true)       // S7 F1: key presses are counted and scroll is read only while the HUD is open
            }
        case .resolve(let g):
            resolveObject(generation: g, commit: nil)
            if axCheck { axSeeThrough(generation: g) }
        case .reResolve(let g, let c):
            resolveObject(generation: g, commit: c)
        case .fetchCards:
            break                              // slice 7
        case .startTimer(let id, let deadline):
            if let at = EffectPolicy.reAckTime(e, timing: state.config.timing, flags: flags), let g = state.hud?.generation {
                gate.acknowledge(generation: g, at: at)
            }
            schedule(id, deadline)
        case .stopTimer(let id):
            timers[id]?.cancel()
            timers[id] = nil
        case .strokeTick(let deadline):
            strokeTimer?.cancel()
            let t = DispatchSource.makeTimerSource(queue: .main)
            t.schedule(deadline: MachClock.dispatchTime(deadline), leeway: .milliseconds(1))
            t.setEventHandler { MainActor.assumeIsolated { RunMode.current?.reduce(.strokeTick, now: MachClock.now()) } }
            t.activate()
            strokeTimer = t
        case .render:
            panel.render(state)
        case .pulseHub:
            panel.pulse()
        case .closeGate:
            gate.close()
            input.setListening(false)
        case .releasePointer:
            let mine = PointerFreeze.release()
            let held = input.movesDropped.load(ordering: .relaxed) - movesAtFreeze   // codes only: a count
            let scrolls = input.scrollsDropped.load(ordering: .relaxed) - scrollsAtFreeze   // wheel slice 3a: a count
            if let a = freezeAt {
                if mine, let b = PointerFreeze.cursorCG() {
                    let d = ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot()
                    drifts.append(Double(d))
                    log.log(["type": "pointer_drift", "px": Double(d), "moves_dropped": held, "scrolls_dropped": scrolls])
                } else {
                    log.log(["type": "pointer_drift", "px": NSNull(), "note": "released by the Input thread first",
                             "moves_dropped": held, "scrolls_dropped": scrolls])
                }
            }
            freezeAt = nil
        case .hideHUD(let reason, _):
            panel.hide()
            if permissionWindow.isVisible {
                permissionWindow.ringClosed()
                DispatchQueue.main.async { [self] in if state.hud == nil, !finished, permissionWindow.isVisible { refreshSetup() } }   // "That's it", after the pick has run
            }
            lastPad = nil
            // Key privacy: a key close is logged with its reason only, never its time.
            log.log(["type": "close", "reason": RunMode.reasonName(reason)])
            print("  closed: \(RunMode.reasonName(reason))")
            tally.closed(reason)
        case .fire:
            break                              // handled by fire(_:pick:) in reduce
        case .permissionNeeded:
            refreshSetup()                     // already up (grantsChanged): changes nothing then
        }
    }

    func schedule(_ id: TimerID, _ deadline: Double) {
        timers[id]?.cancel()
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: MachClock.dispatchTime(deadline), leeway: .milliseconds(1))
        t.setEventHandler { MainActor.assumeIsolated { RunMode.current?.timerFired(id) } }
        t.activate()
        timers[id] = t
    }

    func timerFired(_ id: TimerID) {
        timers[id]?.cancel()
        timers[id] = nil
        reduce(.timerFired(id), now: MachClock.now())
    }

    static func reasonName(_ r: CloseReason) -> String {
        switch r {
        case .fired: return "fired"
        case .threeFingerTap: return "threeFingerTap"
        case .escape: return "escape"
        case .otherKey: return "otherKey"
        case .scroll: return "scroll"
        case .system(let c): return "system.\(c.rawValue)"
        case .idle: return "idle"
        case .maxOpenWithoutInput: return "maxOpenWithoutInput"
        case .gateForced(let g): return "gateForced.\(g.rawValue)"
        case .accessibilityRevoked: return "accessibilityRevoked"
        }
    }

    // MARK: S7 F6 hook: does Accessibility see through the panel? (docs/16 §7 change 2)

    /// With the ring on screen, hit-test at the cursor on the Resolve queue (never on Main), 150 ms timeout, and
    /// record the pid it returns. Read-only: copies one element and its pid; sets nothing, activates nothing.
    func axSeeThrough(generation g: UInt64) {
        guard let p = PointerFreeze.cursorCG() else { return }
        let own = getpid()
        resolveQueue.async {
            let sys = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(sys, 0.150)
            var el: AXUIElement?
            let err = AXUIElementCopyElementAtPosition(sys, Float(p.x), Float(p.y), &el)
            var pid: pid_t = 0
            if err == .success, let el { _ = AXUIElementGetPid(el, &pid) }
            let ok = err == .success
            let code = err.rawValue
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let m = RunMode.current else { return }
                    if !ok { m.axFailed += 1 } else if pid == own { m.axOwn += 1 } else { m.axOther += 1 }
                    if ok { m.axPids[pid, default: 0] += 1 }
                    m.log.log(["type": "ax_check", "generation": Int(g), "ax_error": Int(code), "pid": Int(pid),
                               "own_panel": ok && pid == own])
                    print("  AX check: \(ok ? "pid \(pid)\(pid == own ? " = OWN PANEL (not see-through)" : "")" : "AX error \(code)")")
                }
            }
        }
    }

    // MARK: Finish

    func finish(_ why: String, code: Int32) -> Never {
        if !finished {
            finished = true
            engine.armed.store(false, ordering: .releasing)
            Safety.restoreAll()                // taps off, gate closed, pointer re-associated, terminal restored
            panel?.hide()
            dropRing?.stop()
            for t in timers.values { t.cancel() }
            pollTimer?.invalidate()
            input?.stop()
            engine.stop()
            report(why)
            log.close()
        }
        exit(code)
    }

    func report(_ why: String) {
        let c = CanarySummary(clicks: clicks, lifts: lifts, gateOpenTimes: gateOpens)
        let p99 = input?.callbackTimes.quantile(0.99)
        let td = input?.tapDisabledCount.load(ordering: .relaxed) ?? 0
        let passed = input?.passedDownsWhileOpen.load(ordering: .relaxed) ?? 0
        func ms(_ v: Double?) -> Any { v.map { $0 * 1000 } ?? NSNull() }
        var d: [String: Any] = [
            "type": "summary", "ended_by": why, "opens": tally.opens, "fires_dropped": droppedFires,
            "swallowed_downs": input?.swallowedDowns.load(ordering: .relaxed) ?? 0,
            "swallowed_events": input?.swallowedEvents.load(ordering: .relaxed) ?? 0,
            "downs_passed_while_open": passed, "tap_disabled": td,
            "listen_closes": input?.listenCloses.load(ordering: .relaxed) ?? 0,
            "scrolls_dropped": input?.scrollsDropped.load(ordering: .relaxed) ?? 0,
            "watchdog_closes": input?.watchdogCloses.load(ordering: .relaxed) ?? 0,
            "pointer_backstop_releases": input?.backstopReleases.load(ordering: .relaxed) ?? 0,
            "tap_callback_p99_ms": ms(p99), "left_downs": c.swallowedLeftDowns, "presses": c.presses,
            "tap_clicks": c.tapClicks, "no_contact": c.noContact, "ambiguous": c.ambiguous, "ineligible": c.ineligible,
            "tap_click_share": c.tapClickShare.map { $0 as Any } ?? NSNull(),
            "shortest_no_click_touch_ms": ms(c.shortestNoClickTouch),
            "frame_gap_p95_ms": ms(c.p95FrameGap), "frame_gap_max_ms": ms(c.maxFrameGap),
            "pointer_drift_max_px": drifts.max().map { $0 as Any } ?? NSNull(), "pointer_drift_samples": drifts.count,
            "move_tap": input?.hasMoveTap ?? false, "moves_dropped": input?.movesDropped.load(ordering: .relaxed) ?? 0,
            "warp_failures": input?.warpFailures.load(ordering: .relaxed) ?? 0,
            "move_callback_p99_ms": ms(input?.moveCallbackTimes.quantile(0.99)),
            "picks": picks, "requests": requested, "confirmed_front": confirmedFront, "not_confirmed": notConfirmed,
            "open_to_request_median_ms": ms(Percentile.of(openToRequest, 0.5)), "down_to_request_median_ms": ms(Percentile.of(downToRequest, 0.5)),
            "dry": dry,
            "cursor_hide": CursorVisibility.ledger.mode.rawValue, "cursor_hides": CursorVisibility.ledger.hides,
            "cursor_shows": CursorVisibility.ledger.shows, "cursor_hide_failures": CursorVisibility.ledger.failures,
            "resolves": resolves, "resolve_timeouts": resolveTimeouts, "resolve_late": resolveLate,
            "resolve_median_ms": ms(Percentile.of(resolveMS, 0.5)), "re_resolves": reResolves,
            "re_resolve_timeouts": reResolveTimeouts, "object_requested": objectRequested, "object_refused": objectRefused,
            "object_declined": objectDeclined, "object_other": objectOther,
            "fire_ring_dropped": Int(engine.fires.dropped.load(ordering: .relaxed)),
            "lift_ring_dropped": Int(engine.lifts.dropped.load(ordering: .relaxed)),
        ]
        d.merge(tally.fields(now: MachClock.now())) { a, _ in a }
        if axCheck {
            d["ax_check"] = ["see_through": axOther, "own_panel": axOwn, "errors": axFailed,
                             "pids": axPids.map { ["pid": Int($0.key), "count": $0.value] }]
        }
        log.log(d)
        let cursor = CursorVisibility.ledger
        func f(_ v: Double?, _ unit: String = " ms") -> String { v.map { String(format: "%.1f", $0 * 1000) + unit } ?? "n/a" }
        print("""

            tacquin run ended (\(why)). Summary (pass numbers: docs/15 §2 row 2):
              \(tally.line(now: MachClock.now())) (D11 metrics; 15 §6 test 15)
              swallowed left downs \(c.swallowedLeftDowns): \(c.presses) press, \(c.tapClicks) tap-click, \
            \(c.noContact) no contact, \(c.ambiguous) ambiguous, \(c.ineligible) ineligible
              downs passed while open: \(passed) (want 0); tap disables: \(td) (want 0); canary leaks: read `m0 canary`
              pointer drift max: \(drifts.max().map { String(format: "%.1f px", $0) } ?? "n/a") over \(drifts.count) opens (want 0); \
            moves held \(input?.movesDropped.load(ordering: .relaxed) ?? 0), warp failures \(input?.warpFailures.load(ordering: .relaxed) ?? 0) \
            (want 0)\(input?.hasMoveTap == true ? "" : "; move tap MISSING")
              cursor: \(RunMode.cursorModeText(cursor.mode)); hidden \(cursor.hides) times, shown \(cursor.shows) (want equal)
              click-to-frame gap p95: \(f(c.p95FrameGap)) (want <= 20 ms); tap callback p99: \(f(p99)) (budget 0.5 ms)
              R16: tap-click share \(c.tapClickShare.map { String(format: "%.0f%%", $0 * 100) } ?? "n/a"); \
            shortest touch with no click: \(f(c.shortestNoClickTouch))
              picks \(picks)\(dry ? " (dry: none executed)" : ""); app requests \(requested); in front after the request \(confirmedFront), \
            not in front \(notConfirmed); median tap→request \(f(Percentile.of(openToRequest, 0.5))) (docs/15 §6 test 1: want <= 500 ms)
              resolves \(resolves), timeouts \(resolveTimeouts + resolveLate) (12 §10: more than 1 in 50 revisits step 3), median \
            \(f(Percentile.of(resolveMS, 0.5))); re-resolves \(reResolves), timeouts \(reResolveTimeouts)
              object verbs: \(objectRequested) requested, \(objectDeclined) declined by the app, \(objectRefused) refused by the guard, \
            \(objectOther) other\(dry ? " (dry: none executed)" : "")
            \(axCheck ? "  AX see-through: \(axOther) other pid, \(axOwn) own panel, \(axFailed) errors (want 50 of 50 other)\n" : "")\
              log: \(log.url.path)
            """)
    }
}

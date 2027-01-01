// `tacquin check` — READ-ONLY. Opens the framework with dlopen, resolves symbols, lists devices WITHOUT starting
// them, and reads permission and Secure Event Input state, and the Dock pins (one preference read plus LaunchServices
// lookups). Installs no tap, freezes nothing, opens no window, activates nothing (allowed to agents, like
// `m0 probe --no-touch`, design notes).
import AppKit
import ApplicationServices
import Carbon
import CoreGraphics
import Foundation
import InputCore
import Platform
import ShellCore

enum CheckMode {
    static func run() -> Never {
        print("tacquin check (read-only)")
        var external = true                      // devices unknown: a Bluetooth trackpad may be connected
        let (result, statuses) = MTLoader.load()
        print("MultitouchSupport (dlopen, not linked): \(MTLoader.path)")
        for s in statuses { print("  \(s.found ? "ok     " : "MISSING") \(s.name)\(s.required ? "" : " (optional)")") }
        switch result {
        case .failure(let f):
            print("  FAILED: \(f)")
        case .success(let syms):
            let (_, devs) = listDevices(syms)
            external = devs.contains { $0.builtIn != true }
            print("devices (listed, not started): \(devs.count)")
            for d in devs {
                print(String(format: "  #%d  %.2f x %.2f mm  built-in: %@", d.index, d.widthMM, d.heightMM,
                             d.builtIn.map { $0 ? "yes" : "no" } ?? "unknown"))
            }
        }
        let grants = Permissions.read()          // slice 8: the one place the grant is read (never prompts)
        print("Accessibility (AXIsProcessTrusted, this terminal): \(grants.accessibility ? "granted" : "NOT granted")")
        // Slice 5 (12 §1, S7 F6 change 3): window ids for N ▸ come from this private symbol, by dlsym only.
        print("_AXUIElementGetWindow (dlsym, not linked): \(AXSymbols.hasGetWindow ? "found" : "NOT found: N ▸ falls back to title + frame")")
        // D13: `run` hides the cursor through this private call (resolved here, never called by check).
        print("CGSSetConnectionProperty (dlsym, not linked): \(CursorVisibility.symbolsPresent() ? "found: run can hide the cursor" : "NOT found: run keeps the cursor visible")")
        print("Secure Event Input now: \(IsSecureEventInputEnabled() ? "ON (run would stay disarmed)" : "off")")
        CFPreferencesAppSynchronize("com.apple.AppleMultitouchTrackpad" as CFString)
        let ttc = (CFPreferencesCopyAppValue("Clicking" as CFString, "com.apple.AppleMultitouchTrackpad" as CFString)
            as? NSNumber)?.intValue
        print("Tap to click: \(ttc.map { $0 != 0 ? "on" : "off" } ?? "unknown")")
        let conflicts = TrackpadSettings.conflicts(external: external)
        print("Trackpad settings that compete with the three-finger tap: \(conflicts.isEmpty ? "none found" : "\(conflicts.count)")")
        for c in conflicts { print("  CHANGE  \(c.sentence)") }
        #if DEBUG
        print("build: debug (the --debug-* flags of `run` are available)")
        #else
        print("build: release (no debug flags)")
        #endif
        print(MainActor.assumeIsolated { DockPins.describe(DockPins.read().0) })
        print("logs go to: \(LogWriter.directory.path)")
        exit(0)
    }

    /// `tacquin check menu <path>` (docs/18 M6): the verdict Tacquin would give this file, with the same checks
    /// (MenuStore.load). READ-ONLY: it reads this one file and nothing else; it writes nothing (no last good copy),
    /// starts nothing and never looks at Tacquin's folder unless `path` is in it.
    static func menu(_ path: String) -> Never {
        print("tacquin check menu (read-only: reads this one file and the recent-files probe marker, writes nothing, starts nothing): \(path)")
        switch MenuStore.load(path, recent: RecentFiles.probePassed()) {   // docs/19 D3: the app's own gate (read-only)
        case .failure(let p):
            print("INVALID: \(p.text)")
            if case .rejected(let reasons) = p { for r in reasons { print("  - \(r)") } }
            print("Tacquin would keep the menu it has (at launch: menu.lastgood.json if valid, else the built-in menu).")
            exit(1)
        case .success(let (menu, bytes)):
            // docs/19 P2: schema 1 or 2, per menu and per app row (MenuStore.report, selftested).
            for line in MenuStore.report(menu, bytes: bytes.count) { print(line) }
            exit(0)
        }
    }

    /// `tacquin check first-run` (docs/19 §6): the real setup window, built and never shown, walked through invented states with a list
    /// in place of macOS: it reads no permission or setting, asks for none, writes no preference and opens nothing. `render`: also draws
    /// every step to PNGs in that folder, light and dark. Exit 1 on any FAILED.
    @MainActor
    static func firstRun(render: String? = nil) -> Never {
        print("tacquin check first-run (builds the setup window, never shows it)")
        // As a launch does it, before there is an NSApplication: a crash here is a crash of every launch (2026-12-29). Nothing is started.
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("tacquin-first-run-\(getpid())", isDirectory: true)
        do { _ = RunMode(flags: DebugFlags(), dry: true, axCheck: false, keepCursor: true, installed: true, log: try LogWriter(command: "check", directory: temp)) } catch {
            print("FAILED no temporary log: \(error)")
            exit(1)
        }
        try? FileManager.default.removeItem(at: temp)
        NSApplication.shared.setActivationPolicy(.prohibited)
        var failed = false
        func check(_ ok: Bool, _ what: String) {
            failed = failed || !ok
            print("\(ok ? "ok" : "FAILED") \(what)")
        }
        /// Settings in memory: this check writes no preference.
        final class Memory: UserDefaults {
            var kept: [String: Any] = [:]
            override func object(forKey key: String) -> Any? { kept[key] }
            override func bool(forKey key: String) -> Bool { kept[key] as? Bool ?? false }
            override func set(_ value: Bool, forKey key: String) { kept[key] = value }
        }
        /// "Adapt to the open app" at a launch with these settings, and at the next one, with setup done in between.
        func adapts(_ kept: [String: Any]) -> [Bool] {
            let d = Memory()
            d.kept = kept
            let first = StatusItem.adaptiveAtLaunch(d)
            d.kept[RunMode.setupKey] = true
            return [first, StatusItem.adaptiveAtLaunch(d)]
        }
        check(adapts([:]) == [false, false], "a new Mac: Adapt to the open app is off, and stays off once set up")
        check(adapts([RunMode.setupKey: true]) == [true, true], "set up with 1.0.0 and never switched: stays on")
        check([true, false].allSatisfy { on in [true, false].allSatisfy { adapts([StatusItem.adaptiveKey: on, RunMode.setupKey: $0]) == [on, on] } }, "switched by hand: kept")
        func all<T: NSView>(_ v: NSView?, _ type: T.Type) -> [T] { (v?.subviews ?? []).flatMap { ($0 as? T).map { [$0] } ?? all($0, type) } }
        let app = "/Applications/Tacquin.app"

        /// One window with its invented Mac.
        @MainActor final class Rig {
            var acts: [SetupAct] = [], drags = 0, missing = Permission.allCases, conflicts: [GestureConflict] = [], first = true, now = 0.0, refused: Permission?
            private(set) var setup: PermissionWindow!
            init(_ path: String?) {
                setup = PermissionWindow(appPath: path, missing: { [unowned self] in missing }, dragged: { [unowned self] in drags += 1 }) { [unowned self] in acts.append($0) }
            }
            @discardableResult func poll() -> NSWindow? {
                now += 1
                return setup.build(SetupNow(first: first, missing: missing, conflicts: conflicts, refused: refused, now: now))
            }
            var buttons: [NSButton] { subviews(setup.window?.contentView).compactMap { $0 as? NSButton } }
            func subviews(_ v: NSView?) -> [NSView] { (v?.subviews ?? []).flatMap { [$0] + subviews($0) } }
            func press(_ title: String) { if let b = buttons.first(where: { $0.title == title }) { NSApp.sendAction(b.action!, to: b.target, from: b) } }
        }

        let r = Rig(app)
        r.conflicts = GestureConflict.allCases
        var heights: Set<CGFloat> = [], sound = true
        /// What must hold on every screen.
        func look() {
            guard let w = r.setup.window, let s = r.setup.shown, let v = w.contentView else { sound = false; return }
            v.layoutSubtreeIfNeeded()
            let labels = all(v, NSTextField.self).filter { $0.superview is NSStackView }, buttons = r.buttons.sorted { $0.tag < $1.tag }
            let said = [s.title, s.text] + [s.note].compactMap { $0 }, wanted = [s.main, s.second].compactMap { $0 }
            let parts = labels as [NSView] + buttons + all(v, SetupPicture.self) + all(v, SetupDots.self)
            let wrong = [
                ("words", labels.map(\.stringValue) == said && buttons.map(\.title) == wanted.map(\.title)),
                ("cut off", parts.allSatisfy { v.bounds.contains($0.convert($0.bounds, to: v)) && $0.frame.height >= $0.intrinsicContentSize.height - 1 } && w.frame.width == 480),
                ("dead button", buttons.allSatisfy { $0.isEnabled && $0.target === r.setup && $0.acceptsFirstMouse(for: nil) }),
                ("VoiceOver", buttons.allSatisfy { $0.accessibilityLabel() == $0.title && $0.accessibilityHelp() == ($0.tag == 0 ? s.main : s.second)?.help }
                    && all(v, SetupPicture.self).first?.accessibilityLabel()?.isEmpty == false),
                ("Return", buttons.allSatisfy { ($0.keyEquivalent == "\r") == ($0.tag == 0) } && (buttons.isEmpty || w.initialFirstResponder === buttons.first)),
                ("window", w.styleMask.contains(.closable) == s.closable && w.level == (s.floats ? .floating : .normal) && w.collectionBehavior.contains(.canJoinAllSpaces) == s.floats && w.styleMask.contains(.nonactivatingPanel)),
            ].filter { !$0.1 }.map(\.0)
            let ok = wrong.isEmpty
            if !ok { print("FAILED on \"\(s.title)\": \(wrong.joined(separator: ", "))") }
            sound = sound && ok
            heights.insert(w.frame.height)
        }
        r.poll()
        let w = r.setup.window!, before = w.contentView
        r.poll()
        check(w.contentView === before, "nothing changed: not redrawn")
        check(w.title == "Tacquin needs permission" && !w.styleMask.contains(.closable), "titled for the permission, and not closable while one is missing")
        look()
        for _ in 0..<5 { r.poll() }
        check(r.acts.isEmpty, "appearing and five polls: macOS is asked for nothing, nothing opens")
        r.press("Open Settings")
        check(r.acts == [.ask(.accessibility), .open(Permission.accessibility.settingsURL)], "Open Settings: asks macOS for Accessibility once, then opens its pane")
        look()
        let side = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
        check(side.map { w.frame.minX == $0.minX + 16 } ?? true, "and the window waits at the left edge of the screen, above System Settings")
        let picture = all(w.contentView, SetupPicture.self).first
        check((picture?.dragItem()?.item as? NSURL)?.path == app && picture?.acceptsFirstMouse(for: nil) == true && picture?.mouseDownCanMoveWindow == false,
              "still off: Tacquin.app itself can be dragged, at the first press")
        check(SetupPicture.offers(.outsideApplication) == .copy && SetupPicture.offers(.withinApplication) == [], "as a copy, and never into Tacquin's own windows")
        for _ in 0..<5 { r.poll() }
        check(r.acts.count == 2, "five more polls: not asked again")
        r.missing = []                                   // given, but no poll has seen it yet
        r.press("Open Settings")
        check(r.acts.dropFirst(2) == [.open(Permission.accessibility.settingsURL)], "given meanwhile: macOS is not asked, only the pane opens")
        r.poll(); look()
        check(r.setup.shown?.step == .permission(.accessibility) && r.setup.shown?.ticked == true, "given: a tick on that step first")
        r.acts = []
        r.poll(); look()
        check(w.title == "Welcome to Tacquin" && r.setup.shown?.step == .conflict(.lookUp), "then on to the trackpad setting by itself, in the same window")
        r.press("Skip")
        look()
        r.press("Skip")
        look()
        check(r.acts.isEmpty && r.setup.shown?.step == .tryIt, "Skip twice: try it")
        w.cancelOperation(nil)
        check(r.acts.isEmpty, "Escape, which leaves the ring, does not close setup")
        w.setFrame(NSRect(x: 100, y: 100, width: w.frame.width, height: w.frame.height), display: false)
        r.setup.ringOpened(over: NSRect(x: 2000, y: 100, width: 400, height: 400))
        let stays = w.alphaValue == 1 && !w.ignoresMouseEvents
        r.setup.ringOpened(over: NSRect(x: 300, y: 100, width: 400, height: 400))
        check(stays && w.alphaValue == 0 && w.ignoresMouseEvents, "a ring beside the window leaves it; one over it puts it out of the way")
        r.setup.ringClosed()
        check(w.alphaValue == 1 && !w.ignoresMouseEvents, "and it is back when the ring closes")
        r.poll(); look()
        check(r.setup.shown?.title == "That\u{2019}s it", "the ring opened: that's it")
        check(r.acts.isEmpty, "none of this counts as dismissed")
        r.press("Done")
        check(r.acts == [.dismiss], "Done: dismissed, once")
        (r.first, r.acts, r.missing) = (false, [], [])
        check(r.poll() == nil, "after that no window is wanted")
        r.missing = [.accessibility]
        r.poll(); look()
        check(r.setup.shown?.title == "Tacquin needs Accessibility again", "taken away later: that step alone")
        r.press("Quit Tacquin")
        check(r.acts == [.quit], "Quit Tacquin quits")
        check(sound, "every screen: its words in order, working buttons with VoiceOver help, Return on the big one, a described picture, nothing cut off")
        check(heights.count == 1 && heights.first! <= 640, "every screen is the same size and fits a small laptop (480 x \(heights.map { Int($0) }))")
        check(!w.isVisible && !w.isKeyWindow && !NSApp.isActive, "never shown, and Tacquin never activated")

        if let render {
            let out = URL(fileURLWithPath: render).standardizedFileURL.resolvingSymlinksInPath().path
            guard !(out + "/").hasPrefix(NSHomeDirectory() + "/Library/") else { print("FAILED --render: not under ~/Library"); exit(1) }
            try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
            // The bare binary has no icon of its own: the repository's, above it.
            var up = (Bundle.main.executableURL ?? URL(fileURLWithPath: "/")).resolvingSymlinksInPath()
            while up.path != "/", NSApp.applicationIconImage.name() != "setup" {
                up.deleteLastPathComponent()
                if let i = NSImage(contentsOf: up.appendingPathComponent("design/icon/AppIcon.icns")) { i.setName("setup"); NSApp.applicationIconImage = i }
            }
            func shot(_ name: String, _ path: String? = "/Applications/Tacquin.app", prepare: (Rig) -> Void) {
                for (mode, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                    let x = Rig(path)
                    x.poll()
                    x.setup.window?.appearance = NSAppearance(named: look)
                    prepare(x)
                    guard let v = x.setup.window?.contentView?.superview, let _ = x.setup.shown else { check(false, "render \(name)"); continue }
                    v.layoutSubtreeIfNeeded()
                    let size = v.bounds.size
                    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { check(false, "render \(name)"); continue }
                    rep.size = size
                    v.cacheDisplay(in: v.bounds, to: rep)
                    let file = URL(fileURLWithPath: out + "/\(name)-\(mode).png")
                    check((try? rep.representation(using: .png, properties: [:])?.write(to: file)) != nil, "render \(name) \(mode)")
                }
            }
            shot("0-move", "/Volumes/Tacquin/Tacquin.app") { _ in }
            shot("1-accessibility") { _ in }
            shot("1-accessibility-drag") { $0.press("Open Settings") }
            shot("1-accessibility-done") { $0.missing = []; $0.poll() }
            func given(_ x: Rig) { x.missing = []; x.poll(); x.poll() }
            func second(_ x: Rig) { x.conflicts = GestureConflict.allCases; given(x) }
            shot("2-look-up", prepare: second)
            shot("2-three-finger-drag") { second($0); $0.press("Skip") }
            shot("3-try-it", prepare: given)
            shot("3-that-is-it") { given($0); $0.setup.ringOpened(over: .zero); $0.poll() }
            func later(_ x: Rig) { given(x); x.press("Done"); x.first = false; x.missing = [.accessibility]; x.poll() }
            shot("4-taken-away", prepare: later)
            shot("4-given-back") { later($0); $0.missing = []; $0.poll() }
            shot("5-refused") { $0.refused = .accessibility; $0.poll() }
            shot("6-terminal", nil) { _ in }
            shot("6-terminal-opened", nil) { $0.press("Open Settings") }
        }
        exit(failed ? 1 : 0)
    }

    /// `tacquin check strokes <folder>` (docs/19 C0): READ-ONLY. Reads the `.jsonl` files directly in that folder
    /// (no subfolders) and prints traces per label, duration and path-length ranges, and every line that does not read
    /// back as a version 1 trace. Exit 1 if any is broken or the folder cannot be listed.
    static func strokes(_ path: String) -> Never {
        print("tacquin check strokes (read-only: reads the .jsonl files in this folder, writes nothing): \(path)")
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: path) else {
            print("INVALID: not a readable folder")
            exit(1)
        }
        let dir = URL(fileURLWithPath: path, isDirectory: true)
        var files: [(name: String, text: String?)] = []
        for name in names.sorted() where name.hasSuffix(".jsonl") {
            let url = dir.appendingPathComponent(name)
            let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            // 16 MB is over three times LogWriter's cap: anything bigger was not written by the recorder.
            guard v?.isRegularFile == true, (v?.fileSize ?? 0) <= 16 << 20 else {
                files.append((name, nil))
                continue
            }
            files.append((name, (try? Data(contentsOf: url)).flatMap { String(data: $0, encoding: .utf8) }))
        }
        let r = StrokeCheck(files: files)
        for line in r.report { print(line) }
        exit(r.broken.isEmpty ? 0 : 1)
    }
}

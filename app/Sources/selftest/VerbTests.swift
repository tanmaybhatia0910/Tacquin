// Slice M5 of docs/18: the plain new verbs. Fixed-app `openApp` (fires `openPin`), `openURL` (http and https only) and
// `openFile` (documents and folders only), `appsChanged`, and the dry rule for every `Action`. Runs after MenuNTests,
// so the M3 trace oracle sees exactly the steps it was taken with.
//
// SAFETY: nothing here opens a URL or a file. `VerbGuard.openableFile` only reads metadata of files this test makes in
// its own temporary folder; `ActionExecutor.open` and `perform` are called with `dry: true` only.
import Foundation
import InputCore
import ObjectModel
import Platform
import ShellCore
import UniformTypeIdentifiers

enum VerbTests {
    @MainActor
    static func run(_ t: Checker) {
        decodeAndValidate(t)
        reducerFires(t)
        everyActionBlockedInDry(t)
        openFileTypeTest(t)
        fixedAppsReadOnly(t)
    }

    static let safari = "com.apple.Safari", notes = "com.apple.Notes"

    static func compiled(_ nodes: [MenuNode]) -> CompiledMenu? { try? CompiledMenu.compile(MenuTree(menu: MenuRing(nodes))).get() }

    /// The node at sector 0 of a two-node root whose other node is Hide.
    static func first(_ a: MenuAction) -> CompiledNode? { compiled([.leaf("x", a), .leaf("b", .hide)])?.ring([]).first }

    // MARK: Decode and validate

    static func decodeAndValidate(_ t: Checker) {
        t.section("M5: the plain verbs decode, encode and validate (docs/18 §2, §3)")
        let json = """
        {"schema":1,"menu":{"nodes":[
          {"id":"a","kind":"leaf","action":{"type":"openApp","app":{"bundleID":"com.apple.Safari"}}},
          {"id":"b","kind":"leaf","action":{"type":"openURL","url":"https://www.apple.com/mac/"}},
          {"id":"c","kind":"leaf","action":{"type":"openFile","path":"/Users/Shared"}},
          {"id":"d","kind":"leaf","action":{"type":"openApp","app":{"bundleID":7}}},
          {"id":"e","kind":"leaf","action":{"type":"openURL"}},
          {"id":"f","kind":"leaf","action":{"type":"openFile","path":["/"]}}
        ]}}
        """
        let tree = try? JSONDecoder().decode(MenuTree.self, from: Data(json.utf8))
        let acts = tree?.menu.nodes.map(\.action)
        t.check(acts == [.openFixedApp(bundleID: safari), .openURL("https://www.apple.com/mac/"), .openFile(path: "/Users/Shared"),
                         .unsupported(type: "openApp"), .unsupported(type: "openURL"), .unsupported(type: "openFile")],
                "bundleID, url and path decode; a wrong type or a missing field decodes as unsupported", "\(String(describing: acts))")
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let back = tree.flatMap { try? enc.encode($0) }.flatMap { try? JSONDecoder().decode(MenuTree.self, from: $0) }
        t.check(back == tree && back != nil, "the new verbs encode and decode back to themselves")

        let enabled: [(String, MenuAction, [LiveRule])] = [
            ("fixed app", .openFixedApp(bundleID: safari), [.appInstalled(safari)]),
            ("fixed app with _ and -", .openFixedApp(bundleID: "org.example.my_app-2"), [.appInstalled("org.example.my_app-2")]),
            ("https URL", .openURL("https://www.apple.com/mac/?a=1#top"), [.always]),
            ("http URL, upper-case scheme", .openURL("HTTP://example.com"), [.always]),
            ("a folder", .openFile(path: "/Users/Shared"), [.always]),
            ("a document with spaces", .openFile(path: "/Users/Shared/My Notes.pdf"), [.always]),
            ("the root folder", .openFile(path: "/"), [.always]),
        ]
        for (name, a, live) in enabled {
            let n = first(a)
            t.check(n?.disabled == nil && n?.action == a && n?.live == live && n?.compareScope == CompareScope.none
                    && n?.reversibility == .reversible, "enabled, plain, scope none: \(name)", n?.disabled ?? "no node")
        }
        let disabled: [(String, MenuAction)] = [
            ("mailto (M7 until ruled)", .openURL("mailto:me@example.com")), ("ftp", .openURL("ftp://example.com")),
            ("file: URL", .openURL("file:///Applications/Safari.app")), ("javascript:", .openURL("javascript:alert(1)")),
            ("a custom app scheme", .openURL("x-apple.systempreferences:com.apple.preference")),
            ("no host", .openURL("https://")), ("no //", .openURL("https:example.com")), ("a space", .openURL("https://exa mple.com")),
            ("a control character", .openURL("https://example.com/\u{7}")), ("not a URL", .openURL("example.com")),
            ("empty bundle id", .openFixedApp(bundleID: "")), ("bundle id with a space", .openFixedApp(bundleID: "com.apple Safari")),
            ("bundle id with a slash", .openFixedApp(bundleID: "../Safari")),
            ("bundle id over 255", .openFixedApp(bundleID: String(repeating: "a", count: 256))),
            ("relative path", .openFile(path: "Documents/a.pdf")), ("..", .openFile(path: "/Users/Shared/../../etc/a.txt")),
            ("a control character in a path", .openFile(path: "/tmp/a\nb.txt")),
        ] + ["app", "command", "terminal", "workflow", "scpt", "scptd", "pkg", "dmg", "sh", "APP", "Command", "py", "webloc",
             "jar", "prefPane", "mobileconfig"].map { ext in (".\(ext) path", .openFile(path: "/Users/Shared/Thing.\(ext)")) }
            + [("an .app path with a trailing slash", .openFile(path: "/Applications/Safari.app/")),
               ("an .app path ending in /.", .openFile(path: "/Applications/Safari.app/."))]
        for (name, a) in disabled {
            let n = first(a)
            t.check(n != nil && n?.disabled != nil && n?.action == nil && n?.live == [.never],
                    "disabled in place: \(name)", n?.disabled ?? "enabled")
        }

        // §3 limits: URL 2048 and path 1024 (UTF-8 bytes); over either, the file is rejected.
        let url2048 = "https://example.com/" + String(repeating: "a", count: 2048 - 20)
        let path1024 = "/" + String(repeating: "a", count: 1023)
        t.check(url2048.utf8.count == 2048 && path1024.utf8.count == 1024 && first(.openURL(url2048))?.disabled == nil
                && first(.openFile(path: path1024))?.disabled == nil, "accepted at the limits: URL 2048, path 1024")
        let overURL = MenuTree(menu: MenuRing([.leaf("x", .openURL(url2048 + "a")), .leaf("b", .hide)]))
        let overPath = MenuTree(menu: MenuRing([.leaf("x", .openFile(path: path1024 + "a")), .leaf("b", .hide)]))
        var rejected = true
        for tr in [overURL, overPath] { if case .success = CompiledMenu.compile(tr) { rejected = false } }
        t.check(rejected, "file rejected: a URL of 2049 bytes, a path of 1025 bytes")

        let m = compiled([.leaf("a", .openFixedApp(bundleID: safari)), .branch("br", [.leaf("c", .openFixedApp(bundleID: notes)),
                          .leaf("d", .openFixedApp(bundleID: safari)), .leaf("e", .openFixedApp(bundleID: "bad id"))])])
        t.check(m?.fixedAppIDs == [notes, safari], "fixedAppIDs: every enabled fixed app once, sorted (what appsChanged reports)")
        let gate = m?.ring([]).last
        let installed: [String: PinEntry] = [notes: PinEntry(bundleID: notes, installed: true, running: false)]
        t.check(gate.map { CompiledMenu.liveness($0, pins: .unreadable, resolution: .resolving, apps: installed) } == .live
                && gate.map { CompiledMenu.liveness($0, pins: .unreadable, resolution: .resolving) } == .dimmed,
                "a branch of fixed apps is live when one is installed, dimmed with no apps reported")
    }

    // MARK: Reducer

    /// N Safari (fixed, no label), E an https URL, S a folder, W Notes (fixed, not installed).
    static let menu4: CompiledMenu = compiled([
        .leaf("safari", .openFixedApp(bundleID: safari)),
        .leaf("web", .openURL("https://www.apple.com/mac/"), label: "Apple"),
        .leaf("shared", .openFile(path: "/Users/Shared"), label: "Shared"),
        .leaf("notes", .openFixedApp(bundleID: notes), label: "Notes"),
    ]) ?? .builtin

    static let apps: [String: PinEntry] = [safari: PinEntry(bundleID: safari, installed: true, running: true),
                                           notes: PinEntry(bundleID: notes, installed: false, running: false)]

    /// Granted, 12 pins, `apps` reported (unless nil), opened at 10 on `menu4`, resolved at 10.02.
    static func opened(apps a: [String: PinEntry]? = apps) -> Session {
        var x = Session(ShellState(config: F.config))
        x.s.menu = menu4
        x.send(.accessibilityChanged(granted: true), at: 8)
        x.send(.pinsChanged(F.pins()), at: 9)
        if let a { x.send(.appsChanged(a), at: 9.5) }
        x.send(.threeFingerTap(F.ctx(1)), at: 10)
        x.send(.objectResolved(generation: 1, F.object()), at: 10.02)
        return x
    }

    static func reducerFires(_ t: Checker) {
        t.section("M5: reducer fixtures fire the right verb (docs/18 §5): fixed app -> openPin, URL, file; appsChanged")
        t.check(menu4.ring([]).count == 4 && menu4.ring([]).allSatisfy { $0.disabled == nil }, "the 4-node test menu compiles")
        var fx: [[Effect]] = []
        var phases: [Phase] = []
        for deg in [0.0, 90, 180, 270] {
            var x = opened()
            fx.append(x.click(degrees: deg, at: 10.3))
            phases.append(x.phase)
        }
        t.check(fired(fx[0]) == .openPin(bundleID: safari) && afterimage(fx[0]) == 0 && phases[0] == .closed,
                "N: the installed fixed app fires the pins' own verb, openPin(Safari), and closes")
        t.check(fired(fx[1]) == .openURL("https://www.apple.com/mac/") && afterimage(fx[1]) == 1 && phases[1] == .closed,
                "E: openURL fires with its URL, unchanged")
        t.check(fired(fx[2]) == .openFile(path: "/Users/Shared") && afterimage(fx[2]) == 2 && phases[2] == .closed,
                "S: openFile fires with its path, unchanged")
        t.check(fired(fx[3]) == nil && fx[3].contains(.pulseHub) && phases[3] == .l1Compass,
                "W: a fixed app that is not installed is dimmed and inert")
        t.check(fx.prefix(3).allSatisfy { f in
                    index(f, { $0 == .closeGate }) < index(f, { if case .fire = $0 { return true }; return false })
                        && index(f, { $0 == .releasePointer }) < index(f, { if case .fire = $0 { return true }; return false }) },
                "each verb is emitted after the gate is closed and the pointer released (Effect order)")

        var none = opened(apps: nil)
        let noApps = none.click(degrees: 0, at: 10.3)
        t.check(fired(noApps) == nil && noApps.contains(.pulseHub), "no appsChanged yet: every fixed app is dimmed and inert")

        var rel = opened()
        let released = HoldReleaseTests.holdRelease(&rel, 90, downAt: 10.1, liftAt: 10.1 + HoldReleaseTests.hold + 0.05)
        t.check(fired(released) == .openURL("https://www.apple.com/mac/") && rel.phase == .closed,
                "hold and release on the URL node fires it, like a click")

        let x = opened()
        let r = RingModel.make(x.s, pinNames: Trace.names)
        t.check(r?.slots.map(\.title) == ["Safari", "Apple", "Shared", "Notes"]
                && r?.slots.map(\.liveness) == [.live, .live, .live, .dimmed]
                && r?.slots.map(\.slot) == [.app, .url, .file, .app] && r?.slots.map(\.running) == [true, false, false, false],
                "ring: labels (an unlabelled fixed app reads its bundle id's last part), liveness, slot ids, Safari's running dot",
                "\(String(describing: r?.slots.map(\.title)))")

        var closed = Session(ShellState(config: F.config))
        let first = closed.send(.appsChanged(apps), at: 1)
        let same = closed.send(.appsChanged(apps), at: 2)
        t.check(first == [.render] && same.isEmpty && closed.s.apps == apps && closed.phase == .closed,
                "appsChanged: applied while closed with one render; the same apps again changes nothing")
        t.check(ShellEvent.appsChanged(apps).routingWhileOpen == .notAnInput, "appsChanged is not an input")

        var p = opened()
        let before = p.s
        let urlFire = p.click(degrees: 90, at: 10.3)
        let pick = Pick.from(before: before, effects: urlFire, eventTime: 10.3)
        let leak = pick.map { $0.fields.values.contains { "\($0)".contains("apple.com") } } ?? true
        t.check(pick?.slot == .url && pick?.fields["verb"] as? String == "openURL" && pick?.fields["slot"] as? String == "url"
                && !leak, "the pick record names the verb and slot only: no URL in the log fields")
    }

    // MARK: EffectPolicy, every Action

    /// One tag per `Action` case. The switch has no default, so a new `Action` case does not compile until it gets a
    /// tag here, and the check below then fails until it gets a sample.
    enum Kind: CaseIterable { case openPin, raiseWindow, hide, quit, revealInFinder, openURL, openFile, copyClip, openRecent, snapWindow, openSet, screenshotArea, back, appCommand, shelf }

    static func kind(_ a: Action) -> Kind {
        switch a {
        case .openPin: return .openPin
        case .raiseWindow: return .raiseWindow
        case .hide: return .hide
        case .quit: return .quit
        case .revealInFinder: return .revealInFinder
        case .openURL: return .openURL
        case .openFile: return .openFile
        case .copyClip: return .copyClip
        case .openRecent: return .openRecent
        case .snapWindow: return .snapWindow
        case .openSet: return .openSet
        case .screenshotArea: return .screenshotArea
        case .back: return .back
        case .appCommand: return .appCommand
        case .shelf: return .shelf
        }
    }

    @MainActor
    static func everyActionBlockedInDry(_ t: Checker) {
        t.section("M5: every Action case is blocked under --dry and under every debug flag (docs/18 §2, EffectPolicy)")
        let id = AppIdentity(pid: 501, bundleID: "com.apple.TextEdit", launchDate: 1000)
        let samples: [Action] = [.openPin(bundleID: safari), .raiseWindow(app: id, window: F.win(11, "One")), .hide(id), .quit(id),
                                 .revealInFinder(id, bundleURL: "/System/Applications/TextEdit.app"),
                                 .openURL("https://www.apple.com/"), .openFile(path: "/Users/Shared"), .copyClip(id: 1), .openRecent(id: 1),
                                 .snapWindow(app: id, window: F.win(11, "One"), to: .left), .openSet(items: [.app("com.apple.Safari"), .url("https://www.apple.com/")]), .screenshotArea(to: .clipboard), .back(.reopenLastQuit), .appCommand(id: 1), .shelf]
        t.check(Set(samples.map { "\(kind($0))" }) == Set(Kind.allCases.map { "\($0)" }), "the samples cover every Action case")
        let none = DebugFlags()
        let flagSets = [DebugFlags(neverAck: true), DebugFlags(noCloseTimers: true), DebugFlags(neverAck: true, noCloseTimers: true)]
        for a in samples {
            let blocked = !EffectPolicy.executes(a, dry: true) && EffectPolicy.drops(.fire(a), flags: none, dry: true)
                && flagSets.allSatisfy { EffectPolicy.drops(.fire(a), flags: $0, dry: false) && EffectPolicy.drops(.fire(a), flags: $0, dry: true) }
            t.check(blocked, "\(kind(a)): blocked under --dry and under each debug flag")
        }
        t.check([Action.openURL("https://x.org"), .openFile(path: "/Users/Shared")].allSatisfy {
                    EffectPolicy.executes($0, dry: false) && !EffectPolicy.drops(.fire($0), flags: none, dry: false) },
                "a plain run (no --dry, no debug flag) executes openURL and openFile")
        // The executor checks the policy itself; with dry it returns before any argument check or open.
        var outcomes: [ActionExecutor.Outcome] = []
        for a in [Action.openURL("https://www.apple.com/"), .openFile(path: "/Users/Shared")] {
            outcomes.append(ActionExecutor.open(a, dry: true) { _ in })
            ActionExecutor.perform(a, dry: true, axQueue: .main) { outcomes.append($0) }
        }
        t.check(outcomes == Array(repeating: .notExecuted, count: 4), "ActionExecutor.open and perform with dry: not executed")
        t.check(ObjectVerb(.openURL("https://x.org")) == nil && ObjectVerb(.openFile(path: "/")) == nil,
                "openURL and openFile are not object verbs (no app identity, no VerbRules)")
        t.check(Pick.verbName(.openURL("https://x.org")) == "openURL" && Pick.verbName(.openFile(path: "/")) == "openFile"
                && Pick.slotName(.app) == "app" && Pick.slotName(.url) == "url" && Pick.slotName(.file) == "file",
                "log names: verb and slot only")
        t.check(VerbGuard.webURL("https://www.apple.com/mac/")?.host() == "www.apple.com" && VerbGuard.webURL("http://x.org") != nil
                && ["ftp://x.org", "mailto:a@b.c", "file:///etc/hosts", "https://", "javascript:x", "https://a b.c", "x-man-page://ls",
                    "https://example.com/" + String(repeating: "a", count: 2048)].allSatisfy { VerbGuard.webURL($0) == nil },
                "execution re-check of a URL: http and https with a host only; other schemes, no host, a space, over 2048: refused")
    }

    // MARK: openFile type test (execution, on real files in a temp folder)

    static func openFileTypeTest(_ t: Checker) {
        t.section("M5: openFile refuses every launcher type at execution (docs/18 §2, R7), in a temp folder")
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("tacquin-selftest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        func file(_ name: String, _ text: String = "x", mode: Int = 0o644) -> String {
            let p = dir.appendingPathComponent(name).path
            fm.createFile(atPath: p, contents: Data(text.utf8), attributes: [.posixPermissions: mode])
            return p
        }
        func folder(_ name: String) -> String {
            let p = dir.appendingPathComponent(name).path
            try? fm.createDirectory(atPath: p + "/Contents/MacOS", withIntermediateDirectories: true)
            return p
        }
        func link(_ name: String, to target: String) -> String {
            let p = dir.appendingPathComponent(name).path
            try? fm.createSymbolicLink(atPath: p, withDestinationPath: target)
            return p
        }
        guard (try? fm.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])) != nil else {
            t.check(false, "temp folder created")
            return
        }
        let app = folder("Run.app"), command = file("go.command", "#!/bin/sh\n"), sh = file("go.sh", "#!/bin/sh\n")
        let refused: [(String, String)] = [
            (".app (a bundle folder)", app), (".command", command), (".terminal", file("x.terminal")),
            (".workflow (folder)", folder("Flow.workflow")), (".scpt", file("s.scpt")), (".scptd (folder)", folder("S.scptd")),
            (".pkg", file("i.pkg")), (".pkg (folder)", folder("I.pkg")), (".dmg", file("d.dmg")), (".sh", sh),
            (".py", file("run.py", "print(1)")), (".webloc", file("x.webloc")), (".bundle (folder)", folder("B.bundle")),
            ("no extension, execute bit", file("script", "#!/bin/sh\n", mode: 0o755)),
            (".txt with an execute bit", file("notes-x.txt", "hi", mode: 0o744)),
            ("no extension (type is not a document)", file("plain", "hi")),
            ("symlink.txt -> .app", link("app-link.txt", to: app)), ("symlink.txt -> .command", link("cmd-link.txt", to: command)),
            ("symlink (no extension) -> .sh", link("sh-link", to: sh)), ("symlink -> symlink -> .app", link("double.txt", to: dir.appendingPathComponent("app-link.txt").path)),
            ("missing file", dir.appendingPathComponent("nothing.txt").path),
            ("dangling symlink", link("dangling.txt", to: dir.appendingPathComponent("gone.txt").path)),
            ("relative path", "notes.txt"), ("path with ..", dir.path + "/../" + dir.lastPathComponent + "/a.txt"),
        ]
        let fifo = dir.appendingPathComponent("pipe.txt").path
        let madeFifo = mkfifo(fifo, 0o600) == 0
        for (name, p) in refused + (madeFifo ? [("a FIFO named .txt", fifo)] : []) {
            switch VerbGuard.openableFile(p) {
            case .success(let u): t.check(false, "refused: \(name)", "allowed as \(u.path)")
            case .failure(let r): t.check(true, "refused: \(name) (\(r.why))")
            }
        }
        t.check(madeFifo, "a FIFO was made for the not-a-regular-file case")

        let txt = file("notes.txt", "hello"), pdf = file("paper.pdf", "%PDF-1.4\n"), png = file("pic.png", "png")
        let plainFolder = dir.appendingPathComponent("Folder").path
        try? fm.createDirectory(atPath: plainFolder, withIntermediateDirectories: false)
        let folderLink = link("folder-link", to: plainFolder)
        let real = { (p: String) -> String in
            guard let r = realpath(p, nil) else { return "" }
            defer { free(r) }
            return String(cString: r)
        }
        for (name, p, target) in [(".txt", txt, txt), (".pdf", pdf, pdf), (".png", png, png), ("a plain folder", plainFolder, plainFolder),
                                  ("a symlink to a folder", folderLink, plainFolder)] {
            switch VerbGuard.openableFile(p) {
            case .success(let u): t.check(u.path == real(target), "allowed: \(name), opened at its resolved target", u.path)
            case .failure(let r): t.check(false, "allowed: \(name)", r.why)
            }
        }
        // R7, second layer: were a launcher extension missing from the list, the type rule alone would still refuse it.
        let layer2 = CompiledMenu.launcherExtensions.sorted().filter { ext in
            !(UTType(filenameExtension: ext).map(VerbGuard.fileTypeRefused) ?? true)
        }
        // Profiles and .shortcut are content to UTType (they open an install prompt, not code); the list alone refuses them.
        let promptOnly: Set<String> = ["configprofile", "mobileconfig", "provisionprofile", "shortcut"]
        t.check(Set(layer2).isSubset(of: promptOnly),
                "without the extension list, the type rule alone refuses every code launcher (only install-prompt types rely on the list)",
                "type rule lets through: \(layer2)")
        t.check(["txt", "pdf", "png", "md", "html"].allSatisfy { !(UTType(filenameExtension: $0).map(VerbGuard.fileTypeRefused) ?? true) },
                "the type rule allows documents (txt, pdf, png, md, html)")
        t.check(CompiledMenu.openFileProblem(txt) == nil && CompiledMenu.openFileProblem(app) != nil
                && CompiledMenu.openFileProblem(command) != nil, "the load rule agrees on the plain cases (.txt allowed; .app, .command not)")
    }

    // MARK: Fixed apps (Platform, read-only LaunchServices lookups)

    @MainActor
    static func fixedAppsReadOnly(_ t: Checker) {
        t.section("M5: fixed apps are read with LaunchServices (read-only): installed and running")
        let a = DockPins.apps(["com.apple.finder", "org.example.tacquin.not-installed"])
        t.check(a["com.apple.finder"]?.installed == true && a["com.apple.finder"]?.running == true
                && a["org.example.tacquin.not-installed"] == PinEntry(bundleID: "org.example.tacquin.not-installed", installed: false, running: false)
                && a.count == 2, "Finder: installed and running; an unknown id: not installed, dimmed in place")
    }
}

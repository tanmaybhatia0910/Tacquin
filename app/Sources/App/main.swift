// tacquin — M1 composition root (13 §7 App/). Commands of slices 2 to 8; slice 9: started as Tacquin.app with no
// command, it is `run` with the installed-app defaults (InputCore.InstalledApp).
//
// SAFETY (design notes, 13 §1 fail open). `run` installs an ACTIVE event tap that swallows clicks while the HUD
// is open and freezes the pointer, and (without --dry) switches to or launches a pinned app, raises a window, hides,
// quits or reveals the app under the cursor: only the owner runs it, in his own terminal. `observe` swallows nothing, freezes
// nothing and shows no window. `record-strokes` (docs/19 C0) and `record-orbits` (design notes) install
// no event tap at all, freeze and show nothing.
// `check` and `restore` install nothing (`restore` re-associates the pointer and makes a best-effort cursor show, D13).
// `probe clipboard` (docs/19 R3) installs nothing; it reads the clipboard once, so only the owner runs it.
// `probe recent` (docs/19 D3) installs nothing; it runs one Spotlight query and records its verdict (the marker behind the
// status item's Recent files switch), so only the owner runs it.
import AppKit
import ClipCapture
import Foundation
import InputCore
import Platform

let usage = """
    usage: tacquin <command> [options]           (see README.md)

      check                          read-only: framework, symbols, devices (not started), permissions, Secure Event Input,
                                     trackpad settings that compete with the tap
      check first-run [--render <folder>]
                                     read-only: builds the setup window without showing it, walks through its steps and
                                     checks them; asks macOS for nothing. --render also draws every step to PNGs there.
      check menu <path>              read-only (docs/18 M6): the verdict Tacquin would give this menu file (valid or
                                     invalid, and why; disabled nodes). Reads only that file and the recent-files probe
                                     marker (docs/19 D3); writes and starts nothing.
      check strokes <folder>         read-only (docs/19 C0): traces per label in the folder's .jsonl files, duration and
                                     path-length ranges, and every broken line. Writes and starts nothing.
      observe | --observe [--minutes N]
                                     passive (S7 F2): recogniser only; never opens the gate, swallows nothing,
                                     freezes nothing, shows no window. Logs fires per hour, the pad sector of each
                                     ordinary left click, and app activations. Runs until Ctrl-C (or N minutes).
      record-strokes --label L --count N
                                     listen-only stroke recorder (docs/19 C0), run from app/: reads touch positions
                                     only; no event tap, swallows, freezes, hides and shows nothing, touches no app.
                                     Enter or space (this terminal) arms one sample; the next one-finger touch is
                                     appended to Fixtures/strokes/L-<time>.jsonl. Escape, q or Ctrl-C stops.
      record-orbits --label L --count N
                                     listen-only two-finger recorder (the wheel), run from app/: the same rules as
                                     record-strokes. L is orbit-cw, orbit-ccw, scroll, pinch, rest, thumb-finger or
                                     other. Enter or space arms one take; the next touch (1 to 3 fingers, until they
                                     lift) is appended to Fixtures/orbits/L-<time>.jsonl with its turn and drift.
      run [--dry] [--safety-seconds 60] [--ax-check] [--keep-cursor]
                                     OWNER ONLY. Three-finger tap opens the ring; while it is open every click is
                                     swallowed, the pointer is frozen and the system cursor hidden (the ring's dot
                                     shows your finger). A click on a corner (Dock pins 1-4, Finder
                                     first) or on E ▸ then a sector (pins 5-12) switches to that app, or launches it.
                                     On the app under the cursor: N ▸ raises one of its windows, S hides it, W ▸ S
                                     quits it (any click or hold-and-lift; never Finder, terminals or editors; a request,
                                     never a force quit), W ▸ N reveals it in Finder.
                                     --dry: everything the same (the object is still resolved, read-only), but no app
                                     or window is touched (picks are logged). The cursor is still hidden.
                                     --keep-cursor: never hide the system cursor.
                                     Auto-off after --safety-seconds (default 60, 10..3600; cannot be disabled).
                                     --ax-check: at each open, hit-test Accessibility at the cursor (S7 F6 hook).
                                     Needs Accessibility and Input Monitoring for this terminal: without them a
                                     window explains and opens System Settings; the ring comes on by itself once
                                     both are granted (no restart). Menu-bar item: state, opens per hour, Pause /
                                     Resume, Quit.
          debug builds only (docs/15 §6 test 12):
            --debug-never-ack          (a) Main never acknowledges an open: the watchdog closes the gate by 250 ms
            --debug-no-close-timers    (b) no idleClose and no 10 s cap: the watchdog closes the gate at 12 s
            (either debug flag implies --dry)
      restore                        recovery: re-associate the cursor with the mouse; best-effort cursor show
      probe clipboard                OWNER ONLY, once (docs/19 R3): what macOS does when Tacquin reads the clipboard.
                                     Prints macOS's access setting, the change count and the type names, then reads
                                     the plain text once if Tacquin's checks allow it. Never prints the contents.
      probe recent                   OWNER ONLY (docs/19 §4): one Spotlight query for recently used documents, given up
                                     after 10 s; counts and timings only (never a name or a path). A pass is recorded in
                                     Tacquin's folder and turns on `recent` menu nodes at the next start; a fail removes
                                     it. "Recent files" in the menu-bar item does the same with no restart.

    Recovery: Escape (while the ring is open) or Ctrl-C / Escape / q in this terminal, or wait for the safety
    timeout; from another terminal `pkill -f '.build/.*/tacquin'`, then `tacquin restore`. A cursor hidden by
    tacquin comes back when the tacquin process ends (the pkill).
    Tacquin.app (no command, scripts/build-app.sh): `run` with no terminal; Quit Tacquin in its menu-bar item, or
    `pkill -x Tacquin`, then `tacquin restore`.
    """

struct Options {
    var values: [String: String] = [:]
    var flags: Set<String> = []

    static func parse(_ args: [String], valued: Set<String>, flags allowed: Set<String>) throws -> Options {
        var o = Options()
        var i = 0
        while i < args.count {
            let a = args[i]
            guard a.hasPrefix("--") else { throw CLIError("unexpected argument '\(a)'") }
            let name = String(a.dropFirst(2))
            if valued.contains(name) {
                guard i + 1 < args.count else { throw CLIError("--\(name) needs a value") }
                o.values[name] = args[i + 1]
                i += 2
            } else if allowed.contains(name) {
                o.flags.insert(name)
                i += 1
            } else {
                throw CLIError("unknown option --\(name)")
            }
        }
        return o
    }
}

struct CLIError: Error, CustomStringConvertible {
    let description: String
    init(_ d: String) { description = d }
}

let argv = Array(CommandLine.arguments.dropFirst())
// Slice 9: Tacquin.app started with no command (Finder, `open`, login) is `run` with the installed-app defaults: no
// flags, no terminal, and the stuck-state timeout instead of --safety-seconds (nil below; InputCore.StuckState).
if InstalledApp.isLaunch(arguments: argv, inAppBundle: Bundle.main.bundleURL.pathExtension == "app") {
    MainActor.assumeIsolated {
        RunMode.start(safetySeconds: nil, flags: DebugFlags(), dry: false, axCheck: false, keepCursor: false)
    }
}
guard let command = argv.first else {
    print(usage)
    exit(1)
}
let rest = Array(argv.dropFirst())

do {
    switch command {
    case "check":
        if rest.first == "menu" {
            guard rest.count == 2 else { throw CLIError("usage: tacquin check menu <path>") }
            CheckMode.menu(rest[1])
        }
        if rest.first == "first-run" {
            guard rest.count == 1 || rest.count == 3 && rest[1] == "--render" else { throw CLIError("usage: tacquin check first-run [--render <folder>]") }
            MainActor.assumeIsolated { CheckMode.firstRun(render: rest.count == 3 ? rest[2] : nil) }
        }
        if rest.first == "strokes" {
            guard rest.count == 2 else { throw CLIError("usage: tacquin check strokes <folder>") }
            CheckMode.strokes(rest[1])
        }
        _ = try Options.parse(rest, valued: [], flags: [])
        CheckMode.run()
    case "observe", "--observe":
        let o = try Options.parse(rest, valued: ["minutes"], flags: [])
        var minutes: Double? = nil
        if let m = o.values["minutes"] {
            guard let v = Double(m), v.isFinite, v > 0 else { throw CLIError("--minutes must be a positive number") }
            minutes = v
        }
        MainActor.assumeIsolated { ObserveMode.run(minutes: minutes) }
    case "record-strokes":
        let o = try Options.parse(rest, valued: ["label", "count"], flags: [])
        guard let label = o.values["label"], StrokeTrace.isValidLabel(label) else {
            throw CLIError("--label is needed: 1 to 32 of A-Z a-z 0-9 _ - (e.g. C or pick)")
        }
        guard let c = o.values["count"], let count = Int(c), (1...1000).contains(count) else {
            throw CLIError("--count is needed: 1 to 1000")
        }
        MainActor.assumeIsolated { StrokeRecorder.run(label: label, count: count) }
    case "record-orbits":
        let o = try Options.parse(rest, valued: ["label", "count"], flags: [])
        guard let label = o.values["label"], OrbitTrace.labels.contains(label) else {
            throw CLIError("--label is needed: one of \(OrbitTrace.labels.joined(separator: ", "))")
        }
        guard let c = o.values["count"], let count = Int(c), (1...1000).contains(count) else {
            throw CLIError("--count is needed: 1 to 1000")
        }
        MainActor.assumeIsolated { OrbitRecorder.run(label: label, count: count) }
    case "run":
        let o = try Options.parse(rest, valued: ["safety-seconds"],
                                  flags: ["dry", "ax-check", "keep-cursor", "debug-never-ack", "debug-no-close-timers"])
        let seconds: Double
        switch SafetyLimits.safetySeconds(o.values["safety-seconds"]) {
        case .success(let s): seconds = s
        case .failure(let e): throw CLIError(e.description)
        }
        let flags = DebugFlags(neverAck: o.flags.contains("debug-never-ack"),
                               noCloseTimers: o.flags.contains("debug-no-close-timers"))
        #if !DEBUG
        if flags.any { throw CLIError("the --debug-* flags exist only in debug builds (swift build, not -c release)") }
        #endif
        MainActor.assumeIsolated {
            RunMode.start(safetySeconds: seconds, flags: flags, dry: o.flags.contains("dry"), axCheck: o.flags.contains("ax-check"),
                          keepCursor: o.flags.contains("keep-cursor"))
        }
    case "restore":
        _ = try Options.parse(rest, valued: [], flags: [])
        let r = CGAssociateMouseAndMouseCursorPosition(1)
        print("CGAssociateMouseAndMouseCursorPosition(true) -> \(r == .success ? "success" : "error \(r.rawValue)")")
        // D13, best effort: this process can only show its own hides; a cursor hidden by a running tacquin comes
        // back when that process ends.
        print(CursorVisibility.recoveryShow())
        print("If the cursor is still hidden: end tacquin (`pkill -f '.build/.*/tacquin'`) and move the mouse.")
        print("If clicks are still blocked: `pkill -f '.build/.*/tacquin'` (an event tap dies with its process), or log out.")
        print("Tacquin.app: Quit Tacquin in its menu-bar item, or `pkill -x Tacquin`, then run this again.")
        exit(0)
    case "probe":
        if rest == ["recent"] {
            print(RecentFiles.probe().joined(separator: "\n"))
            exit(0)
        }
        guard rest == ["clipboard"] else { throw CLIError("usage: tacquin probe clipboard | tacquin probe recent") }
        let lines = ClipCapture.probe(ClipCapture.systemBoard,
                                      frontApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                                      secureInput: SecureInput.refresh())
        print(lines.joined(separator: "\n"))
        exit(0)
    case "-h", "--help", "help":
        print(usage)
        exit(0)
    default:
        print("tacquin: unknown command '\(command)'\n\n\(usage)")
        exit(1)
    }
} catch {
    print("tacquin: \(error)")
    exit(1)
}

// swift-tools-version: 6.0
// M1 app package (docs/13-architecture.md §7, docs/15-scope.md §2). Slices 0 to 5.
// Build: `swift build -c release` (Command Line Tools only). Self-test: `.build/release/selftest`.
import PackageDescription

let package = Package(
    name: "app",
    // TapCore uses InlineArray, which needs macOS 26+.
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "ShellCore", targets: ["ShellCore"]),
        .executable(name: "selftest", targets: ["selftest"]),
        .executable(name: "tacquin", targets: ["tacquin"]),
        .executable(name: "tacquin-config", targets: ["TacquinConfig"]),
    ],
    dependencies: [
        // SPEC NOTE: 13 §7 and 15 slice 1 show TapCore moved into app/Sources. Per the build instruction it stays in
        // m0/ (already a library product there) and is consumed by path, so there is one copy of the recogniser.
        .package(path: "../m0"),
    ],
    targets: [
        // PURE. Foundation and TapCore only: no AppKit, no clock reads, no I/O, no global mutable state.
        .target(
            name: "ShellCore",
            dependencies: [.product(name: "TapCore", package: "m0")]
        ),
        // PURE (slices 4-5). S3 (docs/12): the pins (§5: Dock persistent-apps -> pins 1-12, Finder first, gaps kept), the
        // resolution procedure (§2) over plain AX readings, window creation order (§2 step 10), and the verb guard
        // rules (§4, §8). Foundation only; every OS read is Platform's (Apps/DockPins, Resolve/AXResolver, Act/VerbGuard).
        .target(
            name: "ObjectModel",
            dependencies: ["ShellCore"]
        ),
        // PURE (slice 2). The Input and Touch threads' decisions as functions: gate routing, button ownership,
        // watchdog rules, contact log, pad reading, safety limits, run summaries. Selftested.
        // SPEC NOTE: 13 §6 has no such module; it keeps Platform thin and makes the safety logic replayable.
        .target(
            name: "InputCore",
            dependencies: ["ShellCore", .product(name: "TapCore", package: "m0")]
        ),
        // PURE (docs/19 C3). Clipboard history's store and policy: Foundation only, no pasteboard (scripts/check-imports.sh).
        .target(name: "ClipCore"),
        // docs/19 C4: the only code that reads or writes the clipboard. AppKit and ClipCore only: it cannot name the
        // gate, the event tap or the pointer freeze, and only App (and the selftest's fakes) import it.
        .target(name: "ClipCapture", dependencies: ["ClipCore"]),
        // Every OS call (13 §6). MultitouchSupport is opened with dlopen at runtime and NEVER linked. No network code.
        .target(
            name: "Platform",
            dependencies: ["InputCore", "ObjectModel", "ShellCore", .product(name: "TapCore", package: "m0")]
        ),
        // The panel and its views (13 §6: HUD never imports Platform).
        .target(
            name: "HUD",
            dependencies: ["ShellCore", .product(name: "TapCore", package: "m0")]
        ),
        // Composition root (13 §7 App/). Commands: run (owner only: swallows clicks, freezes the pointer, and unless
        // --dry switches to or launches a pinned app (slice 4), raises a window, hides, quits or reveals the app under
        // the cursor (slice 5)), observe (passive), record-strokes (listen-only, docs/19 C0), record-orbits (listen-only,
        // the wheel's recording step), check (read-only), restore,
        // probe clipboard (owner only, docs/19 R3: reads the clipboard once, prints no contents).
        .executableTarget(
            name: "tacquin",
            dependencies: ["Platform", "HUD", "InputCore", "ObjectModel", "ShellCore", "ClipCapture",
                           .product(name: "TapCore", package: "m0")],
            path: "Sources/App"
        ),
        // Scripted sessions through the reducer; exits non-zero on any mismatch.
        .executableTarget(
            name: "selftest",
            // Platform is linked only for its plain data structures (Gate, FrameRing, SPSCRing): no tap, no pointer.
            dependencies: ["ShellCore", "InputCore", "ObjectModel", "Platform", "ClipCore", "ClipCapture", "ConfigCore",
                           .product(name: "TapCore", package: "m0")]
        ),
        // docs/18 §6, D16, slice M8: the config app's logic. Foundation, Darwin and ShellCore only (scripts/check-imports.sh):
        // the document over menu.json's own JSON, Tacquin's validator on the exact bytes written, edits, geometry, and the
        // atomic save. Its only writes are menu.json, menu.json.bak and a temp file in menu.json's folder.
        .target(name: "ConfigCore", dependencies: ["ShellCore"]),
        // docs/18 §6: Tacquin Config v0, an app of its own, packed inside Tacquin.app (Contents/Helpers). AppKit, ConfigCore and ShellCore only: no Platform, HUD, InputCore,
        // tap, Accessibility, IPC or network; it executes no menu action. Never run by agents (owner-verified GUI).
        .executableTarget(name: "TacquinConfig", dependencies: ["ConfigCore", "ShellCore"]),
    ]
)

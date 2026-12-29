// `selftest` (docs/13-architecture.md §7, docs/15-scope.md slice 1): scripted event sequences with explicit
// timestamps through ShellCore's reducer, plus the slot map, geometry, timing and TapCore checks, and (slices 3-4)
// the ring model, Dock pins and pick records, and (slice 5) object resolution, window order, Quit by any click (D13), the
// verb guard and dry runs, (D13) the cursor-hide count, and (slice 8) the permission front door, arming and
// status, sleep and lock, and the open tally.
// Exits non-zero on any failure. No XCTest (Command Line Tools only).
import Foundation

let checker = Checker()
print("app selftest — ShellCore (pure reducer), TapCore (frozen params), InputCore and Platform data structures")
GeometryTests.run(checker)
ReducerTests.run(checker)
ReplayTests.run(checker)
InputTests.run(checker)
PrototypeTests.run(checker)
HoldReleaseTests.run(checker)
ObjectTests.run(checker)
CursorTests.run(checker)
RunStatusTests.run(checker)
MenuTests.run(checker)
MenuWiringTests.run(checker)  // after every other group: its first check is the trace of all of them
MenuNTests.run(checker)  // after MenuWiringTests: its steps are not in the M3 trace
VerbTests.run(checker)  // docs/18 M5; after the M3 trace, like MenuNTests
MenuStoreTests.run(checker)  // docs/18 M6; temp folders only
MenuSetTests.run(checker)  // docs/19 P1; pure, no reducer steps; after the M3 trace
StrokeTraceTests.run(checker)  // docs/19 C0; after the M3 trace; in-memory files only
OrbitTests.run(checker)  // design notes two-finger recorder; after the M3 trace; pure, in-memory lines only
StrokeTests.run(checker)  // docs/19 C1; pure, reads Fixtures/strokes if found
StrokeWiringTests.run(checker)  // docs/19 C2; after the M3 trace (it first checks that no earlier step drew)
ClipTests.run(checker)  // docs/19 C3-C4; no reducer steps; fake pasteboards only
ClipRingTests.run(checker)  // docs/19 C5; after the M3 trace and C2's zero-drawing check (it draws Cs); fake pasteboards only
MenuPerAppTests.run(checker)  // docs/19 P2; after the M3 trace; temp folders and fake pasteboards only
DynamicTests.run(checker)  // docs/19 D1; its steps are not in the M3 trace; pure, NSWorkspace never asked
MenuClipTests.run(checker)  // docs/19 D2; last: its steps are not in the M3 trace (it draws Cs); pure, no pasteboard
RecentTests.run(checker)  // docs/19 D3; after the M3 trace; temp folders and fake readers only, Spotlight never asked
ReleaseRuleTests.run(checker)  // 11 §3.3 release rule, §3.4 stationary finger (2026-11-16); after the M3 trace; pure
WheelTests.run(checker)  // docs/11 §15 wheel mode (2026-11-22); after the M3 trace and C2's zero-drawing check; pure
SystemSwipeTests.run(checker)  // 2026-11-17 owner bug: a system swipe closes the ring; after the M3 trace; pure
PointerHoldTests.run(checker)  // 2026-11-21 owner report: the hidden cursor moved under the ring; after the M3 trace; pure
ScrollTests.run(checker)  // wheel slice 3a (2026-11-22): a scroll during a wheel pair is dropped, not closing; after the M3 trace; pure
SnapTests.run(checker)  // docs/19 §9 window snapping; after the M3 trace; pure, no Accessibility or screen read
OpenSetTests.run(checker)  // docs/19 §9 workspaces (openSet); after the M3 trace; fake clock and opens, refusal-only real path, nothing opens
ScreenshotTests.run(checker)  // docs/19 §9 screenshotArea; after the M3 trace; fake environment and clock, nothing spawned or asked
BackTests.run(checker)  // docs/19 §9 back leaves; after the M3 trace; pure memory, fake environment and clock, nothing activated
SetupTests.run(checker)  // 2026-12-25 first run, trackpad conflicts, the Recent files switch, small fixes; fakes and temp folders only, no window shown
HUDTests.run(checker)  // 2026-12-27 what the HUD draws: recent names, wheel turn, haptic tick, icons; after the M3 trace; no view, no window
EdgeTests.run(checker)  // 2026-12-27 edge sliders; pure
SwipeTests.run(checker)  // 2026-12-27 window swipes; pure
DropTests.run(checker)  // 2026-12-29 the drop ring; no reducer steps; its files in temp folders only, no drag or pasteboard
ShelfTests.run(checker)  // 2026-12-29 the shelf; after the M3 trace; its files in temp folders only, no drag, pasteboard or window
AppMenuTests.run(checker)  // 2026-12-27 the adaptive menu; the reducer and pure rules, no app read
StarterTests.run(checker)  // 2026-12-27 the menus that ship; pure, temp folders
RunLockTests.run(checker)  // docs/19 Q13 rename: the single-instance lock; temp folders only, no reducer steps
ConfigTests.run(checker)  // docs/18 §6 M8: the config app (ConfigCore); no reducer steps; temp folders only
ConfigSimpleTests.run(checker)  // 2026-12-27 the config app's simple page (ConfigCore); pure
ConfigAppTests.run(checker)  // M8 GUI: tacquin-config --selftest as a child (headless, its own temp folder); last
print("\n\(checker.passes) passed, \(checker.failures) failed")
exit(checker.failures == 0 ? 0 : 1)

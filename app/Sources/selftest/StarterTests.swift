// The starter menus (2026-12-27). SAFETY: pure values, temp folders only; nothing is opened.
import AppKit
import Foundation
import Platform
import ShellCore

enum StarterTests {
    static func run(_ t: Checker) {
        t.section("starter menus: valid, whole, usable by anyone; used only while there is no menu.json")
        let m = ValidatedMenu.starter(home: "/Users/x"), set = m.set
        t.check(m != .builtin && set.dropped.isEmpty && set.menus.keys.sorted() == ["default", "dock", "windows"]
                && set.menus["windows"]?.nodeCount == 8, "three menus, nothing dropped")
        let on = ValidatedMenu.starter(home: "/Users/x", recent: true).set, off = set.menus.values.flatMap { $0.rings.values.joined() }.filter { $0.disabled != nil }
        t.check(on.menus.values.allSatisfy { $0.disabledCount == 0 } && off.count == 8 && off.allSatisfy { $0.id.hasPrefix("recent-") }, "only the recent files wait for their switch, and it wakes them")
        // The same way twice (Starter's layout): what the second ring has in the direction that opened it.
        func twice(_ i: Int) -> String? {
            let r = set.default.ring([i]), k = Int((Double(i) * 60 / (360 / Double(r.count))).rounded()) % max(r.count, 1)
            return r.isEmpty ? nil : r[k].id
        }
        t.check(set.default.ring([]).map(\.label) == ["Window", "Apps", "Files", "App", "Last app", "Grab"]
                && [0, 2, 3, 5].map(twice) == ["window-maximize", "downloads", "app-windows", "shot-copy"], "six places; the same way twice is the one used most, and never Quit", "\([0, 2, 3, 5].map(twice))")
        t.check(set.default.rings.keys.allSatisfy { $0.count <= 2 } && set.default.rings.values.allSatisfy { $0.count <= 8 }, "nothing is more than three picks away")
        t.check(Wheel.menus(set, current: "default", app: true) == ["default", MenuSet.appKey, "dock", "windows"], "with the adaptive menu the dial offers four")
        t.check(["default", "my-work", "rhino", MenuSet.appKey].map(DialView.title) == ["Everywhere", "My work", "Rhino", "This app"], "the dial shows names people read")
        let nodes = set.menus.values.flatMap { $0.rings.values.joined() }
        t.check(nodes.allSatisfy { $0.label.map { $0.count <= 12 } ?? true } && set.iconSymbols.allSatisfy { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }, "labels fit a dot and every icon exists")
        let text = String(decoding: (try? JSONEncoder().encode(MenuFile.starter)) ?? Data(), as: UTF8.self)
        t.check(!text.contains("bundleID") && !text.contains("/Users") && !text.contains("http"), "it names no app, no person's folder and no website")
        t.check(set.default.ring([2]).compactMap { n -> String? in if case .openFile(let p)? = n.action { return p } else { return nil } }
                == ["/Users/x/Downloads", "/Users/x/Documents", "/Users/x/Desktop"], "the folders are the user's own")
        // The ring as a new user sees it: everything on the first ring is live over a window.
        var x = WheelTests.opened(set)
        t.check(RingModel.make(x.s, pinNames: Trace.names)?.slots.allSatisfy { $0.liveness == .live } == true, "over a window all six are live")
        x.s.hud?.level = Level(path: [5])
        t.check(RingModel.make(x.s, pinNames: Trace.names)?.slots.map(\.liveness) == [.dimmed, .live, .live, .live], "clipboard history is off: that one is dimmed, the rest of Grab works", "\(String(describing: RingModel.make(x.s, pinNames: Trace.names)?.slots.map(\.liveness)))")
        x.s.hud?.level = Level(path: [3])
        let quit = x.click(degrees: 0, at: 11)
        t.check(x.pendingID != nil && fired(quit) == nil, "Quit is below the first ring and asks for the app under the pointer again first")

        let d = MenuStoreTests.TempDir(), store = MenuStore(directory: URL(fileURLWithPath: d.path("")), starter: m)
        let first = store.reloadNow(), again = store.reloadNow()
        t.check(first.source == .builtin && first.changed && first.menu == m && !again.changed && !FileManager.default.fileExists(atPath: d.path("menu.json")),
                "no menu.json: the starter menus apply once, and nothing is written")
        d.write("menu.json", (try? JSONEncoder().encode(MenuFile.migrate1to2(.builtin))) ?? Data())
        let own = store.reloadNow()
        try? FileManager.default.removeItem(atPath: d.path("menu.json"))
        let back = store.reloadNow()
        t.check(own.source == .custom && own.menu.set == .builtin && back.changed && back.menu == m, "a menu.json wins as soon as it is there; without it the starter is back")
        let e = MenuStoreTests.TempDir(), switched = MenuStore(directory: URL(fileURLWithPath: e.path("")), starter: m, starterRecent: .starter(home: "/Users/x", recent: true))
        let before = switched.reloadNow()
        switched.setRecent(true)
        let after = switched.reloadNow()
        t.check(before.menu == m && after.menu.set.default.disabledCount == 0, "with no menu.json the Recent files switch reaches the starter too")
        let bad = MenuStoreTests.TempDir()
        bad.write("menu.json", Data("{".utf8))
        let broken = MenuStore(directory: URL(fileURLWithPath: bad.path("")), starter: m).reloadNow()
        t.check(broken.problem != nil && broken.changed && broken.menu == m, "a broken file at launch with no good copy: the starter, and the problem is said")
    }
}

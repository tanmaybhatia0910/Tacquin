// Platform — the open app's menu bar for the adaptive menu (owner, 2026-12-27; ShellCore/AppMenu.swift). Accessibility, on its own queue:
// never Main, never at open. It reads titles, whether a command has a shortcut, and nothing else of the app. One action exists here:
// `press`, for a command the owner picked (OWNER ONLY at run time, as every verb: reached only from `tacquin run` without `--dry`).
// PRIVACY: titles go to the ring only. They can name a document ("Undo Typing", a recent file), so none is logged or printed.
// Copes by itself: an app that is slow, half read or has no menu bar gives fewer menus or none, and the ring is then the owner's own menu.
import AppKit
import ApplicationServices
import Foundation
import InputCore
import ShellCore

public final class AppMenus: @unchecked Sendable {   // vars under `lock`
    /// Seconds for one whole read, and for one answer of the app [assumption, both].
    static let budget = 2.0, answer: Float = 0.3
    static let maxMenus = 10, maxItems = 80

    private struct Held { let element: AXUIElement, title: String, pid: pid_t }
    private let queue = DispatchQueue(label: "tacquin.app-menus", qos: .utility)
    private let lock = NSLock()
    private var held: [UInt64: Held] = [:]
    private var nextID: UInt64 = 1
    private var token = 0

    public init() {}

    /// Forgets every command, and a read still running sends nothing.
    public func stop() { lock.withLock { token += 1; held = [:] } }

    /// Reads `pid`'s menu bar after `delay`; only the last request answers. `done` on this queue: the menus (empty: nothing to show) and
    /// how long it took.
    public func read(_ pid: pid_t, after delay: Double, done: @escaping @Sendable ([AppMenuPart], Double) -> Void) {
        let mine = lock.withLock { token += 1; return token }
        queue.asyncAfter(deadline: .now() + delay) { [self] in
            guard lock.withLock({ token == mine }) else { return }
            let t0 = MachClock.now()
            guard let parts = walk(pid, until: t0 + Self.budget, for: mine) else { return }
            done(parts, MachClock.now() - t0)
        }
    }

    private static func values(_ e: AXUIElement, _ names: [String]) -> [CFTypeRef?]? {
        AXUIElementSetMessagingTimeout(e, answer)
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(e, names as CFArray, AXCopyMultipleAttributeOptions(), &out) == .success,
              let a = out as? [CFTypeRef], a.count == names.count else { return nil }
        return a.map { CFGetTypeID($0) == AXValueGetTypeID() || CFGetTypeID($0) == CFNullGetTypeID() ? nil : $0 }   // an AXValue here is an error
    }

    private static func children(_ v: CFTypeRef?) -> [AXUIElement] { (v as? [AXUIElement]) ?? [] }

    /// nil: a newer request, or `stop`, came meanwhile; nothing is kept.
    private func walk(_ pid: pid_t, until end: Double, for mine: Int) -> [AppMenuPart]? {
        let app = AXUIElementCreateApplication(pid)
        guard let bar = Self.values(app, [kAXMenuBarAttribute])?[0], CFGetTypeID(bar) == AXUIElementGetTypeID() else { return [] }
        var parts: [AppMenuPart] = [], kept: [UInt64: Held] = [:]
        // The first two are the Apple menu and the app's own (About, Settings, Quit), in every app.
        for item in Self.children(Self.values(bar as! AXUIElement, [kAXChildrenAttribute])?[0]).dropFirst(2).prefix(Self.maxMenus) {
            guard MachClock.now() < end, let v = Self.values(item, [kAXTitleAttribute, kAXChildrenAttribute]) else { break }
            guard let menu = Self.children(v[1]).first else { continue }
            var commands: [AppCommand] = [], last: (key: String, modifiers: Int)?
            for c in Self.children(Self.values(menu, [kAXChildrenAttribute])?[0]).prefix(Self.maxItems) {
                guard MachClock.now() < end else { break }
                guard let a = Self.values(c, [kAXTitleAttribute, kAXChildrenAttribute, kAXMenuItemCmdCharAttribute, kAXMenuItemCmdVirtualKeyAttribute,
                                              kAXMenuItemCmdGlyphAttribute, kAXMenuItemCmdModifiersAttribute]) else { continue }
                // A separator, a submenu, or the Option key's hidden twin of the command above it.
                guard let title = a[0] as? String, !title.isEmpty, Self.children(a[1]).isEmpty else { continue }
                let key = a[2] as? String ?? "", modifiers = a[5] as? Int ?? 0, code = a[3] as? Int, glyph = a[4] as? Int
                guard !Self.isTwin(key: key, modifiers: modifiers, after: last) else { continue }
                last = (key, modifiers)
                guard Self.offered(key: key, code: code, glyph: glyph) else { continue }
                let id = lock.withLock { defer { nextID += 1 }; return nextID }
                commands.append(AppCommand(id: id, title: title, shortcut: !key.isEmpty || code != nil || (glyph ?? 0) != 0,
                                           key: AppCommand.key(key, code: code ?? (glyph == 2 ? 48 : nil), modifiers: modifiers)))
                kept[id] = Held(element: c, title: title, pid: pid)
            }
            parts.append(AppMenuPart(title: v[0] as? String ?? "", commands: commands))
        }
        // The list before stays pressable: an open ring may still show it.
        return lock.withLock {
            guard token == mine else { return nil }
            held = held.filter { $0.key + 2000 > nextID && $0.value.pid == pid }.merging(kept) { a, _ in a }
            return parts
        }
    }

    /// The Option key's hidden twin of the command above it: the same key, with Option. Accessibility's own attribute for it is no use: AppKit
    /// names every command its own primary item, a twin too (found 2026-12-29: taking that for a twin left every app without commands).
    public static func isTwin(key: String, modifiers: Int, after last: (key: String, modifiers: Int)?) -> Bool {
        !key.isEmpty && last.map { $0.key == key && $0.modifiers | 2 == modifiers && $0.modifiers & 2 == 0 } == true
    }

    /// Never on the ring, in any language: what sits on ⌘Q (quit) or on a Delete key (delete, move to trash, empty trash).
    public static func offered(key: String, code: Int?, glyph: Int?) -> Bool {
        key.uppercased() != "Q" && !["\u{8}", "\u{7F}"].contains(key) && ![51, 117].contains(code ?? -1) && ![0x0A, 0x17].contains(glyph ?? 0)
    }

    /// What a press did, as fixed codes for the log.
    public enum Pressed: String, Sendable {
        case done
        /// The app took the press and has not answered (a dialog is open, or it is busy): it may well have run.
        case unanswered
        case disabled, gone, failed
        case notFront = "not_front"
        case notDone = "not_done"
    }

    /// Main. Runs command `id` in its app, if that app is still in front and the command is still there, under the same title and
    /// enabled. `done` on Main.
    @MainActor public func press(_ a: Action, dry: Bool, done: @escaping @MainActor (Pressed) -> Void) {
        guard EffectPolicy.executes(a, dry: dry), case .appCommand(let id) = a else { return done(.notDone) }
        guard let h = lock.withLock({ held[id] }) else { return done(.gone) }
        guard h.pid != getpid(), NSWorkspace.shared.frontmostApplication?.processIdentifier == h.pid else { return done(.notFront) }
        nonisolated(unsafe) let element = h.element        // an immutable CF reference
        let title = h.title, pid = h.pid
        DispatchQueue.global(qos: .userInitiated).async {   // not `queue`: a pick never waits for a read
            let r: Pressed
            if let v = Self.values(element, [kAXTitleAttribute, kAXEnabledAttribute]), v[0] as? String == title {
                if v[1] as? Bool != true {
                    r = .disabled
                } else if NSRunningApplication(processIdentifier: pid)?.isActive != true {
                    r = .notFront                   // it left the front while it was being asked
                } else {
                    switch AXUIElementPerformAction(element, kAXPressAction as CFString) {
                    case .success: r = .done
                    case .cannotComplete: r = .unanswered
                    default: r = .failed
                    }
                }
            } else {
                r = .gone
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(r) } }
        }
    }
}

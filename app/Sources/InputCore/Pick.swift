// InputCore — one pick (a commit that fires), read off a reducer step: sector, level, slot, pin, verb, and whether
// the lit preview decided it. PURE. Feeds the terminal line and the run log of slices 3 and 4 (docs/15 §6 test 1:
// median tap-to-fired from the log). The log fields carry no app name and no bundle id (13 §9); the terminal line,
// which the App prints, may name the app.
import ShellCore
import TapCore

public struct Pick: Equatable, Sendable {
    public var sector: Int
    public var level: Level
    public var slot: SlotID
    /// Pin number for `.openPin`.
    public var pin: Int?
    public var action: Action
    /// When the HUD opened (the gate's open time, the recogniser's fire).
    public var openedAt: Double
    /// The time of the event that fired (the mouse-down's arrival for a click).
    public var eventTime: Double
    /// A preview was lit on this sector when the event arrived: the lit sector decided (11 §3.4).
    public var lit: Bool
    /// What committed it: a click (press or tap to click), or the lift of a held finger (owner ruling 2026-11-15).
    public var via: Via

    public enum Via: String, Sendable {
        case click, release
    }

    /// The pick in this step, if it fired. `before` is the state the event was applied to. A pick fired by a pad
    /// event is a release; by a mouse-down, a click. For an object slot the fire lands on the re-resolve answer: the
    /// pending commit then supplies how (`via`) and when (`eventTime`) it was made.
    public static func from(before: ShellState, effects: [Effect], eventTime: Double, via: Via = .click) -> Pick? {
        guard let h = before.hud else { return nil }
        var action: Action? = nil
        var sector: Int? = nil
        for e in effects {
            if case .fire(let a) = e { action = a }
            if case .hideHUD(.fired, let s) = e { sector = s }
        }
        guard let action, let sector, (0..<8).contains(sector) else { return nil }
        let level = h.pending?.level ?? h.level
        let slot = before.slot(sector: sector, level: level)
        var pin: Int? = nil
        if case .pin(let k) = slot.id { pin = k }
        let how = h.pending.map { $0.via == .release ? Via.release : Via.click } ?? via
        return Pick(sector: sector, level: level, slot: slot.id, pin: pin, action: action, openedAt: h.openedAt,
                    eventTime: h.pending?.at ?? eventTime, lit: h.preview?.sector == sector, via: how)
    }

    public var sectorName: String { PadMap.sectorNames[sector] }

    /// Log fields. No app name, no bundle id, no screen position, no key data.
    public var fields: [String: Any] {
        var d: [String: Any] = ["type": "pick", "sector": sectorName, "level": level.number, "slot": Pick.slotName(slot),
                                "verb": Pick.verbName(action), "lit": lit, "via": via.rawValue,
                                "open_to_pick_ms": (eventTime - openedAt) * 1000]
        if let pin { d["pin"] = pin }
        return d
    }

    public static func slotName(_ id: SlotID) -> String {
        switch id {
        case .pin(let k): return "pin\(k)"
        case .apps: return "apps"
        case .windows: return "windows"
        case .hide: return "hide"
        case .more: return "more"
        case .window(let k): return "window\(k)"
        case .quit: return "quit"
        case .reveal: return "reveal"
        case .empty: return "empty"
        case .app: return "app"
        case .url: return "url"
        case .file: return "file"
        case .clip(let k): return "clip\(k)"
        }
    }

    public static func verbName(_ a: Action) -> String {
        switch a {
        case .openPin: return "openPin"
        case .raiseWindow: return "raiseWindow"
        case .hide: return "hide"
        case .quit: return "quit"
        case .revealInFinder: return "revealInFinder"
        case .openURL: return "openURL"
        case .openFile: return "openFile"
        case .copyClip: return "copyClip"
        case .openRecent: return "openRecent"
        case .appCommand: return "appCommand"
        case .shelf: return "shelf"
        case .snapWindow: return "snapWindow"
        case .openSet: return "openSet"
        case .screenshotArea: return "screenshotArea"
        case .back(let k): return k.rawValue   // docs/19 §9: backToApp, unhideLast or reopenLastQuit
        }
    }
}

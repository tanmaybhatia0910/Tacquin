// Platform — reads the trackpad settings that compete with the three-finger tap (InputCore.GestureConflict). READ-ONLY:
// nothing here, or anywhere in Tacquin, changes a macOS setting.
import CoreFoundation
import Foundation
import InputCore

public enum TrackpadSettings {
    /// `external`: a trackpad other than the built-in one may be connected. Any thread; cheap (cfprefsd), never at open.
    public static func conflicts(external: Bool) -> [GestureConflict] {
        for d in [GestureConflict.builtInDomain, GestureConflict.bluetoothDomain] { CFPreferencesAppSynchronize(d as CFString) }   // see System Settings' latest
        return GestureConflict.found(external: external) { domain, key in
            (CFPreferencesCopyAppValue(key as CFString, domain as CFString) as? NSNumber)?.intValue
        }
    }
}

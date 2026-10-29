import Foundation

/// macOS's own input source label by the caret (한/A), drawn by CursorUIViewService on every
/// switch. Quick switches in a row leave that service spinning at 100% CPU with its memory
/// growing until it is killed (probe 2026-10-29: 500 switches 50 ms apart, still 100% ten
/// seconds after). keyboard-itda switches for the person, so the label is off while it runs,
/// unless the person turns it back on; the person's own setting comes back on quit.
///
/// The global preference `TSMLanguageIndicatorEnabled` (`defaults write -g`), as System
/// Settings has no switch for it.
enum SystemIndicator {
    private static let key = "TSMLanguageIndicatorEnabled" as CFString
    /// What the person had before keyboard-itda changed it: "on", "off" or "unset".
    private static let originalKey = "systemIndicatorOriginal"

    /// Shows the label or hides it, keeping the person's own setting the first time.
    static func apply(shown: Bool) {
        if UserDefaults.standard.string(forKey: originalKey) == nil {
            let current = CFPreferencesCopyValue(key, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Bool
            UserDefaults.standard.set(current.map { $0 ? "on" : "off" } ?? "unset", forKey: originalKey)
        }
        write(shown ? nil : false)
    }

    /// The person's own setting back, as it was before keyboard-itda.
    static func restore() {
        guard let original = UserDefaults.standard.string(forKey: originalKey) else { return }
        write(original == "unset" ? nil : original == "on")
        UserDefaults.standard.removeObject(forKey: originalKey)
    }

    private static func write(_ value: Bool?) {
        CFPreferencesSetValue(key, value as CFPropertyList?, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }
}

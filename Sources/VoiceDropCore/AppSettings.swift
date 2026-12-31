import Foundation

/// The "Show menu bar icon" setting. `defaults write local.voicedrop
/// showMenuBarIcon -bool false` hides the icon.
public enum MenuBarIconSetting {
    public static let defaultsKey = "showMenuBarIcon"

    /// The stored Bool; shown when nothing is stored or the value is not a
    /// Bool, so a stray `0` or `"no"` never hides the icon by accident.
    public static func isShown(stored: Any?) -> Bool {
        // An NSNumber from defaults bridges 0 and 1 to Bool, so check that
        // it really is a boolean.
        if let number = stored as? NSNumber {
            return CFGetTypeID(number) == CFBooleanGetTypeID() ? number.boolValue : true
        }
        return true
    }
}

/// The one pill shown at launch when there is no menu bar icon to warn.
public enum LaunchNotice {
    /// The Orca notice when Orca is down and the icon is hidden; nil otherwise.
    public static func pill(status: OrcaStatus, iconShown: Bool) -> String? {
        iconShown ? nil : status.notice
    }
}

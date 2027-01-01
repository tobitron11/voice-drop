import Foundation

/// The Quick Mode tones: on or off, which macOS system sound plays at the
/// start and at the end, and how loud. Stored in defaults; anything invalid
/// falls back to the default.
public enum ChimeSettings {
    public static let enabledKey = "chimeEnabled"
    public static let startSoundKey = "chimeStartSound"
    public static let endSoundKey = "chimeEndSound"
    public static let volumeKey = "chimeVolume"

    /// System sounds in /System/Library/Sounds that are short enough for a cue.
    public static let sounds = ["Tink", "Pop", "Morse", "Ping", "Glass", "Bottle", "Purr", "Frog", "Funk", "Blow", "Hero", "Submarine"]
    public static let defaultStartSound = "Tink"
    public static let defaultEndSound = "Pop"
    public static let defaultVolume = 0.5
    /// Below this the tone is barely audible; off is the toggle's job.
    public static let minimumVolume = 0.05

    /// On unless a real `false` is stored.
    public static func isEnabled(stored: Any?) -> Bool {
        if let number = stored as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue }
        return true
    }

    public static func startSound(stored: Any?) -> String { sound(stored, fallback: defaultStartSound) }
    public static func endSound(stored: Any?) -> String { sound(stored, fallback: defaultEndSound) }

    private static func sound(_ stored: Any?, fallback: String) -> String {
        guard let name = stored as? String, sounds.contains(name) else { return fallback }
        return name
    }

    public static func volume(stored: Any?) -> Double {
        guard let number = stored as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return defaultVolume }
        let value = number.doubleValue
        guard value.isFinite else { return defaultVolume }
        return min(max(value, minimumVolume), 1)
    }
}

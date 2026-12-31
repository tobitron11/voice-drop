import Foundation
import VoiceDropCore

/// Loads the English table and points `L10n` at it, or back at German.
/// The Mac's preferred languages, ignoring Voice Drop's own `AppleLanguages`
/// override (which the app language setting writes, and which
/// `Locale.preferredLanguages` would otherwise return inside this app).
enum MacLanguages {
    static var preferred: [String] {
        CFPreferencesCopyValue("AppleLanguages" as CFString, kCFPreferencesAnyApplication,
                               kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String]
            ?? Locale.preferredLanguages
    }
}

@MainActor
enum Localization {
    /// "de" or "en", whatever is active now.
    private(set) static var active = "de"

    /// Switches every later `L10n.t` call. Views that are showing must be
    /// redrawn by the caller (`AppModel.uiLanguage` does that for SwiftUI).
    static func apply(_ choice: AppLanguage) {
        let language = choice.resolved(preferred: MacLanguages.preferred)
        active = language
        if language == "de" {
            L10n.lookup = { $0 }
            return
        }
        let table = loadTable(language)
        L10n.lookup = { table[$0] ?? $0 }
    }

    /// From the app bundle (`Contents/Resources/en.lproj`), or from the repo
    /// when running with `swift run`.
    private static func loadTable(_ language: String) -> [String: String] {
        var candidates: [URL] = []
        if let url = Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: nil, localization: language) {
            candidates.append(url)
        }
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        candidates.append(repo.appendingPathComponent("Resources/\(language).lproj/Localizable.strings"))
        for url in candidates {
            if let table = NSDictionary(contentsOf: url) as? [String: String] { return table }
        }
        FileLog.error("localization table not found")
        return [:]
    }
}

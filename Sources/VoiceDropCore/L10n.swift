import Foundation

/// The UI's text in the chosen language. The German text is the key; the app
/// sets `lookup` to its English table when English is chosen. German (the key
/// itself) is the default, also in tests.
public enum L10n {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var current: @Sendable (String) -> String = { $0 }

    /// Replaced when the language changes; read from any thread (the speech
    /// engines report on their own queues), so access is locked.
    public static var lookup: @Sendable (String) -> String {
        get { lock.withLock { current } }
        set { lock.withLock { current = newValue } }
    }

    public static func t(_ german: String) -> String { lookup(german) }

    /// For texts with `%@` / `%d` placeholders.
    public static func t(_ german: String, _ arguments: CVarArg...) -> String {
        String(format: lookup(german), arguments: arguments)
    }
}

/// The language of Voice Drop's own texts (not the speech recognition language).
public enum AppLanguage: String, CaseIterable, Sendable {
    /// Follow the Mac: German when it prefers German, else English.
    case system
    case german = "de"
    case english = "en"

    /// `defaults write local.voicedrop appLanguage en` (or `de`, `system`).
    public static let defaultsKey = "appLanguage"

    public static func from(stored: String?) -> AppLanguage {
        stored.flatMap(AppLanguage.init(rawValue:)) ?? .system
    }

    /// "de" or "en". For `.system`: the first preferred language that is one of
    /// the two; English for any other.
    public func resolved(preferred: [String]) -> String {
        switch self {
        case .german: return "de"
        case .english: return "en"
        case .system:
            for code in preferred {
                let lower = code.lowercased()
                if lower.hasPrefix("de") { return "de" }
                if lower.hasPrefix("en") { return "en" }
            }
            return "en"
        }
    }
}

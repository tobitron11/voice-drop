import Foundation
import Testing
@testable import VoiceDropCore

@Suite(.serialized) struct L10nTests {
    @Test func germanIsTheSourceText() {
        L10n.lookup = { $0 }
        #expect(L10n.t("Bereit") == "Bereit")
        #expect(L10n.t("An %@", "Chief of Staff") == "An Chief of Staff")
    }

    @Test func aTableTranslatesAndFormats() {
        let table = ["Bereit": "Ready", "An %@": "To %@"]
        L10n.lookup = { table[$0] ?? $0 }
        defer { L10n.lookup = { $0 } }
        #expect(L10n.t("Bereit") == "Ready")
        #expect(L10n.t("An %@", "Chief of Staff") == "To Chief of Staff")
        #expect(L10n.t("Nicht übersetzt") == "Nicht übersetzt")
    }

    @Test func appLanguageResolves() {
        #expect(AppLanguage.from(stored: nil) == .system)
        #expect(AppLanguage.from(stored: "en") == .english)
        #expect(AppLanguage.from(stored: "junk") == .system)
        #expect(AppLanguage.system.resolved(preferred: ["de-DE", "en-US"]) == "de")
        #expect(AppLanguage.system.resolved(preferred: ["en-GB"]) == "en")
        #expect(AppLanguage.system.resolved(preferred: ["fr-FR", "de-DE"]) == "de")
        #expect(AppLanguage.system.resolved(preferred: ["fr-FR"]) == "en")
        #expect(AppLanguage.german.resolved(preferred: ["en-US"]) == "de")
        #expect(AppLanguage.english.resolved(preferred: ["de-DE"]) == "en")
    }

    /// Every `L10n.t("…")` in the sources has an English entry with the same
    /// placeholders, so switching to English never shows German by accident.
    @Test func englishTableCoversEveryKey() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let tableURL = root.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        let table = try #require(NSDictionary(contentsOf: tableURL) as? [String: String], "en table unreadable")
        let pattern = try NSRegularExpression(pattern: #"L10n\.t\("((?:[^"\\]|\\.)*)""#)
        var missing: [String] = []
        var placeholders: [String] = []
        for dir in ["Sources/VoiceDrop", "Sources/VoiceDropCore"] {
            let folder = root.appendingPathComponent(dir)
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path) where name.hasSuffix(".swift") {
                let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
                for m in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let r = Range(m.range(at: 1), in: text) else { continue }
                    let key = String(text[r]).replacingOccurrences(of: #"\""#, with: "\"")
                    guard let english = table[key] else { missing.append("\(name): \(key)"); continue }
                    func count(_ s: String) -> Int { s.components(separatedBy: "%@").count + s.components(separatedBy: "%d").count }
                    if count(key) != count(english) { placeholders.append(key) }
                }
            }
        }
        #expect(missing.isEmpty, "missing English: \(missing)")
        #expect(placeholders.isEmpty, "placeholder mismatch: \(placeholders)")
    }
}

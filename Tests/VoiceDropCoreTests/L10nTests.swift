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
    /// placeholders in the same order, so switching to English never shows
    /// German by accident or formats an argument with the wrong type.
    @Test func englishTableCoversEveryKey() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let tableURL = root.appendingPathComponent("Resources/en.lproj/Localizable.strings")
        let table = try #require(NSDictionary(contentsOf: tableURL) as? [String: String], "en table unreadable")
        let call = try NSRegularExpression(pattern: #"L10n\.t\(\s*"((?:[^"\\]|\\.)*)""#)
        let anyCall = try NSRegularExpression(pattern: #"L10n\.t\("#)
        let placeholder = try NSRegularExpression(pattern: #"%(@|d|ld|lld|f)"#)
        func placeholders(_ s: String) -> [String] {
            placeholder.matches(in: s, range: NSRange(s.startIndex..., in: s)).compactMap { Range($0.range, in: s).map { String(s[$0]) } }
        }
        var missing: [String] = []
        var mismatched: [String] = []
        var unchecked: [String] = []
        for dir in ["Sources/VoiceDrop", "Sources/VoiceDropCore"] {
            let folder = root.appendingPathComponent(dir)
            guard let files = FileManager.default.enumerator(atPath: folder.path) else { continue }
            for case let name as String in files where name.hasSuffix(".swift") {
                let text = try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
                let all = NSRange(text.startIndex..., in: text)
                let literal = call.matches(in: text, range: all)
                // Every call must take a plain string literal, so this test can see its key.
                if anyCall.numberOfMatches(in: text, range: all) != literal.count || text.contains("L10n.t(\"\"\"") {
                    unchecked.append(name)
                }
                for m in literal {
                    guard let r = Range(m.range(at: 1), in: text) else { continue }
                    let key = String(text[r]).replacingOccurrences(of: "\\\"", with: "\"")
                    guard let english = table[key] else { missing.append("\(name): \(key)"); continue }
                    if placeholders(key) != placeholders(english) { mismatched.append(key) }
                }
            }
        }
        #expect(missing.isEmpty, "missing English: \(missing)")
        #expect(mismatched.isEmpty, "placeholder mismatch: \(mismatched)")
        #expect(unchecked.isEmpty, "L10n.t without a plain string literal in: \(unchecked)")
    }
}

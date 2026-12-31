import Testing
@testable import VoiceDropCore

@Suite struct SpeechLanguageTests {
    @Test func automaticIsStoredAsAuto() {
        #expect(SpeechLanguage.from(stored: "auto") == .automatic)
        #expect(SpeechLanguage.automatic.rawValue == "auto")
        #expect(SpeechLanguage.from(stored: nil) == .german)
        #expect(SpeechLanguage.from(stored: "xx") == .german)
    }

    @Test func appleLocaleFollowsTheSystemForAutomatic() {
        #expect(SpeechLanguage.automatic.appleLocale(preferred: ["de-AT", "en-US"]) == "de-DE")
        #expect(SpeechLanguage.automatic.appleLocale(preferred: ["en-GB"]) == "en-US")
        #expect(SpeechLanguage.automatic.appleLocale(preferred: ["fr-FR", "en-US"]) == "en-US")
        #expect(SpeechLanguage.automatic.appleLocale(preferred: ["fr-FR"]) == "de-DE")
        #expect(SpeechLanguage.automatic.appleLocale(preferred: []) == "de-DE")
    }

    @Test func fixedLanguagesKeepTheirLocale() {
        #expect(SpeechLanguage.german.appleLocale(preferred: ["en-US"]) == "de-DE")
        #expect(SpeechLanguage.english.appleLocale(preferred: ["de-DE"]) == "en-US")
    }

    @Test func modelHintIsNilForAutomatic() {
        #expect(SpeechLanguage.automatic.modelHint == nil)
        #expect(SpeechLanguage.german.modelHint == "de")
        #expect(SpeechLanguage.english.modelHint == "en")
    }
}

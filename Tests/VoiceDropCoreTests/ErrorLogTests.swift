import Foundation
import Testing
@testable import VoiceDropCore

@Suite struct ErrorLogTests {
    struct Leaky: LocalizedError {
        var errorDescription: String? { "Transkript: geheimer Text" }
    }

    let date = Date(timeIntervalSince1970: 0)

    @Test func lineHasMessageDomainAndCodeOnly() {
        let error = NSError(domain: "kAFAssistantErrorDomain", code: 1101,
                            userInfo: [NSLocalizedDescriptionKey: "geheimer Text"])
        let line = ErrorLog.line("recognition failed", error: error, date: date)
        #expect(line == "1970-01-01T00:00:00Z ERROR recognition failed [kAFAssistantErrorDomain 1101]\n")
    }

    @Test func localizedDescriptionNeverAppears() {
        let line = ErrorLog.line("send failed", error: Leaky(), date: date)
        #expect(!line.contains("geheim"))
        #expect(!line.contains("Transkript"))
    }

    @Test func oddDomainsAreCleaned() {
        let error = NSError(domain: "has spaces \"and quotes\"", code: 1)
        let line = ErrorLog.line("x", error: error, date: date)
        #expect(line.hasSuffix("[hasspacesandquotes 1]\n"))
    }

    @Test func codeVariant() {
        #expect(ErrorLog.line("hotkey not registered", code: -9878, date: date)
                == "1970-01-01T00:00:00Z ERROR hotkey not registered [-9878]\n")
    }
}

import Foundation
import Testing
@testable import VoiceDropCore

struct RequirementsTests {
    private func row(_ kind: Requirement.Kind, _ rows: [Requirement]) -> Requirement? {
        rows.first { $0.kind == kind }
    }

    @Test func everythingInPlace() {
        let rows = Requirement.rows(orca: .running, models: 2, hasVAD: true)
        #expect(rows.map(\.kind) == [.orcaInstalled, .orcaRunning, .speechModels])
        #expect(rows.allSatisfy { $0.state == .ok })
        #expect(row(.orcaInstalled, rows)?.action == nil)
        #expect(row(.orcaRunning, rows)?.action == nil)
        // More models can always be added in Orca.
        #expect(row(.speechModels, rows)?.action == .openOrca)
        #expect(row(.speechModels, rows)?.detail.contains("2") == true)
        #expect(row(.speechModels, rows)?.detail.contains(orcaVoiceSettingsPath) == true)
    }

    @Test func orcaMissingOffersTheDownload() {
        let rows = Requirement.rows(orca: .notFound, models: 0, hasVAD: false)
        #expect(row(.orcaInstalled, rows)?.state == .missing)
        #expect(row(.orcaInstalled, rows)?.action == .downloadOrca)
        #expect(row(.orcaRunning, rows)?.state == .missing)
        #expect(row(.orcaRunning, rows)?.action == nil)
        // Nothing to open for models without Orca.
        #expect(row(.speechModels, rows)?.action == nil)
        #expect(row(.speechModels, rows)?.state == .optional)
    }

    @Test func aWrongCustomPathIsNamed() {
        let installed = row(.orcaInstalled, Requirement.rows(orca: .notFound, models: 0, hasVAD: false, customPath: "/opt/orca"))
        #expect(installed?.detail.contains("/opt/orca") == true)
        #expect(installed?.action == .downloadOrca)
    }

    @Test func orcaNotRunningOffersToStartIt() {
        let rows = Requirement.rows(orca: .notRunning, models: 1, hasVAD: true)
        #expect(row(.orcaInstalled, rows)?.state == .ok)
        #expect(row(.orcaRunning, rows)?.state == .missing)
        #expect(row(.orcaRunning, rows)?.action == .startOrca)
        #expect(row(.speechModels, rows)?.state == .ok)
    }

    @Test func noModelsIsOptional() {
        let models = row(.speechModels, Requirement.rows(orca: .running, models: 0, hasVAD: true))
        #expect(models?.state == .optional)
        #expect(models?.action == .openOrca)
        #expect(models?.detail.contains(orcaVoiceSettingsPath) == true)
    }

    @Test func modelsWithoutVADAreAProblem() {
        let models = row(.speechModels, Requirement.rows(orca: .running, models: 3, hasVAD: false))
        #expect(models?.state == .missing)
        #expect(models?.detail.contains("Silero VAD") == true)
    }

    @Test func beforeTheFirstAnswerOrcaIsBeingChecked() {
        let rows = Requirement.rows(orca: nil, models: 0, hasVAD: false)
        #expect(row(.orcaInstalled, rows)?.state == .checking)
        #expect(row(.orcaRunning, rows)?.state == .checking)
        #expect(rows.compactMap(\.action) == [.openOrca])
    }

    @Test func linksAreHTTPS() {
        for link in ExternalLink.allCases {
            #expect(link.url.scheme == "https")
        }
        #expect(ExternalLink.buyMeACoffee.url.absoluteString == "https://buymeacoffee.com/tobitron")
        #expect(ExternalLink.linkedIn.url.absoluteString == "https://www.linkedin.com/in/tobias-plewka")
        #expect(ExternalLink.repository.url.absoluteString == "https://github.com/tobitron11/voice-drop")
    }

    @Test func orcaBundleFromTheCLIPath() {
        #expect(OrcaApp.bundleURL(cliPath: "/Applications/Orca.app/Contents/Resources/bin/orca")?.path == "/Applications/Orca.app")
        #expect(OrcaApp.bundleURL(cliPath: "/Users/me/Apps/Orca Beta.app/Contents/Resources/bin/orca")?.path == "/Users/me/Apps/Orca Beta.app")
        #expect(OrcaApp.bundleURL(cliPath: "/usr/local/bin/orca") == nil)
        #expect(OrcaApp.bundleURL(cliPath: "orca") == nil)
    }
}

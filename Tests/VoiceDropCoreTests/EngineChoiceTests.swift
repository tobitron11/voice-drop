import Foundation
import Testing
@testable import VoiceDropCore

@Suite struct EngineChoiceTests {
    private func model(_ folder: String) -> InstalledModel {
        InstalledModel(folderName: folder, displayName: folder, fileURL: URL(fileURLWithPath: "/m/\(folder)/x.gguf"))
    }
    private func orca(_ m: String) -> OrcaVoiceSettings {
        OrcaVoiceSettings(sttModel: m, modelsDir: nil, dictationLanguage: nil)
    }

    @Test func parsesStoredValues() {
        #expect(EngineChoice(stored: "apple") == .apple)
        #expect(EngineChoice(stored: "orca") == .orca)
        #expect(EngineChoice(stored: "model:abc") == .model(folder: "abc"))
        #expect(EngineChoice(stored: "") == .apple)
        #expect(EngineChoice(stored: nil) == .apple)
        #expect(EngineChoice(stored: "model:") == .apple)
        #expect(EngineChoice(stored: "junk") == .apple)
    }

    @Test func roundTrip() {
        for c in [EngineChoice.apple, .orca, .model(folder: "abc")] {
            #expect(EngineChoice(stored: c.stored) == c)
        }
        #expect(EngineChoice.defaultsKey == "speechEngine")
    }

    @Test func appleAlwaysApple() {
        let r = EngineChoice.resolve(.apple, installed: [model("a")], orca: orca("a"))
        #expect(r == EngineResolution(engine: .apple, notice: nil))
    }

    @Test func orcaResolvesToItsModel() {
        let a = model("a")
        let r = EngineChoice.resolve(.orca, installed: [model("b"), a], orca: orca("a"))
        #expect(r == EngineResolution(engine: .local(a), notice: nil))
    }

    @Test func orcaWithoutSettingsFallsBackToAppleWithNotice() {
        let r = EngineChoice.resolve(.orca, installed: [model("a")], orca: nil)
        #expect(r == EngineResolution(engine: .apple, notice: .orcaSettingsUnreadable))
    }

    @Test func orcaModelNotInstalledFallsBack() {
        let r = EngineChoice.resolve(.orca, installed: [model("b")], orca: orca("a"))
        #expect(r == EngineResolution(engine: .apple, notice: .orcaModelNotInstalled("a")))
    }

    @Test func chosenModelMissingFallsBackAndKeepsNotice() {
        let choice = EngineChoice(stored: "model:gone")
        let r = EngineChoice.resolve(choice, installed: [model("b")], orca: nil)
        #expect(r == EngineResolution(engine: .apple, notice: .modelMissing("gone")))
        #expect(choice.stored == "model:gone")
    }

    @Test func chosenModelPresent() {
        let a = model("a")
        let r = EngineChoice.resolve(.model(folder: "a"), installed: [a], orca: nil)
        #expect(r == EngineResolution(engine: .local(a), notice: nil))
    }
}

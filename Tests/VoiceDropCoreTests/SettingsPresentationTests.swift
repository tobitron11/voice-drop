import Foundation
import Testing
@testable import VoiceDropCore

@Suite struct SettingsPresentationTests {
    private func model(_ folder: String, _ name: String? = nil) -> InstalledModel {
        InstalledModel(folderName: folder, displayName: name ?? folder, fileURL: URL(fileURLWithPath: "/m/\(folder)/x.gguf"))
    }
    private func orca(_ m: String) -> OrcaVoiceSettings {
        OrcaVoiceSettings(sttModel: m, modelsDir: nil, dictationLanguage: nil)
    }
    private func rows(_ choice: EngineChoice = .apple, installed: [InstalledModel] = [], orca: OrcaVoiceSettings? = nil,
                      loaded: Set<String> = [], failed: Set<String> = []) -> [EngineRow] {
        EngineRow.rows(choice: choice, installed: installed, orca: orca, loaded: loaded, failed: failed)
    }

    @Test func appleRowAlwaysFirst() {
        let r = rows(installed: [model("a")], orca: orca("a"))
        #expect(r.first?.choice == .apple)
        #expect(r.first?.title == "Apple")
        #expect(r.first?.detail == "Text erscheint Wort für Wort")
        #expect(r.first?.pill == .live)
        #expect(rows().count == 1)
    }

    @Test func orcaRowOnlyWhenReadableAndInstalled() {
        #expect(!rows(installed: [model("a")], orca: nil).contains { $0.choice == .orca })
        #expect(!rows(installed: [model("a")], orca: orca("b")).contains { $0.choice == .orca })
        let r = rows(installed: [model("a", "Parakeet")], orca: orca("a"))
        #expect(r[1].choice == .orca)
        #expect(r[1].title == "Wie Orca · Parakeet")
        #expect(r[1].detail == "Folgt Orcas Auswahl · Text pro Satz")
    }

    @Test func oneRowPerInstalledModel() {
        let r = rows(installed: [model("a", "A"), model("b", "B")])
        #expect(r.map(\.title) == ["Apple", "A", "B"])
        #expect(r[1].detail == "Fest, auch wenn Orca wechselt · Text pro Satz")
        #expect(r[1].choice == .model(folder: "a"))
    }

    @Test func pillsFollowLoadedAndFailed() {
        let r = rows(installed: [model("a"), model("b"), model("c")], loaded: ["a", "c"], failed: ["c"])
        #expect(r[1].pill == .loaded)
        #expect(r[2].pill == .ready)
        #expect(r[3].pill == .failed)
        let withOrca = rows(installed: [model("a")], orca: orca("a"), loaded: ["a"])
        #expect(withOrca[1].pill == .loaded)
        #expect(EnginePill.live.label == "Live")
        #expect(EnginePill.loaded.label == "Geladen")
        #expect(EnginePill.ready.label == "Bereit")
        #expect(EnginePill.failed.label == "Nicht geladen")
    }

    @Test func selectedFollowsTheStoredChoice() {
        let installed = [model("a")]
        #expect(rows(.apple, installed: installed).map(\.selected) == [true, false])
        #expect(rows(.model(folder: "a"), installed: installed).map(\.selected) == [false, true])
        #expect(rows(.orca, installed: installed, orca: orca("a")).map(\.selected) == [false, true, false])
        #expect(rows(.model(folder: "gone"), installed: installed).allSatisfy { !$0.selected })
        #expect(rows(.orca, installed: installed, orca: nil).allSatisfy { !$0.selected })
    }

    @Test func idsAreTheStoredValues() {
        let r = rows(installed: [model("a")], orca: orca("a"))
        #expect(r.map(\.id) == ["apple", "orca", "model:a"])
    }

    @Test func statusRecordingWins() {
        for o in [nil, OrcaStatus.running, .notRunning, .notFound] {
            let s = StatusSummary.make(orca: o, recording: true)
            #expect(s == StatusSummary(tone: .recording, title: "Nimmt auf", subtitle: "Sprich jetzt"))
        }
    }

    @Test func statusOrcaStates() {
        let a = StatusSummary.make(orca: .notRunning, recording: false)
        #expect(a.tone == .warning && a.title == "Orca läuft nicht" && a.subtitle == "Aufnehmen geht, Senden nicht")
        let b = StatusSummary.make(orca: .notFound, recording: false)
        #expect(b.tone == .warning && b.title == "Orca nicht gefunden" && b.subtitle == "Aufnehmen geht, Senden nicht")
        let c = StatusSummary.make(orca: .running, recording: false)
        #expect(c.tone == .ok && c.title == "Bereit" && c.subtitle == "Halten zum Sprechen, tippen fürs Panel")
    }

    @Test func statusUnknownIsReady() {
        let s = StatusSummary.make(orca: nil, recording: false)
        #expect(s == StatusSummary(tone: .ok, title: "Bereit", subtitle: "Halten zum Sprechen, tippen fürs Panel"))
    }
}

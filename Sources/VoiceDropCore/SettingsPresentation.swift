import Foundation

public enum EnginePill: Equatable, Sendable {
    case live, loaded, ready, failed

    public var label: String {
        switch self {
        case .live: "Live"
        case .loaded: "Geladen"
        case .ready: "Bereit"
        case .failed: "Nicht geladen"
        }
    }
}

public struct EngineRow: Equatable, Sendable, Identifiable {
    public let choice: EngineChoice
    public let title: String
    public let detail: String
    public let pill: EnginePill
    public let selected: Bool
    public var id: String { choice.stored }

    /// `loaded` and `failed` hold model folder names.
    public static func rows(
        choice: EngineChoice,
        installed: [InstalledModel],
        orca: OrcaVoiceSettings?,
        loaded: Set<String>,
        failed: Set<String>
    ) -> [EngineRow] {
        func pill(_ folder: String) -> EnginePill {
            if failed.contains(folder) { return .failed }
            return loaded.contains(folder) ? .loaded : .ready
        }
        var result = [EngineRow(
            choice: .apple, title: "Apple", detail: "Text erscheint Wort für Wort",
            pill: .live, selected: choice == .apple)]
        if let orca, let m = installed.first(where: { $0.folderName == orca.sttModel }) {
            result.append(EngineRow(
                choice: .orca, title: "Wie Orca · \(m.displayName)",
                detail: "Folgt Orcas Auswahl · Text pro Satz",
                pill: pill(m.folderName), selected: choice == .orca))
        }
        for m in installed {
            let c = EngineChoice.model(folder: m.folderName)
            result.append(EngineRow(
                choice: c, title: m.displayName,
                detail: "Fest, auch wenn Orca wechselt · Text pro Satz",
                pill: pill(m.folderName), selected: choice == c))
        }
        return result
    }
}

public struct StatusSummary: Equatable, Sendable {
    public enum Tone: Equatable, Sendable { case ok, recording, warning }

    public let tone: Tone
    public let title: String
    public let subtitle: String

    public init(tone: Tone, title: String, subtitle: String) {
        self.tone = tone
        self.title = title
        self.subtitle = subtitle
    }

    public static func make(orca: OrcaStatus?, recording: Bool) -> StatusSummary {
        if recording {
            return StatusSummary(tone: .recording, title: "Nimmt auf", subtitle: "Sprich jetzt")
        }
        switch orca {
        case .notRunning:
            return StatusSummary(tone: .warning, title: "Orca läuft nicht", subtitle: "Aufnehmen geht, Senden nicht")
        case .notFound:
            return StatusSummary(tone: .warning, title: "Orca nicht gefunden", subtitle: "Aufnehmen geht, Senden nicht")
        case .running, nil:
            return StatusSummary(tone: .ok, title: "Bereit", subtitle: "Halten zum Sprechen, tippen fürs Panel")
        }
    }
}

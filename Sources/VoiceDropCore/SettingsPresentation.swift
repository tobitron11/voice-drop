import Foundation

public enum EnginePill: Equatable, Sendable {
    case live, loaded, ready, failed

    public var label: String {
        switch self {
        case .live: L10n.t("Live")
        case .loaded: L10n.t("Geladen")
        case .ready: L10n.t("Bereit")
        case .failed: L10n.t("Nicht geladen")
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
            choice: .apple, title: "Apple", detail: L10n.t("Text erscheint Wort für Wort"),
            pill: .live, selected: choice == .apple)]
        if let orca, let m = installed.first(where: { $0.folderName == orca.sttModel }) {
            result.append(EngineRow(
                choice: .orca, title: L10n.t("Wie Orca · %@", m.displayName),
                detail: L10n.t("Folgt Orcas Auswahl · Text pro Satz"),
                pill: pill(m.folderName), selected: choice == .orca))
        }
        for m in installed {
            let c = EngineChoice.model(folder: m.folderName)
            result.append(EngineRow(
                choice: c, title: m.displayName,
                detail: L10n.t("Fest, auch wenn Orca wechselt · Text pro Satz"),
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
            return StatusSummary(tone: .recording, title: L10n.t("Nimmt auf"), subtitle: L10n.t("Sprich jetzt"))
        }
        switch orca {
        case .notRunning:
            return StatusSummary(tone: .warning, title: L10n.t("Orca läuft nicht"), subtitle: L10n.t("Aufnehmen geht, Senden nicht"))
        case .notFound:
            return StatusSummary(tone: .warning, title: L10n.t("Orca nicht gefunden"), subtitle: L10n.t("Aufnehmen geht, Senden nicht"))
        case .running, nil:
            return StatusSummary(tone: .ok, title: L10n.t("Bereit"), subtitle: L10n.t("Halten zum Sprechen, tippen fürs Panel"))
        }
    }
}

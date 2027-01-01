import Foundation

/// Web pages Voice Drop can open in the browser. The app itself fetches nothing.
public enum ExternalLink: CaseIterable, Sendable {
    case orcaDownload, buyMeACoffee, linkedIn, repository

    public var url: URL {
        switch self {
        case .orcaDownload: URL(string: "https://github.com/stablyai/orca")!
        case .buyMeACoffee: URL(string: "https://buymeacoffee.com/tobitron")!
        case .linkedIn: URL(string: "https://www.linkedin.com/in/tobias-plewka")!
        case .repository: URL(string: "https://github.com/tobitron11/voice-drop")!
        }
    }
}

/// Where Orca's speech models are installed, as Orca's own menu names it.
/// Orca's interface is English, so this stays English in both languages.
public let orcaVoiceSettingsPath = "Settings → Voice"

/// One thing Voice Drop needs from outside itself, as the settings window lists it.
public struct Requirement: Equatable, Sendable, Identifiable {
    public enum Kind: Sendable { case orcaInstalled, orcaRunning, speechModels }

    public enum State: Equatable, Sendable {
        case ok
        case missing
        /// Not needed; Voice Drop works without it.
        case optional
        /// The first answer from Orca is still out.
        case checking
    }

    public enum Action: Equatable, Sendable {
        /// Open Orca's download page.
        case downloadOrca
        /// Start Orca (it is installed but not running).
        case startOrca
        /// Bring Orca forward, to install speech models there.
        case openOrca
    }

    public let kind: Kind
    public let title: String
    public let detail: String
    public let state: State
    public let action: Action?
    public var id: Kind { kind }

    /// `orca` is nil until the first status answer. `models` counts the speech
    /// models in Orca's model folder; `hasVAD` is whether Silero VAD is there too.
    /// `customPath` is the Orca CLI path when it was set by hand (not the default):
    /// then "not found" may just be a wrong path, and the row says so.
    public static func rows(orca: OrcaStatus?, models: Int, hasVAD: Bool, customPath: String? = nil) -> [Requirement] {
        let installed: Requirement
        let running: Requirement
        switch orca {
        case nil:
            installed = Requirement(kind: .orcaInstalled, title: "Orca", detail: L10n.t("Wird geprüft…"), state: .checking, action: nil)
            running = Requirement(kind: .orcaRunning, title: L10n.t("Orca läuft"), detail: L10n.t("Wird geprüft…"), state: .checking, action: nil)
        case .notFound?:
            let detail = customPath.map { L10n.t("Kein Orca unter %@. Pfad prüfen oder Orca installieren.", $0) }
                ?? L10n.t("Nicht gefunden. Voice Drop sendet über Orca, ohne Orca geht nur Diktieren.")
            installed = Requirement(kind: .orcaInstalled, title: "Orca", detail: detail, state: .missing, action: .downloadOrca)
            running = Requirement(kind: .orcaRunning, title: L10n.t("Orca läuft"), detail: L10n.t("Erst Orca installieren"), state: .missing, action: nil)
        case .notRunning?:
            installed = Requirement(kind: .orcaInstalled, title: "Orca", detail: L10n.t("Installiert"), state: .ok, action: nil)
            running = Requirement(kind: .orcaRunning, title: L10n.t("Orca läuft"), detail: L10n.t("Zum Senden muss Orca laufen"), state: .missing, action: .startOrca)
        case .running?:
            installed = Requirement(kind: .orcaInstalled, title: "Orca", detail: L10n.t("Installiert"), state: .ok, action: nil)
            running = Requirement(kind: .orcaRunning, title: L10n.t("Orca läuft"), detail: L10n.t("Bots und Chats sind erreichbar"), state: .ok, action: nil)
        }
        return [installed, running, speechModels(orca: orca, models: models, hasVAD: hasVAD)]
    }

    private static func speechModels(orca: OrcaStatus?, models: Int, hasVAD: Bool) -> Requirement {
        // Models are installed in Orca; without Orca there is nothing to open.
        let open: Action? = orca == .notFound ? nil : .openOrca
        let title = L10n.t("Sprachmodelle aus Orca")
        if models == 0 {
            return Requirement(
                kind: .speechModels, title: title,
                detail: L10n.t("Optional. In Orca unter %@ installieren, sonst erkennt Apple.", orcaVoiceSettingsPath),
                state: .optional, action: open)
        }
        if !hasVAD {
            return Requirement(
                kind: .speechModels, title: title,
                detail: L10n.t("Silero VAD fehlt. In Orca unter %@ installieren.", orcaVoiceSettingsPath),
                state: .missing, action: open)
        }
        let count = models == 1 ? L10n.t("1 Modell") : L10n.t("%ld Modelle", models)
        return Requirement(
            kind: .speechModels, title: title,
            detail: L10n.t("%@ · weitere in Orca unter %@", count, orcaVoiceSettingsPath),
            state: .ok, action: open)
    }
}

/// Finds Orca's app bundle from the path of its CLI.
public enum OrcaApp {
    public static let bundleIdentifier = "com.stablyai.orca"

    /// `/Applications/Orca.app/Contents/Resources/bin/orca` → `/Applications/Orca.app`.
    /// nil when no folder on the path ends in `.app`.
    public static func bundleURL(cliPath: String) -> URL? {
        guard cliPath.hasPrefix("/") else { return nil }
        var url = URL(fileURLWithPath: cliPath).standardizedFileURL
        while url.path != "/" {
            url.deleteLastPathComponent()
            if url.pathExtension == "app" { return url }
        }
        return nil
    }
}

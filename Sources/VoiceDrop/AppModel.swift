import Foundation
import SwiftUI
import VoiceDropCore

/// The pages of the settings window, in the order of the sidebar.
enum SettingsPage: String, CaseIterable, Identifiable {
    case general, recording, recognition, destinations, appearance, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: L10n.t("Allgemein")
        case .recording: L10n.t("Aufnahme")
        case .recognition: L10n.t("Erkennung")
        case .destinations: L10n.t("Senden an")
        case .appearance: L10n.t("Darstellung")
        case .about: L10n.t("Über")
        }
    }

    /// The tile color of the sidebar, as in the mockup.
    var tileColor: Color {
        switch self {
        case .general: Color(red: 0x8E / 255, green: 0x8E / 255, blue: 0x93 / 255)
        case .recording: Color(red: 0xFF / 255, green: 0x5A / 255, blue: 0x4F / 255)
        case .recognition: Color(red: 0x6B / 255, green: 0x72 / 255, blue: 0xFF / 255)
        case .destinations: Color(red: 0x2F / 255, green: 0x9B / 255, blue: 0xFF / 255)
        case .appearance: Color(red: 0xFF / 255, green: 0x6F / 255, blue: 0xA8 / 255)
        case .about: Color(red: 0x5B / 255, green: 0x5B / 255, blue: 0x66 / 255)
        }
    }

    /// SF Symbol shown in the tile.
    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .recording: "mic.fill"
        case .recognition: "waveform"
        case .destinations: "paperplane.fill"
        case .appearance: "sparkles"
        case .about: "info"
        }
    }
}

/// One permission as the settings window shows it.
struct PermissionRow: Identifiable, Equatable {
    enum Kind { case microphone, speech }

    let kind: Kind
    let title: String
    let detail: String?
    let allowed: Bool
    /// The button label when the permission is not granted ("Erlauben", "Öffnen…").
    let actionTitle: String?
    var id: Kind { kind }
}

/// What the new UI can ask the app to do. Every closure calls the code path
/// of `AppController` that writes the same `defaults` key as before.
struct AppActions {
    var chooseDestination: (Destination) -> Void
    /// Star or unstar a destination; favorites come first in every picker.
    var toggleFavorite: (Destination) -> Void
    var chooseEngine: (EngineChoice) -> Void
    var chooseLanguage: (SpeechLanguage) -> Void
    var chooseMicrophone: (String?) -> Void
    var setPushToTalk: (Bool) -> Void
    var setTransparency: (Double) -> Void
    var setChimeEnabled: (Bool) -> Void
    var setChimeSound: (DropMachine.Chime, String) -> Void
    var setChimeVolume: (Double) -> Void
    var previewChime: (DropMachine.Chime) -> Void
    var setIconShown: (Bool) -> Void
    var setDebugSpeech: (Bool) -> Void
    var setAppLanguage: (AppLanguage) -> Void
    var startHotkeyRecording: () -> Void
    var cancelHotkeyRecording: () -> Void
    var recheckOrca: () -> Void
    var openSettings: (SettingsPage?) -> Void
    var permission: (PermissionRow.Kind) -> Void
    var revealLicenses: () -> Void
    var revealErrorLog: () -> Void
    var setOpenAtLogin: (Bool) -> Void
    var openLoginItemsSettings: () -> Void
    /// Download, start or open Orca, from a requirement row or an Orca notice.
    var requirement: (Requirement.Action) -> Void
    /// Opens a web page in the browser.
    var openLink: (ExternalLink) -> Void
    var quit: () -> Void

    /// Does nothing. For rendering views without an app behind them.
    static func inert() -> AppActions { AppActions(
        chooseDestination: { _ in }, toggleFavorite: { _ in }, chooseEngine: { _ in }, chooseLanguage: { _ in },
        chooseMicrophone: { _ in }, setPushToTalk: { _ in }, setTransparency: { _ in },
        setChimeEnabled: { _ in }, setChimeSound: { _, _ in }, setChimeVolume: { _ in }, previewChime: { _ in },
        setIconShown: { _ in }, setDebugSpeech: { _ in }, setAppLanguage: { _ in }, startHotkeyRecording: {}, cancelHotkeyRecording: {}, recheckOrca: {},
        openSettings: { _ in }, permission: { _ in }, revealLicenses: {}, revealErrorLog: {},
        setOpenAtLogin: { _ in }, openLoginItemsSettings: {}, requirement: { _ in }, openLink: { _ in }, quit: {}) }
}

/// Everything the popover and the settings window show. `AppController` keeps
/// it up to date (`refreshModel()`); the views change things only through `actions`.
@MainActor
final class AppModel: ObservableObject {
    @Published var status = StatusSummary.make(orca: nil, recording: false)
    @Published var orcaNotice: String?
    /// The last answer of `orca status`; nil until the first one.
    @Published var orcaStatus: OrcaStatus?
    /// The Orca CLI path was set by hand (`orcaPath` or `VOICEDROP_ORCA`).
    @Published var orcaPathIsCustom = false
    @Published var hotkeyCaps: [String] = []
    @Published var hotkeyNote: String?
    /// True while the settings window records a new hotkey.
    @Published var hotkeyRecording = false
    /// The keys held so far while recording (or a refused combination).
    @Published var hotkeyPreviewCaps: [String] = []
    @Published var hotkeyRecordingHint: String?
    @Published var hotkeyRecordingIsError = false
    @Published var destinationQuery = ""
    @Published var destinations = DestinationList.make(directory: nil, query: "")
    /// nil until you pick one; there is no default.
    @Published var currentDestination: Destination?
    @Published var destinationNotice: String?
    @Published var engineRows: [EngineRow] = []
    @Published var engineNote: String?
    @Published var language = SpeechLanguage.default
    @Published var onDeviceLanguages: Set<SpeechLanguage> = Set(SpeechLanguage.allCases)
    @Published var microphones: [AudioInputDevice] = []
    @Published var microphoneUID: String?
    @Published var microphoneNote: String?
    @Published var pushToTalk = false
    @Published var transparency = 0.0
    @Published var chimeEnabled = true
    @Published var chimeStartSound = ChimeSettings.defaultStartSound
    @Published var chimeEndSound = ChimeSettings.defaultEndSound
    @Published var chimeVolume = ChimeSettings.defaultVolume
    @Published var iconShown = true
    /// Voice Drop is registered as a login item (also while macOS waits for approval).
    @Published var openAtLogin = false
    /// Registered, but the user still has to allow it under Login Items.
    @Published var loginItemNeedsApproval = false
    @Published var permissions: [PermissionRow] = []
    /// Orca and its speech models, for the "Voraussetzungen" card.
    @Published var requirements: [Requirement] = []
    @Published var debugSpeech = false
    @Published var page = SettingsPage.general
    /// The chosen language of Voice Drop's own texts.
    @Published var appLanguage = AppLanguage.system
    /// The language the texts are in right now ("de" or "en"); changing it
    /// redraws every view, which then reads its texts again.
    @Published var uiLanguage = "de"

    let actions: AppActions

    init(actions: AppActions) {
        self.actions = actions
    }

    /// The row of the chosen engine, for the popover's "Erkennung" row.
    var selectedEngineRow: EngineRow? { engineRows.first(where: \.selected) }

    /// True when Apple's recognizer does the work (chosen, or standing in for a
    /// model that is missing or failed). Only then do Apple's on-device models matter.
    var appleInUse: Bool {
        guard let row = selectedEngineRow else { return true }
        return row.choice == .apple || engineNote != nil
    }

    /// The name of the chosen microphone, "Systemstandard" when none is chosen or it is gone.
    var microphoneTitle: String {
        microphones.first(where: { $0.uid == microphoneUID })?.name ?? L10n.t("Systemstandard")
    }
}

import Foundation

/// What the Quick Mode pill shows for one drop state: icon, text and extras.
public struct PillPresentation: Equatable, Sendable {
    public enum Icon: Equatable, Sendable {
        case recordingDot, spinner, check, warning, none
    }

    public let icon: Icon
    public let text: String
    public let shimmer: Bool
    public let showsWaveform: Bool
    public let escHint: Bool

    /// nil for a nil kind: no pill.
    public init?(kind: DropMachine.HUDKind?, escAvailable: Bool) {
        guard let kind else { return nil }
        switch kind {
        case .listening:
            self.init(.recordingDot, L10n.t("Hört zu"), shimmer: false, waveform: true, esc: escAvailable)
        case .transcribing:
            self.init(.spinner, L10n.t("Verarbeite…"), shimmer: true, waveform: false, esc: escAvailable)
        case .sending:
            self.init(.spinner, L10n.t("Sende…"), shimmer: false, waveform: false, esc: false)
        case .sent(let label):
            self.init(.check, L10n.t("An %@", label), shimmer: false, waveform: false, esc: false)
        case .nothingUnderstood:
            self.init(.none, L10n.t("Nichts verstanden"), shimmer: false, waveform: false, esc: false)
        case .cancelled:
            self.init(.none, L10n.t("Abgebrochen"), shimmer: false, waveform: false, esc: false)
        case .error(let message):
            self.init(.warning, message, shimmer: false, waveform: false, esc: false)
        }
    }

    private init(_ icon: Icon, _ text: String, shimmer: Bool, waveform: Bool, esc: Bool) {
        self.icon = icon
        self.text = text
        self.shimmer = shimmer
        self.showsWaveform = waveform
        self.escHint = esc
    }
}

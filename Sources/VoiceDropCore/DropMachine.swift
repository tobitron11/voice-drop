import Foundation

/// The state machine behind one voice drop: press, talk, release, send, show
/// feedback. It is pure: it takes events and returns effects. The app runs the
/// effects (audio, speech, process, timers) and feeds the results back in.
///
///     idle ──press──▶ listening ──release ≥ 0.3 s──▶ transcribing ──text──▶ sending ──ok──▶ done(sent)
///                        │                               │                      └──fail──▶ done(error)
///                        └─release < 0.3 s──▶ normalMode └──empty──▶ done(nothingUnderstood)
///     done ──timer──▶ idle        any failure ──▶ done(error)
///     normalMode ──closed──▶ idle, or done(sent) when the panel sent something
///
/// A tap (released in under 0.3 s) opens Normal Mode, the quick-entry panel.
/// While it is open, the hotkey is the panel's push-to-talk key.
public struct DropMachine: Equatable, Sendable {
    public enum Feedback: Equatable, Sendable {
        case sent(to: String)
        case nothingUnderstood
        case error(String)
        /// The user threw the recording away (Esc).
        case cancelled
    }

    public enum State: Equatable, Sendable {
        case idle
        case listening(since: Double)
        case transcribing(holdSeconds: Double)
        case sending
        case done(Feedback)
        /// The quick-entry panel is open; it owns recording and sending.
        case normalMode
    }

    public enum Event: Equatable, Sendable {
        /// Hotkey went down. `at` is a monotonic time in seconds.
        case pressed(at: Double)
        /// Hotkey came up.
        case released(at: Double)
        /// The final transcript (or the best one when the wait timed out).
        case transcript(String?)
        /// Recording or recognition could not start or broke off.
        case failed(String)
        /// `label` is the destination as the pill names it.
        case sendSucceeded(label: String)
        case sendFailed(String)
        /// A feedback timer ran out. Stale tokens are ignored.
        case feedbackExpired(token: Int)
        /// The panel closed. `sentTo` is the destination label when it sent.
        case normalModeClosed(sentTo: String?)
        /// The hold threshold passed since the press at `since`. Only then is
        /// the press known not to be a tap, and the "listening" pill may show.
        case holdElapsed(since: Double)
        /// The user pressed Esc during a Quick Mode drop.
        case cancelRequested
    }

    public enum Effect: Equatable, Sendable {
        case startRecording
        /// Throw the recording away (short tap, or an error).
        case cancelRecording
        /// Stop the audio and wait up to `SendPolicy.finalResultTimeout` for the final text.
        case finishRecording
        case send(InboxText)
        case dismissAfter(seconds: Double, token: Int)
        case openNormalMode
        /// The hotkey went down (true) or up (false) while the panel is open.
        case panelHotkey(down: Bool)
        /// Send `.holdElapsed(since:)` after `after` seconds.
        case confirmHold(after: Double, since: Double)
    }

    /// Wraps the transcript so it never ends up in a log by accident through
    /// string interpolation of an effect.
    public struct InboxText: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        public let value: String
        public init(_ value: String) { self.value = value }
        public var description: String { "<\(value.count) chars>" }
        public var debugDescription: String { description }
    }

    public static let sentFeedbackSeconds = 1.5
    public static let emptyFeedbackSeconds = 1.5
    public static let errorFeedbackSeconds = 2.5
    public static let cancelledFeedbackSeconds = 1.0

    public private(set) var state: State = .idle
    private var timerToken = 0
    /// When the hotkey last went down, until it comes up again. Lets a tap
    /// open Normal Mode even when recording failed at once (no permission).
    private var pressedAt: Double?
    /// The listening pill stays hidden until the hold threshold passed, so a
    /// tap (which opens Normal Mode) never flashes it.
    private var holdConfirmed = false

    public init() {}

    @discardableResult
    public mutating func handle(_ event: Event) -> [Effect] {
        switch (state, event) {
        case (.idle, .pressed(let t)), (.done, .pressed(let t)):
            state = .listening(since: t)
            pressedAt = t
            holdConfirmed = false
            // The timer first: starting the recorder can take a moment, and the
            // threshold counts from the press.
            return [.confirmHold(after: SendPolicy.minimumHold, since: t), .startRecording]

        case (.listening, .cancelRequested), (.transcribing, .cancelRequested):
            // Throw the recording away. A transcript that is still on its way
            // finds the machine in `.done` and is ignored.
            pressedAt = nil
            return [.cancelRecording] + show(.cancelled)

        case (.listening(let since), .holdElapsed(let pressed)):
            if since == pressed { holdConfirmed = true }
            return []

        case (.listening(let since), .released(let t)):
            pressedAt = nil
            let hold = t - since
            if SendPolicy.isLongEnough(hold) {
                state = .transcribing(holdSeconds: hold)
                return [.finishRecording]
            }
            state = .normalMode
            return [.cancelRecording, .openNormalMode]

        case (.done(.error), .released(let t)):
            defer { pressedAt = nil }
            guard let since = pressedAt, !SendPolicy.isLongEnough(t - since) else { return [] }
            state = .normalMode
            return [.openNormalMode]

        case (.normalMode, .pressed):
            return [.panelHotkey(down: true)]

        case (.normalMode, .released):
            return [.panelHotkey(down: false)]

        case (.normalMode, .normalModeClosed(let label)):
            guard let label else {
                state = .idle
                return []
            }
            return show(.sent(to: label))

        case (.transcribing(let hold), .transcript(let text)):
            switch SendPolicy.decide(holdSeconds: hold, text: text) {
            case .send(let text):
                state = .sending
                return [.send(InboxText(text))]
            case .empty, .cancel:
                return show(.nothingUnderstood)
            }

        case (.listening, .failed(let message)), (.transcribing, .failed(let message)):
            return [.cancelRecording] + show(.error(message))

        case (.idle, .failed(let message)):
            return show(.error(message))

        case (.sending, .sendSucceeded(let label)):
            return show(.sent(to: label))

        case (.sending, .sendFailed(let message)):
            return show(.error(message))

        case (.done, .feedbackExpired(let token)) where token == timerToken:
            state = .idle
            return []

        case (_, .released):
            pressedAt = nil
            return []

        default:
            // Presses while busy, releases without a press, stale timers,
            // late transcripts after a cancel: nothing to do.
            return []
        }
    }

    private mutating func show(_ feedback: Feedback) -> [Effect] {
        state = .done(feedback)
        timerToken += 1
        let seconds: Double
        switch feedback {
        case .sent(_): seconds = Self.sentFeedbackSeconds
        case .nothingUnderstood: seconds = Self.emptyFeedbackSeconds
        case .error: seconds = Self.errorFeedbackSeconds
        case .cancelled: seconds = Self.cancelledFeedbackSeconds
        }
        return [.dismissAfter(seconds: seconds, token: timerToken)]
    }

    // MARK: - What the HUD shows

    public enum HUDStyle: Equatable, Sendable {
        case listening, working, success, neutral, error
    }

    public struct HUD: Equatable, Sendable {
        public let text: String
        public let style: HUDStyle
        public var showsLevel: Bool { style == .listening }
    }

    /// nil means the HUD is hidden.
    public var hud: HUD? {
        switch state {
        case .idle, .normalMode: return nil
        case .listening: return holdConfirmed ? HUD(text: "● Hört zu…  ·  Esc: abbrechen", style: .listening) : nil
        case .transcribing: return HUD(text: "… Verarbeite  ·  Esc: abbrechen", style: .working)
        case .sending: return HUD(text: "… Verarbeite", style: .working)
        case .done(.sent(let label)): return HUD(text: "✓ An \(label)", style: .success)
        case .done(.nothingUnderstood): return HUD(text: "Nichts verstanden", style: .neutral)
        case .done(.error(let message)): return HUD(text: "✗ \(message)", style: .error)
        case .done(.cancelled): return HUD(text: "Abgebrochen", style: .neutral)
        }
    }

    // MARK: - What the Quick Mode pill shows

    public enum HUDKind: Equatable, Sendable {
        case listening, transcribing, sending
        case sent(String)
        case nothingUnderstood, cancelled
        case error(String)
    }

    /// nil exactly when `hud` is nil: idle, Normal Mode, listening before the hold is confirmed.
    public var hudKind: HUDKind? {
        switch state {
        case .idle, .normalMode: return nil
        case .listening: return holdConfirmed ? .listening : nil
        case .transcribing: return .transcribing
        case .sending: return .sending
        case .done(.sent(let label)): return .sent(label)
        case .done(.nothingUnderstood): return .nothingUnderstood
        case .done(.error(let message)): return .error(message)
        case .done(.cancelled): return .cancelled
        }
    }
}

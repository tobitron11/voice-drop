import Foundation

/// Decides what happens to a recording: cancel, report "nothing understood",
/// or send the text on.
public enum SendPolicy {
    /// Holding the hotkey for less than this cancels silently (an accidental tap).
    public static let minimumHold: Double = 0.3
    /// How long to wait for the final transcript after release.
    public static let finalResultTimeout: Double = 3.0

    public enum Outcome: Equatable, Sendable {
        case cancel
        case empty
        case send(String)
    }

    /// True when a hold of this length is long enough to count.
    public static func isLongEnough(_ holdSeconds: Double) -> Bool {
        holdSeconds >= minimumHold
    }

    /// The text that would be sent, or nil when nothing useful is left
    /// after trimming whitespace.
    public static func sendableText(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    public static func decide(holdSeconds: Double, text: String?) -> Outcome {
        guard isLongEnough(holdSeconds) else { return .cancel }
        guard let text = sendableText(text) else { return .empty }
        return .send(text)
    }
}

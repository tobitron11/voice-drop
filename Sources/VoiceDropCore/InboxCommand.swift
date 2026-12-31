import Foundation

/// The command that hands a transcript to the Chief of Staff:
/// `<inboxPath> <text>`, run as an executable with an argument array.
/// There is never a shell in between, so quotes, `$`, `;` and newlines in the
/// text reach the script unchanged.
public struct InboxCommand: Equatable, Sendable {
    public let executablePath: String
    public let arguments: [String]

    /// Environment variable that overrides the inbox path (used by tests).
    public static let environmentKey = "VOICEDROP_INBOX"
    /// `defaults write local.voicedrop inboxPath /path/to/inbox`
    public static let defaultsKey = "inboxPath"
    public static let defaultRelativePath = "fde-workspace/bin/inbox"

    /// `inbox --to` has landed in fde-workspace, so every call names its
    /// destination. That also keeps a note that starts with "--to" from being
    /// read as an option. Set to false only for an inbox without `--to`.
    public static let alwaysPassDestination = true

    public init(executablePath: String, text: String, destination: Destination = .chiefOfStaff) {
        self.executablePath = executablePath
        if destination.isChiefOfStaff && !Self.alwaysPassDestination {
            self.arguments = [text]
        } else {
            self.arguments = ["--to", destination.address, text]
        }
    }

    /// Picks the inbox path: environment first, then the defaults key, then
    /// `~/fde-workspace/bin/inbox`. A leading `~` is expanded against `home`.
    public static func resolvePath(environment: [String: String], defaultsValue: String?, home: String) -> String {
        let candidates = [environment[environmentKey], defaultsValue]
        for case let value? in candidates {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return expandTilde(trimmed, home: home) }
        }
        return (home as NSString).appendingPathComponent(defaultRelativePath)
    }

    static func expandTilde(_ path: String, home: String) -> String {
        if path == "~" { return home }
        if path.hasPrefix("~/") { return (home as NSString).appendingPathComponent(String(path.dropFirst(2))) }
        return path
    }
}

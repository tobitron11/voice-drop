import Foundation
import VoiceDropCore

/// Appends error lines to ~/Library/Logs/VoiceDrop.log. Only fixed messages
/// plus error domain and code (see `ErrorLog`); never transcript text.
enum FileLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/VoiceDrop.log")

    static func error(_ message: StaticString, _ error: Error? = nil) {
        write(ErrorLog.line(message, error: error))
    }

    static func error(_ message: StaticString, code: Int32) {
        write(ErrorLog.line(message, code: code))
    }

    /// A line Core built for the log under the same privacy rule (no
    /// transcript, runtime values cut to safe characters), e.g. a send receipt.
    static func record(_ line: String) {
        queue.async { write(line) }  // never holds up the UI
    }

    private static let queue = DispatchQueue(label: "local.voicedrop.filelog")

    private static func write(_ line: String) {
        let data = Data(line.utf8)
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }
}

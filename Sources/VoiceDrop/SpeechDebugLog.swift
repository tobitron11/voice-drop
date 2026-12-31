import Foundation

/// Opt-in trace of what the recognizer reports and what Voice Drop makes of
/// it, to find why text is doubled or lost. Off by default: it contains what
/// you said. `defaults write local.voicedrop debugSpeech -bool true`, then
/// `~/Library/Logs/VoiceDrop-speech.log` (mode 600, cut at 1 MB).
enum SpeechDebugLog {
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/VoiceDrop-speech.log")
    private static let maxBytes = 1_000_000
    private static let queue = DispatchQueue(label: "local.voicedrop.speechdebug")

    static var enabled: Bool { UserDefaults.standard.bool(forKey: "debugSpeech") }

    /// One recognizer result and the accumulated text after it.
    static func result(source: String, isFinal: Bool, start: Double?, incoming: String?, accumulated: String) {
        guard enabled else { return }
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withTime, .withFractionalSeconds, .withColonSeparatorInTime])
        let t = start.map { String(format: "%.2f", $0) } ?? "-"
        write("\(stamp) \(source) final=\(isFinal ? 1 : 0) start=\(t) in=\(quote(incoming ?? "<nil>")) out=\(quote(accumulated))\n")
    }

    /// A marker line: a request started or ended.
    static func note(_ text: String) {
        guard enabled else { return }
        write("# \(text)\n")
    }

    private static func quote(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\"", with: "\\\"").replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    private static func write(_ line: String) {
        queue.async {
            let fm = FileManager.default
            if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? Int, size > maxBytes {
                try? fm.removeItem(at: url)
            }
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = try? FileHandle(forWritingTo: url) else { return }
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        }
    }
}

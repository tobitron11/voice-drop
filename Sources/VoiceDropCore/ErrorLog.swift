import Foundation

/// Formats lines for ~/Library/Logs/VoiceDrop.log.
///
/// Privacy rule: a line holds a fixed message chosen in code (a StaticString,
/// so no runtime text can be passed), plus the error's domain and code. It
/// never holds an error's localized description, a transcript or any other
/// runtime string.
public enum ErrorLog {
    public static func line(_ message: StaticString, error: Error? = nil, date: Date = Date()) -> String {
        var line = timestamp(date) + " ERROR " + message.description
        if let error {
            let ns = error as NSError
            line += " [\(sanitizedDomain(ns.domain)) \(ns.code)]"
        }
        return line + "\n"
    }

    public static func line(_ message: StaticString, code: Int32, date: Date = Date()) -> String {
        timestamp(date) + " ERROR " + message.description + " [\(code)]\n"
    }

    /// Domains are identifiers like "kAFAssistantErrorDomain". Anything else
    /// (spaces, quotes, very long values) is cut down so free text can't slip through.
    static func sanitizedDomain(_ domain: String) -> String {
        let allowed = domain.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "." || $0 == "_" }
        let cleaned = String(String.UnicodeScalarView(allowed.prefix(64)))
        return cleaned.isEmpty ? "unknown" : cleaned
    }

    static func timestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }
}

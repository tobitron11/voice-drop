import Foundation

/// Runs an `InboxCommand` with Process: executable URL plus an argument
/// array, no shell. Stdout is read only for the one short German status line
/// the script prints on failure (for example "Orca läuft nicht"), which the
/// HUD or the panel shows. It is never logged.
public enum InboxRunner {
    public enum Failure: Error, Equatable, Sendable {
        case notExecutable
        case launchFailed
        /// Non-zero exit. `line` is the script's own message, if it printed one.
        case exit(Int32, line: String?)
        case timedOut

        /// Short German text for the HUD (after "✗ ").
        public var hudMessage: String {
            switch self {
            case .notExecutable: return L10n.t("Inbox nicht gefunden")
            case .launchFailed: return L10n.t("Inbox startet nicht")
            // The script's own German line, in English when the table knows it.
            case .exit(_, let line?): return L10n.lookup(line)
            case .exit(let code, nil): return L10n.t("Inbox Fehler (%d)", Int(code))
            case .timedOut: return L10n.t("Inbox antwortet nicht")
            }
        }

        public var exitCode: Int32? {
            if case .exit(let code, _) = self { return code }
            return nil
        }
    }

    public static let defaultTimeout: Double = 20
    static let maxLine = 120

    /// The first non-empty line of the output, cut to a HUD-sized length.
    static func statusLine(_ data: Data) -> String? {
        guard let text = String(data: data.prefix(4096), encoding: .utf8) else { return nil }
        guard let line = text.split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty })
        else { return nil }
        return line.count > maxLine ? String(line.prefix(maxLine - 1)) + "…" : line
    }

    /// Starts the command and calls `completion` once, on an arbitrary queue.
    public static func run(
        _ command: InboxCommand,
        timeout: Double = defaultTimeout,
        completion: @escaping @Sendable (Result<Void, Failure>) -> Void
    ) {
        ProcessCapture.runKeepingOutput(command.executablePath, command.arguments, timeout: timeout) { result in
            switch result {
            case .success: completion(.success(()))
            case .failure(.notExecutable): completion(.failure(.notExecutable))
            case .failure(.launchFailed): completion(.failure(.launchFailed))
            case .failure(.timedOut): completion(.failure(.timedOut))
            case .failure(.exit(let code)): completion(.failure(.exit(code, line: nil)))
            case .failure(.exitWithOutput(let code, let data)):
                completion(.failure(.exit(code, line: statusLine(data))))
            }
        }
    }
}

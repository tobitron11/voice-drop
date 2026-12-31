import Foundation

/// Whether Orca can take a drop right now, from `orca status --json`.
public enum OrcaStatus: Equatable, Sendable {
    /// The app is up and its runtime answers.
    case running
    /// The CLI is there, but the app or its runtime is not reachable.
    case notRunning
    /// The CLI path is not an executable file.
    case notFound

    /// What to tell the user; nil when Orca is fine.
    public var notice: String? {
        switch self {
        case .running: nil
        case .notRunning: L10n.t("Orca läuft nicht")
        case .notFound: L10n.t("Orca nicht gefunden")
        }
    }

    /// `.running` only for `ok: true`, `result.app.running: true` and
    /// `result.runtime.reachable: true`. Anything else, including bad JSON,
    /// is `.notRunning`.
    public static func parse(_ data: Data) -> OrcaStatus {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              isTrue(root["ok"]),
              let result = root["result"] as? [String: Any],
              isTrue((result["app"] as? [String: Any])?["running"]),
              isTrue((result["runtime"] as? [String: Any])?["reachable"])
        else { return .notRunning }
        return .running
    }

    /// A real JSON `true`. JSONSerialization bridges the number 1 to Bool,
    /// so `as? Bool` alone would accept it.
    private static func isTrue(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }
}

extension OrcaClient {
    /// Asks `orca status --json`. Runs off the main thread, answers within
    /// `timeout` seconds, and never fails: a hang or garbage is `.notRunning`.
    public static func fetchStatus(
        orcaPath: String,
        timeout: Double = defaultTimeout,
        completion: @escaping @Sendable (OrcaStatus) -> Void
    ) {
        // Starting the process can itself stall (slow volume), so never do it
        // on the caller's thread.
        DispatchQueue.global().async {
            ProcessCapture.run(orcaPath, ["status", "--json"], timeout: timeout) { result in
                switch result {
                case .success(let data): completion(OrcaStatus.parse(data))
                case .failure(.notExecutable): completion(.notFound)
                case .failure: completion(.notRunning)
                }
            }
        }
    }
}

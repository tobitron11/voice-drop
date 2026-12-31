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
        case .notRunning: "Orca läuft nicht"
        case .notFound: "Orca nicht gefunden"
        }
    }

    /// `.running` only for `ok: true`, `result.app.running: true` and
    /// `result.runtime.reachable: true`. Anything else, including bad JSON,
    /// is `.notRunning`.
    public static func parse(_ data: Data) -> OrcaStatus {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              root["ok"] as? Bool == true,
              let result = root["result"] as? [String: Any],
              (result["app"] as? [String: Any])?["running"] as? Bool == true,
              (result["runtime"] as? [String: Any])?["reachable"] as? Bool == true
        else { return .notRunning }
        return .running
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
        ProcessCapture.run(orcaPath, ["status", "--json"], timeout: timeout) { result in
            switch result {
            case .success(let data): completion(OrcaStatus.parse(data))
            case .failure(.notExecutable): completion(.notFound)
            case .failure: completion(.notRunning)
            }
        }
    }
}

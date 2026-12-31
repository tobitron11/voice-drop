import Foundation

/// Which speech engine the user picked. Stored in defaults under `speechEngine`.
public enum EngineChoice: Equatable, Sendable {
    case apple
    case orca
    case model(folder: String)

    public static let defaultsKey = "speechEngine"

    /// Anything unknown (nil, empty, junk, `model:` without a folder) reads as `.apple`.
    public init(stored: String?) {
        switch stored {
        case "orca":
            self = .orca
        case let s? where s.hasPrefix("model:") && s.count > "model:".count:
            self = .model(folder: String(s.dropFirst("model:".count)))
        default:
            self = .apple
        }
    }

    public var stored: String {
        switch self {
        case .apple: return "apple"
        case .orca: return "orca"
        case .model(let folder): return "model:\(folder)"
        }
    }
}

public enum ResolvedEngine: Equatable, Sendable {
    case apple
    case local(InstalledModel)
}

public enum EngineNotice: Equatable, Sendable {
    case modelMissing(String)
    case orcaSettingsUnreadable
    case orcaModelNotInstalled(String)
}

public struct EngineResolution: Equatable, Sendable {
    public let engine: ResolvedEngine
    public let notice: EngineNotice?

    public init(engine: ResolvedEngine, notice: EngineNotice?) {
        self.engine = engine
        self.notice = notice
    }
}

extension EngineChoice {
    /// Pure: turns the stored choice into the engine to use. Never rewrites the stored value.
    public static func resolve(_ choice: EngineChoice, installed: [InstalledModel], orca: OrcaVoiceSettings?) -> EngineResolution {
        switch choice {
        case .apple:
            return EngineResolution(engine: .apple, notice: nil)
        case .orca:
            guard let orca else {
                return EngineResolution(engine: .apple, notice: .orcaSettingsUnreadable)
            }
            if let m = installed.first(where: { $0.folderName == orca.sttModel }) {
                return EngineResolution(engine: .local(m), notice: nil)
            }
            return EngineResolution(engine: .apple, notice: .orcaModelNotInstalled(orca.sttModel))
        case .model(let folder):
            if let m = installed.first(where: { $0.folderName == folder }) {
                return EngineResolution(engine: .local(m), notice: nil)
            }
            return EngineResolution(engine: .apple, notice: .modelMissing(folder))
        }
    }
}

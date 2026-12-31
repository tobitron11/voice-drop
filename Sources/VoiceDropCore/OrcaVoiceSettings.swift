import Foundation
import SQLite3

/// Orca's voice settings (`voice.*` in the `settings` document of its profile database).
/// Orca's files are only read: the database is copied to a temp directory, the copy is opened
/// read-only and removed afterwards. The original is never opened.
public struct OrcaVoiceSettings: Equatable, Sendable {
    public let sttModel: String
    public let modelsDir: String?
    public let dictationLanguage: String?

    public init(sttModel: String, modelsDir: String?, dictationLanguage: String?) {
        self.sttModel = sttModel
        self.modelsDir = modelsDir
        self.dictationLanguage = dictationLanguage
    }

    public static var defaultDatabase: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/orca/profiles/local-default/profile-state.db")
    }

    public static func defaultModelsFolder(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/orca/speech-models")
    }

    public static func read(database: URL = OrcaVoiceSettings.defaultDatabase) -> OrcaVoiceSettings? {
        read(database: database, tempRoot: FileManager.default.temporaryDirectory)
    }

    /// `tempRoot` is where the throwaway copy is made (injectable for tests).
    static func read(database: URL, tempRoot: URL) -> OrcaVoiceSettings? {
        let fm = FileManager.default
        let dir = tempRoot.appendingPathComponent("voice-drop-orca-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let copy = dir.appendingPathComponent("profile-state.db")
            try copyFile(database, to: copy)
            let wal = URL(fileURLWithPath: database.path + "-wal")
            if fm.fileExists(atPath: wal.path) {
                try copyFile(wal, to: URL(fileURLWithPath: copy.path + "-wal"))
            }
            guard let payload = readPayload(from: copy) else { return nil }
            return parse(payload)
        } catch {
            return nil
        }
    }

    /// Largest database or WAL file we copy, and the largest settings document we read.
    private static let maxFileBytes = 64 * 1024 * 1024
    private static let maxPayloadBytes = 4 * 1024 * 1024

    /// Copies the bytes, never the file: a symbolic link in Orca's folder must
    /// not turn into a link in the temp folder that SQLite would then follow
    /// back to the original.
    private static func copyFile(_ source: URL, to destination: URL) throws {
        let resolved = source.resolvingSymlinksInPath()
        let size = try resolved.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= maxFileBytes else { throw CocoaError(.fileReadTooLarge) }
        let data = try Data(contentsOf: resolved)
        guard FileManager.default.createFile(atPath: destination.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static func readPayload(from copy: URL) -> Data? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return nil
        }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT payload FROM profile_state_documents WHERE domain = 'settings'"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW, let text = sqlite3_column_blob(stmt, 0) else { return nil }
        let count = Int(sqlite3_column_bytes(stmt, 0))
        guard count > 0, count <= maxPayloadBytes else { return nil }
        return Data(bytes: text, count: count)
    }

    private static func parse(_ payload: Data) -> OrcaVoiceSettings? {
        guard let object = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let voice = object["voice"] as? [String: Any],
              let model = voice["sttModel"] as? String else { return nil }
        let dir = (voice["modelsDir"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return OrcaVoiceSettings(sttModel: model, modelsDir: dir, dictationLanguage: voice["dictationLanguage"] as? String)
    }
}

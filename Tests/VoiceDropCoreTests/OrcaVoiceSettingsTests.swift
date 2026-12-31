import Foundation
import SQLite3
import CryptoKit
import Testing
@testable import VoiceDropCore

/// Builds throwaway SQLite files with Orca's real table layout. Never touches Orca's own database.
private final class FixtureDB {
    let dir: URL
    let url: URL
    private var db: OpaquePointer?

    init(wal: Bool = false) throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ovs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("profile-state.db")
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
        if wal {
            try exec("PRAGMA journal_mode=WAL")
            try exec("PRAGMA wal_autocheckpoint=0")
        }
        try exec("""
        CREATE TABLE profile_state_documents(domain TEXT PRIMARY KEY, payload TEXT, domain_version INTEGER, revision INTEGER, updated_at INTEGER, content_hash TEXT)
        """)
    }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }

    func insert(domain: String, payload: String) throws {
        let escaped = payload.replacingOccurrences(of: "'", with: "''")
        try exec("INSERT INTO profile_state_documents VALUES('\(domain)', '\(escaped)', 1, 1, 0, 'h')")
    }

    func close() { if let db { sqlite3_close(db); self.db = nil } }

    deinit { close(); try? FileManager.default.removeItem(at: dir) }
}

private func fingerprint(of dir: URL) throws -> [String: String] {
    var result: [String: String] = [:]
    for name in try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() {
        let data = try Data(contentsOf: dir.appendingPathComponent(name))
        result[name] = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    return result
}

@Suite struct OrcaVoiceSettingsTests {
    private func emptyRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ovs-root-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func readsVoiceSettings() throws {
        let f = try FixtureDB()
        try f.insert(domain: "settings", payload: #"{"voice":{"sttModel":"parakeet-tdt-0.6b-v3-int8","modelsDir":"/tmp/m","dictationLanguage":"de"},"other":1}"#)
        f.close()
        let s = OrcaVoiceSettings.read(database: f.url)
        #expect(s == OrcaVoiceSettings(sttModel: "parakeet-tdt-0.6b-v3-int8", modelsDir: "/tmp/m", dictationLanguage: "de"))
    }

    @Test func emptyModelsDirIsNil() throws {
        let f = try FixtureDB()
        try f.insert(domain: "settings", payload: #"{"voice":{"sttModel":"m","modelsDir":"","dictationLanguage":"auto"}}"#)
        f.close()
        let s = OrcaVoiceSettings.read(database: f.url)
        #expect(s?.sttModel == "m")
        #expect(s?.modelsDir == nil)
        #expect(s?.dictationLanguage == "auto")
    }

    @Test func missingFileIsNil() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString).db")
        #expect(OrcaVoiceSettings.read(database: url) == nil)
    }

    @Test func noSettingsRowIsNil() throws {
        let f = try FixtureDB()
        try f.insert(domain: "other", payload: #"{"voice":{"sttModel":"m"}}"#)
        f.close()
        #expect(OrcaVoiceSettings.read(database: f.url) == nil)
    }

    @Test func noVoiceKeyIsNil() throws {
        let f = try FixtureDB()
        try f.insert(domain: "settings", payload: #"{"theme":"dark"}"#)
        f.close()
        #expect(OrcaVoiceSettings.read(database: f.url) == nil)
    }

    @Test func sttModelNotAStringIsNil() throws {
        let f = try FixtureDB()
        try f.insert(domain: "settings", payload: #"{"voice":{"sttModel":42}}"#)
        f.close()
        #expect(OrcaVoiceSettings.read(database: f.url) == nil)
    }

    @Test func hugePayloadIsNil() throws {
        let fixture = try FixtureDB()
        let filler = String(repeating: "x", count: 5 * 1024 * 1024)
        try fixture.insert(domain: "settings", payload: #"{"voice":{"sttModel":"m","pad":""# + filler + #""}}"#)
        fixture.close()
        #expect(OrcaVoiceSettings.read(database: fixture.url) == nil)
    }

    @Test func symlinkedDatabaseIsReadThroughACopy() throws {
        let fixture = try FixtureDB()
        try fixture.insert(domain: "settings", payload: #"{"voice":{"sttModel":"m","modelsDir":""}}"#)
        fixture.close()
        let linkDir = FileManager.default.temporaryDirectory.appendingPathComponent("ovs-link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: linkDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: linkDir) }
        let link = linkDir.appendingPathComponent("profile-state.db")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.url)
        #expect(OrcaVoiceSettings.read(database: link)?.sttModel == "m")
    }

    @Test func brokenPayloadIsNil() throws {
        let f = try FixtureDB()
        try f.insert(domain: "settings", payload: "not json{")
        f.close()
        #expect(OrcaVoiceSettings.read(database: f.url) == nil)
    }

    @Test func garbageFileIsNil() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ovs-g-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("profile-state.db")
        try Data((0..<2048).map { UInt8($0 % 251) }).write(to: url)
        let root = try emptyRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(OrcaVoiceSettings.read(database: url, tempRoot: root) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func originalIsNeverModified() throws {
        let f = try FixtureDB()
        try f.insert(domain: "settings", payload: #"{"voice":{"sttModel":"m"}}"#)
        f.close()
        let before = try fingerprint(of: f.dir)
        #expect(OrcaVoiceSettings.read(database: f.url)?.sttModel == "m")
        #expect(try fingerprint(of: f.dir) == before)
    }

    @Test func walOnlyDataIsReadAndOriginalUntouched() throws {
        let f = try FixtureDB(wal: true)
        try f.insert(domain: "settings", payload: #"{"voice":{"sttModel":"from-wal"}}"#)
        // Connection stays open and never checkpoints: the row lives only in the -wal file.
        let names = try FileManager.default.contentsOfDirectory(atPath: f.dir.path)
        #expect(names.contains("profile-state.db-wal"))
        // Drop the -shm so the situation matches "Orca removed its -wal/-shm files" as far as possible.
        try? FileManager.default.removeItem(at: f.dir.appendingPathComponent("profile-state.db-shm"))
        let before = try fingerprint(of: f.dir)
        let s = OrcaVoiceSettings.read(database: f.url)
        #expect(s?.sttModel == "from-wal")
        #expect(try fingerprint(of: f.dir) == before)
    }

    @Test func tempCopyIsRemoved() throws {
        let f = try FixtureDB(wal: true)
        try f.insert(domain: "settings", payload: #"{"voice":{"sttModel":"m"}}"#)
        let root = try emptyRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(OrcaVoiceSettings.read(database: f.url, tempRoot: root)?.sttModel == "m")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
        // Error path too.
        #expect(OrcaVoiceSettings.read(database: f.dir.appendingPathComponent("missing.db"), tempRoot: root) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test func defaultPaths() {
        let home = URL(fileURLWithPath: "/Users/x")
        #expect(OrcaVoiceSettings.defaultModelsFolder(home: home).path == "/Users/x/Library/Application Support/orca/speech-models")
        #expect(OrcaVoiceSettings.defaultDatabase.path.hasSuffix("Library/Application Support/orca/profiles/local-default/profile-state.db"))
    }
}

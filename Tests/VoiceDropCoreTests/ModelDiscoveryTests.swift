import Foundation
import Testing
@testable import VoiceDropCore

/// GGUF fixture bytes, little-endian, built by hand.
private enum GGUFFixture {
    enum Entry {
        case string(key: String, value: String)
        case u64(key: String, value: UInt64)
        case u32(key: String, value: UInt32)
        case stringArray(key: String, values: [String])
    }

    static func u32(_ v: UInt32) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    static func u64(_ v: UInt64) -> Data { withUnsafeBytes(of: v.littleEndian) { Data($0) } }
    static func str(_ s: String) -> Data { u64(UInt64(s.utf8.count)) + Data(s.utf8) }

    static func header(entryCount: UInt64, tensorCount: UInt64 = 0, version: UInt32 = 3) -> Data {
        Data("GGUF".utf8) + u32(version) + u64(tensorCount) + u64(entryCount)
    }

    static func bytes(_ e: Entry) -> Data {
        switch e {
        case let .string(key, value): return str(key) + u32(8) + str(value)
        case let .u64(key, value): return str(key) + u32(10) + u64(value)
        case let .u32(key, value): return str(key) + u32(4) + u32(value)
        case let .stringArray(key, values):
            return str(key) + u32(9) + u32(8) + u64(UInt64(values.count)) + values.reduce(Data()) { $0 + str($1) }
        }
    }

    static func make(_ entries: [Entry]) -> Data {
        entries.reduce(header(entryCount: UInt64(entries.count))) { $0 + bytes($1) }
    }
}

private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ModelDiscoveryTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@discardableResult
private func write(_ data: Data, to dir: URL, _ path: String) throws -> URL {
    let url = dir.appendingPathComponent(path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try data.write(to: url)
    return url
}

private func model(_ arch: String, name: String? = nil, variant: String? = nil) -> Data {
    var entries: [GGUFFixture.Entry] = [.string(key: "general.architecture", value: arch)]
    if let name { entries.append(.string(key: "general.name", value: name)) }
    if let variant { entries.append(.string(key: "stt.variant", value: variant)) }
    return GGUFFixture.make(entries)
}

@Suite struct ModelDiscoveryTests {
    @Test func readsArchitectureNameVariant() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try write(model("parakeet", name: "Parakeet TDT", variant: "int8"), to: dir, "m.gguf")
        #expect(GGUFHeader.read(url) == GGUFInfo(architecture: "parakeet", name: "Parakeet TDT", variant: "int8"))
    }

    @Test func skipsArraysAndOtherTypesBeforeKeys() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let data = GGUFFixture.make([
            .stringArray(key: "tokenizer.tokens", values: ["a", "bb", "ccc"]),
            .u64(key: "general.file_type", value: 7),
            .u32(key: "x.y", value: 1),
            .string(key: "general.architecture", value: "whisper"),
        ])
        let url = try write(data, to: dir, "m.gguf")
        #expect(GGUFHeader.read(url) == GGUFInfo(architecture: "whisper", name: nil, variant: nil))
    }

    @Test func truncatedFileIsNil() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let full = model("parakeet", name: "Parakeet TDT")
        for cut in [0, 3, 4, 10, 23, full.count - 5] {
            let url = try write(full.prefix(cut), to: dir, "t\(cut).gguf")
            #expect(GGUFHeader.read(url) == nil)
        }
    }

    @Test func notGGUFIsNil() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let url = try write(Data("this is not a gguf file at all, just text".utf8), to: dir, "m.gguf")
        #expect(GGUFHeader.read(url) == nil)
        #expect(GGUFHeader.read(dir.appendingPathComponent("missing.gguf")) == nil)
    }

    @Test func hugeStringLengthIsNilWithoutAllocating() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        // Key declares a length of 2^62 bytes.
        let keyBomb = GGUFFixture.header(entryCount: 1) + GGUFFixture.u64(1 << 62) + Data("abc".utf8)
        #expect(GGUFHeader.read(try write(keyBomb, to: dir, "k.gguf")) == nil)
        // Value string declares 2^62 bytes.
        let valueBomb = GGUFFixture.header(entryCount: 1) + GGUFFixture.str("general.architecture")
            + GGUFFixture.u32(8) + GGUFFixture.u64(1 << 62)
        #expect(GGUFHeader.read(try write(valueBomb, to: dir, "v.gguf")) == nil)
        // Array declares 2^62 elements.
        let arrayBomb = GGUFFixture.header(entryCount: 1) + GGUFFixture.str("a")
            + GGUFFixture.u32(9) + GGUFFixture.u32(8) + GGUFFixture.u64(1 << 62)
        #expect(GGUFHeader.read(try write(arrayBomb, to: dir, "a.gguf")) == nil)
        // Array of u32 with a count that overflows when multiplied by the element size.
        let overflow = GGUFFixture.header(entryCount: 1) + GGUFFixture.str("a")
            + GGUFFixture.u32(9) + GGUFFixture.u32(10) + GGUFFixture.u64(UInt64.max)
        #expect(GGUFHeader.read(try write(overflow, to: dir, "o.gguf")) == nil)
    }

    @Test func absurdEntryCountIsNil() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let data = GGUFFixture.header(entryCount: UInt64.max) + GGUFFixture.bytes(.u32(key: "x", value: 1))
        #expect(GGUFHeader.read(try write(data, to: dir, "m.gguf")) == nil)
    }

    @Test func missingArchitectureIsNil() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let data = GGUFFixture.make([.string(key: "general.name", value: "x"), .u32(key: "a", value: 1)])
        #expect(GGUFHeader.read(try write(data, to: dir, "m.gguf")) == nil)
    }

    @Test func discoversSpeechModelsAndSkipsVAD() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        try write(model("parakeet", name: "Parakeet", variant: "int8"), to: dir, "parakeet-folder/model.gguf")
        try write(model("silero_vad"), to: dir, "silero-vad-v5/vad.gguf")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("empty"), withIntermediateDirectories: true)
        try write(Data("garbage".utf8), to: dir, "broken/model.gguf")
        let found = ModelDiscovery.installed(in: dir)
        #expect(found.count == 1)
        #expect(found.first?.folderName == "parakeet-folder")
        #expect(found.first?.displayName == "Parakeet")
        #expect(found.first?.variant == "int8")
        #expect(found.first?.fileURL.lastPathComponent == "model.gguf")
    }

    @Test func missingFolderIsEmpty() {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString)")
        #expect(ModelDiscovery.installed(in: missing).isEmpty)
        #expect(ModelDiscovery.vadModel(in: missing) == nil)
    }

    @Test func sortedByDisplayName() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        try write(model("a", name: "Model 10"), to: dir, "z1/m.gguf")
        try write(model("a", name: "Model 2"), to: dir, "z2/m.gguf")
        try write(model("a", name: "Alpha"), to: dir, "z3/m.gguf")
        #expect(ModelDiscovery.installed(in: dir).map(\.displayName) == ["Alpha", "Model 2", "Model 10"])
    }

    @Test func displayNameFallsBackToFolder() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        try write(model("parakeet"), to: dir, "my-model/m.gguf")
        let found = ModelDiscovery.installed(in: dir)
        #expect(found.first?.displayName == "my-model")
        #expect(found.first?.variant == nil)
    }

    @Test func findsVADModel() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        try write(model("parakeet"), to: dir, "a-model/m.gguf")
        try write(model("silero_vad"), to: dir, "b-vad/vad.gguf")
        try write(model("silero_vad"), to: dir, "c-vad/vad.gguf")
        let vad = ModelDiscovery.vadModel(in: dir)
        #expect(vad?.lastPathComponent == "vad.gguf")
        #expect(vad?.deletingLastPathComponent().lastPathComponent == "b-vad")
    }

    @Test func noVADModelIsNil() throws {
        let dir = try tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        try write(model("parakeet"), to: dir, "a-model/m.gguf")
        #expect(ModelDiscovery.vadModel(in: dir) == nil)
    }
}

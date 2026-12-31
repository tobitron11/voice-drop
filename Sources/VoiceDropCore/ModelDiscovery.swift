import Foundation

/// The few GGUF header fields Voice Drop cares about.
public struct GGUFInfo: Equatable, Sendable {
    /// `general.architecture`, e.g. `parakeet` or `silero_vad`.
    public let architecture: String
    /// `general.name`, if present.
    public let name: String?
    /// `stt.variant`, if present.
    public let variant: String?

    public init(architecture: String, name: String?, variant: String?) {
        self.architecture = architecture
        self.name = name
        self.variant = variant
    }
}

/// Reads the key-value header of a little-endian GGUF file.
///
/// The file is untrusted: at most the first 8 MiB is read, and every length or
/// count taken from it is checked against the bytes actually available before
/// it is used. Nothing is allocated from a number in the file.
public enum GGUFHeader {
    /// Upper bound of bytes read from the file.
    static let maxBytes = 8 * 1024 * 1024

    /// Returns nil for anything unreadable, truncated, malformed, not GGUF, or
    /// without `general.architecture`.
    public static func read(_ url: URL) -> GGUFInfo? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: maxBytes) else { return nil }
        return parse([UInt8](data))
    }

    static func parse(_ bytes: [UInt8]) -> GGUFInfo? {
        var cursor = Cursor(bytes: bytes)
        guard cursor.take(4) == [0x47, 0x47, 0x55, 0x46] else { return nil }  // "GGUF"
        guard let version = cursor.u32(), (1...3).contains(version) else { return nil }
        guard cursor.u64() != nil, let entryCount = cursor.u64() else { return nil }  // tensor count unused
        // Every entry takes at least key length (8) + type (4) + one value byte.
        guard entryCount <= UInt64(cursor.remaining) / 13 else { return nil }

        var architecture: String?
        var name: String?
        var variant: String?
        for _ in 0..<entryCount {
            guard let key = cursor.string(), let type = cursor.u32() else { return nil }
            switch key {
            case "general.architecture", "general.name", "stt.variant":
                guard type == typeString, let value = cursor.string() else { return nil }
                if key == "general.architecture" { architecture = value }
                else if key == "general.name" { name = value }
                else { variant = value }
            default:
                guard cursor.skipValue(type: type, depth: 0) else { return nil }
            }
        }
        guard let architecture else { return nil }
        return GGUFInfo(architecture: architecture, name: name, variant: variant)
    }

    private static let typeString: UInt32 = 8
    private static let typeArray: UInt32 = 9

    /// A bounds-checked reader over the bytes read from the file.
    private struct Cursor {
        let bytes: [UInt8]
        var position = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        var remaining: Int { bytes.count - position }

        mutating func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard count >= 0, count <= remaining else { return nil }
            defer { position += count }
            return bytes[position..<position + count]
        }

        mutating func u32() -> UInt32? {
            guard let b = take(4) else { return nil }
            return b.reversed().reduce(0) { $0 << 8 | UInt32($1) }
        }

        mutating func u64() -> UInt64? {
            guard let b = take(8) else { return nil }
            return b.reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }

        /// A GGUF string: u64 length, then that many bytes. The length is checked
        /// against the bytes left before anything is sliced.
        mutating func string() -> String? {
            guard let length = u64(), length <= UInt64(remaining), let b = take(Int(length)) else { return nil }
            return String(bytes: b, encoding: .utf8)
        }

        mutating func skip(_ length: UInt64) -> Bool {
            guard length <= UInt64(remaining) else { return false }
            position += Int(length)
            return true
        }

        /// Fixed byte size of a scalar type, nil for strings, arrays and unknown types.
        static func scalarSize(_ type: UInt32) -> UInt64? {
            switch type {
            case 0, 1, 7: return 1
            case 2, 3: return 2
            case 4, 5, 6: return 4
            case 10, 11, 12: return 8
            default: return nil
            }
        }

        mutating func skipValue(type: UInt32, depth: Int) -> Bool {
            if let size = Self.scalarSize(type) { return skip(size) }
            switch type {
            case GGUFHeader.typeString:
                guard let length = u64() else { return false }
                return skip(length)
            case GGUFHeader.typeArray:
                guard depth < 4, let elementType = u32(), let count = u64() else { return false }
                if let size = Self.scalarSize(elementType) {
                    let (total, overflow) = count.multipliedReportingOverflow(by: size)
                    return !overflow && skip(total)
                }
                // Strings and nested arrays take at least 8 bytes each, so a count
                // beyond the bytes left can never be satisfied.
                guard count <= UInt64(remaining) / 8 else { return false }
                for _ in 0..<count where !skipValue(type: elementType, depth: depth + 1) { return false }
                return true
            default:
                return false
            }
        }
    }
}

/// Finds the speech models Orca has installed in its `speech-models/` folder.
public enum ModelDiscovery {
    private static let vadArchitecture = "silero_vad"

    /// One entry per subfolder with a readable `.gguf` whose architecture is not
    /// `silero_vad`, sorted by display name. A missing folder gives `[]`.
    public static func installed(in folder: URL) -> [InstalledModel] {
        var models: [InstalledModel] = []
        for sub in subfolders(of: folder) {
            for file in ggufFiles(in: sub) {
                guard let info = GGUFHeader.read(file), info.architecture != vadArchitecture else { continue }
                let folderName = sub.lastPathComponent
                models.append(InstalledModel(
                    folderName: folderName,
                    displayName: info.name ?? folderName,
                    fileURL: file,
                    variant: info.variant))
                break
            }
        }
        return models.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    /// The `.gguf` of the first subfolder (sorted by name) whose architecture is
    /// `silero_vad`; nil when there is none.
    public static func vadModel(in folder: URL) -> URL? {
        for sub in subfolders(of: folder) {
            for file in ggufFiles(in: sub) where GGUFHeader.read(file)?.architecture == vadArchitecture {
                return file
            }
        }
        return nil
    }

    private static func subfolders(of folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return items
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func ggufFiles(in folder: URL) -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return items
            .filter { $0.pathExtension.lowercased() == "gguf" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

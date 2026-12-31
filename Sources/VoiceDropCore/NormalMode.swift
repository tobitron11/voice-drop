import Foundation

// Logic behind Normal Mode, the quick-entry panel that a tap on the hotkey opens.

/// The text that goes to the Orca chat: what was typed or spoken, then the attachment block.
public enum MessageBody {
    public static let attachmentsHeading = "Anhänge:"

    /// nil when there is nothing to send (no text, no attachments).
    ///
    ///     <text>
    ///
    ///     Anhänge:
    ///     /Users/me/.fde-workspace/attachments/20261231-101500-1.png
    public static func compose(text: String, attachmentPaths: [String]) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !attachmentPaths.isEmpty else { return trimmed.isEmpty ? nil : trimmed }
        let block = ([attachmentsHeading] + attachmentPaths).joined(separator: "\n")
        return trimmed.isEmpty ? block : trimmed + "\n\n" + block
    }

    /// Esc asks before throwing away more than this many characters.
    public static let discardConfirmLimit = 200

    public static func needsDiscardConfirm(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).count > discardConfirmLimit
    }
}

/// Attachment types and file names.
public enum Attachments {
    /// What the "+" picker and drag and drop accept.
    public static let allowedExtensions = ["png", "jpg", "heic", "gif", "pdf"]

    /// Lowercases and folds aliases ("JPEG" → "jpg"). nil for anything not allowed.
    public static func normalizedExtension(_ ext: String) -> String? {
        let e = ext.lowercased()
        let folded = (e == "jpeg") ? "jpg" : (e == "heif" ? "heic" : e)
        return allowedExtensions.contains(folded) ? folded : nil
    }

    /// `<YYYYMMDD-HHMMSS>-<n>.<ext>`, local time, n from 1.
    public static func fileName(date: Date, index: Int, ext: String, timeZone: TimeZone = .current) -> String {
        stamp(date, timeZone: timeZone) + "-\(index).\(ext)"
    }

    static func stamp(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02d-%02d%02d%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
    }

    /// `~/.fde-workspace/attachments`
    public static func directory(home: String) -> String {
        (home as NSString).appendingPathComponent(".fde-workspace/attachments")
    }
}

/// Writes attachment files: folder mode 700, files mode 600, never over an
/// existing file (O_EXCL; on a clash the number moves on).
public enum AttachmentStore {
    public struct Item: Equatable, Sendable {
        public let data: Data
        public let ext: String
        public init(data: Data, ext: String) {
            self.data = data
            self.ext = ext
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        case folder(Int32)
        case write(Int32)
    }

    /// Returns the absolute paths, in the order of `items`.
    public static func write(_ items: [Item], to directory: String, date: Date, timeZone: TimeZone = .current) throws(Failure) -> [String] {
        guard !items.isEmpty else { return [] }
        try makeFolder(directory)
        var paths: [String] = []
        var n = 1
        for item in items {
            var attempts = 0
            while true {
                let path = (directory as NSString).appendingPathComponent(
                    Attachments.fileName(date: date, index: n, ext: item.ext, timeZone: timeZone))
                n += 1
                let fd = open(path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
                if fd < 0 {
                    attempts += 1
                    if errno == EEXIST && attempts < 1000 { continue }
                    throw .write(errno)
                }
                let ok = item.data.withUnsafeBytes { buf -> Bool in
                    var offset = 0
                    while offset < buf.count {
                        let written = Foundation.write(fd, buf.baseAddress! + offset, buf.count - offset)
                        if written <= 0 { return false }
                        offset += written
                    }
                    return true
                }
                let err = errno
                close(fd)
                guard ok else {
                    unlink(path)
                    throw .write(err)
                }
                paths.append(path)
                break
            }
        }
        return paths
    }

    private static func makeFolder(_ directory: String) throws(Failure) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: directory, isDirectory: &isDir) {
            do {
                try fm.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            } catch {
                throw .folder((error as NSError).code == 0 ? -1 : Int32(truncatingIfNeeded: (error as NSError).code))
            }
        } else if !isDir.boolValue {
            throw .folder(ENOTDIR)
        }
        if chmod(directory, 0o700) != 0 { throw .folder(errno) }
    }
}

/// When the panel records. Push-to-talk by default: it records while the mic
/// button or the hotkey is held. Locked: it records all the time, until it is
/// unlocked, sent or closed; a click on the mic pauses and resumes.
public struct PanelMic: Equatable, Sendable {
    public enum Hold: Hashable, Sendable { case button, hotkey }

    public private(set) var locked: Bool
    public private(set) var paused = false
    public private(set) var holds: Set<Hold> = []
    public private(set) var closed = false

    /// `micPushToTalk` in defaults: true when the lock was turned off. A new
    /// key on purpose: the old `micLocked = 0` that earlier versions stored
    /// when the lock was unlocked must not keep the panel from recording.
    public static let defaultsKey = "micPushToTalk"

    public init(locked: Bool) { self.locked = locked }

    /// Whether a fresh panel records at once. It does, unless push-to-talk
    /// was chosen explicitly (the lock toggle, stored as `micPushToTalk`):
    /// nothing stored, or a value that is not a Bool, means it records on
    /// open and a click on the mic pauses.
    public static func initialLocked(pushToTalk stored: Any?) -> Bool {
        guard let number = stored as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return true }
        return !number.boolValue
    }

    public var isRecording: Bool {
        guard !closed else { return false }
        return (locked && !paused) || !holds.isEmpty
    }

    public enum Change: Equatable, Sendable { case start, stop }

    /// What the stream must do to follow `isRecording`.
    static func change(from was: Bool, to now: Bool) -> Change? {
        was == now ? nil : (now ? .start : .stop)
    }

    /// On open: locked starts at once, push-to-talk waits for a hold.
    public func onOpen() -> Change? { isRecording ? .start : nil }

    // Each mutation compares isRecording before and after. (Written out
    // rather than through an inout closure: Swift 6.4 -O crashed on that.)

    public mutating func beginHold(_ hold: Hold) -> Change? {
        let was = isRecording
        holds.insert(hold)
        return Self.change(from: was, to: isRecording)
    }

    public mutating func endHold(_ hold: Hold) -> Change? {
        let was = isRecording
        holds.remove(hold)
        return Self.change(from: was, to: isRecording)
    }

    /// The lock toggle. Locking starts recording (unpaused); unlocking stops
    /// it unless something is still held.
    public mutating func toggleLock() -> Change? {
        let was = isRecording
        locked.toggle()
        paused = false
        return Self.change(from: was, to: isRecording)
    }

    /// A click on the mic while locked: pause or resume. Unlocked, a click is
    /// a very short hold and changes nothing here.
    public mutating func clickMic() -> Change? {
        guard locked else { return nil }
        let was = isRecording
        paused.toggle()
        return Self.change(from: was, to: isRecording)
    }

    /// Sent or closed: recording ends for good.
    public mutating func close() -> Change? {
        let was = isRecording
        closed = true
        return Self.change(from: was, to: isRecording)
    }
}

/// Where the panel goes: the spot it was dragged to on this screen, or the
/// centre of the upper third. Positions are the panel's top-left corner in
/// screen coordinates (y up), so a growing text field never moves the top.
public enum PanelPlacement {
    /// `panelOrigin` in defaults: [screen id: "x,y"].
    public static let defaultsKey = "panelOrigin"

    public struct Point: Equatable, Sendable {
        public let x: Double
        public let y: Double
        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public struct Rect: Equatable, Sendable {
        public let x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
        var maxX: Double { x + width }
        var maxY: Double { y + height }
    }

    /// Top-left for a panel of `size` on a screen whose visible frame is `visible`.
    public static func topLeft(saved: Point?, width: Double, height: Double, visible: Rect) -> Point {
        if let saved,
           saved.x >= visible.x, saved.x + width <= visible.maxX,
           saved.y <= visible.maxY, saved.y - height >= visible.y {
            return saved
        }
        let x = visible.x + (visible.width - width) / 2
        let centreOfUpperThird = visible.maxY - visible.height / 6
        let top = min(visible.maxY, centreOfUpperThird + height / 2)
        return Point(x: x.rounded(), y: top.rounded())
    }

    public static func encode(_ p: Point) -> String {
        "\(Int(p.x.rounded())),\(Int(p.y.rounded()))"
    }

    public static func decode(_ s: String?) -> Point? {
        guard let parts = s?.split(separator: ","), parts.count == 2,
              let x = Double(parts[0]), let y = Double(parts[1])
        else { return nil }
        return Point(x: x, y: y)
    }
}

import CoreGraphics
import Foundation
import VoiceDropCore

/// One interactive screenshot through the system's `screencapture`: the user
/// drags a rectangle, the result comes back as PNG data. No shell, an argument
/// array; the wait happens off the main thread.
enum ScreenshotCapture {
    enum Outcome: Sendable {
        case image(Data)
        /// Esc, or nothing selected.
        case cancelled
        /// No file came back and Screen Recording is not allowed for the app.
        case noPermission
        /// screencapture could not run.
        case failed
    }

    static let tool = "/usr/sbin/screencapture"
    static let folderPrefix = "voicedrop-shot-"

    /// Removes capture folders left behind when the app quit mid-capture.
    static func removeLeftovers() {
        let temp = FileManager.default.temporaryDirectory
        let names = (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? []
        for name in names where name.hasPrefix(folderPrefix) {
            try? FileManager.default.removeItem(at: temp.appendingPathComponent(name))
        }
    }

    /// `completion` is called once, on an arbitrary queue. The temp file (in a
    /// private 0700 directory, file mode 0600) is gone by then.
    static func run(timeout: Double = 300, completion: @escaping @Sendable (Outcome) -> Void) {
        // Without Screen Recording, screencapture can hand back a picture of the
        // wallpaper only. Don't capture then: ask macOS, say so, stop.
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            return completion(.noPermission)
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(folderPrefix + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            FileLog.error("screenshot directory not created", error)
            return completion(.failed)
        }
        let file = directory.appendingPathComponent("shot.png")
        // Created empty with mode 0600 first; an empty file counts as no result.
        FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600])
        ProcessCapture.run(tool, ["-i", "-x", "-t", "png", file.path], timeout: timeout) { result in
            defer { try? FileManager.default.removeItem(at: directory) }
            switch result {
            case .failure(.notExecutable), .failure(.launchFailed), .failure(.timedOut):
                return completion(.failed)
            case .success, .failure(.exit):
                break
            }
            if let data = try? Data(contentsOf: file), !data.isEmpty {
                return completion(.image(data))
            }
            // Nothing came back: Esc or an empty selection (permission was checked first).
            completion(.cancelled)
        }
    }
}

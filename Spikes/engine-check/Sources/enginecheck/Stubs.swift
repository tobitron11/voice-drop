import Foundation

// Stand-ins for app types the engine refers to.
enum Recorder {
    enum Access { case allowed, denied, notAsked }
    struct Problem: Error { let message: String }
}
enum AppleEngine {
    static var microphoneAccess: Recorder.Access { .allowed }
    static func requestMissingAccess(includeSpeech: Bool = true) {}
}
enum FileLog {
    static func error(_ message: StaticString, _ error: Error? = nil) { print("LOG: \(message) \(String(describing: error))") }
}

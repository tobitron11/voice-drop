import Foundation

/// Runs an `InboxCommand` with Process: executable URL plus an argument
/// array, no shell. Output of the script is discarded so it can't leak the
/// text anywhere.
public enum InboxRunner {
    public enum Failure: Error, Equatable, Sendable {
        case notExecutable
        case launchFailed
        case exit(Int32)
        case timedOut

        /// Short German text for the HUD (after "✗ ").
        public var hudMessage: String {
            switch self {
            case .notExecutable: return "Inbox nicht gefunden"
            case .launchFailed: return "Inbox startet nicht"
            case .exit(let code): return "Inbox Fehler (\(code))"
            case .timedOut: return "Inbox antwortet nicht"
            }
        }
    }

    public static let defaultTimeout: Double = 20

    /// Starts the command and calls `completion` once, on an arbitrary queue.
    public static func run(
        _ command: InboxCommand,
        timeout: Double = defaultTimeout,
        completion: @escaping @Sendable (Result<Void, Failure>) -> Void
    ) {
        guard FileManager.default.isExecutableFile(atPath: command.executablePath) else {
            completion(.failure(.notExecutable))
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: command.executablePath)
        process.arguments = command.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let once = Once()
        process.terminationHandler = { p in
            let result: Result<Void, Failure> =
                p.terminationReason == .exit && p.terminationStatus == 0
                ? .success(()) : .failure(.exit(p.terminationStatus))
            if once.claim() { completion(result) }
        }
        do {
            try process.run()
        } catch {
            if once.claim() { completion(.failure(.launchFailed)) }
            return
        }
        let box = ProcessBox(process)
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            guard box.process.isRunning, once.claim() else { return }
            box.process.terminate()
            completion(.failure(.timedOut))
        }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }

    private final class ProcessBox: @unchecked Sendable {
        let process: Process
        init(_ process: Process) { self.process = process }
    }
}

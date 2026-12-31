import Foundation

/// Asks the local Orca CLI for bots and chats. Runs off the main thread with
/// a timeout. Read-only: only `bot list --json` and `agent list --json`.
public enum OrcaClient {
    public static let defaultPath = "/Applications/Orca.app/Contents/Resources/bin/orca"
    /// Environment variable that overrides the orca path (used by tests).
    public static let environmentKey = "VOICEDROP_ORCA"
    /// `defaults write local.voicedrop orcaPath /path/to/orca`
    public static let defaultsKey = "orcaPath"
    public static let defaultTimeout: Double = 5

    public enum Failure: Error, Equatable, Sendable {
        case unreachable
        case badOutput
    }

    public static func resolvePath(environment: [String: String], defaultsValue: String?) -> String {
        for case let value? in [environment[environmentKey], defaultsValue] {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return defaultPath
    }

    /// Runs both list calls in parallel. Fails as a whole if either fails, so
    /// a half answer never makes a stored destination look gone.
    public static func fetchDirectory(
        orcaPath: String,
        timeout: Double = defaultTimeout,
        completion: @escaping @Sendable (Result<OrcaDirectory, Failure>) -> Void
    ) {
        let group = DispatchGroup()
        let results = Results()
        group.enter()
        ProcessCapture.run(orcaPath, ["bot", "list", "--json"], timeout: timeout) { r in
            results.set(bots: r)
            group.leave()
        }
        group.enter()
        ProcessCapture.run(orcaPath, ["agent", "list", "--json"], timeout: timeout) { r in
            results.set(agents: r)
            group.leave()
        }
        group.notify(queue: .global()) {
            completion(results.directory())
        }
    }

    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var bots: Result<Data, ProcessCapture.Failure>?
        private var agents: Result<Data, ProcessCapture.Failure>?

        func set(bots r: Result<Data, ProcessCapture.Failure>) { lock.withLock { bots = r } }
        func set(agents r: Result<Data, ProcessCapture.Failure>) { lock.withLock { agents = r } }

        func directory() -> Result<OrcaDirectory, Failure> {
            lock.withLock {
                guard case .success(let botData)? = bots, case .success(let agentData)? = agents else {
                    return .failure(.unreachable)
                }
                do {
                    return .success(OrcaDirectory(
                        bots: try OrcaDirectory.parseBots(botData),
                        chats: try OrcaDirectory.parseChats(agentData)))
                } catch {
                    return .failure(.badOutput)
                }
            }
        }
    }
}

/// Runs an executable with an argument array (no shell) and collects stdout.
public enum ProcessCapture {
    public enum Failure: Error, Equatable, Sendable {
        case notExecutable
        case launchFailed
        case exit(Int32)
        case timedOut
    }

    public static let maxOutput = 4 * 1024 * 1024

    /// Calls `completion` exactly once, on an arbitrary queue, at the latest
    /// after `timeout` seconds.
    public static func run(
        _ path: String,
        _ arguments: [String],
        timeout: Double,
        completion: @escaping @Sendable (Result<Data, Failure>) -> Void
    ) {
        guard FileManager.default.isExecutableFile(atPath: path) else {
            completion(.failure(.notExecutable))
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let once = OnceFlag()
        let box = UncheckedBox(process)
        do {
            try process.run()
        } catch {
            completion(.failure(.launchFailed))
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            guard once.claim() else { return }
            if box.value.isRunning { box.value.terminate() }
            completion(.failure(.timedOut))
        }
        let reader = UncheckedBox(out.fileHandleForReading)
        DispatchQueue.global().async {
            let data = reader.value.readDataToEndOfFile()
            box.value.waitUntilExit()
            guard once.claim() else { return }
            let p = box.value
            if p.terminationReason == .exit, p.terminationStatus == 0 {
                completion(data.count <= maxOutput ? .success(data) : .failure(.exit(0)))
            } else {
                completion(.failure(.exit(p.terminationStatus)))
            }
        }
    }

    public enum OutputFailure: Error, Equatable, Sendable {
        case notExecutable
        case launchFailed
        case exit(Int32)
        case exitWithOutput(Int32, Data)
        case timedOut
    }

    /// Like `run`, but done as soon as the process exits, even if a child it
    /// left behind still holds stdout open, and a failed run keeps its output.
    public static func runKeepingOutput(
        _ path: String,
        _ arguments: [String],
        timeout: Double,
        completion: @escaping @Sendable (Result<Data, OutputFailure>) -> Void
    ) {
        guard FileManager.default.isExecutableFile(atPath: path) else {
            completion(.failure(.notExecutable))
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let once = OnceFlag()
        let buffer = DataBuffer()
        let reader = out.fileHandleForReading
        reader.readabilityHandler = { handle in buffer.append(handle.availableData) }

        process.terminationHandler = { p in
            reader.readabilityHandler = nil
            buffer.append(drainWithoutBlocking(reader.fileDescriptor))
            guard once.claim() else { return }
            let data = buffer.data
            if p.terminationReason == .exit, p.terminationStatus == 0 {
                completion(.success(data))
            } else if data.isEmpty {
                completion(.failure(.exit(p.terminationStatus)))
            } else {
                completion(.failure(.exitWithOutput(p.terminationStatus, data)))
            }
        }
        do {
            try process.run()
        } catch {
            reader.readabilityHandler = nil
            if once.claim() { completion(.failure(.launchFailed)) }
            return
        }
        let box = UncheckedBox(process)
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            guard once.claim() else { return }
            if box.value.isRunning { box.value.terminate() }
            completion(.failure(.timedOut))
        }
    }

    static func drainWithoutBlocking(_ fd: Int32) -> Data {
        let flags = fcntl(fd, F_GETFL)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        var data = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while data.count < maxOutput {
            let n = read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            data.append(chunk, count: n)
        }
        return data
    }
}

final class DataBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    func append(_ d: Data) {
        lock.withLock {
            if storage.count < ProcessCapture.maxOutput { storage.append(d) }
        }
    }
    var data: Data { lock.withLock { storage } }
}

final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.withLock {
            if done { return false }
            done = true
            return true
        }
    }
}

final class UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

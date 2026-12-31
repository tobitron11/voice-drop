import Foundation
import Testing
@testable import VoiceDropCore

/// Runs InboxRunner against stub scripts in a temp dir. The real
/// ~/fde-workspace/bin/inbox is never touched.
@Suite struct InboxRunnerTests {
    let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("voicedrop-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func stub(_ name: String, body: String) throws -> String {
        let url = dir.appendingPathComponent(name)
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    func run(_ command: InboxCommand, timeout: Double = 10) async -> Result<Void, InboxRunner.Failure> {
        await withCheckedContinuation { cont in
            InboxRunner.run(command, timeout: timeout) { cont.resume(returning: $0) }
        }
    }

    @Test func passesTextAsSingleArgumentWithoutShell() async throws {
        let out = dir.appendingPathComponent("out.txt").path
        // The stub writes its argument count and its arguments verbatim, one per block.
        let path = try stub("inbox", body: "printf '%s\\n' \"$#\" \"$1\" \"$2\" > '\(out)'; printf '%s' \"$3\" >> '\(out)'")
        let text = "Sag \"Hallo\"; echo $(whoami) `id` && 'x'\nzweite Zeile"
        let result = await run(InboxCommand(executablePath: path, text: text))
        #expect(throws: Never.self) { try result.get() }
        let written = try String(contentsOfFile: out, encoding: .utf8)
        #expect(written == "3\n--to\nbot:Chief of Staff\n" + text)
    }

    @Test func nonZeroExitIsFailure() async throws {
        let path = try stub("fails", body: "exit 3")
        let result = await run(InboxCommand(executablePath: path, text: "x"))
        #expect(result == .failure(.exit(3, line: nil)))
        #expect(InboxRunner.Failure.exit(3, line: nil).hudMessage == "Inbox Fehler (3)")
    }

    @Test func scriptMessageIsKeptForTheHUD() async throws {
        let path = try stub("refuses", body: "echo; echo 'Orca läuft nicht'; echo more; exit 1")
        let result = await run(InboxCommand(executablePath: path, text: "x"))
        #expect(result == .failure(.exit(1, line: "Orca läuft nicht")))
        #expect(InboxRunner.Failure.exit(1, line: "Orca läuft nicht").hudMessage == "Orca läuft nicht")
    }

    @Test func finishesWhenALeftoverChildHoldsStdout() async throws {
        // The script exits at once but leaves a child with stdout open.
        let path = try stub("leaves-child", body: "sleep 5 & echo ok; exit 0")
        let start = Date()
        let result = await run(InboxCommand(executablePath: path, text: "x"), timeout: 4)
        #expect(throws: Never.self) { try result.get() }
        #expect(Date().timeIntervalSince(start) < 3)
    }

    @Test func longStatusLinesAreCut() {
        let line = InboxRunner.statusLine(Data((String(repeating: "a", count: 300) + "\n").utf8))
        #expect(line?.count == InboxRunner.maxLine)
        #expect(line?.hasSuffix("…") == true)
    }

    @Test func missingExecutableIsNotFound() async {
        let result = await run(InboxCommand(executablePath: dir.appendingPathComponent("nope").path, text: "x"))
        #expect(result == .failure(.notExecutable))
    }

    @Test func hangingScriptTimesOut() async throws {
        let path = try stub("hangs", body: "sleep 30")
        let result = await run(InboxCommand(executablePath: path, text: "x"), timeout: 0.5)
        #expect(result == .failure(.timedOut))
    }
}

extension Result: @retroactive Equatable where Success == Void, Failure == InboxRunner.Failure {
    public static func == (a: Self, b: Self) -> Bool {
        switch (a, b) {
        case (.success, .success): return true
        case (.failure(let x), .failure(let y)): return x == y
        default: return false
        }
    }
}

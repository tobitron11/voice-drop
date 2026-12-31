import Foundation
import Testing
@testable import VoiceDropCore

/// Runs OrcaClient.fetchStatus against stub scripts in a temp dir. The real
/// Orca CLI is never touched.
@Suite struct OrcaStatusTests {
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

    func fetch(_ path: String, timeout: Double = 10) async -> OrcaStatus {
        await withCheckedContinuation { cont in
            OrcaClient.fetchStatus(orcaPath: path, timeout: timeout) { cont.resume(returning: $0) }
        }
    }

    @Test func parsesRunning() {
        #expect(OrcaStatus.parse(OrcaFixtures.statusRunningData) == .running)
    }

    @Test func runtimeUnreachableIsNotRunning() {
        #expect(OrcaStatus.parse(OrcaFixtures.statusRuntimeDownData) == .notRunning)
    }

    @Test func appNotRunningIsNotRunning() {
        let json = #"{"ok":true,"result":{"app":{"running":false},"runtime":{"reachable":true}}}"#
        #expect(OrcaStatus.parse(Data(json.utf8)) == .notRunning)
    }

    @Test func okFalseOrGarbageIsNotRunning() {
        #expect(OrcaStatus.parse(Data(#"{"ok":false}"#.utf8)) == .notRunning)
        #expect(OrcaStatus.parse(Data("not json".utf8)) == .notRunning)
    }

    @Test func numericFlagsAreNotBooleans() {
        // JSONSerialization bridges 1 to Bool; only real true/false count.
        let json = #"{"ok":1,"result":{"app":{"running":1},"runtime":{"reachable":1}}}"#
        #expect(OrcaStatus.parse(Data(json.utf8)) == .notRunning)
    }

    @Test func noticeTexts() {
        #expect(OrcaStatus.running.notice == nil)
        #expect(OrcaStatus.notRunning.notice == "Orca läuft nicht")
        #expect(OrcaStatus.notFound.notice == "Orca nicht gefunden")
    }

    @Test func fetchStatusMissingExecutableIsNotFound() async {
        #expect(await fetch("/nonexistent/orca") == .notFound)
    }

    @Test func fetchStatusFailingScriptIsNotRunning() async throws {
        let path = try stub("fails", body: "exit 1")
        #expect(await fetch(path) == .notRunning)
    }

    @Test func fetchStatusRunningScript() async throws {
        let args = dir.appendingPathComponent("args.txt").path
        let json = dir.appendingPathComponent("status.json")
        try OrcaFixtures.statusRunning.write(to: json, atomically: true, encoding: .utf8)
        let path = try stub("orca", body: "printf '%s\\n' \"$#\" \"$1\" \"$2\" > '\(args)'; cat '\(json.path)'")
        #expect(await fetch(path) == .running)
        #expect(try String(contentsOfFile: args, encoding: .utf8) == "2\nstatus\n--json\n")
    }

    @Test func fetchStatusHangingScriptTimesOut() async throws {
        let path = try stub("hangs", body: "sleep 10")
        let start = Date()
        #expect(await fetch(path, timeout: 1) == .notRunning)
        #expect(Date().timeIntervalSince(start) < 3)
    }
}

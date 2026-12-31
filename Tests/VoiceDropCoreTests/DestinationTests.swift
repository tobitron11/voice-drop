import Foundation
import Testing
@testable import VoiceDropCore

@Suite struct OrcaParsingTests {
    @Test func botsBecomeBotAddresses() throws {
        let bots = try OrcaDirectory.parseBots(OrcaFixtures.botData)
        #expect(bots.map(\.address) == ["bot:Chief of Staff", "bot:Release Helper"])
        #expect(bots.map(\.label) == ["Chief of Staff", "Release Helper"])
        #expect(bots[1].detail == "paused")
        #expect(bots.allSatisfy { $0.kind == .bot })
    }

    @Test func chatsNeedTitleAndSessionIdAndComeNewestFirst() throws {
        let chats = try OrcaDirectory.parseChats(OrcaFixtures.agentData)
        #expect(chats.map(\.address) == [
            "orca_session_id:sess-ccc", "orca_session_id:sess-bbb", "orca_session_id:sess-aaa",
        ])
        #expect(chats.last?.label == "Project Lead · Acme Portal")
        #expect(chats.last?.detail == "acme · working")
    }

    @Test func projectLeadsAreFilteredAndSortedByTitle() throws {
        let dir = OrcaDirectory(bots: [], chats: try OrcaDirectory.parseChats(OrcaFixtures.agentData))
        #expect(dir.projectLeads.map(\.label) == ["Project Lead · Acme Portal", "Project Lead · Globex Billing"])
    }

    @Test func notOKAndGarbageAreErrors() {
        #expect(throws: OrcaDirectory.ParseError.notOK) { try OrcaDirectory.parseBots(Data(OrcaFixtures.notOK.utf8)) }
        #expect(throws: OrcaDirectory.ParseError.notJSON) { try OrcaDirectory.parseChats(Data("Orca läuft nicht".utf8)) }
        #expect(throws: OrcaDirectory.ParseError.missingList) {
            try OrcaDirectory.parseChats(OrcaFixtures.botData)
        }
    }
}

@Suite struct DestinationChoiceTests {
    let directory = OrcaDirectory(
        bots: [.bot("Chief of Staff"), .bot("Release Helper")],
        chats: [.chat(sessionId: "sess-aaa", title: "Project Lead · Acme Portal")])

    @Test func nothingStoredMeansChiefOfStaff() {
        let r = DestinationChoice.resolve(stored: nil, directory: directory)
        #expect(r.destination == .chiefOfStaff)
        #expect(r.notice == nil)
    }

    @Test func storedDestinationThatExistsIsUsedWithFreshLabel() {
        let stored = Destination.stored(address: "orca_session_id:sess-aaa", label: "old title")
        let r = DestinationChoice.resolve(stored: stored, directory: directory)
        #expect(r.destination.label == "Project Lead · Acme Portal")
        #expect(r.notice == nil)
    }

    @Test func goneDestinationFallsBackToChiefOfStaff() {
        let stored = Destination.stored(address: "orca_session_id:sess-zzz", label: "Project Lead · Initech")
        let r = DestinationChoice.resolve(stored: stored, directory: directory)
        #expect(r.destination == .chiefOfStaff)
        #expect(r.notice == .missing(label: "Project Lead · Initech"))
    }

    @Test func orcaDownKeepsStoredChoice() {
        let stored = Destination.stored(address: "bot:Release Helper", label: "Release Helper")
        let r = DestinationChoice.resolve(stored: stored, directory: nil)
        #expect(r.destination == stored)
        #expect(r.notice == .orcaUnreachable)
    }

    @Test func chiefOfStaffIsAcceptedEvenIfNotListed() {
        let r = DestinationChoice.resolve(stored: .chiefOfStaff, directory: OrcaDirectory(bots: [], chats: []))
        #expect(r.destination == .chiefOfStaff)
        #expect(r.notice == nil)
    }

    @Test func storedFromDefaults() {
        #expect(Destination.stored(address: nil, label: nil) == nil)
        #expect(Destination.stored(address: "  ", label: "x") == nil)
        #expect(Destination.stored(address: "bot:Release Helper", label: nil)?.label == "Release Helper")
        #expect(Destination.stored(address: "orca_session_id:s1", label: "Chat")?.kind == .chat)
    }
}

@Suite struct InboxDestinationArgumentTests {
    @Test func chiefOfStaffIsNamedToo() {
        #expect(InboxCommand(executablePath: "/x", text: "--to x", destination: .chiefOfStaff).arguments
            == ["--to", "bot:Chief of Staff", "--to x"])
    }

    @Test func otherDestinationsPassTo() {
        let chat = Destination.chat(sessionId: "sess-aaa", title: "Project Lead · Acme Portal")
        #expect(InboxCommand(executablePath: "/x", text: "Hallo", destination: chat).arguments
            == ["--to", "orca_session_id:sess-aaa", "Hallo"])
        #expect(InboxCommand(executablePath: "/x", text: "-n hi", destination: .bot("Release Helper")).arguments
            == ["--to", "bot:Release Helper", "-n hi"])
    }
}

@Suite struct InputSettingsTests {
    let devices = [AudioInputDevice(uid: "BuiltIn", name: "MacBook Microphone"),
                   AudioInputDevice(uid: "USB-42", name: "Desk Mic")]

    @Test func noStoredDeviceIsSystemDefault() {
        #expect(AudioDeviceChoice.resolve(storedUID: nil, available: devices)
            == .init(device: nil, storedDeviceMissing: false))
    }

    @Test func storedDeviceIsUsedWhenConnected() {
        #expect(AudioDeviceChoice.resolve(storedUID: "USB-42", available: devices).device?.name == "Desk Mic")
    }

    @Test func goneDeviceFallsBackToDefault() {
        #expect(AudioDeviceChoice.resolve(storedUID: "AirPods-1", available: devices)
            == .init(device: nil, storedDeviceMissing: true))
    }

    @Test func languageFromDefaults() {
        #expect(SpeechLanguage.from(stored: nil) == .german)
        #expect(SpeechLanguage.from(stored: "en-US") == .english)
        #expect(SpeechLanguage.from(stored: "fr-FR") == .german)
    }

    @Test func sentPillNamesTheDestination() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.released(at: 1))
        m.handle(.transcript("x"))
        m.handle(.sendSucceeded(label: "Project Lead · Acme Portal"))
        #expect(m.hudKind == .sent("Project Lead · Acme Portal"))
    }
}

/// OrcaClient against a stub orca script; the real Orca is never called.
@Suite struct OrcaClientTests {
    let dir: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("voicedrop-orca-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func stub(_ body: String) throws -> String {
        let url = dir.appendingPathComponent("orca")
        try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    func fetch(_ path: String, timeout: Double = 5) async -> Result<OrcaDirectory, OrcaClient.Failure> {
        await withCheckedContinuation { cont in
            OrcaClient.fetchDirectory(orcaPath: path, timeout: timeout) { cont.resume(returning: $0) }
        }
    }

    @Test func readsBothListsFromTheCLI() async throws {
        let bots = dir.appendingPathComponent("bots.json")
        let agents = dir.appendingPathComponent("agents.json")
        try OrcaFixtures.botList.write(to: bots, atomically: true, encoding: .utf8)
        try OrcaFixtures.agentList.write(to: agents, atomically: true, encoding: .utf8)
        let path = try stub("""
            [ "$3" = "--json" ] || exit 9
            case "$1" in bot) cat '\(bots.path)' ;; agent) cat '\(agents.path)' ;; *) exit 8 ;; esac
            """)
        let result = await fetch(path)
        let directory = try result.get()
        #expect(directory.bots.count == 2)
        #expect(directory.projectLeads.count == 2)
    }

    @Test func missingCLIIsUnreachable() async {
        let result = await fetch(dir.appendingPathComponent("nope").path)
        #expect(throws: OrcaClient.Failure.unreachable) { try result.get() }
    }

    @Test func failingCLIIsUnreachable() async throws {
        let result = await fetch(try stub("echo 'Orca is not running' >&2; exit 1"))
        #expect(throws: OrcaClient.Failure.unreachable) { try result.get() }
    }

    @Test func hangingCLITimesOut() async throws {
        let start = Date()
        let result = await fetch(try stub("exec sleep 30"), timeout: 0.5)
        #expect(throws: OrcaClient.Failure.unreachable) { try result.get() }
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func notOKOutputIsBadOutput() async throws {
        let result = await fetch(try stub("echo '\(OrcaFixtures.notOK)'"))
        #expect(throws: OrcaClient.Failure.badOutput) { try result.get() }
    }

    @Test func pathResolution() {
        #expect(OrcaClient.resolvePath(environment: [:], defaultsValue: nil) == OrcaClient.defaultPath)
        #expect(OrcaClient.resolvePath(environment: ["VOICEDROP_ORCA": "/tmp/orca"], defaultsValue: "/x") == "/tmp/orca")
    }
}

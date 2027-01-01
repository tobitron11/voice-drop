import Foundation
import Testing
@testable import VoiceDropCore

/// Runs OrcaSender against a stub `orca` that records its arguments. The
/// real Orca is never called. JSON shapes follow Orca's CLI source
/// (`agent send` prints `{ok, result: {status: "accepted", receipt: {requestId, …}}}`).
@Suite struct OrcaSenderTests {
    let dir: URL
    let argsFile: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vd-sender-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        argsFile = dir.appendingPathComponent("calls.txt")
    }

    static let homeChats = #"{"id":"local","ok":true,"result":{"bot":"Chief of Staff","chats":[{"id":"other-1","home":false,"title":"Side"},{"id":"home-123","home":true,"title":"Home"}]}}"#
    static let accepted = #"{"id":"local","ok":true,"result":{"status":"accepted","receipt":{"requestId":"req-9","orcaSessionId":"home-123","delivery":"admitted_queued"}}}"#
    static let refused = #"{"id":"local","ok":false,"error":{"code":"session_not_found","message":"no such chat. Nothing was sent."}}"#
    static let unknown = #"{"id":"local","ok":false,"error":{"code":"operation_unknown","message":"The message may have been accepted.","data":{"orchestrationRequestId":"req-7"}}}"#

    /// A stub orca. Each call appends its arguments (\u{1}-separated, \u{2} per call).
    /// `retry` is what a call with --retry-request prints.
    func stub(botChats: String = homeChats, send: String = accepted, sendExit: Int = 0,
              retry: String = accepted, sleep: Int = 0) throws -> String {
        let url = dir.appendingPathComponent("orca")
        let script = """
        #!/bin/sh
        for a in "$@"; do printf '%s\\001' "$a" >> '\(argsFile.path)'; done
        printf '\\002' >> '\(argsFile.path)'
        [ \(sleep) -gt 0 ] && sleep \(sleep)
        if [ "$1" = "bot" ]; then printf '%s' '\(botChats)'; exit 0; fi
        case "$*" in *--retry-request=*) printf '%s' '\(retry)'; exit 0;; esac
        if [ "$1" = "agent" ]; then printf '%s' '\(send)'; exit \(sendExit); fi
        exit 9
        """
        try script.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    func calls() -> [[String]] {
        guard let text = try? String(contentsOf: argsFile, encoding: .utf8) else { return [] }
        return text.split(separator: "\u{2}").map { $0.split(separator: "\u{1}", omittingEmptySubsequences: false).map(String.init).filter { !$0.isEmpty } }
    }

    func send(_ text: String, to destination: Destination, orca: String, timeout: Double = 5)
        async -> Result<OrcaSender.Receipt, OrcaSender.Failure>
    {
        await withCheckedContinuation { cont in
            OrcaSender.send(text, to: destination, orcaPath: orca, lookupTimeout: timeout, sendTimeout: timeout) { cont.resume(returning: $0) }
        }
    }

    @Test func botSendFindsTheHomeChatThenSendsThere() async throws {
        let orca = try stub()
        let result = await send("Hallo", to: .bot("Chief of Staff"), orca: orca)
        #expect(result == .success(.init(chatID: "home-123", requestID: "req-9")))
        #expect(calls() == [
            ["bot", "chats", "--bot=Chief of Staff", "--json"],
            ["agent", "send", "--id=orca_session_id:home-123", "--text=Hallo", "--json"],
        ])
    }

    @Test func chatSendGoesStraightToTheChat() async throws {
        let orca = try stub()
        let result = await send("Hi", to: .chat(sessionId: "abc-1", title: "Project Lead · X"), orca: orca)
        #expect(result == .success(.init(chatID: "abc-1", requestID: "req-9")))
        #expect(calls() == [["agent", "send", "--id=orca_session_id:abc-1", "--text=Hi", "--json"]])
    }

    @Test func textStaysOneValueEvenWhenItLooksLikeAnOption() async throws {
        // Orca's parser reads "--text <next>" as a switch when <next> starts with "--";
        // "--text=<value>" never does.
        let orca = try stub()
        let text = "--json x; echo $(whoami) `id` && 'q' \"z\" a=b\nzweite Zeile\n\nAnhänge:\n/Users/a b/c.png"
        _ = await send(text, to: .chat(sessionId: "s", title: "t"), orca: orca)
        #expect(calls().last?[3] == "--text=" + text)
    }

    @Test func nulCharactersAreDropped() async throws {
        let orca = try stub()
        _ = await send("a\u{0}b", to: .chat(sessionId: "s", title: "t"), orca: orca)
        #expect(calls().last?[3] == "--text=ab")
    }

    @Test func theHomeChatIsLookedUpForEverySend() async throws {
        // A bot can get a new Home Chat; a remembered old one would still accept the text.
        let orca = try stub()
        _ = await send("1", to: .bot("Chief of Staff"), orca: orca)
        _ = await send("2", to: .bot("Chief of Staff"), orca: orca)
        #expect(calls().filter { $0.first == "bot" }.count == 2)
    }

    @Test func noHomeChatMeansNothingIsSent() async throws {
        let orca = try stub(botChats: #"{"ok":true,"result":{"chats":[{"id":"x","home":false}]}}"#)
        let result = await send("Hallo", to: .bot("Release Helper"), orca: orca)
        #expect(result == .failure(.noHomeChat("Release Helper")))
        #expect(calls().filter { $0.first == "agent" }.isEmpty)
    }

    @Test func anAnswerForAnotherBotIsNoHomeChat() async throws {
        let orca = try stub(botChats: #"{"ok":true,"result":{"bot":"Someone Else","chats":[{"id":"x","home":true}]}}"#)
        #expect(await send("Hallo", to: .bot("Chief of Staff"), orca: orca) == .failure(.noHomeChat("Chief of Staff")))
    }

    @Test func aRefusedSendKeepsOrcasCode() async throws {
        let orca = try stub(send: Self.refused, sendExit: 1)
        #expect(await send("Hallo", to: .bot("Chief of Staff"), orca: orca) == .failure(.refused(code: "session_not_found")))
        #expect(calls().filter { $0.first == "agent" }.count == 1)
    }

    @Test func anUnknownOutcomeIsAskedAboutOnceWithTheRequestID() async throws {
        let orca = try stub(send: Self.unknown, sendExit: 1, retry: Self.accepted)
        let result = await send("Hallo", to: .chat(sessionId: "s", title: "t"), orca: orca)
        #expect(result == .success(.init(chatID: "s", requestID: "req-9")))
        #expect(calls().last == ["agent", "send", "--id=orca_session_id:s", "--text=Hallo", "--json", "--retry-request=req-7"])
        #expect(calls().count == 2)
    }

    @Test func aStillUnknownOutcomeStaysUnknown() async throws {
        let orca = try stub(send: Self.unknown, sendExit: 1, retry: Self.unknown)
        #expect(await send("Hallo", to: .chat(sessionId: "s", title: "t"), orca: orca) == .failure(.unknown))
        #expect(calls().count == 2)  // asked once, never sent again
    }

    @Test func missingOrcaIsNotFound() async {
        #expect(await send("Hallo", to: .bot("Chief of Staff"), orca: "/nonexistent/orca") == .failure(.notFound))
    }

    @Test func aHangingSendIsUnknownNotFailed() async throws {
        // It may have been accepted just before the timeout.
        let orca = try stub(sleep: 10)
        let start = Date()
        let result = await send("Hallo", to: .chat(sessionId: "s", title: "t"), orca: orca, timeout: 1)
        #expect(result == .failure(.unknown))
        #expect(Date().timeIntervalSince(start) < 4)
    }

    @Test func parsesSendResults() {
        #expect(OrcaSender.parseSend(Data(Self.accepted.utf8)) == .accepted("req-9"))
        #expect(OrcaSender.parseSend(Data(#"{"ok":true,"result":{"status":"queued"}}"#.utf8)) == .unknown(nil))
        #expect(OrcaSender.parseSend(Data(#"{"ok":true}"#.utf8)) == .unknown(nil))
        #expect(OrcaSender.parseSend(Data(Self.refused.utf8)) == .refused("session_not_found"))
        #expect(OrcaSender.parseSend(Data(Self.unknown.utf8)) == .unknown("req-7"))
        #expect(OrcaSender.parseSend(Data(#"{"ok":false,"error":{"code":"runtime_unavailable"}}"#.utf8)) == .unknown(nil))
        #expect(OrcaSender.parseSend(Data("garbage".utf8)) == .unknown(nil))
    }

    @Test func failureMessages() {
        #expect(OrcaSender.Failure.notFound.message == "Orca nicht gefunden")
        #expect(OrcaSender.Failure.unreachable.message == "Orca läuft nicht")
        #expect(OrcaSender.Failure.refused(code: "runtime_access_denied").message == "Orca läuft nicht")
        #expect(OrcaSender.Failure.noHomeChat("X").message == "„X“ hat keinen Chat")
        #expect(OrcaSender.Failure.timedOut.message == "Orca antwortet nicht")
        #expect(OrcaSender.Failure.unknown.message == "Zustellung unklar – im Chat prüfen")
        #expect(OrcaSender.Failure.refused(code: "x").message == "Senden fehlgeschlagen")
    }

    @Test func logLinesHoldOnlyIdentifiers() {
        let ok = OrcaSender.logLine(destination: .bot("Chief of Staff"), result: .success(.init(chatID: "c-1", requestID: "req-9")), milliseconds: 42, date: Date(timeIntervalSince1970: 0))
        #expect(ok.contains("SENT"))
        #expect(ok.contains("to=bot:Chief of Staff"))
        #expect(ok.contains("chat=c-1"))
        #expect(ok.contains("request=req-9"))
        #expect(ok.contains("ms=42"))
        // Anything that isn't shaped like an id or a code becomes "other".
        let odd = OrcaSender.logLine(destination: .bot("Chief of Staff"), result: .success(.init(chatID: "c", requestID: "Confidential acquisition tomorrow")), milliseconds: 1)
        #expect(odd.contains("request=other"))
        #expect(!odd.contains("Confidential"))
        let bad = OrcaSender.logLine(destination: .bot("Chief of Staff"), result: .failure(.refused(code: "secret password 123")), milliseconds: 1)
        #expect(bad.contains("SEND-FAILED"))
        #expect(bad.contains("reason=refused:other"))
        #expect(!bad.contains("secret"))
    }
}

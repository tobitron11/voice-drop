import Foundation
import Testing
@testable import VoiceDropCore

/// Runs OrcaSender against a stub `orca` that records its arguments. The
/// real Orca is never called.
@Suite struct OrcaSenderTests {
    let dir: URL
    let argsFile: URL

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("vd-sender-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        argsFile = dir.appendingPathComponent("calls.txt")
    }

    static let homeChats = #"{"id":"local","ok":true,"result":{"bot":"Chief of Staff","chats":[{"id":"other-1","home":false,"title":"Side"},{"id":"home-123","home":true,"title":"Home"}]}}"#
    static let sent = #"{"id":"local","ok":true,"result":{"requestId":"req-9","accepted":true}}"#
    static let refused = #"{"id":"local","ok":false,"error":{"code":"session_not_found","message":"no such chat"}}"#

    /// A stub orca: every call appends one line per argument (NUL-free, \u{1}-separated) to calls.txt.
    func stub(botChats: String = homeChats, send: String = sent, sendExit: Int = 0, sleep: Int = 0) throws -> String {
        let url = dir.appendingPathComponent("orca")
        let script = """
        #!/bin/sh
        for a in "$@"; do printf '%s\\001' "$a" >> '\(argsFile.path)'; done
        printf '\\002' >> '\(argsFile.path)'
        [ \(sleep) -gt 0 ] && sleep \(sleep)
        if [ "$1" = "bot" ]; then printf '%s' '\(botChats)'; exit 0; fi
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

    func send(_ text: String, to destination: Destination, orca: String, cache: HomeChatCache = HomeChatCache(), timeout: Double = 5)
        async -> Result<OrcaSender.Receipt, OrcaSender.Failure>
    {
        await withCheckedContinuation { cont in
            OrcaSender.send(text, to: destination, orcaPath: orca, cache: cache, timeout: timeout) { cont.resume(returning: $0) }
        }
    }

    @Test func botSendFindsTheHomeChatThenSendsThere() async throws {
        let orca = try stub()
        let result = await send("Hallo", to: .chiefOfStaff, orca: orca)
        #expect(result == .success(.init(chatID: "home-123", requestID: "req-9")))
        #expect(calls() == [
            ["bot", "chats", "--bot", "Chief of Staff", "--json"],
            ["agent", "send", "--id", "orca_session_id:home-123", "--text", "Hallo", "--json"],
        ])
    }

    @Test func chatSendGoesStraightToTheChat() async throws {
        let orca = try stub()
        let chat = Destination.chat(sessionId: "abc-1", title: "Project Lead · X")
        let result = await send("Hi", to: chat, orca: orca)
        #expect(result == .success(.init(chatID: "abc-1", requestID: "req-9")))
        #expect(calls() == [["agent", "send", "--id", "orca_session_id:abc-1", "--text", "Hi", "--json"]])
    }

    @Test func textIsOneArgumentUnchanged() async throws {
        let orca = try stub()
        let text = "--to x; echo $(whoami) `id` && 'q' \"z\"\nzweite Zeile\n\nAnhänge:\n/Users/a b/c.png"
        _ = await send(text, to: .chat(sessionId: "s", title: "t"), orca: orca)
        #expect(calls().last?[5] == text)
    }

    @Test func homeChatIsLookedUpOnce() async throws {
        let orca = try stub()
        let cache = HomeChatCache()
        _ = await send("1", to: .chiefOfStaff, orca: orca, cache: cache)
        _ = await send("2", to: .chiefOfStaff, orca: orca, cache: cache)
        #expect(calls().filter { $0.first == "bot" }.count == 1)
        #expect(calls().filter { $0.first == "agent" }.count == 2)
    }

    @Test func noHomeChatMeansNothingIsSent() async throws {
        let orca = try stub(botChats: #"{"ok":true,"result":{"chats":[{"id":"x","home":false}]}}"#)
        let result = await send("Hallo", to: .bot("Release Helper"), orca: orca)
        #expect(result == .failure(.noHomeChat("Release Helper")))
        #expect(calls().filter { $0.first == "agent" }.isEmpty)
    }

    @Test func aRefusedSendKeepsOrcasCodeAndForgetsTheChat() async throws {
        let orca = try stub(send: Self.refused, sendExit: 1)
        let cache = HomeChatCache()
        let result = await send("Hallo", to: .chiefOfStaff, orca: orca, cache: cache)
        #expect(result == .failure(.refused(code: "session_not_found")))
        #expect(cache.chatID(forBot: "Chief of Staff") == nil)  // looked up again next time
        #expect(calls().filter { $0.first == "agent" }.count == 1)  // never sent twice
    }

    @Test func missingOrcaIsNotFound() async {
        let result = await send("Hallo", to: .chiefOfStaff, orca: "/nonexistent/orca")
        #expect(result == .failure(.notFound))
    }

    @Test func aHangingOrcaTimesOut() async throws {
        let orca = try stub(sleep: 10)
        let start = Date()
        let result = await send("Hallo", to: .chat(sessionId: "s", title: "t"), orca: orca, timeout: 1)
        #expect(result == .failure(.timedOut))
        #expect(Date().timeIntervalSince(start) < 4)
    }

    @Test func parsesSendResults() {
        #expect(OrcaSender.parseSend(Data(Self.sent.utf8)) == .success("req-9"))
        #expect(OrcaSender.parseSend(Data(#"{"ok":true,"result":{}}"#.utf8)) == .success(nil))
        #expect(OrcaSender.parseSend(Data(Self.refused.utf8)) == .failure(.refused(code: "session_not_found")))
        #expect(OrcaSender.parseSend(Data("garbage".utf8)) == .failure(.badOutput))
    }

    @Test func failureMessages() {
        #expect(OrcaSender.Failure.notFound.message == "Orca nicht gefunden")
        #expect(OrcaSender.Failure.unreachable.message == "Orca läuft nicht")
        #expect(OrcaSender.Failure.refused(code: "runtime_unavailable").message == "Orca läuft nicht")
        #expect(OrcaSender.Failure.noHomeChat("X").message == "„X“ hat keinen Chat")
        #expect(OrcaSender.Failure.timedOut.message == "Orca antwortet nicht")
        #expect(OrcaSender.Failure.refused(code: "x").message == "Senden fehlgeschlagen")
    }

    @Test func logLinesHoldNoText() {
        let ok = OrcaSender.logLine(destination: .chiefOfStaff, result: .success(.init(chatID: "c", requestID: "r")), milliseconds: 42, date: Date(timeIntervalSince1970: 0))
        #expect(ok.contains("SENT"))
        #expect(ok.contains("to=bot:Chief of Staff"))
        #expect(ok.contains("chat=c"))
        #expect(ok.contains("request=r"))
        #expect(ok.contains("ms=42"))
        let bad = OrcaSender.logLine(destination: .chiefOfStaff, result: .failure(.refused(code: "a b\"c")), milliseconds: 1)
        #expect(bad.contains("SEND-FAILED"))
        #expect(bad.contains("reason=refused:abc"))  // sanitized
        #expect(!bad.contains("\""))
    }
}

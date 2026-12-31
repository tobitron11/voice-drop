import Foundation

/// Sends a voice drop straight into an Orca chat: `orca agent send`. A bot
/// gets it in its Home Chat, which `orca bot chats --bot <name>` names; that
/// is looked up for every send, because a bot can get a new Home Chat while
/// the old one still accepts text. No file, no automation, no relay terminal.
/// The text goes as it is, as if typed into the chat.
///
/// Voice Drop never sends a drop again. When Orca cannot tell whether it took
/// the message, it gives a request id; asking once more with
/// `--retry-request <id>` only replays that send and never sends twice.
public enum OrcaSender {
    public struct Receipt: Equatable, Sendable {
        /// The chat the text went to.
        public let chatID: String
        /// Orca's request id for the send.
        public let requestID: String?

        public init(chatID: String, requestID: String?) {
            self.chatID = chatID
            self.requestID = requestID
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        /// The orca CLI is not where it should be.
        case notFound
        /// Orca didn't answer the lookup properly (nothing was sent).
        case unreachable
        /// The lookup took too long (nothing was sent).
        case timedOut
        /// The bot has no Home Chat to send to (nothing was sent).
        case noHomeChat(String)
        /// Orca refused; nothing was sent. `code` is Orca's error code.
        case refused(code: String?)
        /// The send may or may not have arrived: check the chat before sending again.
        case unknown
        /// The CLI couldn't be started for the send (e.g. a huge text).
        case couldNotStart

        /// Short text for the pill or the panel.
        public var message: String {
            switch self {
            case .notFound: return L10n.t("Orca nicht gefunden")
            case .unreachable, .refused(code: "runtime_unavailable"), .refused(code: "runtime_access_denied"):
                return L10n.t("Orca läuft nicht")
            case .timedOut: return L10n.t("Orca antwortet nicht")
            case .noHomeChat(let bot): return L10n.t("„%@“ hat keinen Chat", bot)
            case .unknown: return L10n.t("Zustellung unklar – im Chat prüfen")
            case .refused, .couldNotStart: return L10n.t("Senden fehlgeschlagen")
            }
        }

        /// For the log: a fixed word, plus Orca's code when it looks like one.
        var logReason: String {
            switch self {
            case .notFound: return "not-found"
            case .unreachable: return "unreachable"
            case .timedOut: return "timed-out"
            case .noHomeChat: return "no-home-chat"
            case .unknown: return "unknown"
            case .couldNotStart: return "could-not-start"
            case .refused(let code): return "refused:" + LogText.code(code)
            }
        }
    }

    /// What one `agent send` answer says.
    public enum SendAnswer: Equatable, Sendable {
        case accepted(String?)
        case refused(String?)
        /// Maybe accepted; the request id lets us ask again without sending twice.
        case unknown(String?)
    }

    public static let defaultLookupTimeout: Double = 10
    /// Long, because a timeout here means "unknown", not "failed".
    public static let defaultSendTimeout: Double = 30

    /// Calls `completion` once, on an arbitrary queue.
    public static func send(
        _ text: String, to destination: Destination, orcaPath: String,
        lookupTimeout: Double = defaultLookupTimeout, sendTimeout: Double = defaultSendTimeout,
        completion: @escaping @Sendable (Result<Receipt, Failure>) -> Void
    ) {
        // A NUL can't travel in a process argument (and is Orca's own separator).
        let text = text.replacingOccurrences(of: "\u{0}", with: "")
        guard let bot = botName(destination.address) else {
            return sendToChat(text, chatID: chatID(destination.address), orcaPath: orcaPath, timeout: sendTimeout, completion: completion)
        }
        ProcessCapture.runKeepingOutput(orcaPath, ["bot", "chats", "--bot=" + bot, "--json"], timeout: lookupTimeout) { result in
            let data: Data
            switch result {
            case .success(let d), .failure(.exitWithOutput(_, let d)): data = d
            case .failure(.notExecutable): return completion(.failure(.notFound))
            case .failure(.timedOut): return completion(.failure(.timedOut))
            case .failure(.launchFailed), .failure(.exit): return completion(.failure(.unreachable))
            }
            switch parseHomeChat(data, bot: bot) {
            case .failure(let failure): completion(.failure(failure))
            case .success(let id): sendToChat(text, chatID: id, orcaPath: orcaPath, timeout: sendTimeout, completion: completion)
            }
        }
    }

    private static func sendToChat(
        _ text: String, chatID: String, orcaPath: String, timeout: Double,
        completion: @escaping @Sendable (Result<Receipt, Failure>) -> Void
    ) {
        // "--name=value": Orca reads "--text <value>" as a bare switch when the value starts with "--".
        let arguments = ["agent", "send", "--id=orca_session_id:" + chatID, "--text=" + text, "--json"]
        run(orcaPath, arguments, timeout: timeout) { answer in
            switch answer {
            case .success(.accepted(let id)): completion(.success(Receipt(chatID: chatID, requestID: id)))
            case .success(.refused(let code)): completion(.failure(.refused(code: code)))
            case .success(.unknown(nil)): completion(.failure(.unknown))
            case .success(.unknown(let id?)):
                // Ask once whether it arrived. This replays the receipt; it never sends again.
                run(orcaPath, arguments + ["--retry-request=" + id], timeout: timeout) { second in
                    switch second {
                    case .success(.accepted(let id2)): completion(.success(Receipt(chatID: chatID, requestID: id2 ?? id)))
                    case .success(.refused(let code)): completion(.failure(.refused(code: code)))
                    case .success(.unknown), .failure: completion(.failure(.unknown))
                    }
                }
            case .failure(let failure): completion(.failure(failure))
            }
        }
    }

    /// Runs one `agent send` and reads its answer.
    private static func run(
        _ orcaPath: String, _ arguments: [String], timeout: Double,
        _ done: @escaping @Sendable (Result<SendAnswer, Failure>) -> Void
    ) {
        ProcessCapture.runKeepingOutput(orcaPath, arguments, timeout: timeout) { result in
            switch result {
            case .success(let data), .failure(.exitWithOutput(_, let data)): done(.success(parseSend(data)))
            case .failure(.notExecutable): done(.failure(.notFound))
            case .failure(.launchFailed): done(.failure(.couldNotStart))
            // It may have been taken before it stopped answering.
            case .failure(.timedOut), .failure(.exit): done(.success(.unknown(nil)))
            }
        }
    }

    // MARK: Parsing

    /// `bot:<name>` → the name; nil for a chat address.
    static func botName(_ address: String) -> String? {
        address.hasPrefix("bot:") ? String(address.dropFirst(4)) : nil
    }

    /// `orca_session_id:<id>` → the id; anything else as it is.
    static func chatID(_ address: String) -> String {
        let prefix = "orca_session_id:"
        return address.hasPrefix(prefix) ? String(address.dropFirst(prefix.count)) : address
    }

    /// `orca bot chats --json` → the id of the bot's chat with `home: true`.
    static func parseHomeChat(_ data: Data, bot: String) -> Result<String, Failure> {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .failure(.unreachable) }
        guard isTrue(root["ok"]) else {
            return .failure(.refused(code: (root["error"] as? [String: Any])?["code"] as? String))
        }
        guard let result = root["result"] as? [String: Any], let chats = result["chats"] as? [[String: Any]] else {
            return .failure(.noHomeChat(bot))
        }
        // An answer about another bot is no answer.
        if let named = result["bot"] as? String, named != bot { return .failure(.noHomeChat(bot)) }
        guard let id = chats.first(where: { isTrue($0["home"]) })?["id"] as? String, !id.isEmpty else {
            return .failure(.noHomeChat(bot))
        }
        return .success(id)
    }

    /// `orca agent send --json`. Accepted only when Orca says `status: "accepted"`.
    public static func parseSend(_ data: Data) -> SendAnswer {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .unknown(nil) }
        if isTrue(root["ok"]) {
            let result = root["result"] as? [String: Any]
            guard result?["status"] as? String == "accepted" else { return .unknown(nil) }
            return .accepted((result?["receipt"] as? [String: Any])?["requestId"] as? String)
        }
        let error = root["error"] as? [String: Any]
        let code = error?["code"] as? String
        if let id = (error?["data"] as? [String: Any])?["orchestrationRequestId"] as? String { return .unknown(id) }
        // Orca's own "send outcome unknown" codes.
        if code == "runtime_unavailable" || code == "operation_unknown" { return .unknown(nil) }
        return .refused(code)
    }

    private static func isTrue(_ value: Any?) -> Bool {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return false }
        return number.boolValue
    }

    // MARK: Log

    /// One line for `~/Library/Logs/VoiceDrop.log`: where it went and how,
    /// never the text. Ids and codes that don't look like ids or codes are "other".
    public static func logLine(
        destination: Destination, result: Result<Receipt, Failure>, milliseconds: Int, date: Date = Date()
    ) -> String {
        let to = LogText.name(destination.address)
        switch result {
        case .success(let receipt):
            return ErrorLog.timestamp(date) + " SENT to=\(to) route=agent-send chat=\(LogText.identifier(receipt.chatID))"
                + " request=\(LogText.identifier(receipt.requestID)) ms=\(milliseconds)\n"
        case .failure(let failure):
            return ErrorLog.timestamp(date) + " SEND-FAILED to=\(to) route=agent-send reason=\(failure.logReason) ms=\(milliseconds)\n"
        }
    }
}

/// Values for the log, reduced to what can't carry free text.
enum LogText {
    /// Orca ids: letters, digits, "-", "_", "." and ":", no spaces, at most 80.
    static func identifier(_ value: String?) -> String {
        guard let value else { return "none" }
        return matches(value, extra: "-_.:", limit: 80) ? value : "other"
    }

    /// Orca error codes: lowercase snake case.
    static func code(_ value: String?) -> String {
        guard let value else { return "none" }
        let ok = !value.isEmpty && value.count <= 48
            && value.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) || $0 == "_" }
        return ok ? value : "other"
    }

    /// A destination address (a bot or chat name you chose), cut to plain characters.
    static func name(_ value: String) -> String {
        let allowed = value.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || ".:_-·/ ".unicodeScalars.contains($0)
        }
        let cleaned = String(String.UnicodeScalarView(allowed.prefix(120)))
        return cleaned.isEmpty ? "none" : cleaned
    }

    private static func matches(_ value: String, extra: String, limit: Int) -> Bool {
        !value.isEmpty && value.count <= limit && value.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) && $0.isASCII || extra.unicodeScalars.contains($0)
        }
    }
}

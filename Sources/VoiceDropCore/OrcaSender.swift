import Foundation

/// Sends a voice drop straight into an Orca chat: `orca agent send`. A bot
/// gets it in its Home Chat, whose id `orca bot chats --bot <name>` gives.
/// No file, no automation, no relay terminal. The text goes as it is, as if
/// typed into the chat. A send is never repeated, so a drop is never sent twice.
public enum OrcaSender {
    public struct Receipt: Equatable, Sendable {
        /// The chat the text went to.
        public let chatID: String
        /// Orca's request id for the send, when it gives one.
        public let requestID: String?

        public init(chatID: String, requestID: String?) {
            self.chatID = chatID
            self.requestID = requestID
        }
    }

    public enum Failure: Error, Equatable, Sendable {
        /// The orca CLI is not where it should be.
        case notFound
        /// The CLI ran but Orca didn't answer properly.
        case unreachable
        case timedOut
        /// The bot has no Home Chat to send to.
        case noHomeChat(String)
        /// Orca said no; `code` is its error code.
        case refused(code: String?)
        case badOutput

        /// Short text for the pill or the panel.
        public var message: String {
            switch self {
            case .notFound: return L10n.t("Orca nicht gefunden")
            case .unreachable, .refused(code: "runtime_unavailable"), .refused(code: "runtime_access_denied"):
                return L10n.t("Orca läuft nicht")
            case .timedOut: return L10n.t("Orca antwortet nicht")
            case .noHomeChat(let bot): return L10n.t("„%@“ hat keinen Chat", bot)
            case .refused, .badOutput: return L10n.t("Senden fehlgeschlagen")
            }
        }

        /// For the log: a fixed word plus Orca's code, cut to safe characters.
        var logReason: String {
            switch self {
            case .notFound: return "not-found"
            case .unreachable: return "unreachable"
            case .timedOut: return "timed-out"
            case .noHomeChat: return "no-home-chat"
            case .badOutput: return "bad-output"
            case .refused(let code): return "refused:" + LogText.safe(code ?? "none", limit: 48, spaces: false)
            }
        }
    }

    public static let defaultTimeout: Double = 10

    /// Calls `completion` once, on an arbitrary queue.
    public static func send(
        _ text: String, to destination: Destination, orcaPath: String, cache: HomeChatCache,
        timeout: Double = defaultTimeout,
        completion: @escaping @Sendable (Result<Receipt, Failure>) -> Void
    ) {
        if let bot = botName(destination.address) {
            if let id = cache.chatID(forBot: bot) {
                return sendToChat(text, chatID: id, bot: bot, orcaPath: orcaPath, cache: cache, timeout: timeout, completion: completion)
            }
            ProcessCapture.runKeepingOutput(orcaPath, ["bot", "chats", "--bot", bot, "--json"], timeout: timeout) { result in
                switch outputOrFailure(result) {
                case .failure(let failure):
                    completion(.failure(failure))
                case .success(let data):
                    if case .failure(let failure) = okOrRefused(data) { return completion(.failure(failure)) }
                    guard let id = parseHomeChat(data) else { return completion(.failure(.noHomeChat(bot))) }
                    cache.set(id, forBot: bot)
                    sendToChat(text, chatID: id, bot: bot, orcaPath: orcaPath, cache: cache, timeout: timeout, completion: completion)
                }
            }
            return
        }
        sendToChat(text, chatID: chatID(destination.address), bot: nil, orcaPath: orcaPath, cache: cache,
                   timeout: timeout, completion: completion)
    }

    private static func sendToChat(
        _ text: String, chatID: String, bot: String?, orcaPath: String, cache: HomeChatCache, timeout: Double,
        completion: @escaping @Sendable (Result<Receipt, Failure>) -> Void
    ) {
        // Named options, so a text starting with "-" is never read as an option.
        let arguments = ["agent", "send", "--id", "orca_session_id:" + chatID, "--text", text, "--json"]
        ProcessCapture.runKeepingOutput(orcaPath, arguments, timeout: timeout) { result in
            let outcome: Result<Receipt, Failure>
            switch outputOrFailure(result) {
            case .failure(let failure): outcome = .failure(failure)
            case .success(let data): outcome = parseSend(data).map { Receipt(chatID: chatID, requestID: $0) }
            }
            // A chat that refused may be gone (closed, replaced): look it up again next time.
            if case .failure(.refused) = outcome, let bot { cache.forget(bot: bot) }
            completion(outcome)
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

    /// `orca bot chats --json` → the id of the chat with `home: true`.
    static func parseHomeChat(_ data: Data) -> String? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let result = root["result"] as? [String: Any],
              let chats = result["chats"] as? [[String: Any]]
        else { return nil }
        let home = chats.first { ($0["home"] as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false }
        guard let id = home?["id"] as? String, !id.isEmpty else { return nil }
        return id
    }

    /// `orca agent send --json` → Orca's request id (nil when it gives none), or why it refused.
    public static func parseSend(_ data: Data) -> Result<String?, Failure> {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .failure(.badOutput) }
        if case .failure(let failure) = okOrRefused(data) { return .failure(failure) }
        let result = root["result"] as? [String: Any]
        let id = (result?["requestId"] as? String) ?? (result?["request_id"] as? String)
            ?? ((result?["request"] as? [String: Any])?["id"] as? String)
        return .success(id)
    }

    /// `ok: false` → `.refused` with Orca's error code.
    private static func okOrRefused(_ data: Data) -> Result<Void, Failure> {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .failure(.badOutput) }
        let ok = (root["ok"] as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() && $0.boolValue } ?? false
        if ok { return .success(()) }
        let code = (root["error"] as? [String: Any])?["code"] as? String
        return .failure(.refused(code: code))
    }

    /// Output to parse (also of a failed run, which carries Orca's JSON error), or a failure.
    private static func outputOrFailure(_ result: Result<Data, ProcessCapture.OutputFailure>) -> Result<Data, Failure> {
        switch result {
        case .success(let data): return .success(data)
        case .failure(.exitWithOutput(_, let data)): return .success(data)
        case .failure(.notExecutable): return .failure(.notFound)
        case .failure(.timedOut): return .failure(.timedOut)
        case .failure(.launchFailed), .failure(.exit): return .failure(.unreachable)
        }
    }

    // MARK: Log

    /// One line for `~/Library/Logs/VoiceDrop.log`: where it went and how,
    /// never the text.
    public static func logLine(
        destination: Destination, result: Result<Receipt, Failure>, milliseconds: Int, date: Date = Date()
    ) -> String {
        let to = LogText.safe(destination.address, limit: 120)
        switch result {
        case .success(let receipt):
            return ErrorLog.timestamp(date) + " SENT to=\(to) route=agent-send chat=\(LogText.safe(receipt.chatID, limit: 80))"
                + " request=\(LogText.safe(receipt.requestID ?? "none", limit: 80)) ms=\(milliseconds)\n"
        case .failure(let failure):
            return ErrorLog.timestamp(date) + " SEND-FAILED to=\(to) route=agent-send reason=\(failure.logReason) ms=\(milliseconds)\n"
        }
    }
}

/// The Home Chat ids of bots, remembered between sends. Thread-safe.
public final class HomeChatCache: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: [String: String] = [:]

    public init() {}

    public func chatID(forBot bot: String) -> String? { lock.withLock { ids[bot] } }
    func set(_ id: String, forBot bot: String) { lock.withLock { ids[bot] = id } }
    public func forget(bot: String) { _ = lock.withLock { ids.removeValue(forKey: bot) } }
}

/// Cuts runtime values for the log down to harmless characters.
enum LogText {
    static func safe(_ value: String, limit: Int, spaces: Bool = true) -> String {
        let extra = spaces ? ".:_-·/ " : ".:_-"
        let allowed = value.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || extra.unicodeScalars.contains($0)
        }
        let cleaned = String(String.UnicodeScalarView(allowed.prefix(limit)))
        return cleaned.isEmpty ? "none" : cleaned
    }
}

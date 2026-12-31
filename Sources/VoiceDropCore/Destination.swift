import Foundation

/// Where a voice drop goes: an Orca bot (`bot:<name>`) or one chat
/// (`orca_session_id:<id>`). The address says which Orca chat gets the drop.
public struct Destination: Equatable, Hashable, Sendable {
    public enum Kind: Equatable, Hashable, Sendable { case bot, chat }

    public let address: String
    /// Shown in the menu and in the pill ("✓ An <label>").
    public let label: String
    public let kind: Kind
    /// Extra context for pickers, e.g. "workspace · working". Not part of equality.
    public let detail: String?
    /// The agent behind it as Orca names it ("claude", "pi", "codex", ...). Not part of equality.
    public let agent: String?
    /// The repo of a chat, when Orca knows one. Not part of equality.
    public let repo: String?

    public init(address: String, label: String, kind: Kind, detail: String? = nil, agent: String? = nil, repo: String? = nil) {
        self.address = address
        self.label = label
        self.kind = kind
        self.detail = detail
        self.agent = agent
        self.repo = repo
    }

    public static func bot(_ name: String, detail: String? = nil, agent: String? = nil) -> Destination {
        Destination(address: "bot:" + name, label: name, kind: .bot, detail: detail, agent: agent)
    }

    public static func chat(sessionId: String, title: String, detail: String? = nil, agent: String? = nil, repo: String? = nil) -> Destination {
        Destination(address: "orca_session_id:" + sessionId, label: title, kind: .chat, detail: detail, agent: agent, repo: repo)
    }

    public static let chiefOfStaff = Destination.bot("Chief of Staff")
    public var isChiefOfStaff: Bool { address == Destination.chiefOfStaff.address }

    /// Rebuilds a stored choice from the defaults keys `destination` and
    /// `destinationLabel`. Nil when nothing usable is stored.
    public static func stored(address: String?, label: String?) -> Destination? {
        guard let address = address?.trimmingCharacters(in: .whitespacesAndNewlines), !address.isEmpty else { return nil }
        let kind: Kind = address.hasPrefix("bot:") ? .bot : .chat
        let fallbackLabel = address.hasPrefix("bot:") ? String(address.dropFirst(4)) : address
        let label = label.flatMap { $0.isEmpty ? nil : $0 } ?? fallbackLabel
        return Destination(address: address, label: label, kind: kind)
    }

    /// The badge a picker shows: BOT for bots, the agent for chats.
    public var badge: DestinationBadge? {
        if kind == .bot { return .bot }
        guard let agent = agent?.trimmingCharacters(in: .whitespacesAndNewlines), !agent.isEmpty else { return nil }
        switch agent.lowercased() {
        case "claude": return .claude
        case "pi": return .pi
        case "codex": return .codex
        default: return .other(agent)
        }
    }

    public static func == (a: Destination, b: Destination) -> Bool {
        a.address == b.address && a.label == b.label && a.kind == b.kind
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(address)
    }
}

/// The small tag next to a destination in the picker.
public enum DestinationBadge: Equatable, Sendable {
    case bot, claude, pi, codex
    case other(String)

    public var label: String {
        switch self {
        case .bot: "BOT"
        case .claude: "Claude"
        case .pi: "Pi"
        case .codex: "Codex"
        case .other(let id): id.prefix(1).uppercased() + id.dropFirst()
        }
    }
}

/// What Orca reports: the bots, and every chat with a title.
public struct OrcaDirectory: Equatable, Sendable {
    public static let projectLeadPrefix = "Project Lead · "

    public let bots: [Destination]
    /// All chats with a title and a session id, newest first.
    public let chats: [Destination]

    public init(bots: [Destination], chats: [Destination]) {
        self.bots = bots
        self.chats = chats
    }

    /// Chats titled "Project Lead · …", sorted by title.
    public var projectLeads: [Destination] {
        chats.filter { $0.label.hasPrefix(Self.projectLeadPrefix) }
            .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }

    /// The current version of a destination (fresh label), if it still exists.
    public func find(_ address: String) -> Destination? {
        bots.first { $0.address == address } ?? chats.first { $0.address == address }
    }

    public enum ParseError: Error, Equatable, Sendable {
        case notJSON
        case notOK
        case missingList
    }

    /// `orca bot list --json` → `{ ok, result: { bots: [{ name, paused, specialty, ... }] } }`
    public static func parseBots(_ data: Data) throws(ParseError) -> [Destination] {
        let result = try resultObject(data)
        guard let bots = result["bots"] as? [[String: Any]] else { throw .missingList }
        var seen = Set<String>()
        return bots.compactMap { bot in
            guard let name = (bot["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty, seen.insert(name).inserted
            else { return nil }
            let paused = bot["paused"] as? Bool ?? false
            return .bot(name, detail: paused ? "paused" : nil, agent: Self.trimmed(bot["agent"]))
        }
    }

    /// `orca agent list --json` → `{ ok, result: { agents: [{ title, orcaSessionId, state, workspace, updatedAt, ... }] } }`
    /// Keeps entries with a title and a session id, newest first.
    public static func parseChats(_ data: Data) throws(ParseError) -> [Destination] {
        let result = try resultObject(data)
        guard let agents = result["agents"] as? [[String: Any]] else { throw .missingList }
        var seen = Set<String>()
        let rows: [(Destination, Double)] = agents.compactMap { agent in
            guard let title = (agent["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty,
                  let id = agent["orcaSessionId"] as? String, !id.isEmpty, seen.insert(id).inserted
            else { return nil }
            let detail = [agent["workspace"] as? String, agent["state"] as? String]
                .compactMap { $0?.isEmpty == false ? $0 : nil }
                .joined(separator: " · ")
            let updated = (agent["updatedAt"] as? NSNumber)?.doubleValue ?? 0
            let chat = Destination.chat(sessionId: id, title: title, detail: detail.isEmpty ? nil : detail,
                                        agent: Self.trimmed(agent["agent"]), repo: Self.trimmed(agent["repo"]))
            return (chat, updated)
        }
        return rows.enumerated()
            .sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }
            .map(\.element.0)
    }

    private static func trimmed(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static func resultObject(_ data: Data) throws(ParseError) -> [String: Any] {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw .notJSON }
        guard root["ok"] as? Bool == true else { throw .notOK }
        guard let result = root["result"] as? [String: Any] else { throw .missingList }
        return result
    }
}

/// Which destination a drop actually goes to, and what the menu should say.
public enum DestinationChoice {
    public enum Notice: Equatable, Sendable {
        /// The stored destination is gone; sending to the Chief of Staff.
        case missing(label: String)
        /// Orca could not be asked; the stored choice is kept as it is.
        case orcaUnreachable
    }

    public struct Resolution: Equatable, Sendable {
        public let destination: Destination
        public let notice: Notice?

        public init(destination: Destination, notice: Notice?) {
            self.destination = destination
            self.notice = notice
        }
    }

    /// - `directory == nil` means Orca was unreachable.
    /// - The Chief of Staff is always accepted, even if Orca doesn't list it.
    public static func resolve(stored: Destination?, directory: OrcaDirectory?) -> Resolution {
        let wanted = stored ?? .chiefOfStaff
        guard let directory else {
            return Resolution(destination: wanted, notice: .orcaUnreachable)
        }
        if wanted.isChiefOfStaff {
            return Resolution(destination: directory.find(wanted.address) ?? .chiefOfStaff, notice: nil)
        }
        if let current = directory.find(wanted.address) {
            return Resolution(destination: current, notice: nil)
        }
        return Resolution(destination: .chiefOfStaff, notice: .missing(label: wanted.label))
    }
}

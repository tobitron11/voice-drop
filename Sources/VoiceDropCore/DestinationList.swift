import Foundation

/// The destination picker's content, built only from what Orca reports:
/// your favorites, the bots, and every other chat grouped by its agent.
/// No chat is treated specially by its title; you choose what is close at hand.
public struct DestinationList: Equatable, Sendable {
    /// Chats run by one agent ("claude", "pi", ...), newest first.
    public struct AgentGroup: Equatable, Sendable {
        /// nil for chats whose agent Orca doesn't name.
        public let agent: DestinationBadge?
        public let chats: [Destination]

        public init(agent: DestinationBadge?, chats: [Destination]) {
            self.agent = agent
            self.chats = chats
        }
    }

    /// In the order you starred them. A favorite is not repeated below.
    public let favorites: [Destination]
    public let bots: [Destination]
    /// Sorted by agent name, chats without an agent last.
    public let agents: [AgentGroup]

    public init(favorites: [Destination] = [], bots: [Destination] = [], agents: [AgentGroup] = []) {
        self.favorites = favorites
        self.bots = bots
        self.agents = agents
    }

    public var isEmpty: Bool { favorites.isEmpty && bots.isEmpty && agents.isEmpty }

    /// - `directory == nil` means Orca was unreachable: the list is empty.
    /// - `favorites`: stored addresses; ones Orca doesn't list are left out.
    /// - A non-empty query keeps rows whose label, detail, repo or agent contain it,
    ///   ignoring case and diacritics ("muller" finds "Frau Müller").
    public static func make(directory: OrcaDirectory?, query: String, favorites: [String] = []) -> DestinationList {
        guard let directory else { return DestinationList() }
        let needle = fold(query)
        func keep(_ d: Destination) -> Bool {
            needle.isEmpty || [d.label, d.detail, d.repo, d.agent].contains { $0.map { fold($0).contains(needle) } ?? false }
        }

        let starred = favorites.compactMap(directory.find)
        let starredAddresses = Set(starred.map(\.address))
        let bots = directory.bots.filter { !starredAddresses.contains($0.address) }

        var order: [String] = []
        var byAgent: [String: (badge: DestinationBadge?, chats: [Destination])] = [:]
        for chat in directory.chats where !starredAddresses.contains(chat.address) && keep(chat) {
            let key = chat.badge?.label.lowercased() ?? ""
            if byAgent[key] == nil { order.append(key); byAgent[key] = (chat.badge, []) }
            byAgent[key]?.chats.append(chat)
        }
        let groups = order
            .sorted { a, b in a.isEmpty != b.isEmpty ? !a.isEmpty : a < b }
            .compactMap { byAgent[$0].map { AgentGroup(agent: $0.badge, chats: $0.chats) } }

        return DestinationList(favorites: starred.filter(keep), bots: bots.filter(keep), agents: groups)
    }

    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// The destinations you starred, stored in `defaults` as a list of addresses.
public enum Favorites {
    public static let key = "favoriteDestinations"

    /// The stored list, cleaned: strings only, trimmed, no blanks or repeats.
    public static func stored(_ value: Any?) -> [String] {
        var seen = Set<String>()
        return ((value as? [Any]) ?? []).compactMap { item in
            guard let address = (item as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !address.isEmpty, seen.insert(address).inserted else { return nil }
            return address
        }
    }

    /// Starred addresses go to the end; starring again removes it.
    public static func toggled(_ address: String, in list: [String]) -> [String] {
        list.contains(address) ? list.filter { $0 != address } : list + [address]
    }
}

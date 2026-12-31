import Foundation

/// The destination picker's content: bots, project leads and all other chats,
/// filtered by a search query.
public struct DestinationList: Equatable, Sendable {
    public let bots: [Destination]
    public let projectLeads: [Destination]
    public let others: [Destination]

    public var isEmpty: Bool { bots.isEmpty && projectLeads.isEmpty && others.isEmpty }

    /// - `directory == nil` means Orca was unreachable: only the Chief of Staff is offered.
    /// - A non-empty query keeps rows whose label, detail, repo or agent contain it,
    ///   ignoring case and diacritics ("muller" finds "Frau Müller").
    public static func make(directory: OrcaDirectory?, query: String) -> DestinationList {
        var bots = directory?.bots ?? []
        if !bots.contains(where: \.isChiefOfStaff) { bots.insert(.chiefOfStaff, at: 0) }
        let leads = directory?.projectLeads ?? []
        let leadAddresses = Set(leads.map(\.address))
        let others = (directory?.chats ?? []).filter { !leadAddresses.contains($0.address) }

        let needle = fold(query)
        guard !needle.isEmpty else {
            return DestinationList(bots: bots, projectLeads: leads, others: others)
        }
        func keep(_ d: Destination) -> Bool {
            [d.label, d.detail, d.repo, d.agent].contains { $0.map { fold($0).contains(needle) } ?? false }
        }
        return DestinationList(bots: bots.filter(keep), projectLeads: leads.filter(keep), others: others.filter(keep))
    }

    private static func fold(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

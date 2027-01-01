import Foundation
import Testing
@testable import VoiceDropCore

@Suite struct DestinationListTests {
    private func chat(_ id: String, _ title: String, detail: String? = nil, agent: String? = nil, repo: String? = nil) -> Destination {
        .chat(sessionId: id, title: title, detail: detail, agent: agent, repo: repo)
    }

    private var directory: OrcaDirectory {
        OrcaDirectory(
            bots: [.bot("Release Helper", agent: "codex")],
            chats: [
                chat("1", "Fix login timeout", detail: "globex · done", agent: "pi", repo: "builderOS"),
                chat("2", "Project Lead · Acme Portal", detail: "acme · working", agent: "claude"),
                chat("3", "Frau Müller", detail: "contacts · done"),
            ])
    }

    @Test func parsesAgentAndRepo() throws {
        let chats = try OrcaDirectory.parseChats(OrcaFixtures.agentData)
        let acme = try #require(chats.first { $0.address == "orca_session_id:sess-aaa" })
        #expect(acme.agent == "claude")
        #expect(acme.repo == "acme-portal")
        let bots = try OrcaDirectory.parseBots(OrcaFixtures.botData)
        #expect(bots.first { $0.label == "Chief of Staff" }?.agent == "claude")
    }

    @Test func missingAgentIsNil() throws {
        let chats = try OrcaDirectory.parseChats(OrcaFixtures.agentData)
        let globex = try #require(chats.first { $0.address == "orca_session_id:sess-bbb" })
        #expect(globex.repo == nil)
        #expect(Destination.chat(sessionId: "x", title: "T").agent == nil)
        #expect(Destination.bot("B").agent == nil)
    }

    @Test func badges() {
        #expect(Destination.bot("B").badge == .bot)
        #expect(chat("1", "a", agent: "claude").badge == .claude)
        #expect(chat("1", "a", agent: "pi").badge == .pi)
        #expect(chat("1", "a", agent: "codex").badge == .codex)
        #expect(chat("1", "a", agent: "opencode").badge == .other("opencode"))
        #expect(chat("1", "a", agent: "opencode").badge?.label == "Opencode")
        #expect(chat("1", "a").badge == nil)
        #expect(DestinationBadge.bot.label == "BOT")
        #expect(DestinationBadge.claude.label == "Claude")
        #expect(DestinationBadge.pi.label == "Pi")
        #expect(DestinationBadge.codex.label == "Codex")
    }

    @Test func equalityIgnoresAgentAndRepo() {
        #expect(chat("1", "a", agent: "pi", repo: "r") == chat("1", "a"))
    }

    @Test func groupsBotsAndChatsByAgent() {
        let list = DestinationList.make(directory: directory, query: "")
        #expect(list.favorites.isEmpty)
        #expect(list.bots.map(\.label) == ["Release Helper"])
        #expect(list.agents.map(\.agent) == [.claude, .pi, nil])
        #expect(list.agents.map { $0.chats.map(\.label) } == [["Project Lead · Acme Portal"], ["Fix login timeout"], ["Frau Müller"]])
    }

    @Test func noTitleIsSpecial() {
        // "Project Lead · …" used to get its own group; now only the agent counts.
        let list = DestinationList.make(directory: directory, query: "")
        #expect(list.agents.first { $0.agent == .claude }?.chats.map(\.label) == ["Project Lead · Acme Portal"])
    }

    @Test func agentGroupsAreSortedAndKeepNewestFirst() {
        let dir = OrcaDirectory(bots: [], chats: [
            chat("a", "newest pi", agent: "pi"), chat("b", "no agent"), chat("c", "codex one", agent: "codex"),
            chat("d", "older pi", agent: "Pi"), chat("e", "claude one", agent: "claude"),
        ])
        let list = DestinationList.make(directory: dir, query: "")
        #expect(list.agents.map(\.agent) == [.claude, .codex, .pi, nil])
        #expect(list.agents[2].chats.map(\.label) == ["newest pi", "older pi"])
    }

    @Test func favoritesComeFirstInStarredOrderAndAreNotRepeated() {
        let list = DestinationList.make(directory: directory, query: "",
                                        favorites: ["orca_session_id:3", "bot:Release Helper", "orca_session_id:gone"])
        #expect(list.favorites.map(\.label) == ["Frau Müller", "Release Helper"])
        #expect(list.bots.isEmpty)
        #expect(list.agents.map(\.agent) == [.claude, .pi])
    }

    @Test func searchFiltersFavoritesToo() {
        let list = DestinationList.make(directory: directory, query: "müller", favorites: ["orca_session_id:3", "bot:Release Helper"])
        #expect(list.favorites.map(\.label) == ["Frau Müller"])
        #expect(list.bots.isEmpty && list.agents.isEmpty)
    }

    @Test func storedFavoritesAreCleaned() {
        #expect(Favorites.stored(nil) == [])
        #expect(Favorites.stored("bot:x") == [])
        #expect(Favorites.stored([" bot:x ", "", 3, "bot:x", "orca_session_id:1"]) == ["bot:x", "orca_session_id:1"])
    }

    @Test func togglingAddsAtTheEndAndRemoves() {
        #expect(Favorites.toggled("b", in: ["a"]) == ["a", "b"])
        #expect(Favorites.toggled("a", in: ["a", "b"]) == ["b"])
    }

    @Test func onlyWhatOrcaLists() {
        #expect(DestinationList.make(directory: nil, query: "", favorites: ["bot:Release Helper"]).isEmpty)
        let one = OrcaDirectory(bots: [.bot("Release Helper")], chats: [])
        #expect(DestinationList.make(directory: one, query: "").bots == [.bot("Release Helper")])
    }

    @Test func emptyQueryShowsAll() {
        let list = DestinationList.make(directory: directory, query: "  ")
        #expect(list.bots.count == 1 && list.agents.flatMap(\.chats).count == 3)
        #expect(!list.isEmpty)
    }

    @Test func searchIsCaseAndDiacriticInsensitive() {
        func chats(_ q: String) -> [String] { DestinationList.make(directory: directory, query: q).agents.flatMap(\.chats).map(\.label) }
        #expect(chats("muller") == ["Frau Müller"])
        #expect(chats("BUILDEROS") == ["Fix login timeout"])
        #expect(chats("CLAUDE") == ["Project Lead · Acme Portal"])
    }

    @Test func searchMatchesWorkspaceInDetail() {
        let list = DestinationList.make(directory: directory, query: "globex")
        #expect(list.agents.flatMap(\.chats).map(\.label) == ["Fix login timeout"])
        #expect(list.bots.isEmpty && list.favorites.isEmpty)
    }

    @Test func searchWithNoHitsIsEmpty() {
        #expect(DestinationList.make(directory: directory, query: "zzzzqq").isEmpty)
    }
}

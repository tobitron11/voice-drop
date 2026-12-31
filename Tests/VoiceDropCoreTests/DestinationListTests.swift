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

    @Test func listGroupsBotsLeadsOthers() {
        let list = DestinationList.make(directory: directory, query: "")
        #expect(list.bots.map(\.label) == ["Chief of Staff", "Release Helper"])
        #expect(list.projectLeads.map(\.label) == ["Project Lead · Acme Portal"])
        #expect(list.others.map(\.label) == ["Fix login timeout", "Frau Müller"])
    }

    @Test func chiefOfStaffAlwaysFirst() {
        #expect(DestinationList.make(directory: nil, query: "").bots == [.chiefOfStaff])
        let withIt = OrcaDirectory(bots: [.bot("Release Helper"), .chiefOfStaff], chats: [])
        #expect(DestinationList.make(directory: withIt, query: "").bots.filter(\.isChiefOfStaff).count == 1)
    }

    @Test func emptyQueryShowsAll() {
        let list = DestinationList.make(directory: directory, query: "  ")
        #expect(list.bots.count == 2 && list.projectLeads.count == 1 && list.others.count == 2)
        #expect(!list.isEmpty)
    }

    @Test func searchIsCaseAndDiacriticInsensitive() {
        #expect(DestinationList.make(directory: directory, query: "muller").others.map(\.label) == ["Frau Müller"])
        #expect(DestinationList.make(directory: directory, query: "BUILDEROS").others.map(\.label) == ["Fix login timeout"])
        #expect(DestinationList.make(directory: directory, query: "CLAUDE").projectLeads.count == 1)
    }

    @Test func searchMatchesWorkspaceInDetail() {
        let list = DestinationList.make(directory: directory, query: "globex")
        #expect(list.others.map(\.label) == ["Fix login timeout"])
        #expect(list.bots.isEmpty && list.projectLeads.isEmpty)
    }

    @Test func searchWithNoHitsIsEmpty() {
        #expect(DestinationList.make(directory: directory, query: "zzzzqq").isEmpty)
    }
}

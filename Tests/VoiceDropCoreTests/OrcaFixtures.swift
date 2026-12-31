import Foundation

/// Recorded shapes of `orca bot list --json`, `orca agent list --json` and `orca status --json`
/// (Orca, December 2026). All names, ids and texts are made up.
enum OrcaFixtures {
    static let botList = #"""
    {
      "id": "req-1",
      "ok": true,
      "result": {
        "bots": [
          {
            "id": "chief-of-staff",
            "name": "Chief of Staff",
            "agent": "claude",
            "paused": false,
            "linked": [],
            "specialty": "Sorts incoming notes and hands them on.",
            "chats": { "home": "chat-0001" }
          },
          {
            "id": "release-helper",
            "name": "Release Helper",
            "agent": "codex",
            "paused": true,
            "linked": ["acme.example"],
            "specialty": "Prepares releases.",
            "chats": {}
          },
          { "id": "broken", "name": "", "paused": false }
        ],
        "unreachable": []
      },
      "_meta": { "version": "1.0.0" }
    }
    """#

    static let agentList = #"""
    {
      "id": "req-2",
      "ok": true,
      "result": {
        "agents": [
          {
            "orcaSessionId": "sess-aaa",
            "kind": "chat",
            "agent": "claude",
            "state": "working",
            "mainAgentState": "working",
            "worktreeId": "wt-1",
            "workspace": "acme",
            "repo": "acme-portal",
            "hostId": "local",
            "paneKey": "pane-1",
            "title": "Project Lead · Acme Portal",
            "lastAssistantMessage": "made-up text",
            "updatedAt": 1767000000000
          },
          {
            "orcaSessionId": "sess-bbb",
            "kind": "chat",
            "agent": "pi",
            "state": "done",
            "workspace": "globex",
            "repo": null,
            "title": "Project Lead · Globex Billing",
            "updatedAt": 1767000500000
          },
          {
            "orcaSessionId": "sess-ccc",
            "kind": "chat",
            "agent": "codex",
            "state": "done",
            "workspace": "globex",
            "repo": "globex-billing",
            "title": "Fix login timeout",
            "updatedAt": 1767000900000
          },
          { "orcaSessionId": "sess-ddd", "kind": "chat", "state": "done", "title": "", "updatedAt": 1 },
          { "orcaSessionId": "", "kind": "chat", "state": "done", "title": "No id yet", "updatedAt": 2 },
          { "orcaSessionId": "sess-aaa", "kind": "chat", "state": "done", "title": "Duplicate", "updatedAt": 3 }
        ],
        "hostScope": { "host": "local" },
        "truncated": false
      },
      "_meta": { "version": "1.0.0" }
    }
    """#

    static let notOK = #"{ "id": "req-3", "ok": false, "error": { "message": "Orca is not running" } }"#

    /// `orca status --json` with the app up and the runtime reachable.
    static let statusRunning = #"""
    {
      "id": "req-4",
      "ok": true,
      "result": {
        "app": { "running": true, "pid": 4242 },
        "runtime": { "reachable": true, "runtimeId": "rt-0001", "state": "ready" },
        "graph": { "state": "ready" }
      },
      "_meta": { "version": "1.0.0" }
    }
    """#

    /// The app is up but its runtime does not answer.
    static let statusRuntimeDown = #"""
    {
      "id": "req-5",
      "ok": true,
      "result": {
        "app": { "running": true, "pid": 4242 },
        "runtime": { "reachable": false, "runtimeId": null, "state": "unreachable" }
      },
      "_meta": { "version": "1.0.0" }
    }
    """#

    static var botData: Data { Data(botList.utf8) }
    static var agentData: Data { Data(agentList.utf8) }
    static var statusRunningData: Data { Data(statusRunning.utf8) }
    static var statusRuntimeDownData: Data { Data(statusRuntimeDown.utf8) }
}

import Testing
@testable import VoiceDropCore

@Suite struct InboxCommandTests {
    let home = "/Users/test"

    @Test func textIsOneArgumentVerbatim() {
        let text = #"Sag "Hallo"; rm -rf ~ $(whoami) `id` && echo 'x'"#
        let cmd = InboxCommand(executablePath: "/bin/inbox", text: text)
        #expect(cmd.executablePath == "/bin/inbox")
        #expect(cmd.arguments == ["--to", "bot:Chief of Staff", text])
    }

    @Test func multilineTextStaysOneArgument() {
        let cmd = InboxCommand(executablePath: "/bin/inbox", text: "eins\nzwei")
        #expect(cmd.arguments.last == "eins\nzwei")
        #expect(cmd.arguments.count == 3)
    }

    @Test func defaultsToFdeWorkspaceInbox() {
        let path = InboxCommand.resolvePath(environment: [:], defaultsValue: nil, home: home)
        #expect(path == "/Users/test/fde-workspace/bin/inbox")
    }

    @Test func defaultsKeyBeatsBuiltInDefault() {
        let path = InboxCommand.resolvePath(environment: [:], defaultsValue: "~/stub/inbox", home: home)
        #expect(path == "/Users/test/stub/inbox")
    }

    @Test func environmentBeatsDefaultsKey() {
        let path = InboxCommand.resolvePath(
            environment: ["VOICEDROP_INBOX": "/tmp/stub"], defaultsValue: "/other", home: home)
        #expect(path == "/tmp/stub")
    }

    @Test func blankValuesAreIgnored() {
        let path = InboxCommand.resolvePath(
            environment: ["VOICEDROP_INBOX": "  "], defaultsValue: "", home: home)
        #expect(path == "/Users/test/fde-workspace/bin/inbox")
    }
}

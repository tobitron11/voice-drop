import Testing
@testable import VoiceDropCore

@Suite struct DropMachineTests {
    @Test func startsHidden() {
        let m = DropMachine()
        #expect(m.state == .idle)
        #expect(m.hud == nil)
    }

    @Test func happyPath() {
        var m = DropMachine()
        #expect(m.handle(.pressed(at: 10)) == [.startRecording])
        #expect(m.hud?.text == "● Hört zu…")
        #expect(m.hud?.showsLevel == true)

        #expect(m.handle(.released(at: 12)) == [.finishRecording])
        #expect(m.state == .transcribing(holdSeconds: 2))
        #expect(m.hud?.showsLevel == false)

        #expect(m.handle(.transcript(" Termin verschieben ")) == [.send(.init("Termin verschieben"))])
        #expect(m.state == .sending)

        #expect(m.handle(.sendSucceeded(label: "Chief of Staff")) == [.dismissAfter(seconds: 1.5, token: 1)])
        #expect(m.hud?.text == "✓ An Chief of Staff")

        #expect(m.handle(.feedbackExpired(token: 1)) == [])
        #expect(m.hud == nil)
    }

    @Test func tapOpensNormalMode() {
        var m = DropMachine()
        m.handle(.pressed(at: 5))
        #expect(m.handle(.released(at: 5.2)) == [.cancelRecording, .openNormalMode])
        #expect(m.state == .normalMode)
        #expect(m.hud == nil)
        // A late Quick Mode transcript does nothing.
        #expect(m.handle(.transcript("spät")) == [])
    }

    @Test func holdIsStillQuickMode() {
        var m = DropMachine()
        m.handle(.pressed(at: 5))
        #expect(m.handle(.released(at: 5.4)) == [.finishRecording])
    }

    @Test func hotkeyInNormalModeIsThePanelsPushToTalk() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.released(at: 0.1))
        #expect(m.handle(.pressed(at: 3)) == [.panelHotkey(down: true)])
        #expect(m.handle(.released(at: 5)) == [.panelHotkey(down: false)])
        #expect(m.state == .normalMode)
    }

    @Test func closingThePanelAfterSendShowsThePill() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.released(at: 0.1))
        #expect(m.handle(.normalModeClosed(sentTo: "Release Helper")) == [.dismissAfter(seconds: 1.5, token: 1)])
        #expect(m.hud?.text == "✓ An Release Helper")
    }

    @Test func discardingThePanelGoesBackToIdle() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.released(at: 0.1))
        #expect(m.handle(.normalModeClosed(sentTo: nil)) == [])
        #expect(m.state == .idle)
        // Next press is Quick Mode again.
        #expect(m.handle(.pressed(at: 9)) == [.startRecording])
    }

    @Test func tapStillOpensNormalModeWhenRecordingFailedAtOnce() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.failed("Kein Mikrofonzugriff"))
        #expect(m.handle(.released(at: 0.2)) == [.openNormalMode])
        #expect(m.state == .normalMode)
    }

    @Test func longHoldAfterFailureDoesNotOpenNormalMode() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.failed("Kein Mikrofonzugriff"))
        #expect(m.handle(.released(at: 1)) == [])
        #expect(m.state == .done(.error("Kein Mikrofonzugriff")))
    }

    @Test func emptyTranscriptShowsNothingUnderstood() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.released(at: 1))
        #expect(m.handle(.transcript("  ")) == [.dismissAfter(seconds: 1.5, token: 1)])
        #expect(m.hud?.text == "Nichts verstanden")
    }

    @Test func noTranscriptAtAllShowsNothingUnderstood() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.released(at: 1))
        m.handle(.transcript(nil))
        #expect(m.state == .done(.nothingUnderstood))
    }

    @Test func failureWhileListeningCancelsAndShowsError() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        let effects = m.handle(.failed("Lokale Erkennung nicht verfügbar"))
        #expect(effects == [.cancelRecording, .dismissAfter(seconds: 2.5, token: 1)])
        #expect(m.hud?.text == "✗ Lokale Erkennung nicht verfügbar")
        #expect(m.hud?.style == .error)
        // The release that follows is ignored.
        #expect(m.handle(.released(at: 1)) == [])
    }

    @Test func sendFailureShowsError() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.released(at: 1))
        m.handle(.transcript("x"))
        m.handle(.sendFailed("Inbox nicht gefunden"))
        #expect(m.hud?.text == "✗ Inbox nicht gefunden")
    }

    @Test func pressWhileBusyIsIgnored() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        #expect(m.handle(.pressed(at: 0.1)) == [])
        m.handle(.released(at: 1))
        #expect(m.handle(.pressed(at: 1.1)) == [])
        m.handle(.transcript("x"))
        #expect(m.handle(.pressed(at: 1.2)) == [])
        #expect(m.state == .sending)
    }

    @Test func pressDuringFeedbackStartsNewDropAndOldTimerIsStale() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.released(at: 1))
        m.handle(.transcript("x"))
        m.handle(.sendSucceeded(label: "Chief of Staff"))  // token 1
        #expect(m.handle(.pressed(at: 1.5)) == [.startRecording])
        m.handle(.released(at: 3))
        m.handle(.transcript(""))  // token 2
        // The first timer fires late: the second feedback stays visible.
        #expect(m.handle(.feedbackExpired(token: 1)) == [])
        #expect(m.state == .done(.nothingUnderstood))
        m.handle(.feedbackExpired(token: 2))
        #expect(m.state == .idle)
    }

    @Test func releaseWithoutPressIsIgnored() {
        var m = DropMachine()
        #expect(m.handle(.released(at: 1)) == [])
        #expect(m.state == .idle)
    }

    @Test func inboxTextNeverPrintsItsValue() {
        let t = DropMachine.InboxText("geheim")
        #expect("\(t)" == "<6 chars>")
        #expect(String(reflecting: t) == "<6 chars>")
        #expect(!"\(DropMachine.Effect.send(t))".contains("geheim"))
    }
}

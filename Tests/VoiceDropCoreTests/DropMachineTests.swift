import Testing
@testable import VoiceDropCore

@Suite struct DropMachineTests {
    @Test func startsHidden() {
        let m = DropMachine()
        #expect(m.state == .idle)
        #expect(m.hudKind == nil)
    }

    @Test func happyPath() {
        var m = DropMachine()
        #expect(m.handle(.pressed(at: 10)) == [.confirmHold(after: 0.3, since: 10), .startRecording])
        #expect(m.hudKind == nil)  // not yet: it may still turn out to be a tap
        #expect(m.handle(.holdElapsed(since: 10)) == [.chime(.start)])
        #expect(m.hudKind == .listening)
        #expect(PillPresentation(kind: m.hudKind, escAvailable: true)?.showsWaveform == true)

        #expect(m.handle(.released(at: 12)) == [.finishRecording, .chime(.end)])
        #expect(m.state == .transcribing(holdSeconds: 2))
        #expect(m.hudKind == .transcribing)
        #expect(PillPresentation(kind: m.hudKind, escAvailable: true)?.showsWaveform == false)

        #expect(m.handle(.transcript(" Termin verschieben ")) == [.send(.init("Termin verschieben"))])
        #expect(m.state == .sending)

        #expect(m.handle(.sendSucceeded(label: "Chief of Staff")) == [.dismissAfter(seconds: 1.5, token: 1)])
        #expect(m.hudKind == .sent("Chief of Staff"))

        #expect(m.handle(.feedbackExpired(token: 1)) == [])
        #expect(m.hudKind == nil)
    }

    @Test func tapOpensNormalMode() {
        var m = DropMachine()
        m.handle(.pressed(at: 5))
        #expect(m.handle(.released(at: 5.2)) == [.cancelRecording, .openNormalMode])
        #expect(m.state == .normalMode)
        #expect(m.hudKind == nil)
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
        #expect(m.hudKind == .sent("Release Helper"))
    }

    @Test func discardingThePanelGoesBackToIdle() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.released(at: 0.1))
        #expect(m.handle(.normalModeClosed(sentTo: nil)) == [])
        #expect(m.state == .idle)
        // Next press is Quick Mode again.
        #expect(m.handle(.pressed(at: 9)) == [.confirmHold(after: 0.3, since: 9), .startRecording])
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
        #expect(m.hudKind == .nothingUnderstood)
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
        #expect(m.hudKind == .error("Lokale Erkennung nicht verfügbar"))
        // The release that follows is ignored.
        #expect(m.handle(.released(at: 1)) == [])
    }

    @Test func sendFailureShowsError() {
        var m = DropMachine()
        m.handle(.pressed(at: 0))
        m.handle(.released(at: 1))
        m.handle(.transcript("x"))
        m.handle(.sendFailed("Inbox nicht gefunden"))
        #expect(m.hudKind == .error("Inbox nicht gefunden"))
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
        #expect(m.handle(.pressed(at: 1.5)) == [.confirmHold(after: 0.3, since: 1.5), .startRecording])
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

    // MARK: The listening pill waits until the press is known to be a hold

    @Test func aTapNeverShowsTheListeningPill() {
        var m = DropMachine()
        m.handle(.pressed(at: 5))
        #expect(m.hudKind == nil)
        m.handle(.released(at: 5.12))
        #expect(m.state == .normalMode)
        #expect(m.hudKind == nil)
        // The timer was started for the press; it fires after the tap and must do nothing.
        #expect(m.handle(.holdElapsed(since: 5)) == [])
        #expect(m.hudKind == nil)
    }

    @Test func aHoldShowsThePillOnceTheThresholdPassed() {
        var m = DropMachine()
        m.handle(.pressed(at: 7))
        #expect(m.hudKind == nil)
        #expect(m.handle(.holdElapsed(since: 7)) == [.chime(.start)])
        #expect(m.hudKind == .listening)
        #expect(m.handle(.released(at: 9)) == [.finishRecording, .chime(.end)])
        #expect(m.hudKind == .transcribing)
    }

    @Test func aTimerFromAnEarlierPressIsIgnored() {
        var m = DropMachine()
        m.handle(.pressed(at: 1))
        m.handle(.released(at: 1.1))              // a tap, panel opens
        m.handle(.normalModeClosed(sentTo: nil))  // and closes
        m.handle(.pressed(at: 3))
        m.handle(.holdElapsed(since: 1))          // the first press's timer
        #expect(m.hudKind == nil)
        m.handle(.holdElapsed(since: 3))
        #expect(m.hudKind == .listening)
    }

    @Test func aFailureWhileListeningStillShowsTheError() {
        var m = DropMachine()
        m.handle(.pressed(at: 2))
        m.handle(.failed("Mikrofon erst erlauben"))
        #expect(m.hudKind == .error("Mikrofon erst erlauben"))
    }

    @Test func theNextPressStartsHidden() {
        var m = DropMachine()
        m.handle(.pressed(at: 1))
        m.handle(.holdElapsed(since: 1))
        m.handle(.released(at: 2))
        m.handle(.transcript("Test"))
        m.handle(.sendSucceeded(label: "X"))
        m.handle(.feedbackExpired(token: 1))
        m.handle(.pressed(at: 10))
        #expect(m.hudKind == nil)
    }

    // MARK: Tones

    @Test func aTapPlaysNoTone() {
        var m = DropMachine()
        #expect(!m.handle(.pressed(at: 5)).contains(.chime(.start)))
        #expect(m.handle(.released(at: 5.1)) == [.cancelRecording, .openNormalMode])
        #expect(m.handle(.holdElapsed(since: 5)) == [])
    }

    @Test func aReleaseBeforeTheTimerFiredPlaysNoEndTone() {
        // No start tone was heard, so no end tone either.
        var m = DropMachine()
        m.handle(.pressed(at: 5))
        #expect(m.handle(.released(at: 5.31)) == [.finishRecording])
    }

    @Test func theStartToneFiresOnce() {
        var m = DropMachine()
        m.handle(.pressed(at: 5))
        #expect(m.handle(.holdElapsed(since: 5)) == [.chime(.start)])
        #expect(m.handle(.holdElapsed(since: 5)) == [])
    }

    @Test func cancelPlaysNoEndTone() {
        var m = DropMachine()
        m.handle(.pressed(at: 1))
        m.handle(.holdElapsed(since: 1))
        #expect(!m.handle(.cancelRequested).contains(.chime(.end)))
        #expect(m.handle(.released(at: 3)) == [])
    }

    // MARK: Cancelling a Quick Mode drop

    @Test func cancelWhileListeningThrowsTheRecordingAway() {
        var m = DropMachine()
        m.handle(.pressed(at: 1))
        m.handle(.holdElapsed(since: 1))
        #expect(m.handle(.cancelRequested) == [.cancelRecording, .dismissAfter(seconds: 1.0, token: 1)])
        #expect(m.state == .done(.cancelled))
        #expect(m.hudKind == .cancelled)
        // Letting go of the hotkey afterwards does not send anything.
        #expect(m.handle(.released(at: 3)) == [])
        #expect(m.handle(.transcript("zu spät")) == [])
        #expect(m.handle(.feedbackExpired(token: 1)) == [])
        #expect(m.state == .idle)
    }

    @Test func cancelWhileTranscribingDropsTheLateText() {
        var m = DropMachine()
        m.handle(.pressed(at: 1))
        m.handle(.holdElapsed(since: 1))
        m.handle(.released(at: 3))
        #expect(m.state == .transcribing(holdSeconds: 2))
        #expect(m.handle(.cancelRequested) == [.cancelRecording, .dismissAfter(seconds: 1.0, token: 1)])
        #expect(m.handle(.transcript("Das wäre gesendet worden")) == [])
        #expect(m.state == .done(.cancelled))
    }

    @Test func cancelBeforeTheHoldIsConfirmedWorksToo() {
        var m = DropMachine()
        m.handle(.pressed(at: 1))
        #expect(m.handle(.cancelRequested) == [.cancelRecording, .dismissAfter(seconds: 1.0, token: 1)])
        // The tap's timer must not revive anything.
        #expect(m.handle(.holdElapsed(since: 1)) == [])
        #expect(m.hudKind == .cancelled)
    }

    @Test func cancelDoesNothingWhenThereIsNothingToCancel() {
        var idle = DropMachine()
        #expect(idle.handle(.cancelRequested) == [])
        #expect(idle.state == .idle)

        var sending = DropMachine()
        sending.handle(.pressed(at: 1))
        sending.handle(.released(at: 3))
        sending.handle(.transcript("Text"))
        #expect(sending.state == .sending)
        #expect(sending.handle(.cancelRequested) == [])  // already on its way
        #expect(sending.state == .sending)

        var panel = DropMachine()
        panel.handle(.pressed(at: 1))
        panel.handle(.released(at: 1.1))
        #expect(panel.state == .normalMode)
        #expect(panel.handle(.cancelRequested) == [])
    }

    @Test func pressingAgainAfterACancelStartsFresh() {
        var m = DropMachine()
        m.handle(.pressed(at: 1))
        m.handle(.holdElapsed(since: 1))
        m.handle(.cancelRequested)
        m.handle(.released(at: 2))
        #expect(m.handle(.pressed(at: 4)) == [.confirmHold(after: 0.3, since: 4), .startRecording])
        #expect(m.state == .listening(since: 4))
        #expect(m.hudKind == nil)
    }

    @Test func thePillSaysHowToCancel() {
        var m = DropMachine()
        m.handle(.pressed(at: 1))
        m.handle(.holdElapsed(since: 1))
        #expect(PillPresentation(kind: m.hudKind, escAvailable: true)?.escHint == true)
        m.handle(.released(at: 3))
        #expect(m.hudKind == .transcribing)
        #expect(PillPresentation(kind: m.hudKind, escAvailable: true)?.escHint == true)
    }
}

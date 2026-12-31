import Testing
@testable import VoiceDropCore

@Suite struct PillPresentationTests {
    @Test func hudKindFollowsTheMachine() {
        var m = DropMachine()
        #expect(m.hudKind == nil)
        m.handle(.pressed(at: 10))
        #expect(m.hudKind == nil)
        m.handle(.holdElapsed(since: 10))
        #expect(m.hudKind == .listening)
        m.handle(.released(at: 12))
        #expect(m.hudKind == .transcribing)
        m.handle(.transcript("Hallo"))
        #expect(m.hudKind == .sending)
        m.handle(.sendSucceeded(label: "X"))
        #expect(m.hudKind == .sent("X"))

        var c = DropMachine()
        c.handle(.pressed(at: 1))
        c.handle(.holdElapsed(since: 1))
        c.handle(.cancelRequested)
        #expect(c.hudKind == .cancelled)

        var e = DropMachine()
        e.handle(.failed("kaputt"))
        #expect(e.hudKind == .error("kaputt"))

        var t = DropMachine()
        t.handle(.pressed(at: 5))
        t.handle(.released(at: 5.1))
        #expect(t.state == .normalMode)
        #expect(t.hudKind == nil)

        var n = DropMachine()
        n.handle(.pressed(at: 1))
        n.handle(.holdElapsed(since: 1))
        n.handle(.released(at: 2))
        n.handle(.transcript(nil))
        #expect(n.hudKind == .nothingUnderstood)
    }

    @Test func hudKindIsNilExactlyWhenHudIsNil() {
        var m = DropMachine()
        let events: [DropMachine.Event] = [
            .pressed(at: 1), .holdElapsed(since: 1), .released(at: 3),
            .transcript("a"), .sendSucceeded(label: "L"), .feedbackExpired(token: 1),
        ]
        #expect((m.hud == nil) == (m.hudKind == nil))
        for e in events {
            m.handle(e)
            #expect((m.hud == nil) == (m.hudKind == nil))
        }
    }

    @Test func listeningShowsWaveformAndEscOnlyWhenAvailable() {
        let on = PillPresentation(kind: .listening, escAvailable: true)
        #expect(on?.showsWaveform == true)
        #expect(on?.escHint == true)
        #expect(on?.icon == .recordingDot)
        #expect(PillPresentation(kind: .listening, escAvailable: false)?.escHint == false)
    }

    @Test func transcribingShimmers() {
        let p = PillPresentation(kind: .transcribing, escAvailable: true)
        #expect(p?.shimmer == true)
        #expect(p?.icon == .spinner)
        #expect(p?.escHint == true)
        #expect(PillPresentation(kind: .transcribing, escAvailable: false)?.escHint == false)
    }

    @Test func sendingHasNoEsc() {
        let p = PillPresentation(kind: .sending, escAvailable: true)
        #expect(p?.escHint == false)
        #expect(p?.icon == .spinner)
        #expect(p?.shimmer == false)
    }

    @Test func everyKindHasExactCopy() {
        #expect(PillPresentation(kind: .listening, escAvailable: true)?.text == "Hört zu")
        #expect(PillPresentation(kind: .transcribing, escAvailable: true)?.text == "Verarbeite…")
        #expect(PillPresentation(kind: .sending, escAvailable: true)?.text == "Sende…")
        let sent = PillPresentation(kind: .sent("Chief of Staff"), escAvailable: true)
        #expect(sent?.text == "An Chief of Staff")
        #expect(sent?.icon == .check)
        let none = PillPresentation(kind: .nothingUnderstood, escAvailable: true)
        #expect(none?.text == "Nichts verstanden")
        #expect(none?.icon == PillPresentation.Icon.none)
        let cancelled = PillPresentation(kind: .cancelled, escAvailable: true)
        #expect(cancelled?.text == "Abgebrochen")
        #expect(cancelled?.icon == PillPresentation.Icon.none)
        let err = PillPresentation(kind: .error("Mikrofon fehlt"), escAvailable: true)
        #expect(err?.text == "Mikrofon fehlt")
        #expect(err?.icon == .warning)
    }

    @Test func nilKindIsNoPill() {
        #expect(PillPresentation(kind: nil, escAvailable: true) == nil)
    }
}

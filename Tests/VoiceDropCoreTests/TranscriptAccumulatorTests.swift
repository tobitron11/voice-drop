import Testing
@testable import VoiceDropCore

/// One recognizer result: text, final, settled (Apple has timed the words), time.
private struct R {
    let text: String
    var final = false
    var settled = false
    let at: Double
}

private func run(_ results: [R]) -> String {
    var a = TranscriptAccumulator()
    for r in results { a.update(r.text, isFinal: r.final, settled: r.settled, at: r.at) }
    return a.text
}

@Suite struct TranscriptAccumulatorTests {
    // MARK: Apple's real behavior (from a speech log, 2026-12-31)

    @Test func replayOfARealRecordingHasNoRepeats() {
        // Spoken: "eins zwei drei … vier fünf sechs … sieben acht neun zehn", with pauses.
        // Apple rewrites the numbers while you speak, then repeats each part once
        // with timed words (settled), then starts over with only the new part.
        let log: [R] = [
            R(text: "Eins", at: 25.375), R(text: "1.2", at: 25.774), R(text: "1 2,3", at: 26.271),
            R(text: "1 2,3", settled: true, at: 27.965),
            R(text: "Vier", at: 31.074), R(text: "45", at: 31.575), R(text: "4 5,6", at: 31.773),
            R(text: "4 5,6", settled: true, at: 35.167),
            R(text: "Sieben", at: 35.885), R(text: "78", at: 37.369), R(text: "7 8,9", at: 38.968),
            R(text: "789 zehn", at: 40.174),
            R(text: "789 zehn", settled: true, at: 41.866),
        ]
        #expect(run(log) == "1 2,3 4 5,6 789 zehn")
    }

    @Test func revisionsWhileSpeakingReplaceEvenWhenTheWordsChange() {
        #expect(run([R(text: "Eins", at: 0), R(text: "1.2", at: 0.4), R(text: "1 2,3", at: 0.9)]) == "1 2,3")
        #expect(run([R(text: "Ich gehe nach Haus", at: 0), R(text: "Ich gehe nach Hause", at: 0.5)]) == "Ich gehe nach Hause")
    }

    @Test func aSettledResultClosesItsPartAndTheNextIsAppended() {
        let r = run([
            R(text: "Test", at: 0), R(text: "Test", settled: true, at: 1.5),
            R(text: "Noch mal Test", at: 3.0), R(text: "Noch mal Test", settled: true, at: 4.2),
            R(text: "Hallo", at: 6.0),
        ])
        #expect(r == "Test Noch mal Test Hallo")
    }

    @Test func theSameSettledResultTwiceIsKeptOnce() {
        let r = run([R(text: "Hallo Welt", at: 0), R(text: "Hallo Welt", settled: true, at: 1),
                     R(text: "Hallo Welt", settled: true, at: 1.1)])
        #expect(r == "Hallo Welt")
    }

    // MARK: Fallback: a restart without a settled result

    @Test func aDifferentTextAfterALongSilenceIsAppended() {
        let r = run([R(text: "Ich gehe jetzt nach Hause", at: 0), R(text: "und dann esse ich", at: 4.0)])
        #expect(r == "Ich gehe jetzt nach Hause und dann esse ich")
    }

    @Test func aGrowingTextAfterALongSilenceIsStillARevision() {
        let r = run([R(text: "Ich gehe jetzt", at: 0), R(text: "Ich gehe jetzt nach Hause", at: 3.0)])
        #expect(r == "Ich gehe jetzt nach Hause")
    }

    @Test func aDifferentTextRightAwayIsARevision() {
        #expect(run([R(text: "Sieben", at: 0), R(text: "78", at: 1.5)]) == "78")
    }

    // MARK: Finals

    @Test func aFinalWithOnlyTheLastPartIsAppended() {
        let r = run([R(text: "Erster Teil", at: 0), R(text: "Erster Teil", settled: true, at: 1),
                     R(text: "Zweiter Teil", at: 3), R(text: "Zweiter Teil.", final: true, at: 4)])
        #expect(r == "Erster Teil Zweiter Teil.")
    }

    @Test func aFinalThatRepeatsEverythingReplacesIt() {
        let r = run([R(text: "Wir treffen uns morgen", at: 0), R(text: "Wir treffen uns morgen", settled: true, at: 1),
                     R(text: "um zehn Uhr", at: 3), R(text: "Wir treffen uns morgen um 10 Uhr.", final: true, at: 4)])
        #expect(r == "Wir treffen uns morgen um 10 Uhr.")
    }

    @Test func aFinalFormattingTheCurrentPartReplacesIt() {
        #expect(run([R(text: "um zehn Uhr", at: 0), R(text: "Um 10 Uhr.", final: true, at: 0.6)]) == "Um 10 Uhr.")
    }

    // MARK: Never lose text

    @Test func emptyAndPunctuationOnlyResultsChangeNothing() {
        #expect(run([R(text: "Hallo Welt", at: 0), R(text: "", at: 0.2), R(text: "", final: true, at: 0.4)]) == "Hallo Welt")
        #expect(run([R(text: "Bitte anrufen", at: 0), R(text: ".", final: true, at: 0.3)]) == "Bitte anrufen")
        #expect(run([R(text: "Bitte anrufen", at: 0), R(text: "…", at: 0.2), R(text: "Bitte anrufen heute", at: 0.5)]) == "Bitte anrufen heute")
    }

    @Test func localEngineCumulativeTextJustGrows() {
        let r = run([R(text: "Am Strand.", at: 0), R(text: "Am Strand. Der Badeanzug?", at: 3),
                     R(text: "Am Strand. Der Badeanzug? Die Badehose.", final: true, at: 6)])
        #expect(r == "Am Strand. Der Badeanzug? Die Badehose.")
    }

    @Test func resetStartsOver() {
        var a = TranscriptAccumulator()
        a.update("Hallo", isFinal: true, at: 0)
        a.reset()
        #expect(a.text == "")
    }
}

import Testing
@testable import VoiceDropCore

@Suite struct TranscriptAccumulatorTests {
    private func run(_ steps: [(String, Bool)]) -> String {
        var a = TranscriptAccumulator()
        for (text, isFinal) in steps { a.update(text, isFinal: isFinal) }
        return a.text
    }

    @Test func growingPartialsReplaceEachOther() {
        #expect(run([("Hallo", false), ("Hallo Welt", false), ("Hallo Welt wie geht", false)]) == "Hallo Welt wie geht")
    }

    @Test func aRestartAfterAPauseIsAppended() {
        // The recognizer starts over after a thought pause: only the new part arrives.
        let r = run([("Ich gehe jetzt nach Hause", false), ("und dann esse ich", false), ("und dann esse ich etwas", false)])
        #expect(r == "Ich gehe jetzt nach Hause und dann esse ich etwas")
    }

    @Test func aRestartWithTheSameFirstWordIsStillAppended() {
        let r = run([("Ich gehe nach Hause", false), ("Ich möchte noch essen", false)])
        #expect(r == "Ich gehe nach Hause Ich möchte noch essen")
    }

    @Test func shortRestartIsAppendedToo() {
        #expect(run([("Hallo", false), ("Wie geht es dir", false)]) == "Hallo Wie geht es dir")
    }

    @Test func aTailRevisionReplaces() {
        let r = run([("Ich gehe jetzt nach Haus", false), ("Ich gehe jetzt nach Hause", false)])
        #expect(r == "Ich gehe jetzt nach Hause")
    }

    @Test func punctuationAndCaseAreAnEarlyRevision() {
        #expect(run([("hallo welt", false), ("Hallo, Welt.", false)]) == "Hallo, Welt.")
    }

    @Test func aPartialWordGrows() {
        #expect(run([("Ich ge", false), ("Ich gehe", false)]) == "Ich gehe")
    }

    @Test func aFinalCommitsAndTheNextSegmentIsAppended() {
        let r = run([("Erster Teil", true), ("Zweiter Teil", false), ("Zweiter Teil hier", true)])
        #expect(r == "Erster Teil Zweiter Teil hier")
    }

    @Test func aCumulativeFinalDoesNotDuplicateEarlierSegments() {
        // After a restart the final holds the whole sentence again.
        let r = run([("Wir treffen uns morgen", false), ("um zehn Uhr", false), ("Wir treffen uns morgen um zehn Uhr", true)])
        #expect(r == "Wir treffen uns morgen um zehn Uhr")
    }

    @Test func emptyUpdatesNeverWipeText() {
        #expect(run([("Hallo Welt", false), ("", false), ("", true)]) == "Hallo Welt")
    }

    @Test func nothingIsEverLostAcrossManyPauses() {
        let parts = ["Das ist der erste Satz", "Und hier kommt der zweite", "Zum Schluss noch ein dritter"]
        var a = TranscriptAccumulator()
        for part in parts {
            for words in part.split(separator: " ").indices {
                a.update(part.split(separator: " ").prefix(words + 1).joined(separator: " "), isFinal: false)
            }
        }
        #expect(a.text == parts.joined(separator: " "))
    }

    @Test func resetStartsOver() {
        var a = TranscriptAccumulator()
        a.update("Hallo", isFinal: true)
        a.reset()
        #expect(a.text == "")
    }

    @Test func localEngineCumulativeTextJustGrows() {
        let r = run([("Am Strand.", false), ("Am Strand. Der Badeanzug?", false), ("Am Strand. Der Badeanzug? Die Badehose.", true)])
        #expect(r == "Am Strand. Der Badeanzug? Die Badehose.")
    }

    // MARK: Cases from the review

    @Test func aCumulativeResultMustHoldTheCurrentSegmentToo() {
        // "Ja" is committed, then a different sentence is current. A new
        // result that starts with "Ja" but does not hold that sentence must
        // not make it disappear.
        let r = run([("Ja", true), ("Wir treffen uns morgen", false), ("Ja und danach essen wir", false)])
        #expect(r.contains("Wir treffen uns morgen"))
        #expect(r.contains("Ja und danach essen wir"))
    }

    @Test func aFinalWithFormattedNumbersReplacesTheLastPartial() {
        // Apple's final writes numbers as digits; that is the same segment, not a restart.
        let r = run([("Ich komme um zehn Uhr", false), ("Ich komme um 10 Uhr", true)])
        #expect(r == "Ich komme um 10 Uhr")
    }

    @Test func aFinalWithPunctuationAndCapitalsReplacesTheLastPartial() {
        #expect(run([("ich gehe nach hause", false), ("Ich gehe nach Hause.", true)]) == "Ich gehe nach Hause.")
    }

    @Test func aShortRestartSharingTheOpeningIsKept() {
        let r = run([("Ich möchte gehen", false), ("Ich möchte bleiben", false)])
        #expect(r == "Ich möchte gehen Ich möchte bleiben")
    }

    @Test func aShorterResultAfterAPauseDoesNotEraseTheLongerOne() {
        #expect(run([("Das ist wichtig", false), ("Das ist", false)]) == "Das ist wichtig Das ist")
    }

    @Test func punctuationOnlyResultsChangeNothing() {
        #expect(run([("Bitte morgen anrufen", false), (".", true)]) == "Bitte morgen anrufen")
        #expect(run([("Bitte morgen anrufen", false), ("…", false), ("Bitte morgen anrufen heute", false)]) == "Bitte morgen anrufen heute")
    }

    @Test func differentNumbersAreNeverMerged() {
        #expect(run([("im Jahr 2025", false), ("im Jahr 2026", false)]) == "im Jahr 2025 im Jahr 2026")
        #expect(run([("das kostet 12", false), ("das kostet 120", false)]) == "das kostet 12 das kostet 120")
    }

    // MARK: Segment timing

    @Test func aLaterFirstSegmentMeansAnewStartEvenWithTheSameWords() {
        var a = TranscriptAccumulator()
        a.update("Ich gehe nach Hause", isFinal: false, segmentStart: 0.4)
        a.update("Ich gehe nach Hause jetzt", isFinal: false, segmentStart: 0.4)
        // After the pause the recognizer reports only the new part, starting 3.1 s into the audio.
        a.update("Ich gehe nach Hause", isFinal: false, segmentStart: 3.1)
        #expect(a.text == "Ich gehe nach Hause jetzt Ich gehe nach Hause")
    }

    @Test func aSteadyFirstSegmentIsARevision() {
        var a = TranscriptAccumulator()
        a.update("Ich gehe nach Haus", isFinal: false, segmentStart: 0.4)
        a.update("Ich gehe nach Hause", isFinal: false, segmentStart: 0.5)
        #expect(a.text == "Ich gehe nach Hause")
    }

    @Test func missingTimingFallsBackToTheText() {
        var a = TranscriptAccumulator()
        a.update("Hallo Welt", isFinal: false, segmentStart: nil)
        a.update("Wie geht es dir", isFinal: false, segmentStart: nil)
        #expect(a.text == "Hallo Welt Wie geht es dir")
    }

    // MARK: Second review

    @Test func aCumulativeFormattedFinalAfterARestartDoesNotDuplicate() {
        var a = TranscriptAccumulator()
        a.update("Hallo zusammen", isFinal: false, segmentStart: 0.4)
        a.update("Ich komme um zehn Uhr", isFinal: false, segmentStart: 4.0)
        a.update("Hallo zusammen. Ich komme um 10 Uhr.", isFinal: true, segmentStart: 0.4)
        #expect(a.text == "Hallo zusammen. Ich komme um 10 Uhr.")
    }

    @Test func aResultThatStartsMuchLaterIsNeverACumulativeRepeat() {
        var a = TranscriptAccumulator()
        a.update("Ja", isFinal: false, segmentStart: 0.4)
        a.update("Bitte morgen anrufen", isFinal: false, segmentStart: 3.0)
        a.update("Ja bitte morgen anrufen", isFinal: false, segmentStart: 8.0)
        #expect(a.text == "Ja Bitte morgen anrufen Ja bitte morgen anrufen")
    }

    @Test func aFinalThatFormatsANumberAtTheStartReplacesThePartial() {
        #expect(run([("zehn Uhr", false), ("10 Uhr.", true)]) == "10 Uhr.")
        #expect(run([("um zehn Uhr", false), ("Um 10 Uhr.", true)]) == "Um 10 Uhr.")
    }

    @Test func differingNumbersAreNeverACorrection() {
        #expect(run([("im Jahr 2025", false), ("im Jahr 2026", true)]) == "im Jahr 2025 im Jahr 2026")
        #expect(run([("Das kostet jetzt 12", false), ("Das kostet jetzt 120", false)]) == "Das kostet jetzt 12 Das kostet jetzt 120")
    }
}

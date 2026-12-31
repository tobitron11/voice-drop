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
}

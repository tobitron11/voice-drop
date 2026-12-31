import Testing
@testable import VoiceDropCore

@Suite struct PhraseCutterTests {
    static let frame = 512
    static func frames(_ seconds: Double) -> Int { Int((seconds * 16000 / 512).rounded()) }
    static func probs(speech: Double, silence: Double) -> [Float] {
        [Float](repeating: 0.9, count: frames(speech)) + [Float](repeating: 0.05, count: frames(silence))
    }

    static func run(_ p: [Float], chunk: Int? = nil) -> [Phrase] {
        var cutter = PhraseCutter()
        var out: [Phrase] = []
        if let chunk {
            var i = 0
            while i < p.count { out += cutter.push(probabilities: Array(p[i..<min(i + chunk, p.count)])); i += chunk }
        } else {
            out = cutter.push(probabilities: p)
        }
        return out
    }

    @Test func onePhrase() {
        let r = Self.run(Self.probs(speech: 2, silence: 1))
        #expect(r.count == 1)
        #expect(r[0].startSample == 0)
        // pause detected after 19 silent frames; end is the sample after that frame
        #expect(r[0].endSample == (Self.frames(2) + 19) * 512)
    }

    @Test func twoPhrasesAcrossALongPause() {
        let r = Self.run(Self.probs(speech: 1, silence: 0.7) + Self.probs(speech: 1, silence: 1))
        #expect(r.count == 2)
        #expect(r[1].startSample >= r[0].endSample)
    }

    @Test func shortPauseDoesNotSplit() {
        let r = Self.run(Self.probs(speech: 1, silence: 0.5) + Self.probs(speech: 1, silence: 1))
        #expect(r.count == 1)
    }

    @Test func pauseBetweenThresholdsDoesNotEnd() {
        let p = Self.probs(speech: 1, silence: 0)
            + [Float](repeating: 0.4, count: Self.frames(2))
            + Self.probs(speech: 1, silence: 1)
        #expect(Self.run(p).count == 1)
    }

    @Test func shortBurstIsDropped() {
        #expect(Self.run(Self.probs(speech: 0.2, silence: 1.5)).isEmpty)
    }

    @Test func prerollStartsEarlier() {
        let r = Self.run(Self.probs(speech: 0, silence: 1) + Self.probs(speech: 1, silence: 1))
        #expect(r.count == 1)
        #expect(r[0].startSample == Self.frames(1) * 512 - 6400)
    }

    @Test func prerollNeverOverlapsThePreviousPhrase() {
        let r = Self.run(Self.probs(speech: 1, silence: 0.7) + Self.probs(speech: 1, silence: 1))
        #expect(r.count == 2)
        #expect(r[1].startSample == r[0].endSample)
    }

    @Test func phraseRightAfterAnotherIsKept() {
        // the spike lost a short phrase starting soon after the previous one ended
        let r = Self.run(Self.probs(speech: 2, silence: 0.7) + Self.probs(speech: 1.2, silence: 1))
        #expect(r.count == 2)
        #expect(r[1].endSample - r[1].startSample >= Self.frames(1.2) * 512)
    }

    @Test func shortBurstDoesNotSwallowTheNextPhrase() {
        // the spike stayed "in speech" after a too-short burst and lost the phrase after it
        let r = Self.run(Self.probs(speech: 0.2, silence: 1) + Self.probs(speech: 1.2, silence: 1))
        #expect(r.count == 1)
        #expect(r[0].endSample - r[0].startSample >= Self.frames(1.2) * 512)
    }

    @Test func longPhraseIsCutAt28Seconds() {
        let r = Self.run(Self.probs(speech: 40, silence: 1))
        #expect(r.count == 2)
        #expect(r[0].startSample == 0)
        #expect(r[0].endSample - r[0].startSample == 28 * 16000)
        #expect(r[1].startSample == r[0].endSample)
        #expect(r[1].endSample > 40 * 16000)
    }

    @Test func hardCutFollowedBySilenceEmitsNoSilencePhrase() {
        // Speech ends exactly at the 28 s cut; the continuation holds only silence.
        let r = Self.run(Self.probs(speech: 28, silence: 1))
        #expect(r.count == 1)
        #expect(r[0].endSample - r[0].startSample == 28 * 16000)
    }

    @Test func hardCutContinuationWithBriefSpeechIsKept() {
        let r = Self.run(Self.probs(speech: 28.1, silence: 1))
        #expect(r.count == 2)
    }

    @Test func chunkSizeDoesNotMatter() {
        let p = Self.probs(speech: 1, silence: 0.7) + Self.probs(speech: 0.1, silence: 1)
            + Self.probs(speech: 2, silence: 0.5) + Self.probs(speech: 1, silence: 1)
            + Self.probs(speech: 35, silence: 1)
        let all = Self.run(p)
        #expect(all.count >= 3)
        for c in [1, 3, 7] { #expect(Self.run(p, chunk: c) == all) }
    }

    @Test func flushEndsAnOpenPhrase() {
        var cutter = PhraseCutter()
        let p = Self.probs(speech: 1, silence: 0)
        #expect(cutter.push(probabilities: p).isEmpty)
        let total = p.count * 512
        let r = cutter.flush(totalSamples: total)
        #expect(r == [Phrase(startSample: 0, endSample: total)])
    }

    @Test func flushDropsAShortOpenBurst() {
        var cutter = PhraseCutter()
        let p = Self.probs(speech: 0.2, silence: 0)
        _ = cutter.push(probabilities: p)
        #expect(cutter.flush(totalSamples: p.count * 512).isEmpty)
    }

    @Test func flushResetsState() {
        var cutter = PhraseCutter()
        let p = Self.probs(speech: 1, silence: 0)
        _ = cutter.push(probabilities: p)
        _ = cutter.flush(totalSamples: p.count * 512)
        #expect(cutter.flush(totalSamples: 99999).isEmpty)
        let r = cutter.push(probabilities: Self.probs(speech: 1, silence: 1))
        #expect(r.count == 1)
        #expect(r[0].startSample == 0)
    }

    @Test func emptyPushIsEmpty() {
        var cutter = PhraseCutter()
        #expect(cutter.push(probabilities: []).isEmpty)
        #expect(cutter.flush(totalSamples: 0).isEmpty)
    }
}

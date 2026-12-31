/// A phrase as a range of sample positions. The caller owns the audio.
public struct Phrase: Equatable, Sendable {
    public let startSample: Int
    public let endSample: Int

    public init(startSample: Int, endSample: Int) {
        self.startSample = startSample
        self.endSample = endSample
    }
}

/// Cuts audio into phrases from Silero VAD probabilities (one per frame).
/// Pure logic: no audio, only sample positions.
public struct PhraseCutter {
    public struct Config {
        public var startThreshold = 0.5
        public var endThreshold = 0.35
        public var pauseSeconds = 0.6
        public var minSpeechSeconds = 0.25
        public var prerollSeconds = 0.4
        public var maxPhraseSeconds = 28.0
        public var frameSamples = 512
        public var sampleRate = 16000
        public init() {}
    }

    private let config: Config
    private let pauseFrames: Int
    private let minSpeechFrames: Int
    private let prerollSamples: Int
    private let maxPhraseSamples: Int

    private var frameIndex = 0
    private var inSpeech = false
    private var phraseStart = 0
    private var speechFrames = 0
    private var silentFrames = 0
    /// After a hard cut the rest of the phrase carries on; it counts only if speech follows the cut.
    private var continuation = false
    private var continuationHasSpeech = false
    private var previousEnd = 0

    public init(config: Config = .init()) {
        self.config = config
        let frameSeconds = Double(config.frameSamples) / Double(config.sampleRate)
        pauseFrames = max(1, Int((config.pauseSeconds / frameSeconds).rounded(.up)))
        minSpeechFrames = max(1, Int((config.minSpeechSeconds / frameSeconds).rounded(.up)))
        prerollSamples = Int(config.prerollSeconds * Double(config.sampleRate))
        maxPhraseSamples = Int(config.maxPhraseSeconds * Double(config.sampleRate))
    }

    /// One probability per frame, in order. Returns the phrases that ended with these frames.
    public mutating func push(probabilities: [Float]) -> [Phrase] {
        var out: [Phrase] = []
        for p in probabilities {
            let frameEnd = (frameIndex + 1) * config.frameSamples
            let prob = Double(p)
            if !inSpeech {
                if prob >= config.startThreshold {
                    inSpeech = true
                    speechFrames = 1
                    silentFrames = 0
                    phraseStart = max(previousEnd, frameIndex * config.frameSamples - prerollSamples, 0)
                    continuation = false
                }
            } else {
                if prob >= config.startThreshold {
                    speechFrames += 1
                    continuationHasSpeech = true
                }
                silentFrames = prob < config.endThreshold ? silentFrames + 1 : 0
                if silentFrames >= pauseFrames {
                    // A too-short burst is dropped, but the state always returns
                    // to "not in speech" so the next phrase is not swallowed.
                    if speechFrames >= minSpeechFrames, !continuation || continuationHasSpeech {
                        out.append(Phrase(startSample: phraseStart, endSample: frameEnd))
                        previousEnd = frameEnd
                    }
                    inSpeech = false
                } else if frameEnd - phraseStart >= maxPhraseSamples {
                    let cut = phraseStart + maxPhraseSamples
                    out.append(Phrase(startSample: phraseStart, endSample: cut))
                    previousEnd = cut
                    phraseStart = cut
                    speechFrames = minSpeechFrames  // continuation: never dropped as a short burst
                    continuation = true
                    continuationHasSpeech = false  // a continuation of pure silence is dropped
                    silentFrames = 0
                }
            }
            frameIndex += 1
        }
        return out
    }

    /// Ends the open phrase (if it has enough speech) at `totalSamples`, and resets.
    public mutating func flush(totalSamples: Int) -> [Phrase] {
        var out: [Phrase] = []
        if inSpeech, speechFrames >= minSpeechFrames, !continuation || continuationHasSpeech, totalSamples > phraseStart {
            out.append(Phrase(startSample: phraseStart, endSample: totalSamples))
        }
        frameIndex = 0
        inSpeech = false
        phraseStart = 0
        speechFrames = 0
        silentFrames = 0
        previousEnd = 0
        continuation = false
        continuationHasSpeech = false
        return out
    }
}

@preconcurrency import AVFoundation
import VoiceDropCore

/// One stretch of speech being recognized. Audio goes in, text comes out
/// through the `onResult` callback given to `SpeechEngine.makeRequest`.
protocol SpeechRequest: AnyObject, Sendable {
    /// Called on the audio thread; must not block.
    func append(_ buffer: AVAudioPCMBuffer)
    /// No more audio; the final result follows. Safe to call more than once.
    func endAudio()
    /// Throws the request away. Safe to call more than once and after `endAudio`.
    func cancel()
}

/// An engine that broke mid-recognition (not Apple's usual end-of-audio
/// errors). The recorder must treat it as a failed drop and never send the
/// partial text it has.
struct SpeechEngineFailure: Error {}

/// A speech recognizer. `onResult(text, isFinal, error, settled)` reports the
/// text so far, the final text, or an error; it may be called on any thread.
/// `settled`: the recognizer is done with this part (Apple times its words
/// then) and will start over with what is said next.
protocol SpeechEngine: Sendable {
    /// How long Quick Mode waits for the final text after the key is released.
    var finalResultTimeout: TimeInterval { get }
    func makeRequest(
        language: SpeechLanguage,
        onResult: @escaping @Sendable (String?, Bool, Error?, Bool) -> Void
    ) -> Result<SpeechRequest, Recorder.Problem>
}

extension SpeechEngine {
    var finalResultTimeout: TimeInterval { SendPolicy.finalResultTimeout }
}

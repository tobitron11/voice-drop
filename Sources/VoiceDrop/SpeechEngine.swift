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

/// A speech recognizer. `onResult(text, isFinal, error)` reports the text so
/// far, the final text, or an error; it may be called on any thread.
protocol SpeechEngine: Sendable {
    func makeRequest(
        language: SpeechLanguage,
        onResult: @escaping @Sendable (String?, Bool, Error?) -> Void
    ) -> Result<SpeechRequest, Recorder.Problem>
}

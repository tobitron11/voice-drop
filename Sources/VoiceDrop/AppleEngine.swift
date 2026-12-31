@preconcurrency import AVFoundation
@preconcurrency import Speech
import VoiceDropCore

/// Apple's recognizer, on device only. There is no cloud fallback: without
/// on-device support for the language it refuses.
final class AppleEngine: SpeechEngine {
    func makeRequest(
        language: SpeechLanguage,
        onResult: @escaping @Sendable (String?, Bool, Error?, Bool) -> Void
    ) -> Result<SpeechRequest, Recorder.Problem> {
        switch AppleEngine.speechAccess {
        case .allowed: break
        case .notAsked:
            AppleEngine.requestMissingAccess()
            return .failure(Recorder.Problem(message: L10n.t("Spracherkennung erst erlauben")))
        case .denied: return .failure(Recorder.Problem(message: L10n.t("Spracherkennung nicht erlaubt")))
        }
        switch AppleEngine.microphoneAccess {
        case .allowed: break
        case .notAsked:
            AppleEngine.requestMissingAccess()
            return .failure(Recorder.Problem(message: L10n.t("Mikrofon erst erlauben")))
        case .denied: return .failure(Recorder.Problem(message: L10n.t("Kein Mikrofonzugriff")))
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.appleLocale(preferred: Locale.preferredLanguages))),
              recognizer.supportsOnDeviceRecognition
        else { return .failure(Recorder.Problem(message: L10n.t("Lokale Erkennung nicht verfügbar"))) }
        return .success(AppleRequest(recognizer: recognizer, onResult: onResult))
    }

    // MARK: Permissions

    nonisolated static var microphoneAccess: Recorder.Access {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    nonisolated static var speechAccess: Recorder.Access {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    nonisolated static func onDeviceAvailable(_ language: SpeechLanguage) -> Bool {
        SFSpeechRecognizer(locale: Locale(identifier: language.appleLocale(preferred: Locale.preferredLanguages)))?.supportsOnDeviceRecognition ?? false
    }

    nonisolated static func requestSpeechAccess(then done: (@Sendable () -> Void)? = nil) {
        if speechAccess == .notAsked { SFSpeechRecognizer.requestAuthorization { _ in done?() } }
    }

    nonisolated static func requestMicrophoneAccess(then done: (@Sendable () -> Void)? = nil) {
        if microphoneAccess == .notAsked { AVCaptureDevice.requestAccess(for: .audio) { _ in done?() } }
    }

    /// Asks for whatever has not been asked yet. Shows the system prompts.
    nonisolated static func requestMissingAccess(includeSpeech: Bool = true) {
        if includeSpeech, speechAccess == .notAsked {
            SFSpeechRecognizer.requestAuthorization { _ in }
        }
        if microphoneAccess == .notAsked {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }
}

/// An SFSpeech request with its task. The request is appended to from the
/// audio thread and ended from the main actor, which
/// SFSpeechAudioBufferRecognitionRequest supports.
private final class AppleRequest: SpeechRequest, @unchecked Sendable {
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let task: SFSpeechRecognitionTask

    init(recognizer: SFSpeechRecognizer, onResult: @escaping @Sendable (String?, Bool, Error?, Bool) -> Void) {
        request.requiresOnDeviceRecognition = true  // never the cloud
        request.shouldReportPartialResults = true  // so a timeout still has text
        request.addsPunctuation = true
        request.taskHint = .dictation
        task = recognizer.recognitionTask(
            with: request,
            resultHandler: { result, error in
                // Words of a part still being heard have no time and no
                // confidence yet; once Apple is done with a part they get both.
                let segments = result?.bestTranscription.segments ?? []
                // (Seen in a speech log: the first word's time is 0 while a part
                // is still heard and becomes real when Apple is done with it.)
                let settled = (segments.first?.timestamp ?? 0) > 0
                    || (!segments.isEmpty && segments.allSatisfy { $0.confidence > 0 })
                onResult(result?.bestTranscription.formattedString, result?.isFinal ?? false, error, settled)
            })
    }

    /// Audio arriving after the request ended or was cancelled is dropped.
    private let lock = NSLock()
    private var closed = false

    // Checking the flag and acting on the request is one step under the lock,
    // so a buffer can never reach a request that is being ended.
    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock {
            guard !closed else { return }
            request.append(buffer)
        }
    }

    func endAudio() {
        lock.withLock {
            closed = true
            request.endAudio()
        }
    }

    func cancel() {
        lock.withLock { closed = true }
        task.cancel()
    }
}

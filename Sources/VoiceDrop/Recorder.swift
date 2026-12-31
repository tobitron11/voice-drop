@preconcurrency import AVFoundation
import CoreAudio
@preconcurrency import Speech
import VoiceDropCore

/// Microphone → AVAudioEngine → SFSpeechAudioBufferRecognitionRequest, on
/// device only, de-DE. Reports back as DropMachine events. There is no cloud
/// fallback: without on-device support for de-DE it refuses.
@MainActor
final class Recorder {
    /// Recognition language, set from the menu. On-device only either way.
    var language: SpeechLanguage = .default
    /// Core Audio UID of the chosen input; nil = system default.
    var inputDeviceUID: String?

    /// Called on the main actor with `.failed(...)` or `.transcript(...)`.
    var onEvent: ((DropMachine.Event) -> Void)?
    /// Input level 0...1, on the main actor, while listening.
    var onLevel: ((Float) -> Void)?

    /// A fresh engine per recording, so a switched or reconnected microphone
    /// (AirPods, dock) never leaves a stale input format behind.
    private var engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var latestText: String?
    private var finishing = false
    private var tapInstalled = false
    /// Bumped on every start/cancel so late callbacks of an old session are dropped.
    private var session = 0

    // MARK: Permissions

    enum Access { case allowed, denied, notAsked }

    static var microphoneAccess: Access {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    static var speechAccess: Access {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    struct Problem: Error {
        let message: String
    }

    /// Permissions plus an on-device recognizer for `language`, or the German
    /// reason why not. Never a cloud recognizer.
    static func onDeviceRecognizer(_ language: SpeechLanguage) -> Result<SFSpeechRecognizer, Problem> {
        switch speechAccess {
        case .allowed: break
        case .notAsked:
            requestMissingAccess()
            return .failure(Problem(message: "Spracherkennung erst erlauben"))
        case .denied: return .failure(Problem(message: "Spracherkennung nicht erlaubt"))
        }
        switch microphoneAccess {
        case .allowed: break
        case .notAsked:
            requestMissingAccess()
            return .failure(Problem(message: "Mikrofon erst erlauben"))
        case .denied: return .failure(Problem(message: "Kein Mikrofonzugriff"))
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.rawValue)),
              recognizer.supportsOnDeviceRecognition
        else { return .failure(Problem(message: "Lokale Erkennung nicht verfügbar")) }
        return .success(recognizer)
    }

    static func onDeviceAvailable(_ language: SpeechLanguage) -> Bool {
        SFSpeechRecognizer(locale: Locale(identifier: language.rawValue))?.supportsOnDeviceRecognition ?? false
    }

    /// Asks for whatever has not been asked yet. Shows the system prompts.
    static func requestMissingAccess() {
        if speechAccess == .notAsked {
            SFSpeechRecognizer.requestAuthorization { _ in }
        }
        if microphoneAccess == .notAsked {
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }

    // MARK: Recording

    func start() {
        session += 1
        finishing = false
        latestText = nil

        let recognizer: SFSpeechRecognizer
        switch Recorder.onDeviceRecognizer(language) {
        case .success(let r): recognizer = r
        case .failure(let problem): return fail(problem.message)
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true  // never the cloud
        request.shouldReportPartialResults = true  // so a timeout still has text
        request.addsPunctuation = true
        request.taskHint = .dictation
        self.request = request

        engine = AVAudioEngine()
        let input = engine.inputNode
        Recorder.selectInputDevice(uid: inputDeviceUID, on: input)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return fail("Kein Mikrofon") }

        let current = session
        input.installTap(
            onBus: 0, bufferSize: 1024, format: format,
            block: Recorder.makeTap(request: SendableBox(request)) { [weak self] level in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.session == current, !self.finishing else { return }
                        self.onLevel?(level)
                    }
                }
            })
        tapInstalled = true

        task = recognizer.recognitionTask(
            with: request,
            resultHandler: Recorder.makeResultHandler { [weak self] text, isFinal, error in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.session == current else { return }
                        self.handleResult(text: text, isFinal: isFinal, error: error)
                    }
                }
            })

        engine.prepare()
        do {
            try engine.start()
        } catch {
            FileLog.error("audio engine did not start", error)
            fail("Mikrofon startet nicht")
        }
    }

    /// Stop the audio and wait up to `SendPolicy.finalResultTimeout` for the final text.
    func finish() {
        guard request != nil else { return }
        finishing = true
        stopAudio()
        request?.endAudio()
        let current = session
        DispatchQueue.main.asyncAfter(deadline: .now() + SendPolicy.finalResultTimeout) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.session == current, self.finishing else { return }
                self.deliver()  // timed out: use the best text so far
            }
        }
    }

    func cancel() {
        session += 1
        finishing = false
        stopAudio()
        task?.cancel()
        task = nil
        request = nil
        latestText = nil
    }

    // MARK: Private

    private func handleResult(text: String?, isFinal: Bool, error: Error?) {
        if let text { latestText = text }
        if isFinal {
            deliver()
        } else if let error {
            if finishing {
                // Often "no speech detected" after endAudio. Use what we have.
                deliver()
            } else {
                FileLog.error("recognition failed", error)
                cancel()
                onEvent?(.failed("Erkennung fehlgeschlagen"))
            }
        }
    }

    private func deliver() {
        let text = latestText
        session += 1
        finishing = false
        task?.cancel()
        task = nil
        request = nil
        latestText = nil
        onEvent?(.transcript(text))
    }

    private func fail(_ message: String) {
        cancel()
        // Async so the state machine never re-enters itself.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onEvent?(.failed(message)) }
        }
    }

    /// Points the engine's input at the chosen device. A device that is gone
    /// (or refuses) leaves the system default in place.
    static func selectInputDevice(uid: String?, on input: AVAudioInputNode) {
        let choice = AudioDeviceChoice.resolve(storedUID: uid, available: AudioDevices.inputs())
        guard let device = choice.device, var id = AudioDevices.deviceID(forUID: device.uid),
              let unit = input.audioUnit
        else { return }
        let status = AudioUnitSetProperty(
            unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
            &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        if status != noErr { FileLog.error("input device not selected, using default", code: status) }
    }

    private func stopAudio() {
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    // These closures run on audio and speech threads. They are built outside
    // the main actor so Swift does not treat them as main-actor code.

    private nonisolated static func makeTap(
        request: SendableBox<SFSpeechAudioBufferRecognitionRequest>,
        level: @escaping @Sendable (Float) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.value.append(buffer)
            level(rmsLevel(buffer))
        }
    }

    nonisolated static func makeResultHandler(
        _ forward: @escaping @Sendable (String?, Bool, Error?) -> Void
    ) -> @Sendable (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            forward(result?.bestTranscription.formattedString, result?.isFinal ?? false, error)
        }
    }

    /// Rough loudness for the meter: RMS of the first channel, mapped from
    /// about -50 dB...0 dB to 0...1.
    nonisolated static func rmsLevel(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let n = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        let rms = (sum / Float(n)).squareRoot()
        let db = 20 * log10(max(rms, 1e-6))
        return min(max((db + 50) / 50, 0), 1)
    }
}

/// Hands a non-Sendable object to the audio thread. Safe here because the
/// request is only appended to from the tap and ended from the main actor,
/// which SFSpeechAudioBufferRecognitionRequest supports.
final class SendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

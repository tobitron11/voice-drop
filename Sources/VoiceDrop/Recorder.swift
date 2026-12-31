@preconcurrency import AVFoundation
import CoreAudio
import VoiceDropCore

/// Microphone → AVAudioEngine → a `SpeechRequest` from the speech engine
/// (Apple, on device only, by default). Reports back as DropMachine events.
/// There is no cloud fallback: without on-device support it refuses.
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

    /// The speech engine, read once per recording.
    var engine: () -> SpeechEngine = { AppleEngine() }

    /// A fresh engine per recording, so a switched or reconnected microphone
    /// (AirPods, dock) never leaves a stale input format behind.
    private var audioEngine = AVAudioEngine()
    private var request: SpeechRequest?
    private var latestText: String?
    /// Everything said in this recording; a recognizer that starts over after
    /// a pause must not make `latestText` forget what came before.
    private var accumulator = TranscriptAccumulator()
    private var finishing = false
    /// Text from a recognizer that ended while the key was still held; sent on release.
    private var earlyText: String?
    /// The recognizer ended while the key was held (with or without text).
    private var endedEarly = false
    /// How long `finish()` waits for the final text; set by the engine in use.
    private var finalTimeout = SendPolicy.finalResultTimeout
    private var tapInstalled = false
    /// Bumped on every start/cancel so late callbacks of an old session are dropped.
    private var session = 0

    // MARK: Permissions

    enum Access { case allowed, denied, notAsked }

    static var microphoneAccess: Access { AppleEngine.microphoneAccess }

    static var speechAccess: Access { AppleEngine.speechAccess }

    struct Problem: Error {
        let message: String
    }

    static func onDeviceAvailable(_ language: SpeechLanguage) -> Bool {
        AppleEngine.onDeviceAvailable(language)
    }

    /// Asks for whatever has not been asked yet. Shows the system prompts.
    static func requestMissingAccess() {
        AppleEngine.requestMissingAccess()
    }

    // MARK: Recording

    func start() {
        session += 1
        finishing = false
        earlyText = nil
        endedEarly = false
        latestText = nil
        accumulator.reset()

        let current = session
        let request: SpeechRequest
        let chosenEngine = engine()
        finalTimeout = chosenEngine.finalResultTimeout
        switch chosenEngine.makeRequest(
            language: language,
            onResult: Recorder.makeResultHandler { [weak self] text, isFinal, error, segmentStart in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.session == current else { return }
                        self.handleResult(text: text, isFinal: isFinal, error: error, segmentStart: segmentStart)
                    }
                }
            })
        {
        case .success(let r): request = r
        case .failure(let problem): return fail(problem.message)
        }
        self.request = request

        audioEngine = AVAudioEngine()
        let input = audioEngine.inputNode
        Recorder.selectInputDevice(uid: inputDeviceUID, on: input)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { return fail("Kein Mikrofon") }

        input.installTap(
            onBus: 0, bufferSize: 1024, format: format,
            block: Recorder.makeTap(request: request) { [weak self] level in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.session == current, !self.finishing else { return }
                        self.onLevel?(level)
                    }
                }
            })
        tapInstalled = true

        audioEngine.prepare()
        do {
            try audioEngine.start()
        } catch {
            FileLog.error("audio engine did not start", error)
            fail("Mikrofon startet nicht")
        }
    }

    /// Stop the audio and wait up to `SendPolicy.finalResultTimeout` for the final text.
    func finish() {
        guard request != nil else {
            // The recognizer already ended on its own while the key was held
            // (a final result mid-recording). Hand over what it had, so the
            // drop does not wait for a result that will never come.
            if endedEarly {
                let early = earlyText
                earlyText = nil
                endedEarly = false
                stopAudio()
                onEvent?(.transcript(early))
            }
            return
        }
        finishing = true
        stopAudio()
        request?.endAudio()
        let current = session
        DispatchQueue.main.asyncAfter(deadline: .now() + finalTimeout) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.session == current, self.finishing else { return }
                self.deliver()  // timed out: use the best text so far
            }
        }
    }

    func cancel() {
        session += 1
        finishing = false
        earlyText = nil
        endedEarly = false
        stopAudio()
        request?.cancel()
        request = nil
        latestText = nil
        accumulator.reset()
    }

    // MARK: Private

    private func handleResult(text: String?, isFinal: Bool, error: Error?, segmentStart: Double?) {
        if error is SpeechEngineFailure {
            FileLog.error("speech engine failed", error)
            cancel()
            onEvent?(.failed("Erkennung fehlgeschlagen"))
            return
        }
        if let text, !text.isEmpty {
            accumulator.update(text, isFinal: isFinal, segmentStart: segmentStart)
            latestText = accumulator.text
            SpeechDebugLog.result(source: "quick", isFinal: isFinal, start: segmentStart, incoming: text, accumulated: accumulator.text)
        }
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
        let early = !finishing
        session += 1
        finishing = false
        request?.cancel()
        request = nil
        latestText = nil
        accumulator.reset()
        if early {
            // Still recording: the state machine would ignore a transcript now.
            // Keep it for `finish()`.
            earlyText = text
            endedEarly = true
            return
        }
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
        if audioEngine.isRunning { audioEngine.stop() }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
    }

    // These closures run on audio and speech threads. They are built outside
    // the main actor so Swift does not treat them as main-actor code.

    private nonisolated static func makeTap(
        request: SpeechRequest,
        level: @escaping @Sendable (Float) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            request.append(buffer)
            level(rmsLevel(buffer))
        }
    }

    nonisolated static func makeResultHandler(
        _ forward: @escaping @Sendable (String?, Bool, Error?, Double?) -> Void
    ) -> @Sendable (String?, Bool, Error?, Double?) -> Void {
        forward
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

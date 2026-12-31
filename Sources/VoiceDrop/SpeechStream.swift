@preconcurrency import AVFoundation
@preconcurrency import Speech
import VoiceDropCore

/// Live, on-device dictation for the Normal Mode panel. Audio runs while
/// `start` … `stop`; each stretch of speech is one recognition request with
/// an id, so the panel knows which text a result belongs to. Partial results
/// stream out as they come.
@MainActor
final class SpeechStream {
    /// A request started. The panel decides where its text goes.
    var onRequestStarted: ((Int) -> Void)?
    /// Text so far for request `id`; `isFinal` when that request is done.
    var onText: ((_ text: String, _ isFinal: Bool, _ id: Int) -> Void)?
    var onLevel: ((Float) -> Void)?
    /// Could not start or broke off (German, short).
    var onError: ((String) -> Void)?

    private(set) var isRunning = false
    private var engine: AVAudioEngine?
    private var recognizer: SFSpeechRecognizer?
    private let current = CurrentRequest()
    private var task: SFSpeechRecognitionTask?
    private var requestID = 0
    private var hasText = false

    /// Starts audio and a first request. False (with `onError`) when it can't.
    @discardableResult
    func start(language: SpeechLanguage, deviceUID: String?) -> Bool {
        guard !isRunning else { return true }
        switch Recorder.onDeviceRecognizer(language) {
        case .success(let r): recognizer = r
        case .failure(let problem):
            onError?(problem.message)
            return false
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        Recorder.selectInputDevice(uid: deviceUID, on: input)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            onError?("Kein Mikrofon")
            return false
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format,
                         block: SpeechStream.makeTap(current) { [weak self] level in
                             DispatchQueue.main.async {
                                 MainActor.assumeIsolated {
                                     guard let self, self.isRunning else { return }
                                     self.onLevel?(level)
                                 }
                             }
                         })
        self.engine = engine
        isRunning = true
        newRequest()
        engine.prepare()
        do {
            try engine.start()
        } catch {
            FileLog.error("panel audio engine did not start", error)
            cancel()
            onError?("Mikrofon startet nicht")
            return false
        }
        return true
    }

    /// Stops the audio. The current request gets its final result.
    func stop() {
        guard isRunning else { return }
        isRunning = false
        stopAudio()
        current.take()?.endAudio()
    }

    /// The user edited the text: start a fresh request so later speech goes
    /// where the cursor is now. Only needed when the current one has text.
    func restartRequest() {
        guard isRunning else { return }
        if hasText {
            task?.cancel()
            newRequest()
        } else {
            onRequestStarted?(requestID)
        }
    }

    /// Throws everything away (panel closed or sent).
    func cancel() {
        isRunning = false
        stopAudio()
        _ = current.take()
        task?.cancel()
        task = nil
        requestID += 1  // late results of the old request are dropped
    }

    // MARK: Private

    private func newRequest() {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true  // never the cloud
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        requestID += 1
        hasText = false
        let id = requestID
        current.set(request)
        onRequestStarted?(id)
        task = recognizer.recognitionTask(
            with: request,
            resultHandler: Recorder.makeResultHandler { [weak self] text, isFinal, error in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.handle(id: id, text: text, isFinal: isFinal, error: error) }
                }
            })
    }

    private func handle(id: Int, text: String?, isFinal: Bool, error: Error?) {
        guard id == requestID else { return }
        if let text, !text.isEmpty {
            hasText = true
            onText?(text, isFinal, id)
        }
        let ended = isFinal || error != nil
        guard ended else { return }
        if error != nil, text == nil { onText?("", true, id) }  // ends the request for the panel
        if let error, isRunning { FileLog.error("panel recognition ended, starting again", error) }
        // The recognizer ended on its own (silence, length limit) while still
        // recording: carry on with a new request after the text so far.
        if isRunning { newRequest() }
    }

    private func stopAudio() {
        guard let engine else { return }
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        self.engine = nil
    }

    private nonisolated static func makeTap(
        _ current: CurrentRequest, level: @escaping @Sendable (Float) -> Void
    ) -> AVAudioNodeTapBlock {
        { buffer, _ in
            current.append(buffer)
            level(Recorder.rmsLevel(buffer))
        }
    }
}

/// The request the audio tap feeds. Swapped from the main actor while the
/// tap runs on the audio thread, hence the lock.
final class CurrentRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ r: SFSpeechAudioBufferRecognitionRequest) {
        let old = lock.withLock { () -> SFSpeechAudioBufferRecognitionRequest? in
            let old = request
            request = r
            return old
        }
        old?.endAudio()
    }

    func take() -> SFSpeechAudioBufferRecognitionRequest? {
        lock.withLock {
            let r = request
            request = nil
            return r
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { request }?.append(buffer)
    }
}

@preconcurrency import AVFoundation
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
    /// The speech engine, read once per request.
    var engine: () -> SpeechEngine = { AppleEngine() }

    private var audioEngine: AVAudioEngine?
    private let current = CurrentRequest()
    /// The request whose result is still awaited (also after `stop`).
    private var active: SpeechRequest?
    private var requestID = 0
    private var hasText = false
    /// All text of the current request. A recognizer that starts over after a
    /// pause must not make the panel replace what was said before the pause.
    private var accumulator = TranscriptAccumulator()

    /// Starts audio and a first request. False (with `onError`) when it can't.
    @discardableResult
    func start(language: SpeechLanguage, deviceUID: String?) -> Bool {
        guard !isRunning else { return true }
        // Permissions and the recognizer are checked before the audio is touched.
        let first: SpeechRequest
        requestID += 1
        switch makeRequest(language: language, id: requestID) {
        case .success(let r): first = r
        case .failure(let problem):
            onError?(problem.message)
            return false
        }
        self.language = language
        let audioEngine = AVAudioEngine()
        let input = audioEngine.inputNode
        Recorder.selectInputDevice(uid: deviceUID, on: input)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            first.cancel()
            requestID += 1  // its late cancel result must not look current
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
        self.audioEngine = audioEngine
        isRunning = true
        begin(first, id: requestID)
        audioEngine.prepare()
        do {
            try audioEngine.start()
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
            active?.cancel()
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
        active?.cancel()
        active = nil
        requestID += 1  // late results of the old request are dropped
    }

    // MARK: Private

    /// Language of the running stream, for the requests after the first.
    private var language: SpeechLanguage = .default

    /// Asks the engine for a request whose results are tagged `id`.
    private func makeRequest(language: SpeechLanguage, id: Int) -> Result<SpeechRequest, Recorder.Problem> {
        engine().makeRequest(
            language: language,
            onResult: Recorder.makeResultHandler { [weak self] text, isFinal, error, segmentStart in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.handle(id: id, text: text, isFinal: isFinal, error: error, segmentStart: segmentStart) }
                }
            })
    }

    private func newRequest() {
        requestID += 1
        switch makeRequest(language: language, id: requestID) {
        case .success(let request): begin(request, id: requestID)
        case .failure(let problem):
            cancel()
            onError?(problem.message)
        }
    }

    private func begin(_ request: SpeechRequest, id: Int) {
        hasText = false
        accumulator.reset()
        SpeechDebugLog.note("panel request \(id) started")
        active = request
        current.set(request)
        onRequestStarted?(id)
    }

    private func handle(id: Int, text: String?, isFinal: Bool, error: Error?, segmentStart: Double?) {
        guard id == requestID else { return }
        var reportedFinal = false
        if let text, !text.isEmpty {
            hasText = true
            accumulator.update(text, isFinal: isFinal, segmentStart: segmentStart)
            SpeechDebugLog.result(source: "panel#\(id)", isFinal: isFinal, start: segmentStart, incoming: text, accumulated: accumulator.text)
            onText?(accumulator.text, isFinal, id)
            reportedFinal = isFinal
        }
        let ended = isFinal || error != nil
        guard ended else { return }
        // However the request ended (an empty final, an error), the panel must
        // hear that it is over, with the text so far, or its insertion point
        // stays behind and the next request writes in front of it.
        if !reportedFinal {
            accumulator.update("", isFinal: true)
            onText?(accumulator.text, true, id)
        }
        if let error, isRunning { FileLog.error("panel recognition ended, starting again", error) }
        // The recognizer ended on its own (silence, length limit) while still
        // recording: carry on with a new request after the text so far.
        if isRunning { newRequest() }
    }

    private func stopAudio() {
        guard let audioEngine else { return }
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)
        self.audioEngine = nil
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
    private var request: SpeechRequest?

    func set(_ r: SpeechRequest) {
        let old = lock.withLock { () -> SpeechRequest? in
            let old = request
            request = r
            return old
        }
        old?.endAudio()
    }

    func take() -> SpeechRequest? {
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

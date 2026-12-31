@preconcurrency import AVFoundation
import Foundation
import TranscribeCpp
import VoiceDropCore

/// A local speech model from Orca's `speech-models/` folder, run with
/// transcribe.cpp in phrase mode: Silero VAD cuts the audio at pauses and each
/// phrase is decoded offline, because Parakeet TDT v3 has no streaming. The
/// text of a request grows by one phrase at a time.
///
/// Everything that touches the library runs on one serial queue (the library
/// allows one compute at a time per model). The audio thread only copies
/// samples and hands them to that queue.
final class LocalModelEngine: SpeechEngine, @unchecked Sendable {
    private let holder: ModelHolder
    let modelURL: URL
    let vadURL: URL
    private let lock = NSLock()
    private var problemHandler: (@Sendable (String) -> Void)?
    private var problemReported = false

    /// Called once with a short German text when the model can't be loaded.
    var onProblem: (@Sendable (String) -> Void)? {
        get { lock.withLock { problemHandler } }
        set { lock.withLock { problemHandler = newValue } }
    }

    init(model: InstalledModel, vadModel: URL, unloadAfter: TimeInterval = 15 * 60) {
        modelURL = model.fileURL
        vadURL = vadModel
        holder = ModelHolder(modelURL: model.fileURL, vadURL: vadModel, unloadAfter: unloadAfter)
    }

    /// True while the models are in memory (loaded, not yet freed after the idle time).
    var isLoaded: Bool { holder.isLoaded }

    /// Called (on any thread) when the models are loaded or freed, so the UI can update.
    var onLoadedChanged: (@Sendable () -> Void)? {
        get { holder.onLoadedChanged }
        set { holder.onLoadedChanged = newValue }
    }

    /// A cold first drop can spend seconds on the Metal setup and the model load.
    var finalResultTimeout: TimeInterval { 12 }

    func makeRequest(
        language: SpeechLanguage,
        onResult: @escaping @Sendable (String?, Bool, Error?, Bool) -> Void
    ) -> Result<SpeechRequest, Recorder.Problem> {
        guard AppleEngine.microphoneAccess == .allowed else {
            if AppleEngine.microphoneAccess == .notAsked {
                AppleEngine.requestMissingAccess(includeSpeech: false)
                return .failure(Recorder.Problem(message: L10n.t("Mikrofon erst erlauben")))
            }
            return .failure(Recorder.Problem(message: L10n.t("Kein Mikrofonzugriff")))
        }
        let request = LocalRequest(
            holder: holder, language: language, onResult: onResult,
            onProblem: { [weak self] message in self?.reportProblem(message) })
        return .success(request)
    }

    /// Loads the models in the background so the first drop does not pay for
    /// it (Metal setup alone takes about 3 s per app launch). The models are
    /// freed again after the idle time.
    func preload() {
        holder.preload { [weak self] in self?.reportProblem(L10n.t("Modell nicht geladen – Apple")) }
    }

    /// Frees the model now and refuses new work. Call before the app quits,
    /// after cancelling running requests: the Metal backend aborts if GPU
    /// resources are still alive at process exit.
    func shutdown() {
        holder.shutdown()
    }

    private func reportProblem(_ message: String) {
        let handler: (@Sendable (String) -> Void)? = lock.withLock {
            if problemReported { return nil }
            problemReported = true
            return problemHandler
        }
        handler?(message)
    }
}

// MARK: - Loaded models

/// Loads the speech and VAD models on first use and frees them after
/// `unloadAfter` without a request. All state lives on `queue`.
private final class ModelHolder: @unchecked Sendable {
    let queue = DispatchQueue(label: "local.voicedrop.transcribe")
    private let modelURL: URL
    private let vadURL: URL
    private let unloadAfter: TimeInterval

    struct Loaded {
        let asr: Model
        let session: Session
        let vad: Model
        /// Language codes the speech model lists, e.g. "de".
        let languages: Set<String>
    }

    private var loaded: Loaded?
    private let loadedFlag = NSLock()
    private var loadedValue = false
    private var isShutDown = false

    /// Whether the models are in memory right now. Readable from any thread.
    var isLoaded: Bool { loadedFlag.withLock { loadedValue } }
    private var loadedHandler: (@Sendable () -> Void)?
    var onLoadedChanged: (@Sendable () -> Void)? {
        get { loadedFlag.withLock { loadedHandler } }
        set { loadedFlag.withLock { loadedHandler = newValue } }
    }
    private func setLoadedFlag(_ value: Bool) {
        let handler: (@Sendable () -> Void)? = loadedFlag.withLock {
            let changed = loadedValue != value
            loadedValue = value
            return changed ? loadedHandler : nil
        }
        handler?()
    }
    private var activeRequests = 0
    private var unloadItem: DispatchWorkItem?

    init(modelURL: URL, vadURL: URL, unloadAfter: TimeInterval) {
        self.modelURL = modelURL
        self.vadURL = vadURL
        self.unloadAfter = unloadAfter
    }

    /// On `queue`.
    func ensureLoaded() throws -> Loaded {
        guard !isShutDown else { throw SpeechEngineFailure() }
        if let loaded { return loaded }
        let asr = try Model(path: modelURL.path)
        let session = try asr.session()
        let vad = try Model(path: vadURL.path)
        let languages = Set(try asr.capabilities.languages)
        let value = Loaded(asr: asr, session: session, vad: vad, languages: languages)
        loaded = value
        setLoadedFlag(true)
        return value
    }

    /// On `queue`.
    func requestStarted() {
        activeRequests += 1
        unloadItem?.cancel()
        unloadItem = nil
    }

    /// On `queue`.
    func requestFinished() {
        activeRequests = max(0, activeRequests - 1)
        scheduleUnload()
    }

    /// On `queue`.
    private func scheduleUnload() {
        guard activeRequests == 0, loaded != nil else { return }
        unloadItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.activeRequests == 0 else { return }
            self.loaded = nil
            self.setLoadedFlag(false)
        }
        unloadItem = item
        queue.asyncAfter(deadline: .now() + unloadAfter, execute: item)
    }

    func preload(failed: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            guard !isShutDown else { return }
            do {
                _ = try ensureLoaded()
                scheduleUnload()
            } catch {
                FileLog.error("local model preload failed", error)
                failed()
            }
        }
    }

    func shutdown() {
        queue.sync {
            isShutDown = true
            unloadItem?.cancel()
            unloadItem = nil
            loaded = nil
            setLoadedFlag(false)
        }
    }
}

// MARK: - One request

private final class LocalRequest: SpeechRequest, @unchecked Sendable {
    private let holder: ModelHolder
    private let language: SpeechLanguage
    private let onResult: @Sendable (String?, Bool, Error?, Bool) -> Void
    private let onProblem: @Sendable (String) -> Void

    /// Set from any thread; checked on the audio thread and on the queue.
    private let flags = NSLock()
    private var ended = false
    private var cancelled = false

    // Everything below is touched on `holder.queue` only.
    private var vad: VadSession?
    private var resampler: PCMResampler?
    /// 0.25 s of preroll, not Orca's 0.4 s: a longer one pulls the end of the
    /// previous word or a breath into the phrase, and Parakeet then returns
    /// nothing (measured on German test audio; 0.15 s cuts word starts).
    private var cutter: PhraseCutter = {
        var config = PhraseCutter.Config()
        config.prerollSeconds = 0.25
        return PhraseCutter(config: config)
    }()
    /// Recent 16 kHz mono samples; `base` is the absolute index of `pcm[0]`.
    private var pcm: [Float] = []
    private var base = 0
    private var phrases: [String] = []
    private var failed = false
    private var finished = false
    /// Never keep more than a phrase can need (28 s cut plus 0.4 s preroll).
    private static let keepSamples = 30 * 16_000

    init(
        holder: ModelHolder, language: SpeechLanguage,
        onResult: @escaping @Sendable (String?, Bool, Error?, Bool) -> Void,
        onProblem: @escaping @Sendable (String) -> Void
    ) {
        self.holder = holder
        self.language = language
        self.onResult = onResult
        self.onProblem = onProblem
        holder.queue.async { holder.requestStarted() }
    }

    // MARK: SpeechRequest

    func append(_ buffer: AVAudioPCMBuffer) {
        guard !isClosed, let chunk = Self.interleaved(buffer) else { return }
        holder.queue.async { [self] in
            guard !isCancelled, !finished, !failed else { return }
            process(chunk)
        }
    }

    func endAudio() {
        let first: Bool = flags.withLock {
            if ended || cancelled { return false }
            ended = true
            return true
        }
        guard first else { return }
        holder.queue.async { [self] in
            guard !isCancelled, !finished else { return }
            finish()
        }
    }

    func cancel() {
        flags.withLock { cancelled = true }
        holder.queue.async { [self] in
            guard !finished else { return }
            finished = true
            vad = nil
            pcm = []
            holder.requestFinished()
        }
    }

    // MARK: Private

    private var isClosed: Bool { flags.withLock { ended || cancelled } }
    private var isCancelled: Bool { flags.withLock { cancelled } }

    private struct Chunk {
        let samples: [Float]
        let rate: Double
        let channels: Int
    }

    /// Interleaved Float32 copy of a tap buffer; nil for formats we can't read.
    private static func interleaved(_ buffer: AVAudioPCMBuffer) -> Chunk? {
        guard let data = buffer.floatChannelData, buffer.frameLength > 0 else { return nil }
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        let rate = buffer.format.sampleRate
        if buffer.format.isInterleaved {
            // One buffer holding L R L R ...
            return Chunk(samples: Array(UnsafeBufferPointer(start: data[0], count: frames * channels)), rate: rate, channels: channels)
        }
        if channels == 1 {
            return Chunk(samples: Array(UnsafeBufferPointer(start: data[0], count: frames)), rate: rate, channels: 1)
        }
        var out = [Float](repeating: 0, count: frames * channels)
        for c in 0..<channels {
            let source = data[c]
            for i in 0..<frames { out[i * channels + c] = source[i] }
        }
        return Chunk(samples: out, rate: rate, channels: channels)
    }

    /// On the queue.
    private func process(_ chunk: Chunk) {
        do {
            let loaded = try holder.ensureLoaded()
            if vad == nil { vad = try loaded.vad.vadSession() }
            if resampler == nil { resampler = PCMResampler(sourceRate: chunk.rate, channels: chunk.channels) }
            let mono = resampler!.convert(interleaved: chunk.samples)
            guard !mono.isEmpty, let vad, !isCancelled else { return }
            pcm += mono
            let probabilities = try vad.streamFeed(mono).probs
            try decode(cutter.push(probabilities: probabilities), loaded: loaded)
            trim()
        } catch {
            fail(error)
        }
    }

    /// On the queue.
    private func finish() {
        do {
            let loaded = try holder.ensureLoaded()
            if let vad {
                let tail = try vad.streamFlush().probs
                try decode(cutter.push(probabilities: tail), loaded: loaded)
            }
            try decode(cutter.flush(totalSamples: base + pcm.count), loaded: loaded)
        } catch {
            fail(error)
            return
        }
        finished = true
        let text = phrases.isEmpty ? nil : phrases.joined(separator: " ")
        if !isCancelled { onResult(text, true, nil, false) }
        vad = nil
        pcm = []
        holder.requestFinished()
    }

    /// On the queue. Decodes each phrase and reports the text so far.
    private func decode(_ found: [Phrase], loaded: ModelHolder.Loaded) throws {
        for phrase in found {
            let lo = max(0, phrase.startSample - base)
            let hi = min(pcm.count, phrase.endSample - base)
            guard hi > lo else { continue }
            var options = RunOptions()
            // No hint (automatic, or a language the model doesn't list): it detects the language.
            if let code = language.modelHint, loaded.languages.contains(code) {
                options.language = code
            }
            let text = try loaded.session.run(Array(pcm[lo..<hi]), options: options)
                .text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, !isCancelled else { continue }
            phrases.append(text)
            onResult(phrases.joined(separator: " "), false, nil, false)
        }
    }

    /// On the queue. Keeps memory bounded during long recordings.
    private func trim() {
        let extra = pcm.count - Self.keepSamples
        guard extra > 0 else { return }
        pcm.removeFirst(extra)
        base += extra
    }

    /// On the queue. The model didn't load, or decoding broke.
    private func fail(_ error: Error) {
        guard !finished else { return }
        finished = true
        failed = true
        vad = nil
        pcm = []
        holder.requestFinished()
        // A cancelled request failing says nothing about the model.
        guard !isCancelled else { return }
        FileLog.error("local recognition failed", error)
        onProblem(L10n.t("Modell nicht geladen – Apple"))
        // An error, not a final result: Quick Mode reports a failed drop (and
        // never sends its partial text), and the panel starts its next
        // request, which by then goes to Apple.
        onResult(nil, false, SpeechEngineFailure(), false)
    }
}

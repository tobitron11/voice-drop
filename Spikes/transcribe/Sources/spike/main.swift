import AVFoundation
import Foundation
import TranscribeCpp

// usage: spike <model.gguf> <audio.wav> [plain|stable|buffered|parakeet]
//        spike <model.gguf> --mic <seconds> [mode]
func now() -> Double { ProcessInfo.processInfo.systemUptime }
func ms(_ s: Double) -> String { String(format: "%.0f ms", s * 1000) }

func loadWav(_ path: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    let conv = AVAudioConverter(from: file.processingFormat, to: fmt)!
    let inBuf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: inBuf)
    let outBuf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(file.length) * 16000 / file.processingFormat.sampleRate) + 1024)!
    var fed = false
    var err: NSError?
    conv.convert(to: outBuf, error: &err) { _, status in
        if fed { status.pointee = .endOfStream; return nil }
        fed = true; status.pointee = .haveData; return inBuf
    }
    if let err { throw err }
    return Array(UnsafeBufferPointer(start: outBuf.floatChannelData![0], count: Int(outBuf.frameLength)))
}

func captureMic(seconds: Double) throws -> [Float] {
    let engine = AVAudioEngine()
    let input = engine.inputNode
    let inFmt = input.outputFormat(forBus: 0)
    let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    let conv = AVAudioConverter(from: inFmt, to: fmt)!
    var out: [Float] = []
    let lock = NSLock()
    input.installTap(onBus: 0, bufferSize: 4096, format: inFmt) { buf, _ in
        let cap = AVAudioFrameCount(Double(buf.frameLength) * 16000 / inFmt.sampleRate) + 64
        guard let o = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: cap) else { return }
        var fed = false
        conv.convert(to: o, error: nil) { _, st in
            if fed { st.pointee = .noDataNow; return nil }
            fed = true; st.pointee = .haveData; return buf
        }
        lock.lock(); out += UnsafeBufferPointer(start: o.floatChannelData![0], count: Int(o.frameLength)); lock.unlock()
    }
    try engine.start()
    print("recording \(seconds) s ... speak now")
    Thread.sleep(forTimeInterval: seconds)
    engine.stop(); input.removeTap(onBus: 0)
    return out
}

setvbuf(stdout, nil, _IOLBF, 0)
let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: spike <model.gguf> <audio.wav | --mic secs> [plain|stable|buffered|parakeet]"); exit(2) }
let modelPath = args[1]
var pcm: [Float]
var modeArg = "stable"
if args[2] == "--mic" {
    pcm = try captureMic(seconds: Double(args[3]) ?? 8)
    if args.count > 4 { modeArg = args[4] }
} else {
    pcm = try loadWav(args[2])
    if args.count > 3 { modeArg = args[3] }
}
print(String(format: "audio: %.1f s (%d samples)", Double(pcm.count) / 16000, pcm.count))

do {
    let t0 = now()
    let model = try Model(path: modelPath)
    let tLoad = now() - t0
    let caps = try model.capabilities
    print("model arch=\(model.arch) load=\(ms(tLoad)) streaming=\(caps.supportsStreaming) langs=\(caps.languages.count) \(caps.languages.prefix(30)) nativeRate=\(caps.nativeSampleRate)")

    let session = try model.session()
    var sopts = StreamOptions()
    switch modeArg {
    case "plain": sopts = StreamOptions(commitPolicy: .auto)
    case "stable": sopts = StreamOptions(commitPolicy: .stablePrefix)
    case "buffered": sopts = StreamOptions(commitPolicy: .auto, family: .parakeetBuffered(ParakeetBufferedStreamOptions()))
    case "parakeet": sopts = StreamOptions(commitPolicy: .auto, family: .parakeetStream(ParakeetStreamOptions()))
    default: break
    }
    var ropts = RunOptions()
    if let lang = ProcessInfo.processInfo.environment["SPIKE_LANG"] { ropts.language = lang }
    print("mode=\(modeArg) lang=\(ropts.language ?? "auto")")

    do {
        let stream = try session.stream(ropts, sopts)
        let chunk = 1600
        var off = 0
        var firstText: (audioMs: Int, wall: Double)?
        var computeTotal = 0.0, computeMax = 0.0
        var lastDisplay = ""
        let tRun = now()
        while off < pcm.count {
            let end = min(off + chunk, pcm.count)
            let a = now()
            let upd = try stream.feed(Array(pcm[off..<end]))
            let d = now() - a
            computeTotal += d; computeMax = max(computeMax, d)
            off = end
            let text = stream.text
            if firstText == nil, !text.display.isEmpty { firstText = (off * 1000 / 16000, now() - tRun) }
            if (upd.committedChanged || upd.tentativeChanged), text.display != lastDisplay {
                lastDisplay = text.display
                print(String(format: "[%5d ms] ", off * 1000 / 16000) + "C:\(text.committed) | T:\(text.tentative)")
            }
        }
        let f0 = now()
        try stream.finalize()
        let finalizeTime = now() - f0
        print("\nFINAL: \(stream.text.full)")
        let dur = Double(pcm.count) / 16000
        print(String(format: "feed compute total %.2f s (RTF %.3f), max per 100ms chunk %@, finalize %@", computeTotal, computeTotal / dur, ms(computeMax), ms(finalizeTime)))
        if let ft = firstText { print("first text after \(ft.audioMs) ms of audio") }

    } catch {
        print("STREAMING: \(error)")
    }

    // Batch for comparison
    let b0 = now()
    let tr = try session.run(pcm, options: ropts)
    print("BATCH: \(tr.text)")
    print("batch time \(ms(now() - b0))")

    // Phrase mode as Orca does it: Silero VAD cuts at pauses, each phrase is decoded offline.
    if let vadPath = ProcessInfo.processInfo.environment["SPIKE_VAD"] {
        let vmodel = try Model(path: vadPath)
        let vad = try vmodel.vadSession()
        var vo = VadOptions()
        vo.minSilenceMs = 600
        vo.minSpeechMs = 250
        vo.speechPadMs = 150
        vo.maxSpeechMs = 28000
        let v0 = now()
        let vr = try vad.run(pcm, options: vo)
        print("VAD: \(vr.segments.count) phrases in \(ms(now() - v0))")
        for (i, seg) in vr.segments.enumerated() {
            let part = Array(pcm[Int(seg.startSample)..<min(Int(seg.endSample), pcm.count)])
            let d0 = now()
            let t = try session.run(part, options: ropts)
            let dt = now() - d0
            print(String(format: "  phrase %d: %.1f s audio, decode %@ (RTF %.3f): ", i + 1, Double(part.count) / 16000, ms(dt), dt / (Double(part.count) / 16000)) + t.text)
        }
    }

    // Live phrase mode: streaming VAD in 100 ms chunks, Orca's thresholds
    // (speech starts at p >= 0.5, a phrase ends after 0.6 s below 0.35).
    if let vadPath = ProcessInfo.processInfo.environment["SPIKE_VAD"], ProcessInfo.processInfo.environment["SPIKE_LIVE"] != nil {
        let vad = try Model(path: vadPath).vadSession()
        let frame = 512
        var inSpeech = false, speechFrames = 0, silentFrames = 0
        var phraseStart = 0
        var frameIndex = 0
        var pending: [Float] = []
        let pauseFrames = Int((0.6 * 16000 / Double(frame)).rounded(.up))
        let pre = 12  // ~0.4 s preroll in frames
        var n = 0
        func decode(_ lo: Int, _ hi: Int, endedAtMs: Int) throws {
            let part = Array(pcm[max(0, lo)..<min(hi, pcm.count)])
            let d0 = now()
            let t = try session.run(part, options: ropts)
            n += 1
            print(String(format: "  live phrase %d ended at %d ms, decode %@: ", n, endedAtMs, ms(now() - d0)) + t.text)
        }
        var off = 0
        while off < pcm.count {
            let end = min(off + 1600, pcm.count)
            pending += Array(pcm[off..<end]); off = end
            let r = try vad.streamFeed(Array(pending.prefix(pending.count / frame * frame)))
            pending.removeFirst(pending.count / frame * frame)
            for p in r.probs {
                if !inSpeech && p >= 0.5 { inSpeech = true; speechFrames = 0; silentFrames = 0; phraseStart = max(0, (frameIndex - pre) * frame) }
                else if inSpeech {
                    if p >= 0.5 { speechFrames += 1 }
                    silentFrames = p < 0.35 ? silentFrames + 1 : 0
                    if silentFrames >= pauseFrames && speechFrames >= 8 {
                        inSpeech = false
                        try decode(phraseStart, (frameIndex + 1) * frame, endedAtMs: (frameIndex + 1) * frame * 1000 / 16000)
                    }
                }
                frameIndex += 1
            }
        }
        if inSpeech { try decode(phraseStart, pcm.count, endedAtMs: pcm.count * 1000 / 16000) }
    }
}

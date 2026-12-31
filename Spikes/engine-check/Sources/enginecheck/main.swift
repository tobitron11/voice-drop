@preconcurrency import AVFoundation
import Foundation
import VoiceDropCore

setvbuf(stdout, nil, _IOLBF, 0)
func now() -> Double { ProcessInfo.processInfo.systemUptime }

// usage: enginecheck <model.gguf> <vad.gguf> <audio.wav> [rate] [channels]
let a = CommandLine.arguments
guard a.count >= 4 else { print("usage: enginecheck <model> <vad> <wav> [rate=48000] [channels=2]"); exit(2) }
let rate = a.count > 4 ? Double(a[4])! : 48000
let channels = a.count > 5 ? AVAudioChannelCount(a[5])! : 2

func micBuffers(_ path: String) throws -> [AVAudioPCMBuffer] {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    let src = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: src)
    let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false)!
    let conv = AVAudioConverter(from: file.processingFormat, to: fmt)!
    let out = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(file.length) * rate / file.processingFormat.sampleRate) + 4096)!
    var fed = false
    conv.convert(to: out, error: nil) { _, st in
        if fed { st.pointee = .endOfStream; return nil }
        fed = true; st.pointee = .haveData; return src
    }
    var result: [AVAudioPCMBuffer] = []
    let step = 1024
    var pos = 0
    while pos < Int(out.frameLength) {
        let n = min(step, Int(out.frameLength) - pos)
        let b = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        for c in 0..<Int(channels) { for i in 0..<n { b.floatChannelData![c][i] = out.floatChannelData![c][pos + i] } }
        result.append(b); pos += n
    }
    return result
}

let buffers = try micBuffers(a[3])
print("mic-like audio: \(buffers.count) buffers, \(rate) Hz x \(channels)")

let model = InstalledModel(folderName: "parakeet", displayName: "Parakeet", fileURL: URL(fileURLWithPath: a[1]))
let engine = LocalModelEngine(model: model, vadModel: URL(fileURLWithPath: a[2]), unloadAfter: 2)
engine.onProblem = { print("PROBLEM: \($0)") }

func run(_ label: String, cancelAfter: Int? = nil) {
    let done = DispatchSemaphore(value: 0)
    let t0 = now()
    var finals = 0
    let result = engine.makeRequest(language: .german) { text, isFinal, error, _ in
        print(String(format: "  [%@ %.2fs] %@%@%@", label, now() - t0, isFinal ? "FINAL " : "partial ", text ?? "nil", error.map { " error=\($0)" } ?? ""))
        if isFinal { finals += 1; done.signal() }
    }
    guard case .success(let request) = result else { print("makeRequest failed"); return }
    for (i, b) in buffers.enumerated() {
        if let c = cancelAfter, i == c { request.cancel(); print("  cancelled at buffer \(i)"); return }
        request.append(b)
    }
    let tEnd = now()
    request.endAudio()
    request.endAudio()  // idempotent
    if done.wait(timeout: .now() + 30) == .timedOut { print("  TIMEOUT waiting for final") }
    print(String(format: "  %@: final %.2fs after endAudio, finals=%d", label, now() - tEnd, finals))
    request.append(buffers[0])  // after end: ignored
    request.cancel()            // after end: harmless
}

print("--- request 1 (cold)"); run("r1")
print("--- request 2 (warm)"); run("r2")
print("--- request 3 (cancelled midway)"); run("r3", cancelAfter: buffers.count / 2)
Thread.sleep(forTimeInterval: 0.5)
print("--- request 4 after cancel"); run("r4")
print("--- wait for idle unload (2 s), then request 5 (reload)"); Thread.sleep(forTimeInterval: 3.5); run("r5")
engine.shutdown()
print("shutdown ok")

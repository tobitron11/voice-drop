/// Converts interleaved microphone samples to 16 kHz mono Float32 for the
/// speech engines: channels are averaged, the rate is converted by linear
/// interpolation. The read position and the samples it still needs are kept
/// between calls, so chunks of any size join without gaps or clicks.
public struct PCMResampler {
    public static let targetRate: Double = 16_000

    private let channels: Int
    private let step: Double
    /// Mono samples not yet fully consumed; index 0 is the one `position` is measured from.
    private var carry: [Float] = []
    /// Fractional read position into `carry` (plus the new chunk).
    private var position: Double = 0
    /// Interleaved samples of an incomplete trailing frame.
    private var pending: [Float] = []

    public init(sourceRate: Double, channels: Int) {
        self.channels = max(1, channels)
        self.step = sourceRate > 0 ? sourceRate / Self.targetRate : 1
    }

    public mutating func convert(interleaved samples: [Float]) -> [Float] {
        guard !samples.isEmpty else { return [] }

        // Downmix complete frames; keep a partial frame for the next call.
        var input = pending
        input.append(contentsOf: samples)
        let frames = input.count / channels
        let used = frames * channels
        pending = Array(input[used...])

        var buffer = carry
        buffer.reserveCapacity(carry.count + frames)
        if channels == 1 {
            buffer.append(contentsOf: input[0..<used])
        } else {
            let scale = 1 / Float(channels)
            for f in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += input[f * channels + c] }
                buffer.append(sum * scale)
            }
        }

        var out: [Float] = []
        out.reserveCapacity(Int(Double(frames) / step) + 2)
        while true {
            let i = Int(position)
            guard i < buffer.count else { break }
            let frac = Float(position - Double(i))
            if i + 1 < buffer.count {
                out.append(buffer[i] + (buffer[i + 1] - buffer[i]) * frac)
            } else if frac == 0 {
                out.append(buffer[i])
            } else {
                break // needs the next sample
            }
            position += step
        }

        // Drop what is behind the read position; skip ahead if the step jumped past the end.
        let drop = Int(position)
        if drop <= buffer.count {
            carry = Array(buffer[drop...])
            position -= Double(drop)
        } else {
            carry = []
            position -= Double(buffer.count)
        }
        return out
    }
}

import Testing
import Foundation
@testable import VoiceDropCore

@Suite struct PCMResamplerTests {
    private func sine(freq: Double, rate: Double, count: Int) -> [Float] {
        (0..<count).map { Float(sin(2 * Double.pi * freq * Double($0) / rate)) }
    }

    @Test func sameRateMonoIsIdentity() {
        var r = PCMResampler(sourceRate: 16_000, channels: 1)
        let input: [Float] = [0.1, -0.2, 0.3, 0.4, -0.5]
        #expect(r.convert(interleaved: input) == input)
    }

    @Test func stereoIsAveraged() {
        var r = PCMResampler(sourceRate: 16_000, channels: 2)
        let out = r.convert(interleaved: [1, 0, 0.5, 0.5, -1, 1])
        #expect(out == [0.5, 0.5, 0])
    }

    @Test func downsamples48kTo16kLength() {
        var r = PCMResampler(sourceRate: 48_000, channels: 1)
        let out = r.convert(interleaved: [Float](repeating: 0.25, count: 48_000))
        #expect(abs(out.count - 16_000) <= 1)
    }

    @Test func chunkedEqualsWholeWithinOneSample() {
        let input = sine(freq: 440, rate: 44_100, count: 44_100)
        var whole = PCMResampler(sourceRate: 44_100, channels: 1)
        let expected = whole.convert(interleaved: input)

        var chunked = PCMResampler(sourceRate: 44_100, channels: 1)
        var out: [Float] = []
        let sizes = [1, 2, 3, 7, 1, 1000, 5, 333, 2, 4096, 17]
        var i = 0, k = 0
        while i < input.count {
            let n = min(sizes[k % sizes.count], input.count - i)
            out += chunked.convert(interleaved: Array(input[i..<(i + n)]))
            i += n; k += 1
        }
        #expect(abs(out.count - expected.count) <= 1)
        for j in 0..<min(out.count, expected.count) {
            #expect(abs(out[j] - expected[j]) < 1e-3)
        }
    }

    @Test func chunksShorterThanStepStillJoin() {
        let input = sine(freq: 100, rate: 48_000, count: 4_800)
        var whole = PCMResampler(sourceRate: 48_000, channels: 1)
        let expected = whole.convert(interleaved: input)
        var r = PCMResampler(sourceRate: 48_000, channels: 1)
        var out: [Float] = []
        for s in input { out += r.convert(interleaved: [s]) }
        #expect(abs(out.count - expected.count) <= 1)
        for j in 0..<min(out.count, expected.count) {
            #expect(abs(out[j] - expected[j]) < 1e-4)
        }
    }

    @Test func splitStereoFramesAreHandled() {
        var r = PCMResampler(sourceRate: 16_000, channels: 2)
        var out = r.convert(interleaved: [1, 0, 0.5])
        out += r.convert(interleaved: [0.5, -1, 1])
        #expect(out == [0.5, 0.5, 0])
    }

    @Test func sineStaysASineAfter44100() {
        var r = PCMResampler(sourceRate: 44_100, channels: 1)
        let out = r.convert(interleaved: sine(freq: 440, rate: 44_100, count: 44_100))
        let expected = sine(freq: 440, rate: 16_000, count: out.count)
        var maxErr: Float = 0
        for j in 0..<out.count { maxErr = max(maxErr, abs(out[j] - expected[j])) }
        #expect(maxErr < 0.05)
        var crossings = 0
        for j in 1..<out.count where (out[j - 1] < 0) != (out[j] < 0) { crossings += 1 }
        #expect(abs(crossings - 880) <= 3)
    }

    @Test func emptyInputIsEmpty() {
        var r = PCMResampler(sourceRate: 44_100, channels: 2)
        #expect(r.convert(interleaved: []).isEmpty)
    }

    @Test func silenceStaysSilent() {
        var r = PCMResampler(sourceRate: 44_100, channels: 2)
        let out = r.convert(interleaved: [Float](repeating: 0, count: 8_820))
        #expect(!out.isEmpty)
        #expect(out.allSatisfy { $0 == 0 })
    }
}
